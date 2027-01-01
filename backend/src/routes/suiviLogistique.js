const express = require('express');
const { withTransaction } = require('../db');
const { badRequest, conflict, forbidden, notFound } = require('../errors');
const { requireModule } = require('../auth');
const { text, optionalRef, integer, bool, frDateToSql, sqlDateToFr } = require('../format');

const MODULE = 'Suivi logistique';
const DIRECTION = ['SuperAdmin', 'Administrateur', 'Direction', 'Gérant'];
const TYPES_DOCUMENT = ['telex', 'original', 'waybill'];
const saisieSql = (column) =>
  `to_char(${column} AT TIME ZONE 'UTC', 'DD/MM/YYYY HH24:MI')`;
// Dates du jour à l'heure du Mali et du Sénégal (UTC).
const today = () => new Date().toISOString().slice(0, 10);
const normaliser = (numero) => numero.toUpperCase().replace(/\s+/g, '');

const dossierJson = (r) => ({
  dossierId: r.dossier_id,
  compagnie: r.compagnie,
  typeDocument: r.type_document,
  telexLe: sqlDateToFr(r.telex_le),
  telexPar: r.telex_par,
  declareeLe: sqlDateToFr(r.declaree_le),
  badLe: sqlDateToFr(r.bad_le),
  dateArrivee: sqlDateToFr(r.date_arrivee),
  joursFranchise: r.jours_franchise,
  observations: r.observations,
  responsableId: r.responsable_id ?? '',
  version: r.version,
});

const parametresJson = (r) => ({
  facturationId: r.facturation_id ?? '',
  clotureId: r.cloture_id ?? '',
});

const conteneurJson = (r) => ({
  dossierId: r.dossier_id,
  numero: r.numero,
  dateChargement: sqlDateToFr(r.date_chargement),
  dateRetour: sqlDateToFr(r.date_retour),
  plaque: r.plaque,
  chauffeur: r.chauffeur,
  telephone: r.telephone,
  version: r.version,
});

const appelJson = (r) => ({
  dossierId: r.dossier_id,
  numero: r.numero,
  reponse: r.reponse,
  auteur: r.auteur,
  date: r.saisie,
});

async function loadSuivi(db) {
  const [dossiers, conteneurs, appels, parametres, agents] = await Promise.all([
    db.query('SELECT * FROM suivi_dossiers'),
    db.query('SELECT * FROM suivi_conteneurs'),
    db.query(`SELECT *, ${saisieSql('cree_le')} AS saisie FROM suivi_appels ORDER BY id`),
    db.query('SELECT * FROM suivi_parametres'),
    // Personnes à qui un dossier peut être attribué (sans données sensibles).
    db.query('SELECT id, nom, modules FROM utilisateurs WHERE $1 = ANY (modules) ORDER BY lower(nom)', [MODULE]),
  ]);
  return {
    dossiers: dossiers.rows.map(dossierJson),
    conteneurs: conteneurs.rows.map(conteneurJson),
    appels: appels.rows.map(appelJson),
    parametres: parametresJson(parametres.rows[0]),
    agents: agents.rows,
  };
}

const versionDe = (b) =>
  b.version === undefined || b.version === null ? 0 : integer(b, 'version');

function verifierVersion(existing, version) {
  if ((existing?.version ?? 0) !== version) {
    throw conflict(
      'Ce suivi a été modifié par un autre utilisateur. Actualisez la page pour récupérer la dernière version.',
    );
  }
}

// Verrouille le dossier : deux saisies simultanées passent l'une après l'autre.
async function verrouillerDossier(client, id) {
  const { rows } = await client.query('SELECT id FROM dossiers WHERE id = $1 FOR UPDATE', [id]);
  if (rows.length === 0) throw notFound('Dossier introuvable.');
}

