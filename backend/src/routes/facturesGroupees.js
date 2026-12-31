const express = require('express');
const { withTransaction } = require('../db');
const { badRequest, conflict, notFound } = require('../errors');
const { requireModule } = require('../auth');
const { text, optionalRef, amount, integer, list, frDateToSql, sqlDateToFr } = require('../format');
const { saveInvoice } = require('./dossiers');

// Une facture groupée valide d'un coup la facture client de chaque dossier
// choisi : elle n'écrit rien d'autre dans les comptes.

async function loadFacturesGroupees(db) {
  const [factures, liens] = await Promise.all([
    db.query('SELECT * FROM factures_groupees ORDER BY cree_le, id'),
    db.query('SELECT * FROM facture_groupee_dossiers ORDER BY position'),
  ]);
  return factures.rows
    .map((f) => ({
      id: f.id,
      reference: f.reference,
      societeId: f.societe_id ?? '',
      dateEmission: sqlDateToFr(f.date_emission),
      observations: f.observations,
      auteur: f.auteur,
      version: f.version,
      dossierIds: liens.rows.filter((l) => l.facture_id === f.id).map((l) => l.dossier_id),
    }))
    // Tous ses dossiers ont été supprimés.
    .filter((f) => f.dossierIds.length > 0);
}

const FRAIS = [
  'fraisTransit', 'surestariesMagasinage', 'fraisPeage', 'volumePoids', 'autresFrais', 'avanceCamion',
];
const arrondi = (n) => Math.round(n * 100) / 100;

function parseLigne(l) {
  const frais = Object.fromEntries(FRAIS.map((k) => [k, amount(l, k, { min: 0 })]));
  const numeroConteneur = text(l, 'numeroConteneur');
  return {
    ...frais,
    numeroConteneur,
    description: numeroConteneur ? `Conteneur ${numeroConteneur}` : 'Prestation',
    quantite: 1,
    prixUnitaire: arrondi(FRAIS.reduce((s, k) => s + frais[k], 0)),
    marchandise: text(l, 'marchandise'),
    typeConteneur: text(l, 'typeConteneur'),
    plaqueVehicule: text(l, 'plaqueVehicule'),
    telephoneChauffeur: text(l, 'telephoneChauffeur'),
  };
}

function parseFacture(b) {
  const dateEmission = frDateToSql(b.dateEmission, 'dateEmission');
  if (!dateEmission) throw badRequest('La date de facture est obligatoire.');
  const dossiers = list(b, 'dossiers', { max: 200 }).map((d) => ({
    id: text(d, 'dossierId', { required: true, max: 100 }),
    version: integer(d, 'version'),
    lignes: list(d, 'lignes').map(parseLigne),
  }));
  if (dossiers.length === 0) throw badRequest('Choisissez au moins un BL.');
  if (new Set(dossiers.map((d) => d.id)).size !== dossiers.length) {
    throw badRequest('Un BL est présent deux fois dans la facture.');
  }
  return {
    reference: text(b, 'reference', { required: true, max: 100 }),
    societeId: optionalRef(b, 'societeId'),
    dateEmission,
    observations: text(b, 'observations', { max: 5000 }),
    version: b.version === undefined || b.version === null ? 0 : integer(b, 'version'),
    dossiers,
  };
}

