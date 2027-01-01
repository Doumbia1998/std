const express = require('express');
const { withTransaction } = require('../db');
const { badRequest, conflict, forbidden, notFound } = require('../errors');
const { requireModule } = require('../auth');
const {
  text,
  optionalRef,
  amount,
  integer,
  list,
  oneOf,
  frDateToSql,
  sqlDateToFr,
} = require('../format');

const CATEGORIES = ['Frais camion', 'Dépense administrative'];
const PROPRIETAIRES = ['', 'Transporteur', 'STT'];
const MODULE = 'Dépenses & Frais';
const DIRECTION = ['SuperAdmin', 'Administrateur', 'Direction', 'Gérant'];
const MODULES = [MODULE, 'Transport', 'Comptabilité'];
const round = (value) => Math.round(value * 100) / 100;
const saisieSql = (column) =>
  `to_char(${column} AT TIME ZONE 'UTC', 'DD/MM/YYYY HH24:MI')`;

// État du visa et de la validation d'un bon.
const visaJson = (b) => ({
  viseLe: sqlDateToFr(b.vise_le),
  visePar: b.vise_par,
  valideLe: sqlDateToFr(b.valide_le),
  validePar: b.valide_par,
  refuseLe: sqlDateToFr(b.refuse_le),
  refusePar: b.refuse_par,
  refuseMotif: b.refuse_motif,
});

const parametresJson = (r) => ({
  visaFraisId: r.visa_frais_id ?? '',
  visaAdminId: r.visa_admin_id ?? '',
  validationId: r.validation_id ?? '',
});

async function loadVisaBons(db) {
  const [parametres, agents] = await Promise.all([
    db.query('SELECT * FROM bons_caisse_parametres'),
    db.query('SELECT id, nom, modules FROM utilisateurs WHERE $1 = ANY (modules) ORDER BY lower(nom)', [MODULE]),
  ]);
  return { parametres: parametresJson(parametres.rows[0]), agents: agents.rows };
}

async function loadBonsCaisse(db) {
  const [bons, lignes] = await Promise.all([
    db.query(`SELECT *, ${saisieSql('cree_le')} AS saisie FROM bons_caisse ORDER BY numero`),
    db.query('SELECT * FROM bon_caisse_lignes ORDER BY bon_id, position'),
  ]);
  const lignesBy = new Map();
  for (const l of lignes.rows) {
    if (!lignesBy.has(l.bon_id)) lignesBy.set(l.bon_id, []);
    lignesBy.get(l.bon_id).push(l);
  }
  return bons.rows.map((b) => ({
    id: b.id,
    numero: Number(b.numero),
    categorie: b.categorie,
    date: sqlDateToFr(b.date),
    codeJournal: b.code_journal ?? '',
    beneficiaire: b.beneficiaire,
    motif: b.motif,
    referenceManuelle: b.reference_manuelle,
    observations: b.observations,
    montant: b.montant,
    auteur: b.auteur,
    dateSaisie: b.saisie,
    version: b.version,
    ...visaJson(b),
    lignes: (lignesBy.get(b.id) ?? []).map((l) => ({
      dossierId: l.dossier_id ?? '',
      plaque: l.plaque,
      proprietaire: l.proprietaire,
      transporteurId: l.transporteur_id ?? '',
      chauffeur: l.chauffeur,
      telephone: l.telephone,
      typeFraisId: l.type_frais_id ?? '',
      compte: l.compte ?? '',
      libelle: l.libelle,
      montant: l.montant,
    })),
  }));
}

function parseBon(b) {
  const categorie = text(b, 'categorie', { required: true });
  if (!CATEGORIES.includes(categorie)) throw badRequest('Catégorie de bon de caisse inconnue.');
  const date = frDateToSql(b.date, 'date');
  if (!date) throw badRequest('La date du bon de caisse est obligatoire.');
  const lignes = list(b, 'lignes', { max: 500 }).map((l) => {
    const proprietaire = text(l, 'proprietaire');
    if (!PROPRIETAIRES.includes(proprietaire)) throw badRequest('Propriétaire du camion inconnu.');
    return {
      dossierId: optionalRef(l, 'dossierId'),
      plaque: text(l, 'plaque', { max: 30 }).toUpperCase(),
      proprietaire,
      transporteurId: optionalRef(l, 'transporteurId'),
      chauffeur: text(l, 'chauffeur'),
      telephone: text(l, 'telephone'),
      typeFraisId: optionalRef(l, 'typeFraisId'),
      compte: optionalRef(l, 'compte'),
      libelle: text(l, 'libelle', { max: 500 }),
      montant: amount(l, 'montant', { min: 0.01 }),
    };
  });
  if (lignes.length === 0) throw badRequest('Le bon de caisse doit contenir au moins une ligne.');
  const motif = text(b, 'motif', { max: 2000 });
  if (categorie === 'Dépense administrative') {
    if (!motif) throw badRequest('Le motif de la dépense est obligatoire.');
    if (lignes.some((l) => !l.compte)) {
      throw badRequest('Chaque dépense administrative doit être reliée à un compte comptable.');
    }
  } else if (lignes.some((l) => !l.typeFraisId && !l.libelle)) {
    throw badRequest('Chaque frais doit avoir un type de frais.');
  }
  return {
    categorie,
    date,
    codeJournal: optionalRef(b, 'codeJournal'),
    beneficiaire: text(b, 'beneficiaire', { max: 500 }),
    motif,
    referenceManuelle: text(b, 'referenceManuelle', { max: 120 }),
    observations: text(b, 'observations', { max: 5000 }),
    version: b.version === undefined || b.version === null ? 0 : integer(b, 'version'),
    lignes,
    montant: round(lignes.reduce((s, l) => s + l.montant, 0)),
  };
}