async function saveDossier(client, id, b, user) {
  const version = versionDe(b);
  const typeDocument = text(b, 'typeDocument', { max: 20 }) || 'telex';
  if (!TYPES_DOCUMENT.includes(typeDocument)) throw badRequest('Type de document inconnu.');
  const telex = typeDocument !== 'waybill' && bool(b, 'telexConfirme');
  const franchise =
    b.joursFranchise === undefined || b.joursFranchise === null
      ? null
      : integer(b, 'joursFranchise');
  if (franchise !== null && franchise > 365) {
    throw badRequest('Le nombre de jours gratuits est trop grand.');
  }
  await verrouillerDossier(client, id);
  const { rows: [existing] } = await client.query(
    'SELECT * FROM suivi_dossiers WHERE dossier_id = $1',
    [id],
  );
  verifierVersion(existing, version);
  // La date et le nom de la première confirmation sont gardés.
  const dejaConfirme =
    telex && existing?.type_document === typeDocument && existing.telex_le;
  const { rows: [saved] } = await client.query(
    `INSERT INTO suivi_dossiers (dossier_id, compagnie, telex_le, telex_par, date_arrivee,
       jours_franchise, observations, modifie_par, type_document, declaree_le, bad_le)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
     ON CONFLICT (dossier_id) DO UPDATE SET
       compagnie = EXCLUDED.compagnie, telex_le = EXCLUDED.telex_le,
       telex_par = EXCLUDED.telex_par, date_arrivee = EXCLUDED.date_arrivee,
       jours_franchise = EXCLUDED.jours_franchise, observations = EXCLUDED.observations,
       type_document = EXCLUDED.type_document, declaree_le = EXCLUDED.declaree_le,
       bad_le = EXCLUDED.bad_le,
       modifie_par = EXCLUDED.modifie_par, version = suivi_dossiers.version + 1,
       modifie_le = now()
     RETURNING *`,
    [
      id,
      text(b, 'compagnie', { max: 200 }),
      telex ? (dejaConfirme ? existing.telex_le : today()) : null,
      telex ? (dejaConfirme ? existing.telex_par : user.nom) : '',
      frDateToSql(b.dateArrivee, 'dateArrivee'),
      franchise,
      text(b, 'observations', { max: 5000 }),
      user.nom,
      typeDocument,
      frDateToSql(b.declareeLe, 'declareeLe'),
      frDateToSql(b.badLe, 'badLe'),
    ],
  );
  return dossierJson(saved);
}

// Le conteneur doit être dans le dossier, ou déjà suivi (numéro corrigé depuis).
async function verifierConteneur(client, dossierId, numero) {
  const { rows } = await client.query(
    `SELECT 1 FROM dossier_conteneurs
     WHERE dossier_id = $1 AND upper(regexp_replace(numero, '\\s', '', 'g')) = $2
     UNION ALL SELECT 1 FROM suivi_conteneurs WHERE dossier_id = $1 AND numero = $2`,
    [dossierId, numero],
  );
  if (rows.length === 0) throw notFound('Ce conteneur n’est pas dans le dossier.');
}

async function saveConteneur(client, id, numero, b, user) {
  const version = versionDe(b);
  const chargement = frDateToSql(b.dateChargement, 'dateChargement');
  const retour = frDateToSql(b.dateRetour, 'dateRetour');
  if ((chargement && chargement > today()) || (retour && retour > today())) {
    throw badRequest('La date de chargement ou de retour ne peut pas être dans le futur.');
  }
  if (retour && !chargement) {
    throw badRequest('Saisissez d’abord la date de chargement du camion.');
  }
  if (retour && retour < chargement) {
    throw badRequest('Le retour du conteneur ne peut pas être avant son chargement.');
  }
  await verrouillerDossier(client, id);
  await verifierConteneur(client, id, numero);
  const { rows: [existing] } = await client.query(
    'SELECT version FROM suivi_conteneurs WHERE dossier_id = $1 AND numero = $2',
    [id, numero],
  );
  verifierVersion(existing, version);
  const { rows: [saved] } = await client.query(
    `INSERT INTO suivi_conteneurs (dossier_id, numero, date_chargement, date_retour, plaque,
       chauffeur, telephone, modifie_par)
     VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
     ON CONFLICT (dossier_id, numero) DO UPDATE SET
       date_chargement = EXCLUDED.date_chargement, date_retour = EXCLUDED.date_retour,
       plaque = EXCLUDED.plaque, chauffeur = EXCLUDED.chauffeur,
       telephone = EXCLUDED.telephone, modifie_par = EXCLUDED.modifie_par,
       version = suivi_conteneurs.version + 1, modifie_le = now()
     RETURNING *`,
    [
      id,
      numero,
      chargement,
      retour,
      text(b, 'plaque', { max: 30 }).toUpperCase(),
      text(b, 'chauffeur', { max: 200 }),
      text(b, 'telephone', { max: 60 }),
      user.nom,
    ],
  );
  return conteneurJson(saved);
}