async function saveFactureGroupee(client, id, f, user) {
  const { rows: [existing] } = await client.query(
    'SELECT version FROM factures_groupees WHERE id = $1 FOR UPDATE',
    [id],
  );
  if ((existing?.version ?? 0) !== f.version) {
    throw conflict(
      'Cette facture a été modifiée par un autre utilisateur. Actualisez la page pour récupérer la dernière version.',
    );
  }
  const ids = f.dossiers.map((d) => d.id);
  if (existing) {
    const { rows } = await client.query(
      'SELECT dossier_id FROM facture_groupee_dossiers WHERE facture_id = $1',
      [id],
    );
    if (rows.length !== ids.length || rows.some((r) => !ids.includes(r.dossier_id))) {
      throw badRequest('Les BL d’une facture enregistrée ne peuvent pas être changés.');
    }
    await client.query(
      `UPDATE factures_groupees SET reference = $2, societe_id = $3, date_emission = $4,
         observations = $5, version = version + 1 WHERE id = $1`,
      [id, f.reference, f.societeId, f.dateEmission, f.observations],
    );
  } else {
    await client.query(
      `INSERT INTO factures_groupees (id, reference, societe_id, date_emission, observations, auteur)
       VALUES ($1, $2, $3, $4, $5, $6)`,
      [id, f.reference, f.societeId, f.dateEmission, f.observations, user.nom],
    );
  }

  // Toujours dans le même ordre : deux saisies simultanées ne se bloquent pas.
  const { rows: dossiers } = await client.query(
    `SELECT id, num_dossier, num_bl, statut, version FROM dossiers
     WHERE id = ANY($1::text[]) ORDER BY id FOR UPDATE`,
    [ids],
  );
  const { rows: factures } = await client.query(
    `SELECT id, dossier_id, statut FROM factures
     WHERE dossier_id = ANY($1::text[]) AND type = 'client'`,
    [ids],
  );
  const { rows: payes } = await client.query(
    `SELECT DISTINCT dossier_id FROM dossier_operations
     WHERE dossier_id = ANY($1::text[]) AND type = 'clientPayment'`,
    [ids],
  );
  const versions = [];
  for (const [position, d] of f.dossiers.entries()) {
    const dossier = dossiers.find((r) => r.id === d.id);
    if (!dossier) throw notFound('Dossier introuvable.');
    const nom = `BL ${dossier.num_bl || dossier.num_dossier}`;
    if (dossier.version !== d.version) {
      throw conflict(
        `${nom} : ce dossier a été modifié par un autre utilisateur. Actualisez la page pour récupérer la dernière version.`,
      );
    }
    if (dossier.statut === 'Clôturé') throw conflict(`${nom} : ce dossier est clôturé.`);
    const facture = factures.find((r) => r.dossier_id === d.id);
    if (!facture) throw notFound(`${nom} : facture client introuvable.`);
    if (!existing && facture.statut === 'Clôturée') throw conflict(`${nom} : déjà facturé.`);
    if (payes.some((r) => r.dossier_id === d.id)) {
      throw conflict(`${nom} : le client a déjà payé, la facture ne peut plus être modifiée.`);
    }
    const montant = arrondi(d.lignes.reduce((s, l) => s + l.prixUnitaire, 0));
    if (montant <= 0) throw badRequest(`${nom} : saisissez au moins un montant.`);
    const reference = `${f.reference}-${String(position + 1).padStart(2, '0')}`;
    await saveInvoice(client, d.id, 'client', {
      id: facture.id,
      reference,
      description: `Facture groupée ${f.reference}`,
      observations: f.observations,
      montant,
      statut: 'Clôturée',
      dateEmission: f.dateEmission,
      lignes: d.lignes.map((l) => ({ ...l, bl: dossier.num_bl })),
    }, false);
    await client.query(
      `INSERT INTO facture_groupee_dossiers (dossier_id, facture_id, position) VALUES ($1, $2, $3)
       ON CONFLICT (dossier_id) DO UPDATE SET
         facture_id = EXCLUDED.facture_id, position = EXCLUDED.position`,
      [d.id, id, position],
    );
    const { rows: [saved] } = await client.query(
      'UPDATE dossiers SET version = version + 1, modifie_le = now() WHERE id = $1 RETURNING version',
      [d.id],
    );
    versions.push({ id: d.id, version: saved.version, reference, montant });
  }
  return { version: f.version + 1, dossiers: versions };
}

function facturesGroupeesRouter(pool) {
  const router = express.Router();
  router.put('/factures-groupees/:id', requireModule('Factures'), async (req, res, next) => {
    try {
      const id = text(req.params, 'id', { required: true, max: 100 });
      const facture = parseFacture(req.body ?? {});
      res.json(
        await withTransaction(pool, (client) => saveFactureGroupee(client, id, facture, req.user)),
      );
    } catch (error) {
      next(error);
    }
  });
  return router;
}

module.exports = { facturesGroupeesRouter, loadFacturesGroupees };
