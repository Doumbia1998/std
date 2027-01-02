// Tests de bout en bout sur un vrai PostgreSQL temporaire (embedded-postgres).
const { after, before, test } = require('node:test');
const assert = require('node:assert/strict');
const { once } = require('node:events');
const fs = require('node:fs');
const path = require('node:path');
const { createApp } = require('../src/app');
const { createPool } = require('../src/db');
const { migrate } = require('../src/migrate');
const { ensureInitialAdmin } = require('../src/auth');
const { startTestPostgres } = require('./postgres');

const PORT = 55000 + Math.floor(Math.random() * 5000);
let postgres;
let pool;
let server;
let baseUrl;
let token;

before(async () => {
  postgres = await startTestPostgres(PORT);
  pool = createPool(postgres.url);
  process.env.ADMIN_INITIAL_PASSWORD = 'motdepasse-admin';
  await migrate(pool, () => {});
  await migrate(pool, () => {}); // idempotent
  await ensureInitialAdmin(pool, () => {});
  server = createApp({ pool, corsOrigins: 'https://erp.example.test' }).listen(0, '127.0.0.1');
  await once(server, 'listening');
  baseUrl = `http://127.0.0.1:${server.address().port}/api/v1`;
});

after(async () => {
  server?.close();
  await pool?.end();
  await postgres?.stop();
});