async function noterAppel(client, id, numero, b, user) {
  const reponse = text(b, 'reponse', { required: true, max: 1000 });
  await verrouillerDossier(client, id);
  await verifierConteneur(client, id, numero);
  const { rows: [saved] } = await client.query(
    `INSERT INTO suivi_appels (dossier_id, numero, reponse, auteur) VALUES ($1, $2, $3, $4)
     RETURNING *, ${saisieSql('cree_le')} AS saisie`,
    [id, numero, reponse, user.nom],
  );
  return appelJson(saved);
}

async function verifierAgent(client, id) {
  if (!id) return;
  const { rows } = await client.query(
    'SELECT 1 FROM utilisateurs WHERE id = $1 AND $2 = ANY (modules)',
    [id, MODULE],
  );
  if (rows.length === 0) throw badRequest('Cette personne n’a pas accès au suivi logistique.');
}

async function attribuer(client, id, b, user) {
  const responsable = optionalRef(b, 'responsableId');
  await verifierAgent(client, responsable);
  await verrouillerDossier(client, id);
  const { rows: [saved] } = await client.query(
    `INSERT INTO suivi_dossiers (dossier_id, responsable_id, modifie_par) VALUES ($1, $2, $3)
     ON CONFLICT (dossier_id) DO UPDATE SET
       responsable_id = EXCLUDED.responsable_id, modifie_par = EXCLUDED.modifie_par,
       version = suivi_dossiers.version + 1, modifie_le = now()
     RETURNING *`,
    [id, responsable, user.nom],
  );
  return dossierJson(saved);
}

async function saveParametres(client, b, user) {
  if (!DIRECTION.includes(user.role)) throw forbidden('Réservé à la Direction.');
  const facturation = optionalRef(b, 'facturationId');
  const cloture = optionalRef(b, 'clotureId');
  await verifierAgent(client, facturation);
  await verifierAgent(client, cloture);
  const { rows: [saved] } = await client.query(
    'UPDATE suivi_parametres SET facturation_id = $1, cloture_id = $2 RETURNING *',
    [facturation, cloture],
  );
  return parametresJson(saved);
}

function suiviLogistiqueRouter(pool) {
  const router = express.Router();
  const handle = (fn) => async (req, res, next) => {
    try {
      const id = text(req.params, 'id', { required: true, max: 100 });
      const numero = normaliser(text(req.params, 'numero', { max: 120 }));
      res.json(
        await withTransaction(pool, (client) => fn(client, id, numero, req.body ?? {}, req.user)),
      );
    } catch (error) {
      next(error);
    }
  };
  const allowed = requireModule(MODULE);
  router.put('/suivi/:id', allowed, handle((client, id, _n, b, user) => saveDossier(client, id, b, user)));
  router.put('/suivi/:id/responsable', allowed, handle((client, id, _n, b, user) => attribuer(client, id, b, user)));
  router.put('/suivi-parametres', allowed, async (req, res, next) => {
    try {
      res.json(await withTransaction(pool, (client) => saveParametres(client, req.body ?? {}, req.user)));
    } catch (error) {
      next(error);
    }
  });
  router.put('/suivi/:id/conteneurs/:numero', allowed, handle(saveConteneur));
  router.post('/suivi/:id/conteneurs/:numero/appels', allowed, handle(noterAppel));
  return router;
}

module.exports = { suiviLogistiqueRouter, loadSuivi };