// Un bon payé par la caisse des dépenses ne peut plus être modifié ni supprimé.
async function refuserSiPaye(db, id) {
  const { rows } = await db.query('SELECT 1 FROM caisse_mouvements WHERE bon_id = $1', [id]);
  if (rows.length > 0) {
    throw conflict('Ce bon de caisse est déjà payé par la caisse : il ne peut plus être modifié ni supprimé.');
  }
}

async function saveBon(client, id, bon, user) {
  const { rows } = await client.query('SELECT version FROM bons_caisse WHERE id = $1 FOR UPDATE', [id]);
  const existing = rows[0];
  if (existing) await refuserSiPaye(client, id);
  if (existing && existing.version !== bon.version) {
    throw conflict('Ce bon de caisse a été modifié par un autre utilisateur. Rechargez la page.');
  }
  // Le compte d'une ligne de frais vient de son type de frais quand il n'est pas saisi.
  const typeIds = [...new Set(bon.lignes.map((l) => l.typeFraisId).filter(Boolean))];
  const { rows: types } = await client.query(
    'SELECT id, libelle, compte FROM types_frais WHERE id = ANY($1::text[])',
    [typeIds],
  );
  const typeById = new Map(types.map((t) => [t.id, t]));
  for (const l of bon.lignes) {
    const type = l.typeFraisId ? typeById.get(l.typeFraisId) : null;
    if (l.typeFraisId && !type) throw badRequest('Type de frais introuvable.');
    if (!l.compte && type?.compte) l.compte = type.compte;
    if (!l.libelle && type) l.libelle = type.libelle;
  }
  let saved;
  if (existing) {
    ({ rows: [saved] } = await client.query(
      `UPDATE bons_caisse SET categorie = $2, date = $3, code_journal = $4, beneficiaire = $5,
         motif = $6, reference_manuelle = $7, observations = $8, montant = $9,
         -- Un bon modifié doit être visé et validé de nouveau.
         vise_le = NULL, vise_par = '', valide_le = NULL, valide_par = '',
         refuse_le = NULL, refuse_par = '', refuse_motif = '',
         version = version + 1, modifie_le = now()
       WHERE id = $1 RETURNING version, numero`,
      [id, bon.categorie, bon.date, bon.codeJournal, bon.beneficiaire, bon.motif,
        bon.referenceManuelle, bon.observations, bon.montant],
    ));
    await client.query('DELETE FROM bon_caisse_lignes WHERE bon_id = $1', [id]);
  } else {
    ({ rows: [saved] } = await client.query(
      `INSERT INTO bons_caisse (id, categorie, date, code_journal, beneficiaire, motif,
         reference_manuelle, observations, montant, auteur)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10) RETURNING version, numero`,
      [id, bon.categorie, bon.date, bon.codeJournal, bon.beneficiaire, bon.motif,
        bon.referenceManuelle, bon.observations, bon.montant, user.nom],
    ));
  }
  for (const [position, l] of bon.lignes.entries()) {
    await client.query(
      `INSERT INTO bon_caisse_lignes (bon_id, position, dossier_id, plaque, proprietaire,
         transporteur_id, chauffeur, telephone, type_frais_id, compte, libelle, montant)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)`,
      [id, position, l.dossierId, l.plaque, l.proprietaire, l.transporteurId, l.chauffeur,
        l.telephone, l.typeFraisId, l.compte, l.libelle, l.montant],
    );
  }
  return {
    id,
    version: saved.version,
    numero: Number(saved.numero),
    montant: bon.montant,
    lignes: bon.lignes.map((l) => ({ compte: l.compte ?? '', libelle: l.libelle })),
  };
}