async function call(method, route, body, auth = token) {
  const response = await fetch(`${baseUrl}${route}`, {
    method,
    headers: {
      'Content-Type': 'application/json',
      ...(auth ? { Authorization: `Bearer ${auth}` } : {}),
    },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  return { status: response.status, body: text ? JSON.parse(text) : null };
}

const emptyInvoice = (dossierId, kind, prefix) => ({
  id: `${dossierId}-${kind}`,
  reference: `${prefix}-STT-1`,
  description: '',
  montant: 0,
  statut: 'Brouillon',
  dateEmission: '',
  lignes: [],
});

const dossierBody = (overrides = {}) => ({
  numDossier: 'STT-1',
  numBL: 'BL-1',
  numLB: '',
  clientId: 'client-1',
  nbConteneurs: 1,
  dateCreation: '09/10/2026',
  dateDebut: '09/10/2026',
  dateFin: '-',
  dateArriveeBateau: '',
  statut: 'Ouvert',
  prestataireId: 'provider-1',
  conteneurs: [{ numero: 'MSKU1234567', type: '40 pieds', marchandise: 'Riz' }],
  factures: {
    client: emptyInvoice('d1', 'client', 'FC'),
    provider: emptyInvoice('d1', 'provider', 'FP'),
    forwarder: emptyInvoice('d1', 'forwarder', 'FT'),
    carrier: emptyInvoice('d1', 'carrier', 'FTR'),
  },
  operations: [],
  depenses: [],
  ...overrides,
});

test('login rejects wrong credentials and protects data routes', async () => {
  assert.equal((await call('GET', '/donnees', undefined, null)).status, 401);
  const wrong = await call('POST', '/auth/connexion', {
    identifiant: 'admin',
    motDePasse: 'faux',
  });
  assert.equal(wrong.status, 401);
  const ok = await call('POST', '/auth/connexion', {
    identifiant: ' ADMIN ',
    motDePasse: 'motdepasse-admin',
  });
  assert.equal(ok.status, 200);
  assert.equal(ok.body.utilisateur.role, 'SuperAdmin');
  assert.equal(ok.body.utilisateur.modules.length, 15);
  token = ok.body.jeton;
});

test('referentials are saved and the account code cascades', async () => {
  for (const [id, code, nature] of [
    ['acc-1', '411001', 'Client'],
    ['acc-2', '401001', 'Fournisseur'],
    ['acc-3', '521001', 'Banque'],
  ]) {
    const saved = await call('PUT', `/comptes/${id}`, {
      code,
      libelle: `Compte ${code}`,
      nature,
    });
    assert.equal(saved.status, 200);
  }
  const duplicate = await call('PUT', '/comptes/acc-x', {
    code: '411001',
    libelle: 'Doublon',
    nature: 'Client',
  });
  assert.equal(duplicate.status, 409);

  assert.equal(
    (await call('PUT', '/clients/client-1', {
      nom: 'Client Test',
      telephone: '+223 70 00 00 00',
      soldeInitial: 0,
      assujettiTva: false,
      compteComptable: '411001',
    })).status,
    200,
  );
  assert.equal(
    (await call('PUT', '/prestataires/provider-1', {
      entreprise: 'Transport Dakar',
      type: 'Transporteur',
      pays: 'Sénégal',
      nombreVehicules: 3,
      soldeInitial: 0,
      compteComptable: '401001',
    })).status,
    200,
  );
  assert.equal(
    (await call('PUT', '/journaux/BQ', {
      code: 'BQ',
      intitule: 'Banque',
      type: 'Banque',
      compteTresorerie: '521001',
    })).status,
    200,
  );

  // Le compte client est rattaché au tiers et ne peut plus être supprimé.
  assert.equal((await call('DELETE', '/comptes/acc-1')).status, 409);

  // Renommer le code du compte met à jour le client qui l'utilise.
  await call('PUT', '/comptes/acc-1', {
    code: '411002',
    libelle: 'Client Test',
    nature: 'Client',
  });
  const data = await call('GET', '/donnees');
  assert.equal(data.body.clients[0].compteComptable, '411002');
  assert.equal(
    data.body.comptes.find((c) => c.id === 'acc-1').tiersId,
    'client-1',
  );
});

test('a dossier is saved with its invoices, movements and version', async () => {
  const created = await call('PUT', '/dossiers/d1', dossierBody());
  assert.equal(created.status, 200);
  assert.equal(created.body.version, 1);
  assert.equal(created.body.auteurSaisie, 'Administrateur');
  assert.ok(created.body.numero > 0);
  assert.match(created.body.dateSaisie, /^\d{2}\/\d{2}\/\d{4} \d{2}:\d{2}$/);

  const factures = dossierBody().factures;
  factures.client = {
    ...factures.client,
    reference: 'FAC-STT-1026-0001',
    statut: 'Clôturée',
    montant: 100000,
    dateEmission: '10/10/2026',
    observations: 'Paiement à 30 jours',
    lignes: [{ description: 'Transport Bamako', quantite: 1, prixUnitaire: 100000 }],
  };
  const payment = {
    id: 'op-1',
    type: 'clientPayment',
    titre: 'Règlement client',
    montant: 100000,
    date: '10/10/2026 14:05',
    codeJournal: 'BQ',
    modePaiement: 'Chèque',
    numeroCheque: 'CHQ-001',
    observations: 'Solde',
  };
  const operations = [payment];
  const updated = await call(
    'PUT',
    '/dossiers/d1',
    dossierBody({ version: 1, factures, operations }),
  );
  assert.equal(updated.status, 200);
  assert.equal(updated.body.version, 2);

  // Version périmée : un autre utilisateur a modifié le dossier entre-temps.
  const stale = await call('PUT', '/dossiers/d1', dossierBody({ version: 1, factures, operations }));
  assert.equal(stale.status, 409);

  // Un règlement enregistré ne peut pas être modifié.
  const changed = await call(
    'PUT',
    '/dossiers/d1',
    dossierBody({ version: 2, factures, operations: [{ ...payment, montant: 1 }] }),
  );
  assert.equal(changed.status, 409);

  // Une facture déjà réglée ne peut plus être modifiée.
  const reopened = await call(
    'PUT',
    '/dossiers/d1',
    dossierBody({
      version: 2,
      operations,
      factures: { ...factures, client: { ...factures.client, montant: 1 } },
    }),
  );
  assert.equal(reopened.status, 409);

  let data = await call('GET', '/donnees');
  let dossier = data.body.dossiers[0];
  assert.equal(dossier.version, 2);
  assert.equal(dossier.dateFin, '-');
  assert.equal(dossier.conteneurs[0].numero, 'MSKU1234567');
  assert.equal(dossier.factures.client.reference, 'FAC-STT-1026-0001');
  assert.equal(dossier.factures.client.observations, 'Paiement à 30 jours');
  assert.equal(dossier.factures.client.dateEmission, '10/10/2026');
  assert.equal(dossier.factures.client.lignes[0].description, 'Transport Bamako');
  const { auteur, saisiLe, ...savedPayment } = dossier.operations[0];
  assert.deepEqual(savedPayment, { ...payment, categorie: '' });
  assert.equal(auteur, 'Administrateur');

  // Supprimer le règlement rend la facture de nouveau modifiable.
  const withoutPayment = await call('PUT', '/dossiers/d1', dossierBody({ version: 2, factures }));
  assert.equal(withoutPayment.status, 200);
  const corrected = await call(
    'PUT',
    '/dossiers/d1',
    dossierBody({
      version: 3,
      factures: { ...factures, client: { ...factures.client, montant: 90000 } },
    }),
  );
  assert.equal(corrected.status, 200);
  data = await call('GET', '/donnees');
  dossier = data.body.dossiers[0];
  assert.equal(dossier.operations.length, 0);
  assert.equal(dossier.factures.client.montant, 90000);

  // Un dossier facturé ne peut pas être supprimé ; un dossier vide, si.
  assert.equal((await call('DELETE', '/dossiers/d1')).status, 409);
  const emptyFactures = Object.fromEntries(
    Object.entries(dossierBody().factures).map(([kind, f]) => [
      kind,
      { ...f, id: `d3-${kind}`, reference: `${f.reference}-d3` },
    ]),
  );
  assert.equal(
    (await call('PUT', '/dossiers/d3', dossierBody({ numDossier: 'STT-3', factures: emptyFactures }))).status,
    200,
  );
  assert.equal((await call('DELETE', '/dossiers/d3')).status, 204);
  data = await call('GET', '/donnees');
  assert.equal(data.body.dossiers.length, 1);

  const invalidDate = await call(
    'PUT',
    '/dossiers/d2',
    dossierBody({ numDossier: 'STT-2', dateDebut: '31/02/2026' }),
  );
  assert.equal(invalidDate.status, 400);
});

test('voyages are saved with French dates', async () => {
  const saved = await call('PUT', '/voyages/v1', {
    dossierId: 'd1',
    plaque: 'AB 1234 MD',
    chauffeur: 'Chauffeur Test',
    origine: 'Dakar',
    destination: 'Bamako',
    depart: '12/10/2026',
    arriveePrevue: '15/10/2026',
    statut: 'Planifié',
  });
  assert.equal(saved.status, 200);
  assert.equal(saved.body.arriveePrevue, '15/10/2026');
});

test('users are managed by the administrator with hashed passwords', async () => {
  const tooShort = await call('PUT', '/utilisateurs/u1', {
    nom: 'Comptable',
    identifiant: 'compta',
    role: 'Comptable',
    modules: ['Comptabilité'],
    motDePasse: 'court',
  });
  assert.equal(tooShort.status, 400);
  const created = await call('PUT', '/utilisateurs/u1', {
    nom: 'Comptable',
    identifiant: 'compta',
    role: 'Comptable',
    modules: ['Comptabilité'],
    motDePasse: 'compta-2026',
  });
  assert.equal(created.status, 200);
  assert.equal(created.body.motDePasse, undefined);

  const { rows } = await pool.query(
    "SELECT mot_de_passe_hash FROM utilisateurs WHERE id = 'u1'",
  );
  assert.notEqual(rows[0].mot_de_passe_hash, 'compta-2026');

  const login = await call('POST', '/auth/connexion', {
    identifiant: 'compta',
    motDePasse: 'compta-2026',
  });
  assert.equal(login.status, 200);
  const comptaToken = login.body.jeton;

  // Le comptable n'a pas accès au module Transport ni à la gestion des utilisateurs.
  assert.equal(
    (await call('PUT', '/voyages/v2', { dossierId: 'd1' }, comptaToken)).status,
    403,
  );
  assert.equal(
    (await call('PUT', '/utilisateurs/u1', { nom: 'x', identifiant: 'x', role: 'Administrateur' }, comptaToken)).status,
    403,
  );
  const data = await call('GET', '/donnees', undefined, comptaToken);
  assert.equal(data.body.utilisateurs.length, 0);

  // Photo de profil : chacun peut changer la sienne ; une image invalide est refusée.
  const jpeg = Buffer.from([0xff, 0xd8, 0xff, 0xe0, 0x00, 0x10]).toString('base64');
  const ownPhoto = await call('PUT', '/moi/photo', { photo: jpeg }, comptaToken);
  assert.equal(ownPhoto.status, 200);
  assert.equal(ownPhoto.body.photo, jpeg);
  assert.equal(
    (await call('PUT', '/moi/photo', { photo: 'pas-une-image' }, comptaToken)).status,
    400,
  );
  assert.equal(
    (await call('PUT', '/moi/photo', { photo: Buffer.from('GIF89a').toString('base64') }, comptaToken)).status,
    400,
  );
  const me = await call('GET', '/donnees', undefined, comptaToken);
  assert.equal(me.body.utilisateur.photo, jpeg);

  // Modifier sans mot de passe conserve l'ancien.
  await call('PUT', '/utilisateurs/u1', {
    nom: 'Comptable principal',
    identifiant: 'compta',
    role: 'Comptable',
    modules: ['Comptabilité', 'Recouvrement'],
  });
  assert.equal(
    (await call('POST', '/auth/connexion', { identifiant: 'compta', motDePasse: 'compta-2026' })).status,
    200,
  );
  let users = await call('GET', '/donnees');
  assert.equal(users.body.utilisateurs.find((u) => u.id === 'u1').photo, jpeg);

  // L'administrateur peut retirer la photo d'un membre.
  const removed = await call('PUT', '/utilisateurs/u1', {
    nom: 'Comptable principal',
    identifiant: 'compta',
    role: 'Recouvreur',
    modules: ['Recouvrement'],
    photo: null,
  });
  assert.equal(removed.status, 200);
  assert.equal(removed.body.photo, null);
  assert.equal(removed.body.role, 'Recouvreur');

  // Le dernier SuperAdmin ne peut pas perdre son rôle.
  const demote = await call('PUT', '/utilisateurs/admin', {
    nom: 'Administrateur',
    identifiant: 'admin',
    role: 'Comptable',
    modules: [],
  });
  assert.equal(demote.status, 409);

  assert.equal((await call('POST', '/auth/deconnexion', undefined, comptaToken)).status, 204);
  assert.equal((await call('GET', '/donnees', undefined, comptaToken)).status, 401);
});

test('repeated failures lock the login temporarily', async () => {
  for (let i = 0; i < 5; i++) {
    await call('POST', '/auth/connexion', { identifiant: 'bloque', motDePasse: 'x' });
  }
  const locked = await call('POST', '/auth/connexion', {
    identifiant: 'bloque',
    motDePasse: 'x',
  });
  assert.equal(locked.status, 429);
});

test('payment modes are linked to journals', async () => {
  const saved = await call('PUT', '/modes-reglement/mode-1', {
    intitule: 'VIREMENT BIM',
    type: 'Virement bancaire',
    journalClient: 'BQ',
    journalFournisseur: 'BQ',
    compteTresorerie: '521001',
  });
  assert.equal(saved.status, 200);
  assert.equal(saved.body.journalFournisseur, 'BQ');
  const duplicate = await call('PUT', '/modes-reglement/mode-2', {
    intitule: 'virement bim',
    type: 'Virement bancaire',
  });
  assert.equal(duplicate.status, 409);
  const data = await call('GET', '/donnees');
  assert.equal(data.body.modesReglement[0].intitule, 'VIREMENT BIM');
  assert.equal((await call('DELETE', '/modes-reglement/mode-1')).status, 204);
});

test('the accounting update posts balanced entries without duplicates', async () => {
  const factures = Object.fromEntries(
    Object.entries(dossierBody().factures).map(([kind, f]) => [
      kind,
      { ...f, id: `d5-${kind}`, reference: `${f.reference}-d5` },
    ]),
  );
  factures.client = {
    ...factures.client,
    reference: 'FAC-STT-1026-0005',
    statut: 'Clôturée',
    montant: 120000,
    dateEmission: '12/10/2026',
    lignes: [{ description: 'Conteneur', quantite: 1, prixUnitaire: 120000 }],
  };
  factures.forwarder = {
    ...factures.forwarder,
    reference: 'FAC-TRS-1026-0005',
    statut: 'Clôturée',
    montant: 50000,
    dateEmission: '12/10/2026',
    lignes: [{ description: 'Transit', quantite: 1, prixUnitaire: 50000, fraisTransit: 50000 }],
  };
  const created = await call(
    'PUT',
    '/dossiers/d5',
    dossierBody({
      numDossier: 'STT-5',
      factures,
      operations: [
        {
          id: 'op-d5-1',
          type: 'clientPayment',
          titre: 'Règlement client',
          montant: 70000,
          date: '13/10/2026 09:00',
          codeJournal: 'BQ',
        },
        {
          id: 'op-d5-2',
          type: 'providerPayment',
          titre: 'Règlement transitaire',
          categorie: 'Règlement Transitaire',
          montant: 50000,
          date: '13/10/2026 10:00',
          codeJournal: 'BQ',
        },
      ],
      depenses: [
        { titre: 'Péage', categorie: 'Route', montant: 5000, date: '13/10/2026 11:00' },
      ],
    }),
  );
  assert.equal(created.status, 200);

  const body = {
    du: '01/10/2026',
    au: '31/10/2026',
    categories: ['ventes', 'achats', 'reglements', 'depenses', 'transit', 'paie', 'avances'],
  };
  const first = await call('POST', '/comptabilite/mise-a-jour', body);
  assert.equal(first.status, 200);
  assert.equal(first.body.categories.ventes.montant >= 120000, true);
  assert.equal(first.body.categories.reglements.ecritures, 2);
  assert.equal(first.body.categories.depenses.montant, 5000);
  assert.equal(first.body.categories.transit.montant, 50000);
  assert.ok(first.body.ignores.some((m) => m.includes('Paie')));

  const again = await call('POST', '/comptabilite/mise-a-jour', body);
  assert.equal(again.body.ecritures, first.body.ecritures);

  const journals = await call('GET', '/comptabilite/journaux?annee=2026');
  const ven = journals.body.periodes.find((p) => p.journal === 'VEN' && p.mois === '2026-10');
  assert.ok(ven);
  assert.equal(ven.debit, ven.credit);
  for (const periode of journals.body.periodes) assert.equal(periode.debit, periode.credit);
  assert.equal(journals.body.derniereMiseAJour.au, '31/10/2026');

  const sales = await call('GET', '/comptabilite/ecritures?journal=VEN&mois=2026-10');
  const invoiceLines = sales.body.filter((l) => l.piece === 'FAC-STT-1026-0005');
  assert.deepEqual(
    invoiceLines.map((l) => [l.compte, l.debit, l.credit]),
    [['411002', 120000, 0], ['706000', 0, 120000]],
  );
  const bank = await call('GET', '/comptabilite/ecritures?journal=BQ&mois=2026-10');
  // Encaissement client : débit du compte de trésorerie du journal BQ (521001).
  assert.ok(bank.body.some((l) => l.compte === '521001' && l.debit === 70000));
  // Sans transitaire affecté, le règlement va au compte du prestataire du dossier.
  assert.ok(bank.body.some((l) => l.compte === '401001' && l.debit === 50000));
});

test('fee types create their sub-account under the general account', async () => {
  assert.equal(
    (await call('PUT', '/comptes/acc-6588', {
      code: '65880000',
      libelle: 'Autres charges diverses',
      nature: 'Charge',
    })).status,
    200,
  );
  const amende = await call('PUT', '/types-frais/frais-1', {
    libelle: 'amende',
    montant: 0,
    compteGeneral: '65880000',
  });
  assert.equal(amende.status, 200);
  assert.equal(amende.body.type.libelle, 'AMENDE');
  assert.equal(amende.body.type.compte, '65880001');
  assert.equal(amende.body.compteCree.code, '65880001');
  assert.equal(amende.body.compteCree.nature, 'Charge');

  const douane = await call('PUT', '/types-frais/frais-2', {
    libelle: 'Droit de douane',
    montant: 25000,
    compteGeneral: '65880000',
  });
  assert.equal(douane.body.type.compte, '65880002');

  // Renommer sans changer de compte général garde le même sous-compte.
  const renamed = await call('PUT', '/types-frais/frais-1', {
    libelle: 'Amende police',
    montant: 0,
    compteGeneral: '65880000',
  });
  assert.equal(renamed.body.type.compte, '65880001');
  assert.equal(renamed.body.compteCree, null);
  assert.equal(
    (await call('PUT', '/types-frais/frais-3', { libelle: 'amende police', montant: 0 })).status,
    409,
  );

  const data = await call('GET', '/donnees');
  assert.equal(data.body.typesFrais.length, 2);
  assert.equal(
    data.body.comptes.find((c) => c.code === '65880001').libelle,
    'AMENDE POLICE',
  );

  // Une dépense de ce type est imputée sur son sous-compte.
  const dossier = (await call('GET', '/donnees')).body.dossiers.find((d) => d.id === 'd5');
  const saved = await call('PUT', '/dossiers/d5', {
    ...dossier,
    depenses: [
      ...dossier.depenses,
      { titre: 'Amende route', categorie: 'AMENDE POLICE', montant: 15000, date: '14/10/2026 08:00' },
    ],
  });
  assert.equal(saved.status, 200);
  await call('POST', '/comptabilite/mise-a-jour', {
    du: '01/10/2026',
    au: '31/10/2026',
    categories: ['depenses'],
  });
  const cad = await call('GET', '/comptabilite/ecritures?journal=CAD&mois=2026-10');
  assert.ok(cad.body.some((l) => l.compte === '65880001' && l.debit === 15000));
  assert.ok(cad.body.some((l) => l.compte === '638000' && l.debit === 5000));
});

test('carriers own trucks and transit invoices group several dossiers', async () => {
  const carrier = await call('PUT', '/prestataires/transp-1', {
    entreprise: 'SOSAF',
    type: 'Transporteur',
    vehicules: [
      { id: 'veh-1', plaque: 'ab 1234 md', chauffeur: 'Moussa', telephone: '70 00 00 01' },
      { id: 'veh-2', plaque: 'AC 5678 MD', chauffeur: 'Issa', telephone: '70 00 00 02' },
    ],
  });
  assert.equal(carrier.status, 200);
  assert.deepEqual(carrier.body.vehicules.map((v) => v.plaque), ['AB 1234 MD', 'AC 5678 MD']);
  const stolen = await call('PUT', '/prestataires/transp-2', {
    entreprise: 'STL',
    type: 'Transporteur',
    vehicules: [{ id: 'veh-3', plaque: 'AB1234MD' }],
  });
  assert.equal(stolen.status, 409);

  assert.equal(
    (await call('PUT', '/prestataires/transit-1', { entreprise: 'EAT - BOUARE', type: 'Transitaire' })).status,
    200,
  );
  const line = (dossierId, numero, transit) => ({
    dossierId,
    bl: 'BL-1',
    numeroConteneur: numero,
    marchandise: 'Riz',
    typeConteneur: '40 pieds',
    dateDepart: '15/10/2026',
    transporteurId: 'transp-1',
    plaque: 'AB 1234 MD',
    telephoneChauffeur: '70 00 00 01',
    fraisTransit: transit,
    fraisPeage: 5000,
    montantTransport: 300000,
    avanceCamion: 100000,
  });
  const invoice = {
    reference: 'FAC-TRS-1026-0101',
    transitaireId: 'transit-1',
    dateEmission: '16/10/2026',
    observations: 'Deux BL',
    lignes: [line('d1', 'MSKU1234567', 45000), line('d5', 'MSKU1234567', 50000)],
    reglements: [],
  };
  const created = await call('PUT', '/factures-transitaire/ft-1', invoice);
  assert.equal(created.status, 200);
  // Frais 45 000 + 50 000 + péage 2 × 5 000, plus les avances camion 2 × 100 000.
  assert.equal(created.body.montant, 305000);
  assert.equal(created.body.version, 1);

  // Le même conteneur d'un dossier ne peut pas être facturé deux fois.
  const twice = await call('PUT', '/factures-transitaire/ft-2', {
    ...invoice,
    reference: 'FAC-TRS-1026-0102',
    lignes: [line('d1', 'msku1234567', 1000)],
  });
  assert.equal(twice.status, 409);

  const payment = {
    id: 'reg-1',
    date: '16/10/2026 15:00',
    montant: 60000,
    codeJournal: 'BQ',
    modePaiement: 'VIREMENT BIM',
  };
  const paid = await call('PUT', '/factures-transitaire/ft-1', {
    ...invoice,
    version: 1,
    reglements: [payment],
  });
  assert.equal(paid.status, 200);
  assert.equal(paid.body.version, 2);
  const changed = await call('PUT', '/factures-transitaire/ft-1', {
    ...invoice,
    version: 2,
    lignes: [line('d1', 'MSKU1234567', 1)],
    reglements: [payment],
  });
  assert.equal(changed.status, 409);
  const overpaid = await call('PUT', '/factures-transitaire/ft-1', {
    ...invoice,
    version: 2,
    reglements: [payment, { ...payment, id: 'reg-2', montant: 250000 }],
  });
  assert.equal(overpaid.status, 400);
  assert.equal((await call('DELETE', '/factures-transitaire/ft-1')).status, 409);

  const data = await call('GET', '/donnees');
  const saved = data.body.facturesTransitaire.find((f) => f.id === 'ft-1');
  assert.equal(saved.lignes.length, 2);
  assert.equal(saved.lignes[0].plaque, 'AB 1234 MD');
  assert.equal(saved.lignes[1].dossierId, 'd5');
  assert.equal(saved.reglements[0].montant, 60000);
  assert.equal(
    data.body.prestataires.find((p) => p.id === 'transp-1').vehicules[1].chauffeur,
    'Issa',
  );

  await call('POST', '/comptabilite/mise-a-jour', {
    du: '01/10/2026',
    au: '31/10/2026',
    categories: ['transit', 'reglements'],
  });
  const purchases = await call('GET', '/comptabilite/ecritures?journal=ACH&mois=2026-10');
  assert.ok(purchases.body.some((l) => l.piece === 'FAC-TRS-1026-0101' && l.debit === 105000));
  // L'avance camion est portée au débit du transporteur, le transitaire crédité du total.
  assert.ok(purchases.body.some((l) => l.piece === 'FAC-TRS-1026-0101' && l.debit === 200000));
  assert.ok(purchases.body.some((l) => l.piece === 'FAC-TRS-1026-0101' && l.credit === 305000));
  const bank = await call('GET', '/comptabilite/ecritures?journal=BQ&mois=2026-10');
  assert.ok(bank.body.some((l) => l.piece === 'FAC-TRS-1026-0101' && l.credit === 60000));
});

test('the trial balance sums each account and stays balanced', async () => {
  const balance = await call(
    'GET',
    '/comptabilite/balance?du=01/10/2026&au=31/10/2026',
  );
  assert.equal(balance.status, 200);
  assert.ok(balance.body.length > 0);
  const debit = balance.body.reduce((s, r) => s + r.debit, 0);
  const credit = balance.body.reduce((s, r) => s + r.credit, 0);
  assert.equal(Math.round(debit), Math.round(credit));
  const clients = balance.body.find((r) => r.compte === '411002');
  assert.equal(clients.intitule, 'Client Test');
  assert.equal(clients.solde, clients.debit - clients.credit);
  const only411 = await call(
    'GET',
    '/comptabilite/balance?du=01/10/2026&au=31/10/2026&compteDu=411&compteAu=411999',
  );
  assert.ok(only411.body.every((r) => r.compte.startsWith('411')));
  const onlyVen = await call(
    'GET',
    '/comptabilite/balance?du=01/10/2026&au=31/10/2026&journalDu=VEN&journalAu=VEN',
  );
  assert.ok(onlyVen.body.some((r) => r.compte === '706000'));
  assert.ok(onlyVen.body.every((r) => ['411002', '706000'].includes(r.compte)));
});

test('carrier invoices track the truck, the advance and payments', async () => {
  const invoice = {
    reference: 'FAC-TRP-1026-0001',
    transporteurId: 'transp-1',
    plaque: 'AB 1234 MD',
    dateEmission: '16/10/2026',
    observations: 'Voyage Dakar - Bamako',
    avance: 100000,
    journalAvance: 'BQ',
    lignes: [
      { dossierId: 'd1', bl: 'BL-1', numeroConteneur: 'MSKU1234567', montant: 300000 },
      { dossierId: 'd5', bl: 'BL-1', numeroConteneur: 'MSKU1234567', montant: 200000 },
    ],
    reglements: [],
  };
  const created = await call('PUT', '/factures-transporteur/ftp-1', invoice);
  assert.equal(created.status, 200);
  assert.equal(created.body.montant, 500000);
  const twice = await call('PUT', '/factures-transporteur/ftp-2', {
    ...invoice,
    reference: 'FAC-TRP-1026-0002',
    lignes: [invoice.lignes[0]],
  });
  assert.equal(twice.status, 409);
  const tooMuch = await call('PUT', '/factures-transporteur/ftp-1', {
    ...invoice,
    version: 1,
    reglements: [{ id: 'r1', date: '16/10/2026 16:00', montant: 450000, codeJournal: 'BQ' }],
  });
  assert.equal(tooMuch.status, 400);
  const paid = await call('PUT', '/factures-transporteur/ftp-1', {
    ...invoice,
    version: 1,
    reglements: [{ id: 'r1', date: '16/10/2026 16:00', montant: 400000, codeJournal: 'BQ' }],
  });
  assert.equal(paid.status, 200);
  const locked = await call('PUT', '/factures-transporteur/ftp-1', {
    ...invoice,
    version: 2,
    avance: 0,
    reglements: [{ id: 'r1', date: '16/10/2026 16:00', montant: 400000, codeJournal: 'BQ' }],
  });
  assert.equal(locked.status, 409);

  const data = await call('GET', '/donnees');
  const saved = data.body.facturesTransporteur.find((f) => f.id === 'ftp-1');
  assert.equal(saved.plaque, 'AB 1234 MD');
  assert.equal(saved.avance, 100000);
  assert.equal(saved.lignes.length, 2);
  assert.equal(saved.reglements[0].montant, 400000);

  await call('POST', '/comptabilite/mise-a-jour', {
    du: '01/10/2026',
    au: '31/10/2026',
    categories: ['achats', 'avances', 'reglements'],
  });
  const purchases = await call('GET', '/comptabilite/ecritures?journal=ACH&mois=2026-10');
  assert.ok(purchases.body.some((l) => l.compte === '611000' && l.debit === 500000));
  const bank = await call('GET', '/comptabilite/ecritures?journal=BQ&mois=2026-10');
  assert.ok(bank.body.some((l) => l.piece === 'FAC-TRP-1026-0001' && l.credit === 100000));
  assert.ok(bank.body.some((l) => l.piece === 'FAC-TRP-1026-0001' && l.credit === 400000));
});

test('a carrier invoice can carry an agreed total without containers', async () => {
  const created = await call('PUT', '/factures-transporteur/ftp-3', {
    reference: 'FAC-TRP-1026-0003',
    transporteurId: 'transp-1',
    plaque: 'AC 5678 MD',
    dateEmission: '16/10/2026',
    montant: 2400000,
    avance: 0,
    lignes: [],
    reglements: [],
  });
  assert.equal(created.status, 200);
  assert.equal(created.body.montant, 2400000);
  const empty = await call('PUT', '/factures-transporteur/ftp-4', {
    reference: 'FAC-TRP-1026-0004',
    transporteurId: 'transp-1',
    dateEmission: '16/10/2026',
    montant: 0,
    lignes: [],
  });
  assert.equal(empty.status, 400);
  const data = await call('GET', '/donnees');
  assert.equal(data.body.facturesTransporteur.find((f) => f.id === 'ftp-3').montant, 2400000);
});

test('voyages are assigned to Frontière, Bureau DD and Enquête agents', async () => {
  const admin = await call('GET', '/donnees');
  assert.ok(admin.body.utilisateur.modules.includes('Frontière'));
  await call('PUT', '/utilisateurs/agent-f', {
    nom: 'Agent Frontière',
    identifiant: 'frontiere',
    role: 'Agent Frontière',
    modules: ['Frontière'],
    motDePasse: 'frontiere-2026',
  });
  const agentToken = (
    await call('POST', '/auth/connexion', { identifiant: 'frontiere', motDePasse: 'frontiere-2026' })
  ).body.jeton;

  const affectation = {
    voyageCle: 'AB1234MD|15/10/2026',
    module: 'Frontière',
    agentId: 'agent-f',
    dateDepart: '15/10/2026',
    plaque: 'ab 1234 md',
    transporteur: 'SOSAF',
    chauffeur: 'Moussa',
    telephone: '70000001',
    dossiers: 'STT-1',
    clients: 'Client Test',
    transitaire: 'EAT - BOUARE',
    conteneurs: 'MSKU1234567',
  };
  // L'agent ne crée pas d'affectation : c'est le responsable des voyages.
  assert.equal(
    (await call('PUT', '/voyage-affectations/aff-1', affectation, agentToken)).status,
    403,
  );
  const created = await call('PUT', '/voyage-affectations/aff-1', affectation);
  assert.equal(created.status, 200);
  assert.equal(created.body.plaque, 'AB 1234 MD');
  assert.equal(created.body.statut, 'Brouillon');
  assert.equal(
    (await call('PUT', '/voyage-affectations/aff-2', affectation)).status,
    409,
  );

  const data = await call('GET', '/donnees', undefined, agentToken);
  assert.equal(data.body.affectationsVoyage.length, 1);
  assert.ok(data.body.agentsVoyage.some((a) => a.id === 'agent-f'));

  // Le T1 est une photo ; seuls les frais du module sont acceptés.
  assert.equal(
    (await call('PUT', '/voyage-affectations/aff-1', { ...affectation, version: 1, frais: { T1: 1000 } }, agentToken)).status,
    400,
  );
  const photo = Buffer.from('photo-du-t1').toString('base64');
  const saisie = await call(
    'PUT',
    '/voyage-affectations/aff-1',
    {
      ...affectation,
      agentId: '',
      version: 1,
      frais: { 'Frais de passage': 10000, 'TS Frontière': 25000 },
      t1Image: photo,
    },
    agentToken,
  );
  assert.equal(saisie.status, 200);
  assert.equal(saisie.body.total, 35000);
  assert.equal(saisie.body.aT1, true);
  assert.equal(saisie.body.saisiPar, 'Agent Frontière');
  assert.equal(saisie.body.agentId, 'agent-f');
  assert.equal((await call('GET', '/voyage-affectations/aff-1/t1', undefined, agentToken)).body.image, photo);

  // Validée, la saisie ne se modifie plus.
  const validated = await call(
    'PUT',
    '/voyage-affectations/aff-1',
    { ...affectation, version: 2, frais: { 'Frais de passage': 10000, 'TS Frontière': 25000 }, valider: true },
    agentToken,
  );
  assert.equal(validated.status, 200);
  assert.equal(validated.body.statut, 'Validé');
  assert.equal(validated.body.aT1, true);
  assert.equal(
    (await call('PUT', '/voyage-affectations/aff-1', { ...affectation, version: 3, frais: {} }, agentToken)).status,
    409,
  );
  assert.equal(
    (await call('PUT', '/voyage-affectations/aff-3', { ...affectation, module: 'Enquête' }, agentToken)).status,
    403,
  );
  assert.equal((await call('DELETE', '/voyage-affectations/aff-1')).status, 409);
  // Circuit : le Bureau DD après la Frontière validée, l'Enquête après le Bureau DD.
  assert.equal(
    (await call('PUT', '/voyage-affectations/aff-4', { ...affectation, module: 'Enquête' })).status,
    400,
  );
  assert.equal(
    (await call('PUT', '/voyage-affectations/aff-5', { ...affectation, module: 'Bureau DD' })).status,
    200,
  );

  // L'agent facture ses saisies validées ; la Direction règle la facture.
  const invoice = {
    reference: 'FAC-FRT-1026-0001',
    module: 'Frontière',
    agentId: 'agent-f',
    agentNom: 'Agent Frontière',
    dateEmission: '20/10/2026',
    affectations: ['aff-1'],
    reglements: [],
  };
  const facture = await call('PUT', '/factures-agent/fa-1', invoice, agentToken);
  assert.equal(facture.status, 200);
  assert.equal(facture.body.montant, 35000);
  assert.equal(
    (await call('PUT', '/factures-agent/fa-2', { ...invoice, reference: 'FAC-FRT-1026-0002' }, agentToken)).status,
    409,
  );
  const payment = { id: 'pay-1', date: '21/10/2026 10:00', montant: 35000, modePaiement: 'Espèces' };
  assert.equal(
    (await call('PUT', '/factures-agent/fa-1', { ...invoice, version: 1, reglements: [payment] }, agentToken)).status,
    403,
  );
  const paid = await call('PUT', '/factures-agent/fa-1', { ...invoice, version: 1, reglements: [payment] });
  assert.equal(paid.status, 200);
  const after = await call('GET', '/donnees', undefined, agentToken);
  const saved = after.body.facturesAgent.find((f) => f.id === 'fa-1');
  assert.deepEqual(saved.affectations, ['aff-1']);
  assert.equal(saved.reglements[0].montant, 35000);
  assert.equal(after.body.affectationsVoyage[0].factureId, 'fa-1');
  assert.equal((await call('DELETE', '/factures-agent/fa-1', undefined, agentToken)).status, 409);
});

test('cash vouchers pay truck fees and administrative expenses', async () => {
  // Un compte détaillé choisi pour un type de frais est utilisé tel quel.
  const gasoil = await call('PUT', '/types-frais/frais-bc', {
    libelle: 'gasoil',
    montant: 0,
    compteGeneral: '65880001',
  });
  assert.equal(gasoil.status, 200);
  assert.equal(gasoil.body.type.compte, '65880001');
  assert.equal(gasoil.body.compteCree, null);

  const bon = await call('PUT', '/bons-caisse/bc-1', {
    categorie: 'Frais camion',
    date: '20/10/2026',
    codeJournal: 'BQ',
    beneficiaire: 'Chauffeurs',
    lignes: [
      { plaque: 'ab 1234 md', proprietaire: 'Transporteur', typeFraisId: 'frais-bc', montant: 7000 },
      { plaque: 'STT 01', proprietaire: 'STT', typeFraisId: 'frais-bc', montant: 5000 },
    ],
  });
  assert.equal(bon.status, 200);
  assert.equal(bon.body.montant, 12000);
  assert.ok(bon.body.numero >= 1);
  assert.equal(bon.body.lignes[0].compte, '65880001');
  assert.equal(bon.body.lignes[0].libelle, 'GASOIL');

  const admin = {
    categorie: 'Dépense administrative',
    date: '21/10/2026',
    codeJournal: 'BQ',
    beneficiaire: 'DG',
    lignes: [{ libelle: 'Carburant DG', compte: '65880002', montant: 30000 }],
  };
  assert.equal((await call('PUT', '/bons-caisse/bc-2', admin)).status, 400);
  assert.equal(
    (await call('PUT', '/bons-caisse/bc-2', { ...admin, motif: 'Mission', lignes: [{ libelle: 'x', montant: 1 }] })).status,
    400,
  );
  assert.equal((await call('PUT', '/bons-caisse/bc-2', { ...admin, motif: 'Mission Bamako' })).status, 200);

  const data = await call('GET', '/donnees');
  assert.equal(data.body.bonsCaisse.length, 2);
  assert.equal(data.body.bonsCaisse[0].lignes[1].proprietaire, 'STT');

  // Un bon n'est passé en comptabilité qu'une fois payé par la caisse des dépenses.
  const update = await call('POST', '/comptabilite/mise-a-jour', {
    du: '01/10/2026',
    au: '31/10/2026',
    categories: ['depenses'],
  });
  assert.ok(update.body.ignores.some((i) => i.includes('pas encore payé')));
});

test('the accountant enters journal lines by hand', async () => {
  const line = (body) => call('POST', '/comptabilite/ecritures/lignes', {
    journal: 'BQ',
    date: '15/09/2026',
    piece: 'DEP-001',
    numeroFacture: 'FA-9',
    reference: 'REF-1',
    ...body,
  });
  assert.equal((await line({ compte: '999999', libelle: 'x', debit: 10 })).status, 400);
  assert.equal((await line({ compte: '521001', libelle: 'x', debit: 10, credit: 10 })).status, 400);
  const debit = await line({ compte: '411002', tiers: 'Client Test', libelle: 'Règlement client', credit: 5000 });
  assert.equal(debit.status, 200);
  assert.equal(debit.body.origine, 'manuel');
  assert.equal(debit.body.tiers, 'Client Test');
  assert.equal(debit.body.numeroFacture, 'FA-9');
  const credit = await line({ compte: '521001', libelle: 'Règlement client', debit: 5000 });
  assert.equal(credit.body.ecriture, debit.body.ecriture);

  const lines = await call('GET', '/comptabilite/ecritures?journal=BQ&mois=2026-09');
  assert.equal(lines.body.filter((l) => l.piece === 'DEP-001').length, 2);
  // Une ligne générée par la mise à jour ne se supprime pas ici.
  const generated = (await call('GET', '/comptabilite/ecritures?journal=BQ&mois=2026-10')).body.find(
    (l) => l.origine === 'gestion',
  );
  if (generated) {
    assert.equal((await call('DELETE', `/comptabilite/ecritures/lignes/${generated.ligne}`)).status, 409);
  }
  assert.equal((await call('DELETE', `/comptabilite/ecritures/lignes/${debit.body.ligne}`)).status, 204);
  assert.equal((await call('DELETE', `/comptabilite/ecritures/lignes/${credit.body.ligne}`)).status, 204);
  const after = await call('GET', '/comptabilite/ecritures?journal=BQ&mois=2026-09');
  assert.equal(after.body.filter((l) => l.piece === 'DEP-001').length, 0);
});

test('the cash desks collect invoices, pay vouchers, transfer and close the day', async () => {
  const now = new Date().toISOString().slice(0, 10);
  const [y, m, d] = now.split('-');
  const todayFr = `${d}/${m}/${y}`;
  for (const [id, code] of [['acc-cp', '571001'], ['acc-cd', '571002']]) {
    await call('PUT', `/comptes/${id}`, { code, libelle: `Caisse ${code}`, nature: 'Banque' });
  }
  for (const [code, compte] of [['CP', '571001'], ['CD', '571002']]) {
    assert.equal(
      (await call('PUT', `/journaux/${code}`, { code, intitule: `Caisse ${code}`, type: 'Caisse', compteTresorerie: compte })).status,
      200,
    );
  }
  const invoice = (kind, prefix, extra = {}) => ({ ...emptyInvoice('dc1', kind, prefix), id: `dc1-${kind}`, reference: `${prefix}-C1`, ...extra });
  const dossier = await call('PUT', '/dossiers/dc1', dossierBody({
    numDossier: 'STT-C1',
    factures: {
      client: invoice('client', 'FAC', { montant: 500000, statut: 'Clôturée', dateEmission: '20/10/2026' }),
      provider: invoice('provider', 'FP'),
      forwarder: invoice('forwarder', 'FT'),
      carrier: invoice('carrier', 'FTR'),
    },
  }));
  assert.equal(dossier.status, 200);

  const encaisse = (id, body) => call('POST', '/caisse/encaissements', { id, dossierId: 'dc1', modePaiement: 'Espèces', ...body });
  // Sans journal de caisse choisi par la Direction, rien n'est possible.
  assert.equal((await encaisse('rc-0', { statut: 'Payé' })).status, 409);
  // Préparation : crée ce qui manque, une seule fois, sans toucher à l'existant.
  await call('PUT', '/caisse/parametres', { principale: '', depenses: 'CD' });
  const avant = (await call('GET', '/donnees')).body;
  assert.equal((await call('POST', '/caisse/preparation')).status, 200);
  const pret = (await call('GET', '/donnees')).body;
  assert.deepEqual(pret.caisse.parametres, { principale: 'CP', depenses: 'CD' }); // journal existant repris
  for (const type of ['Ventes', 'Achats']) assert.ok(pret.journaux.some((j) => j.type === type));
  assert.ok(pret.journaux.some((j) => j.type === 'Banque' && j.compteTresorerie));
  for (const racine of ['411', '401', '585', '706000']) {
    assert.ok(pret.comptes.some((c) => c.code.startsWith(racine)), racine);
  }
  for (const c of avant.comptes) assert.deepEqual(pret.comptes.find((x) => x.id === c.id), c);
  for (const j of avant.journaux.filter((x) => x.compteTresorerie)) {
    assert.deepEqual(pret.journaux.find((x) => x.code === j.code), j);
  }
  await call('POST', '/caisse/preparation');
  const encore = (await call('GET', '/donnees')).body;
  assert.deepEqual([encore.comptes, encore.journaux], [pret.comptes, pret.journaux]);
  assert.equal((await call('PUT', '/caisse/parametres', { principale: 'CP', depenses: 'CP' })).status, 400);
  assert.equal((await call('PUT', '/caisse/parametres', { principale: 'CP', depenses: 'CD' })).status, 200);

  // Commencement (paiement partiel), puis « Payé » qui solde la facture.
  const first = await encaisse('rc-1', { statut: 'Commencement', montant: 200000 });
  assert.equal(first.status, 200);
  assert.ok(first.body.mouvement.recuNumero >= 1);
  assert.equal(first.body.operation.type, 'clientPayment');
  assert.equal(first.body.version, dossier.body.version + 1);
  assert.equal((await encaisse('rc-x', { statut: 'Commencement', montant: 300000 })).status, 400);
  const paid = await encaisse('rc-2', { statut: 'Payé' });
  assert.equal(paid.body.mouvement.montant, 300000);
  assert.equal(paid.body.mouvement.recuNumero, first.body.mouvement.recuNumero + 1);
  assert.equal((await encaisse('rc-3', { statut: 'Payé' })).status, 409);

  // La caisse des dépenses paie un bon par son numéro, après approvisionnement.
  const payBon = () => call('POST', '/caisse/bons/bc-1/paiement', { id: 'pay-1' });
  assert.equal((await payBon()).status, 409);
  const appro = await call('POST', '/caisse/virements', { id: 'vir-1', type: 'Approvisionnement', montant: 50000 });
  assert.equal(appro.status, 200);
  assert.equal((await payBon()).status, 409); // pas encore réceptionné
  assert.equal((await call('POST', '/caisse/virements/vir-1/reception')).status, 200);
  assert.equal((await call('POST', '/caisse/virements/vir-1/reception')).status, 409);

  // Pas de paiement sans le visa du responsable puis la validation.
  await call('PUT', '/utilisateurs/resp', {
    nom: 'Responsable', identifiant: 'resp', motDePasse: 'motdepasse-1', role: 'Gestionnaire', modules: ['Dépenses & Frais'],
  });
  const resp = (await call('POST', '/auth/connexion', { identifiant: 'resp', motDePasse: 'motdepasse-1' })).body.jeton;
  const bonActuel = async () => (await call('GET', '/donnees')).body.bonsCaisse.find((b) => b.id === 'bc-1');
  const visa = async (action, token, extra = {}) =>
    call('POST', '/bons-caisse/bc-1/visa', { action, version: (await bonActuel()).version, ...extra }, token);
  assert.equal((await payBon()).status, 409);
  assert.equal((await visa('viser', resp)).status, 403);
  assert.equal((await call('PUT', '/visa-bons/parametres', { visaFraisId: 'resp' }, resp)).status, 403);
  assert.equal((await call('PUT', '/visa-bons/parametres', { visaFraisId: 'inconnu' })).status, 400);
  assert.equal((await call('PUT', '/visa-bons/parametres', { visaFraisId: 'resp' })).status, 200);
  assert.equal((await visa('valider')).status, 409); // pas encore visé
  const vise = await visa('viser', resp);
  assert.equal(vise.body.visePar, 'Responsable');
  assert.equal((await visa('valider', resp)).status, 403);
  assert.equal((await payBon()).status, 409);
  assert.equal((await visa('refuser', resp)).status, 400); // motif obligatoire
  assert.equal((await visa('refuser', resp, { motif: 'Montant trop élevé' })).body.viseLe, '');
  assert.equal((await visa('viser', resp)).body.refuseMotif, '');
  assert.equal((await visa('valider', undefined, { version: 0 })).status, 409);
  assert.equal((await visa('valider')).status, 200);
  assert.equal((await visa('refuser', resp, { motif: 'x' })).status, 403);
  // Un bon modifié repart au visa.
  const modele = await bonActuel();
  assert.equal((await call('PUT', '/bons-caisse/bc-1', modele)).status, 200);
  assert.equal((await bonActuel()).valideLe, '');
  await visa('viser');
  await visa('valider');
  const payment = await payBon();
  assert.equal(payment.status, 200);
  assert.equal(payment.body.codeJournal, 'CD');
  assert.equal((await payBon()).status, 409);
  assert.equal((await call('DELETE', '/bons-caisse/bc-1')).status, 409);

  // Reversement du reliquat (50 000 - 12 000) à la caisse principale.
  assert.equal((await call('POST', '/caisse/virements', { id: 'vir-2', type: 'Reversement', montant: 40000 })).status, 409);
  assert.equal((await call('POST', '/caisse/virements', { id: 'vir-2', type: 'Reversement', montant: 38000 })).status, 200);
  // Le reversement entre directement dans la caisse principale (pas de réception).
  assert.equal((await call('POST', '/caisse/virements/vir-2/reception')).status, 404);

  // La caissière des dépenses n'encaisse pas les clients.
  await call('PUT', '/utilisateurs/u-cd', {
    nom: 'Caissière Dépenses',
    identifiant: 'caisse-dep',
    role: 'Caissier Dépenses',
    modules: ['Caisse'],
    motDePasse: 'caisse-2026',
  });
  const login = await call('POST', '/auth/connexion', { identifiant: 'caisse-dep', motDePasse: 'caisse-2026' });
  assert.equal(
    (await call('POST', '/caisse/encaissements', { id: 'rc-9', dossierId: 'dc1', statut: 'Payé' }, login.body.jeton)).status,
    403,
  );

  const data = await call('GET', '/donnees');
  assert.deepEqual(data.body.caisse.parametres, { principale: 'CP', depenses: 'CD' });
  assert.equal(data.body.caisse.mouvements.length, 5);
  const dc1 = data.body.dossiers.find((x) => x.id === 'dc1');
  assert.equal(dc1.operations.filter((o) => o.type === 'clientPayment').length, 2);

  // Clôture du jour : plus d'annulation ni de mouvement dans la caisse principale.
  const closing = await call('POST', '/caisse/clotures', { caisse: 'Principale' });
  assert.equal(closing.status, 200);
  assert.equal(closing.body.recettes, 538000);
  assert.equal(closing.body.depenses, 50000);
  assert.equal(closing.body.solde, 488000);
  assert.equal((await call('POST', '/caisse/clotures', { caisse: 'Principale' })).status, 409);

  // Après l'arrêt, la caisse est alimentée pour le lendemain, avec un reçu.
  const demain = new Date(Date.now() + 864e5).toISOString().slice(0, 10);
  const [an, mois, jour] = demain.split('-');
  const demainFr = `${jour}/${mois}/${an}`;
  await call('PUT', '/comptes/acc-bk', { code: '521099', libelle: 'Banque test', nature: 'Banque' });
  assert.equal((await call('PUT', '/journaux/BK', { code: 'BK', intitule: 'Banque test', type: 'Banque', compteTresorerie: '521099' })).status, 200);
  const alimenter = (body) =>
    call('POST', '/caisse/alimentations', { caisse: 'Principale', journalSource: 'BK', montant: 1000, date: todayFr, libelle: 'Provision', ...body });
  assert.equal((await alimenter({ id: 'al-0' })).status, 409); // arrêtée aujourd'hui
  assert.equal((await alimenter({ id: 'al-0', date: demainFr, journalSource: 'CP' })).status, 400);
  assert.equal((await alimenter({ id: 'al-0', date: demainFr, journalSource: 'VEN' })).status, 400);
  assert.equal((await alimenter({ id: 'al-0', caisse: 'Dépenses', date: demainFr })).status, 400);
  const fond = await alimenter({ id: 'al-1', date: demainFr });
  assert.equal(fond.status, 200);
  assert.ok(fond.body.mouvement.recuNumero > 0);
  // De la caisse principale vers les dépenses : le solde de la source baisse.
  assert.equal((await alimenter({ id: 'al-2', caisse: 'Dépenses', journalSource: 'CP' })).status, 409);
  await call('POST', '/caisse/clotures/annulation', { caisse: 'Principale' });
  assert.equal((await alimenter({ id: 'al-2', caisse: 'Dépenses', journalSource: 'CP', montant: 99999999 })).status, 409);
  const interne = await alimenter({ id: 'al-2', caisse: 'Dépenses', journalSource: 'CP', montant: 1500 });
  assert.equal(interne.body.mouvement.caisseSource, 'Principale');
  assert.equal((await alimenter({ id: 'al-3', journalSource: '' })).body.mouvement.provenance, 'Direction');

  // Deux écritures par virement, à la mise à jour de la comptabilité.
  const maj = () => call('POST', '/comptabilite/mise-a-jour', { du: todayFr, au: demainFr, categories: ['reglements'] });
  assert.ok((await maj()).body.ignores.some((i) => i.includes('sans journal source')));
  const lignes = async (journal, montant) =>
    (await call('GET', `/comptabilite/ecritures?journal=${journal}&mois=${now.slice(0, 7)}`)).body
      .filter((l) => l.debit === montant || l.credit === montant)
      .map((l) => [l.compte, l.debit, l.credit]);
  assert.deepEqual(await lignes('CP', 1500), [['58500000', 1500, 0], ['571001', 0, 1500]]);
  assert.deepEqual(await lignes('CD', 1500), [['571002', 1500, 0], ['58500000', 0, 1500]]);
  await maj(); // relancer ne double rien
  assert.equal((await lignes('CP', 1500)).length, 2);
  for (const id of ['al-1', 'al-2', 'al-3']) {
    assert.equal((await call('DELETE', `/caisse/mouvements/${id}`)).status, 200);
  }
  await maj();
  assert.equal((await lignes('CP', 1500)).length, 0);
  assert.equal((await call('POST', '/caisse/clotures', { caisse: 'Principale' })).status, 200);
  assert.equal((await call('DELETE', '/caisse/mouvements/rc-1')).status, 409);

  // Seul l'administrateur peut déclôturer une caisse clôturée par erreur.
  assert.equal(
    (await call('POST', '/caisse/clotures/annulation', { caisse: 'Principale' }, login.body.jeton)).status,
    403,
  );
  const reopened = await call('POST', '/caisse/clotures/annulation', { caisse: 'Principale' });
  assert.equal(reopened.status, 200);
  assert.equal(reopened.body.date, todayFr);
  assert.equal((await call('POST', '/caisse/clotures', { caisse: 'Principale' })).status, 200);

  // Le comptable impute l'encaissement pointé par la caissière.
  assert.equal(
    (await call('POST', '/caisse/encaissements/rc-2/imputation', { imputations: [{ dossierId: 'dc1', montant: 100 }] })).status,
    400,
  );
  const imputed = await call('POST', '/caisse/encaissements/rc-2/imputation', {
    imputations: [{ dossierId: 'dc1', montant: 300000 }],
  });
  assert.equal(imputed.status, 200);
  assert.equal(imputed.body.mouvement.imputeLe, todayFr);
  assert.equal(imputed.body.operations[0].operation.id, 'rc-2-i1');
  assert.equal((await call('POST', '/caisse/encaissements/rc-2/imputation', { imputations: [{ dossierId: 'dc1', montant: 300000 }] })).status, 409);

  // Comptabilité : le bon payé passe dans le journal de la caisse des dépenses ;
  // l'encaissement non imputé attend la comptabilité.
  const update = await call('POST', '/comptabilite/mise-a-jour', {
    du: todayFr,
    au: todayFr,
    categories: ['depenses', 'reglements'],
  });
  assert.ok(update.body.ignores.some((i) => i.includes('1 encaissement(s) de caisse pas encore imputé')));
  const cd = await call('GET', `/comptabilite/ecritures?journal=CD&mois=${y}-${m}`);
  const piece = `BC-${String(data.body.bonsCaisse.find((b) => b.id === 'bc-1').numero).padStart(5, '0')}`;
  assert.ok(cd.body.some((l) => l.piece === piece && l.compte === '571002' && l.credit === 12000));
  assert.ok(cd.body.some((l) => l.piece === piece && l.compte === '65880001' && l.debit === 7000));
  const cp = await call('GET', `/comptabilite/ecritures?journal=CP&mois=${y}-${m}`);
  assert.ok(cp.body.some((l) => l.piece === 'APPRO' && l.compte === '571002' && l.debit === 50000));
  assert.ok(cp.body.some((l) => l.compte === '571001' && l.debit === 300000));
  assert.ok(!cp.body.some((l) => l.compte === '571001' && l.debit === 200000));
});

test('a grouped invoice validates the client invoice of several dossiers at once', async () => {
  const creer = async (id) => {
    const factures = Object.fromEntries(
      [['client', 'FC'], ['provider', 'FP'], ['forwarder', 'FT'], ['carrier', 'FTR']].map(([k, p]) => [
        k,
        { ...emptyInvoice(id, k, p), reference: `${p}-${id}` },
      ]),
    );
    const { status, body } = await call('PUT', `/dossiers/${id}`, dossierBody({
      numDossier: id, numBL: `BL-${id}`, factures,
      conteneurs: [{ numero: `${id}-TC`, type: '40 pieds', marchandise: 'Riz' }],
    }));
    assert.equal(status, 200);
    return body.version;
  };
  const versions = { g1: await creer('g1'), g2: await creer('g2') };
  const ligne = (id, frais) => ({
    numeroConteneur: `${id}-TC`, typeConteneur: '40 pieds', marchandise: 'Riz', plaqueVehicule: 'AB 1',
    fraisTransit: 0, surestariesMagasinage: 0, fraisPeage: 0, volumePoids: 0, autresFrais: 0, avanceCamion: 0, ...frais,
  });
  const facture = (overrides = {}) => ({
    reference: '28', societeId: 'client-1', dateEmission: '15/11/2026', observations: '', version: 0,
    dossiers: [
      { dossierId: 'g1', version: versions.g1, lignes: [ligne('g1', { fraisTransit: 800000, avanceCamion: 200000 })] },
      { dossierId: 'g2', version: versions.g2, lignes: [ligne('g2', { fraisTransit: 500000, fraisPeage: 7000 })] },
    ],
    ...overrides,
  });
  const lire = async () => (await call('GET', '/donnees')).body;

  // Un seul BL en erreur : aucun dossier n'est facturé.
  const incomplet = facture();
  incomplet.dossiers[1].lignes = [ligne('g2', {})];
  assert.equal((await call('PUT', '/factures-groupees/fg1', incomplet)).status, 400);
  let donnees = await lire();
  assert.equal(donnees.facturesGroupees.length, 0);
  assert.equal(donnees.dossiers.find((d) => d.id === 'g1').factures.client.statut, 'Brouillon');

  const saved = await call('PUT', '/factures-groupees/fg1', facture());
  assert.equal(saved.status, 200);
  donnees = await lire();
  assert.deepEqual(donnees.facturesGroupees[0].dossierIds, ['g1', 'g2']);
  const g1 = donnees.dossiers.find((d) => d.id === 'g1');
  assert.equal(g1.version, saved.body.dossiers[0].version);
  assert.deepEqual(
    [g1.factures.client.reference, g1.factures.client.statut, g1.factures.client.montant],
    ['28-01', 'Clôturée', 1000000],
  );
  assert.equal(g1.factures.client.lignes[0].avanceCamion, 200000);
  // Les BL déjà facturés, le même numéro ou une version dépassée sont refusés.
  assert.equal((await call('PUT', '/factures-groupees/fg2', facture({ reference: '29' }))).status, 409);
  for (const d of saved.body.dossiers) versions[d.id] = d.version;
  assert.equal((await call('PUT', '/factures-groupees/fg2', facture({ reference: '29' }))).status, 409);
  assert.equal((await call('PUT', '/factures-groupees/fg2', facture())).status, 409);

  // Correction tant que rien n'est payé.
  const corrigee = facture({ version: 1 });
  corrigee.dossiers[1].lignes = [ligne('g2', { fraisTransit: 600000 })];
  const modifiee = await call('PUT', '/factures-groupees/fg1', corrigee);
  assert.equal(modifiee.status, 200);
  for (const d of modifiee.body.dossiers) versions[d.id] = d.version;

  // La comptabilité lit les factures clients comme avant : vente au débit du client.
  await call('POST', '/comptabilite/mise-a-jour', { du: '01/11/2026', au: '30/11/2026', categories: ['ventes', 'transit'] });
  const ventes = (await call('GET', '/comptabilite/ecritures?journal=VEN&mois=2026-11')).body;
  assert.deepEqual(
    ventes.filter((l) => l.piece.startsWith('28-')).map((l) => [l.piece, l.compte, l.debit, l.credit]),
    [
      ['28-01', '411002', 1000000, 0], ['28-01', '706000', 0, 1000000],
      ['28-02', '411002', 600000, 0], ['28-02', '706000', 0, 600000],
    ],
  );

  // Encaissée à la caisse, la facture ne change plus.
  await call('POST', '/caisse/clotures/annulation', { caisse: 'Principale' });
  const paye = await call('POST', '/caisse/encaissements', { id: 'rc-g1', dossierId: 'g1', modePaiement: 'Espèces', statut: 'Payé' });
  assert.equal(paye.status, 200);
  versions.g1 = (await lire()).dossiers.find((d) => d.id === 'g1').version;
  const bloquee = await call('PUT', '/factures-groupees/fg1', facture({ version: 2 }));
  assert.equal(bloquee.status, 409);
  assert.match(bloquee.body.error, /déjà payé/);
});

test('containers are tracked: telex, free days, detention and driver calls', async () => {
  const id = 'suivi-1';
  const factures = Object.fromEntries(
    [['client', 'FC'], ['provider', 'FP'], ['forwarder', 'FT'], ['carrier', 'FTR']].map(([k, p]) => [
      k,
      { ...emptyInvoice(id, k, p), reference: `${p}-SUIVI` },
    ]),
  );
  const body = dossierBody({
    numDossier: 'SUIVI-1',
    factures,
    conteneurs: [{ numero: 'msku 7654321', type: '40 pieds', marchandise: 'Riz' }],
  });
  const created = await call('PUT', `/dossiers/${id}`, body);
  assert.equal(created.status, 200);

  // Télex : la date et le nom de la première confirmation sont gardés.
  const suivi = { compagnie: 'MSC', dateArrivee: '01/12/2026', joursFranchise: 10, observations: '' };
  let saved = await call('PUT', `/suivi/${id}`, { ...suivi, version: 0 });
  assert.equal(saved.status, 200);
  assert.equal(saved.body.telexLe, '');
  assert.equal((await call('PUT', `/suivi/${id}`, { ...suivi, version: 0 })).status, 409);
  saved = await call('PUT', `/suivi/${id}`, { ...suivi, telexConfirme: true, version: 1 });
  assert.equal(saved.body.telexPar, 'Administrateur');
  assert.match(saved.body.telexLe, /^\d{2}\/\d{2}\/\d{4}$/);
  assert.equal(saved.body.joursFranchise, 10);
  saved = await call('PUT', `/suivi/${id}`, { ...suivi, joursFranchise: null, version: 2 });
  assert.equal(saved.body.telexLe, '');
  assert.equal(saved.body.joursFranchise, null);

  // BL original, déclaration et BAD ; un waybill n'attend pas de confirmation.
  saved = await call('PUT', `/suivi/${id}`, {
    ...suivi, typeDocument: 'original', telexConfirme: true, declareeLe: '10/11/2026', badLe: '28/12/2026', version: 3,
  });
  assert.equal(saved.body.typeDocument, 'original');
  assert.notEqual(saved.body.telexLe, '');
  assert.equal(saved.body.declareeLe, '10/11/2026');
  assert.equal(saved.body.badLe, '28/12/2026');
  saved = await call('PUT', `/suivi/${id}`, { ...suivi, typeDocument: 'waybill', telexConfirme: true, version: 4 });
  assert.equal(saved.body.telexLe, '');
  assert.equal(saved.body.badLe, '');
  assert.equal((await call('PUT', `/suivi/${id}`, { ...suivi, typeDocument: 'fax', version: 5 })).status, 400);

  // Détention : dates cohérentes, conteneur du dossier.
  const route = `/suivi/${id}/conteneurs/${encodeURIComponent('MSKU7654321')}`;
  const camion = { plaque: 'ab 1', chauffeur: 'Issa', telephone: '77', version: 0 };
  assert.equal((await call('PUT', `/suivi/${id}/conteneurs/INCONNU`, camion)).status, 404);
  assert.equal((await call('PUT', '/suivi/absent/conteneurs/X', camion)).status, 404);
  for (const dates of [
    { dateRetour: '02/01/2025' },
    { dateChargement: '05/01/2025', dateRetour: '04/01/2025' },
    { dateChargement: '05/01/2099' },
  ]) {
    assert.equal((await call('PUT', route, { ...camion, ...dates })).status, 400);
  }
  const charge = await call('PUT', route, { ...camion, dateChargement: '05/01/2025' });
  assert.equal(charge.status, 200);
  assert.equal(charge.body.numero, 'MSKU7654321');
  assert.equal(charge.body.plaque, 'AB 1');
  assert.equal((await call('POST', `${route}/appels`, { reponse: ' ' })).status, 400);
  assert.equal((await call('POST', `${route}/appels`, { reponse: 'Rend demain' })).body.auteur, 'Administrateur');

  // Le suivi reste quand le dossier est enregistré avec un numéro corrigé.
  const corrige = await call('PUT', `/dossiers/${id}`, {
    ...body,
    version: created.body.version,
    conteneurs: [{ numero: 'MSKU0000001', type: '40 pieds', marchandise: 'Riz' }],
  });
  assert.equal(corrige.status, 200);
  const rendu = await call('PUT', route, {
    ...camion, dateChargement: '05/01/2025', dateRetour: '20/01/2025', version: 1,
  });
  assert.equal(rendu.body.dateRetour, '20/01/2025');
  const donnees = (await call('GET', '/donnees')).body.suivi;
  assert.equal(donnees.conteneurs.length, 1);
  assert.equal(donnees.appels[0].reponse, 'Rend demain');

  // Attribution : seulement à une personne qui a accès au suivi ; elle reste
  // quand le BL est mis à jour ensuite.
  await call('PUT', '/utilisateurs/mady', {
    nom: 'Mady', identifiant: 'mady', motDePasse: 'motdepasse-1', role: 'Gestionnaire', modules: ['Suivi logistique'],
  });
  assert.equal((await call('PUT', `/suivi/${id}/responsable`, { responsableId: 'inconnu' })).status, 400);
  const attribue = await call('PUT', `/suivi/${id}/responsable`, { responsableId: 'mady' });
  assert.equal(attribue.body.responsableId, 'mady');
  const apres = await call('PUT', `/suivi/${id}`, { ...suivi, version: attribue.body.version });
  assert.equal(apres.body.responsableId, 'mady');
  assert.equal((await call('PUT', '/suivi-parametres', { facturationId: 'mady', clotureId: '' })).status, 200);
  const session = await call('POST', '/auth/connexion', { identifiant: 'mady', motDePasse: 'motdepasse-1' });
  assert.equal((await call('PUT', '/suivi-parametres', { clotureId: 'mady' }, session.body.jeton)).status, 403);
  const reglages = (await call('GET', '/donnees', undefined, session.body.jeton)).body.suivi;
  assert.deepEqual(reglages.parametres, { facturationId: 'mady', clotureId: '' });
  assert.ok(reglages.agents.some((a) => a.nom === 'Mady'));

  // Sans l'accès au module, pas de saisie.
  await call('PUT', '/utilisateurs/sans-suivi', {
    nom: 'Sans suivi', identifiant: 'sanssuivi', motDePasse: 'motdepasse-1', role: 'Gestionnaire', modules: ['Dossier'],
  });
  const autre = await call('POST', '/auth/connexion', { identifiant: 'sanssuivi', motDePasse: 'motdepasse-1' });
  assert.equal(autre.status, 200);
  assert.equal((await call('PUT', `/suivi/${id}`, { version: 3 }, autre.body.jeton)).status, 403);

  assert.equal((await call('DELETE', `/dossiers/${id}`)).status, 204);
  assert.equal((await call('GET', '/donnees')).body.suivi.dossiers.length, 0);
});

test('the super admin hides modules from everyone else', async () => {
  const connexion = async (identifiant) =>
    (await call('POST', '/auth/connexion', { identifiant, motDePasse: 'motdepasse-1' })).body;
  const membre = (id, role, modules, auth, extra = { motDePasse: 'motdepasse-1' }) =>
    call('PUT', `/utilisateurs/${id}`, { nom: id, identifiant: id, role, modules, ...extra }, auth);
  const masquer = (module, masque, auth) =>
    call('PUT', `/modules-masques/${encodeURIComponent(module)}`, { masque }, auth);

  await membre('chef', 'Administrateur', ['Gestion', 'Transport', 'Dossier', 'RH & Paie']);
  await membre('agent-t', 'Gestionnaire', ['Transport', 'Dossier']);
  const chef = (await connexion('chef')).jeton;
  const agent = (await connexion('agent-t')).jeton;

  // Un administrateur ne masque rien et ne touche pas au rôle SuperAdmin.
  assert.equal((await masquer('Transport', true, chef)).status, 403);
  assert.equal((await membre('chef', 'SuperAdmin', [], chef)).status, 403);
  assert.equal((await membre('intrus', 'SuperAdmin', [], chef)).status, 403);
  assert.equal(
    (await call('PUT', '/utilisateurs/admin', {
      nom: 'x', identifiant: 'admin', role: 'Comptable', modules: [], motDePasse: 'motdepasse-vole',
    }, chef)).status,
    403,
  );

  const voyage = (auth) => call('PUT', '/voyages/v-masque', {}, auth);
  assert.equal((await voyage(chef)).status, 400);
  assert.equal((await voyage(agent)).status, 400);

  assert.equal((await masquer('Inconnu', true)).status, 400);
  assert.equal((await masquer('Transport', 'oui')).status, 400);
  assert.deepEqual((await masquer('Transport', true)).body.modulesMasques, ['Transport']);
  assert.equal((await masquer('Transport', true)).status, 200);

  // Sessions déjà ouvertes : le module est fermé tout de suite, sauf au SuperAdmin.
  assert.equal((await voyage(chef)).status, 403);
  assert.equal((await voyage(agent)).status, 403);
  assert.equal((await voyage()).status, 400);
  assert.deepEqual((await connexion('agent-t')).utilisateur.modules, ['Dossier']);
  const vu = (await call('GET', '/donnees', undefined, chef)).body;
  assert.ok(!vu.utilisateur.modules.includes('Transport'));
  assert.deepEqual(vu.modulesMasques, ['Transport']);
  assert.deepEqual(vu.utilisateurs.find((u) => u.id === 'agent-t').modules, ['Dossier']);
  const tout = (await call('GET', '/donnees')).body;
  assert.ok(tout.utilisateur.modules.includes('Transport'));
  assert.deepEqual(tout.utilisateurs.find((u) => u.id === 'agent-t').modules, ['Transport', 'Dossier']);

  // L'administrateur modifie un membre : le droit masqué est gardé, pas donné.
  assert.equal((await membre('agent-t', 'Gestionnaire', ['Dossier', 'Caisse'], chef, {})).status, 200);
  assert.equal((await membre('nouveau', 'Gestionnaire', ['Dossier', 'Transport'], chef)).status, 200);
  await masquer('Transport', false);
  assert.equal((await voyage(agent)).status, 400);
  assert.deepEqual((await connexion('nouveau')).utilisateur.modules, ['Dossier']);

  // Un module de voyage masqué se ferme même si Transport reste ouvert.
  await masquer('Frontière', true);
  assert.equal(
    (await call('PUT', '/voyage-affectations/aff-m', { module: 'Frontière', voyageCle: 'x' }, chef)).status,
    403,
  );
  await masquer('Frontière', false);

  // Gestion masquée : la gestion des membres est réservée au SuperAdmin.
  await masquer('Gestion', true);
  assert.equal((await membre('agent-t', 'Gestionnaire', [], chef, {})).status, 403);
  assert.equal((await membre('agent-t', 'Gestionnaire', ['Dossier'], undefined, {})).status, 200);
  await masquer('Gestion', false);
});

test('the migration names a single first super admin', async () => {
  const sql = fs.readFileSync(
    path.join(__dirname, '../migrations/023_superadmin_modules_masques.sql'), 'utf8',
  );
  const choix = sql.slice(sql.indexOf('UPDATE utilisateurs'));
  const client = await pool.connect();
  const superAdmins = async () =>
    (await client.query("SELECT id FROM utilisateurs WHERE role = 'SuperAdmin'")).rows.map((r) => r.id);
  try {
    await client.query('BEGIN');
    await client.query("UPDATE utilisateurs SET role = 'Administrateur' WHERE role = 'SuperAdmin'");
    await client.query(choix);
    assert.deepEqual(await superAdmins(), ['admin']);
    await client.query("UPDATE utilisateurs SET role = 'Administrateur' WHERE role = 'SuperAdmin'");
    await client.query("UPDATE utilisateurs SET identifiant = 'SuperAdmin' WHERE id = 'chef'");
    await client.query(choix);
    assert.deepEqual(await superAdmins(), ['chef']);
  } finally {
    await client.query('ROLLBACK');
    client.release();
  }
});

test('the administrator deletes test data one item at a time', async () => {
  const del = (type, id, auth) => call('DELETE', `/administration/elements/${type}/${id}`, undefined, auth);
  assert.equal((await del('inconnu', 'x')).status, 400);
  assert.equal((await del('dossier', 'nexistepas')).status, 404);
  const login = await call('POST', '/auth/connexion', { identifiant: 'compta', motDePasse: 'compta-2026' });
  if (login.status === 200) {
    assert.equal((await del('dossier', 'dc1', login.body.jeton)).status, 403);
  }

  // Un bon payé par la caisse (verrouillé en temps normal) part avec son paiement.
  assert.equal((await call('DELETE', '/bons-caisse/bc-1')).status, 409);
  assert.equal((await del('bon-caisse', 'bc-1')).status, 204);
  let data = await call('GET', '/donnees');
  assert.ok(!data.body.bonsCaisse.some((b) => b.id === 'bc-1'));
  assert.ok(!data.body.caisse.mouvements.some((m) => m.bonId === 'bc-1'));

  // Un encaissement imputé : le règlement client disparaît du dossier.
  assert.equal((await del('mouvement-caisse', 'rc-2')).status, 204);
  data = await call('GET', '/donnees');
  const dc1 = data.body.dossiers.find((d) => d.id === 'dc1');
  assert.ok(!dc1.operations.some((o) => o.id.startsWith('rc-2')));

  // Un dossier avec règlements et reçus de caisse (verrouillé en temps normal).
  assert.equal((await call('DELETE', '/dossiers/dc1')).status, 409);
  assert.equal((await del('dossier', 'dc1')).status, 204);
  data = await call('GET', '/donnees');
  assert.ok(!data.body.dossiers.some((d) => d.id === 'dc1'));
  assert.ok(!data.body.caisse.mouvements.some((m) => m.dossierId === 'dc1'));

  // Un client part avec tous ses dossiers ; un prestataire avec ses factures.
  const clientId = data.body.dossiers[0]?.clientId;
  if (clientId) {
    assert.equal((await del('client', clientId)).status, 204);
    data = await call('GET', '/donnees');
    assert.ok(!data.body.clients.some((c) => c.id === clientId));
    assert.ok(!data.body.dossiers.some((d) => d.clientId === clientId));
  }
  const carrier = data.body.facturesTransporteur[0]?.transporteurId;
  if (carrier) {
    assert.equal((await del('prestataire', carrier)).status, 204);
    data = await call('GET', '/donnees');
    assert.ok(!data.body.prestataires.some((p) => p.id === carrier));
    assert.ok(!data.body.facturesTransporteur.some((f) => f.transporteurId === carrier));
  }
  // Les référentiels restent.
  assert.ok(data.body.comptes.length > 0);
  assert.ok(data.body.journaux.length > 0);
});


// Connexion depuis une autre adresse (Caddy la donne dans X-Forwarded-For).
const loginFrom = async (ip, identifiant, motDePasse) =>
  (
    await fetch(`${baseUrl}/auth/connexion`, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json', 'X-Forwarded-For': ip },
      body: JSON.stringify({ identifiant, motDePasse }),
    })
  ).status;

test('a stranger who fails on purpose does not lock the real user out', async () => {
  // Lancés ensemble, les essais en trop sont refusés aussi.
  const essais = await Promise.all(
    Array.from({ length: 12 }, () => loginFrom('203.0.113.9', 'admin', 'faux')),
  );
  assert.equal(essais.filter((s) => s === 401).length, 5);
  assert.equal(essais.filter((s) => s === 429).length, 7);
  assert.equal(await loginFrom('203.0.113.9', 'admin', 'motdepasse-admin'), 429);
  assert.equal(await loginFrom('203.0.113.10', 'admin', 'motdepasse-admin'), 200);
  // IPv6 : changer d'adresse dans le même réseau ne donne pas de nouveaux essais.
  for (let i = 1; i <= 5; i++) await loginFrom(`2001:db8::${i}`, 'admin', 'faux');
  assert.equal(await loginFrom('2001:db8::99', 'admin', 'motdepasse-admin'), 429);
  assert.equal(await loginFrom('2001:db8:0:1::1', 'admin', 'motdepasse-admin'), 200);
});

const nouvelUtilisateur = async (id, role, modules) => {
  const body = { nom: id, identifiant: id, role, modules, motDePasse: 'motdepasse1' };
  assert.equal((await call('PUT', `/utilisateurs/${id}`, body)).status, 200);
  return (await call('POST', '/auth/connexion', { identifiant: id, motDePasse: 'motdepasse1' }, null)).body.jeton;
};

test('each person only receives the data of their work', async () => {
  const agent1 = await nouvelUtilisateur('secu-agent1', 'Agent', ['Frontière']);
  const agent2 = await nouvelUtilisateur('secu-agent2', 'Agent', ['Frontière']);
  const transport = await nouvelUtilisateur('secu-transport', 'Agent', ['Transport']);
  const caisse = await nouvelUtilisateur('secu-caisse', 'Agent', ['Caisse']);
  await call('PUT', '/clients/secu-client', { nom: 'Client confidentiel' });
  const voyage = { module: 'Frontière', voyageCle: 'secu-v', agentId: 'secu-agent1', dateDepart: '01/01/2027' };
  assert.equal((await call('PUT', '/voyage-affectations/secu-a', voyage, transport)).status, 200);

  await pool.query("INSERT INTO caisse_clotures (caisse, date) VALUES ('Principale', '2020-01-01')");
  const complet = (await call('GET', '/donnees')).body;
  assert.ok(complet.caisse.clotures.length > 0);
  const vu1 = (await call('GET', '/donnees', undefined, agent1)).body;
  assert.deepEqual(Object.keys(vu1), Object.keys(complet));
  assert.ok(vu1.affectationsVoyage.some((a) => a.id === 'secu-a'));
  for (const cle of ['clients', 'dossiers', 'comptes', 'bonsCaisse', 'prestataires', 'facturesTransitaire']) {
    assert.deepEqual(vu1[cle], [], cle);
  }
  assert.deepEqual(vu1.caisse.mouvements, []);
  const vu2 = (await call('GET', '/donnees', undefined, agent2)).body;
  assert.ok(!vu2.affectationsVoyage.some((a) => a.id === 'secu-a'));

  const vuTransport = (await call('GET', '/donnees', undefined, transport)).body;
  assert.ok(vuTransport.clients.length > 0);
  assert.deepEqual(vuTransport.caisse.clotures, []);
  assert.ok(vuTransport.caisse.mouvements.every((m) => m.type === 'Paiement bon'));
  const vuCaisse = (await call('GET', '/donnees', undefined, caisse)).body;
  assert.deepEqual(vuCaisse.caisse, complet.caisse);

  // Le voyage d'un collègue : ni lecture du T1, ni saisie, ni facture.
  const saisie = { module: 'Frontière', version: 1, frais: { 'Frais de passage': 5000 }, valider: true };
  assert.equal((await call('GET', '/voyage-affectations/secu-a/t1', undefined, agent2)).status, 403);
  assert.equal((await call('PUT', '/voyage-affectations/secu-a', saisie, agent2)).status, 403);
  assert.equal((await call('PUT', '/voyage-affectations/secu-a', saisie, agent1)).status, 200);
  const facture = {
    module: 'Frontière', reference: 'SECU-1', agentId: 'secu-agent1', dateEmission: '01/01/2027',
    affectations: ['secu-a'], reglements: [],
  };
  assert.equal((await call('PUT', '/factures-agent/secu-f', facture, agent2)).status, 403);
  assert.equal((await call('PUT', '/factures-agent/secu-f', facture, agent1)).status, 200);
  assert.equal((await call('DELETE', '/factures-agent/secu-f', undefined, agent2)).status, 403);
  assert.equal((await call('DELETE', '/factures-agent/secu-f', undefined, agent1)).status, 204);
});

test('cancelling a cash movement never makes the balance negative', async () => {
  await pool.query("DELETE FROM caisse_clotures WHERE date >= current_date - 1");
  const avant = (await call('GET', '/donnees')).body;
  assert.ok(avant.caisse.parametres.principale && avant.caisse.parametres.depenses);
  await pool.query('DELETE FROM caisse_mouvements');
  const jour = new Date().toISOString().slice(0, 10).split('-').reverse().join('/');
  const entree = { id: 'neg-1', caisse: 'Dépenses', montant: 1000, libelle: 'Fond', date: jour };
  assert.equal((await call('POST', '/caisse/alimentations', entree)).status, 200);
  const virement = (id, type, montant) => call('POST', '/caisse/virements', { id, type, montant });
  assert.equal((await virement('neg-2', 'Reversement', 1000)).status, 200);
  assert.equal((await virement('neg-3', 'Approvisionnement', 800)).status, 200);
  // 800 sont déjà repartis de la caisse principale.
  assert.equal((await call('DELETE', '/caisse/mouvements/neg-2')).status, 409);
  assert.equal((await call('DELETE', '/caisse/mouvements/neg-3')).status, 200);
  assert.equal((await call('DELETE', '/caisse/mouvements/neg-2')).status, 200);
});

test('malformed requests get a clear answer, never an internal error', async () => {
  assert.equal((await call('PUT', '/clients/x1', { nom: 'a\u0000b' })).status, 400);
  assert.equal((await call('PUT', '/clients/x1', { nom: 'a', soldeInitial: 1e20 })).status, 400);
  assert.equal((await call('DELETE', '/comptes/%E0%A4%A')).status, 400);
  const lourd = await call('POST', '/auth/connexion', { identifiant: 'a'.repeat(6e6) }, null);
  assert.equal(lourd.status, 413);
});

test('a payment collected by the cash desk cannot be removed from the dossier', async () => {
  await call('PUT', '/clients/prot-client', { nom: 'Client règlement' });
  const facture = (kind) => ({
    ...emptyInvoice('prot', kind, `PROT-${kind}`),
    ...(kind === 'client' ? { montant: 1000, statut: 'Clôturée', dateEmission: '01/01/2027' } : {}),
  });
  const base = dossierBody({
    numDossier: 'PROT-1',
    clientId: 'prot-client',
    prestataireId: '',
    factures: Object.fromEntries(['client', 'provider', 'forwarder', 'carrier'].map((k) => [k, facture(k)])),
  });
  assert.equal((await call('PUT', '/dossiers/prot', base)).status, 200);
  const lire = async () => (await call('GET', '/donnees')).body.dossiers.find((d) => d.id === 'prot');
  const enregistrer = async (operations) =>
    (await call('PUT', '/dossiers/prot', { ...base, version: (await lire()).version, operations })).status;

  const encaisse = { id: 'prot-e', dossierId: 'prot', statut: 'Commencement', montant: 400 };
  assert.equal((await call('POST', '/caisse/encaissements', encaisse)).status, 200);
  // Les anciens reçus ont été enregistrés avec les secondes.
  await pool.query("UPDATE dossier_operations SET date = date + interval '37 seconds' WHERE uid = 'prot-e'");
  const recu = (await lire()).operations;
  assert.equal(await enregistrer([]), 409);
  assert.equal(await enregistrer(recu), 200);

  // Un règlement saisi à la main reste supprimable ; celui de la caisse, non.
  const manuel = { ...recu[0], id: 'prot-manuel', titre: 'Virement', montant: 100 };
  assert.equal(await enregistrer([...recu, manuel]), 200);
  assert.equal(await enregistrer([manuel]), 409);
  assert.equal(await enregistrer(recu), 200);

  // Après l'imputation par la comptabilité aussi.
  const imputation = await call('POST', '/caisse/encaissements/prot-e/imputation', {
    imputations: [{ dossierId: 'prot', montant: 400 }],
  });
  assert.equal(imputation.status, 200);
  assert.equal(await enregistrer([]), 409);
  assert.equal(await enregistrer((await lire()).operations), 200);

  // Une annulation depuis la caisse retire toujours le règlement du dossier.
  assert.equal((await call('POST', '/caisse/encaissements', { ...encaisse, id: 'prot-f', montant: 50 })).status, 200);
  assert.equal((await call('DELETE', '/caisse/mouvements/prot-f')).status, 200);
  assert.deepEqual((await lire()).operations.map((o) => o.id), ['prot-e-i1']);
});