// Visa du responsable, puis validation. La Direction peut toujours agir à la
// place de la personne choisie.
async function viserBon(client, id, b, user) {
  const action = oneOf(b, 'action', ['viser', 'valider', 'refuser']);
  const motif = text(b, 'motif', { max: 500 });
  const { rows: [bon] } = await client.query('SELECT * FROM bons_caisse WHERE id = $1 FOR UPDATE', [id]);
  if (!bon) throw notFound('Bon de caisse introuvable.');
  await refuserSiPaye(client, id);
  if (bon.version !== integer(b, 'version')) {
    throw conflict('Ce bon de caisse a été modifié par un autre utilisateur. Rechargez la page.');
  }
  const { rows: [p] } = await client.query('SELECT * FROM bons_caisse_parametres');
  const direction = DIRECTION.includes(user.role);
  const peutViser =
    direction || user.id === (bon.categorie === 'Frais camion' ? p.visa_frais_id : p.visa_admin_id);
  const peutValider = direction || user.id === p.validation_id;
  let set;
  if (action === 'viser') {
    if (!peutViser) throw forbidden('Vous n’êtes pas la personne choisie pour viser ce bon.');
    if (bon.vise_le) throw conflict('Ce bon est déjà visé.');
    set = "vise_le = $2, vise_par = $3, refuse_le = NULL, refuse_par = '', refuse_motif = ''";
  } else if (action === 'valider') {
    if (!peutValider) throw forbidden('Vous n’êtes pas la personne choisie pour valider ce bon.');
    if (!bon.vise_le) throw conflict('Ce bon doit d’abord être visé.');
    if (bon.valide_le) throw conflict('Ce bon est déjà validé.');
    set = 'valide_le = $2, valide_par = $3';
  } else {
    // Après la validation, seule la personne qui valide peut encore refuser.
    if (!(peutValider || (peutViser && !bon.valide_le))) {
      throw forbidden('Vous ne pouvez pas refuser ce bon.');
    }
    if (!motif) throw badRequest('Le motif du refus est obligatoire.');
    set = `refuse_le = $2, refuse_par = $3, refuse_motif = $4,
       vise_le = NULL, vise_par = '', valide_le = NULL, valide_par = ''`;
  }
  const { rows: [saved] } = await client.query(
    `UPDATE bons_caisse SET ${set}, version = version + 1, modifie_le = now() WHERE id = $1 RETURNING *`,
    [id, new Date().toISOString().slice(0, 10), user.nom, ...(action === 'refuser' ? [motif] : [])],
  );
  return { version: saved.version, ...visaJson(saved) };
}

async function saveParametres(client, b, user) {
  if (!DIRECTION.includes(user.role)) throw forbidden('Réservé à la Direction.');
  const ids = ['visaFraisId', 'visaAdminId', 'validationId'].map((k) => optionalRef(b, k));
  const { rows } = await client.query(
    'SELECT id FROM utilisateurs WHERE id = ANY ($1::text[]) AND $2 = ANY (modules)',
    [ids.filter(Boolean), MODULE],
  );
  if (ids.some((id) => id && !rows.some((r) => r.id === id))) {
    throw badRequest(`Cette personne n’a pas accès au module « ${MODULE} ».`);
  }
  const { rows: [saved] } = await client.query(
    `UPDATE bons_caisse_parametres SET visa_frais_id = $1, visa_admin_id = $2, validation_id = $3
     RETURNING *`,
    ids,
  );
  return parametresJson(saved);
}

function bonsCaisseRouter(pool) {
  const router = express.Router();

  router.put('/bons-caisse/:id', requireModule(...MODULES), async (req, res, next) => {
    try {
      const id = text(req.params, 'id', { required: true, max: 120 });
      const bon = parseBon(req.body ?? {});
      res.json(await withTransaction(pool, (client) => saveBon(client, id, bon, req.user)));
    } catch (error) {
      next(error);
    }
  });

  router.post('/bons-caisse/:id/visa', requireModule(MODULE), async (req, res, next) => {
    try {
      const id = text(req.params, 'id', { required: true, max: 120 });
      res.json(await withTransaction(pool, (client) => viserBon(client, id, req.body ?? {}, req.user)));
    } catch (error) {
      next(error);
    }
  });

  router.put('/visa-bons/parametres', requireModule(MODULE), async (req, res, next) => {
    try {
      res.json(await withTransaction(pool, (client) => saveParametres(client, req.body ?? {}, req.user)));
    } catch (error) {
      next(error);
    }
  });

  router.delete('/bons-caisse/:id', requireModule(...MODULES), async (req, res, next) => {
    try {
      const id = text(req.params, 'id', { required: true, max: 120 });
      await refuserSiPaye(pool, id);
      const { rowCount } = await pool.query('DELETE FROM bons_caisse WHERE id = $1', [id]);
      if (rowCount === 0) throw notFound('Bon de caisse introuvable.');
      res.status(204).end();
    } catch (error) {
      next(error);
    }
  });

  return router;
}

module.exports = { bonsCaisseRouter, loadBonsCaisse, loadVisaBons };
