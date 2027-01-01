const crypto = require('crypto');

// Données de base attendues par la gestion (plan SYSCOHADA) : sans elles, aucune
// caisse ne peut être choisie et aucune fiche client ou fournisseur créée.
// Seul ce qui manque est ajouté ; rien d'existant n'est renommé ni remplacé.

// Comptes collectifs, ajoutés si le plan n'a aucun compte de cette racine.
const COLLECTIFS = [
  { racine: '411', code: '41100000', libelle: 'Clients', nature: 'Client' },
  { racine: '401', code: '40100000', libelle: 'Fournisseurs', nature: 'Fournisseur' },
  { racine: '585', code: '58500000', libelle: 'Virements de fonds', nature: 'Aucun' },
];

// Comptes que la mise à jour de la comptabilité utilise par défaut.
const COMPTES = [
  { code: '401000', libelle: 'Fournisseurs divers', nature: 'Fournisseur' },
  { code: '401200', libelle: 'Transitaires', nature: 'Fournisseur' },
  { code: '409000', libelle: 'Fournisseurs, avances versées', nature: 'Fournisseur' },
  { code: '411000', libelle: 'Clients divers', nature: 'Client' },
  { code: '601000', libelle: 'Achats', nature: 'Charge' },
  { code: '601200', libelle: 'Frais de transit', nature: 'Charge' },
  { code: '611000', libelle: 'Transports', nature: 'Charge' },
  { code: '638000', libelle: 'Autres charges externes', nature: 'Charge' },
  { code: '706000', libelle: 'Services vendus', nature: 'Produit' },
];

const JOURNAUX_CAISSE = [
  { caisse: 'Principale', codes: ['CA', 'CAP', 'CA1'], intitule: 'Caisse principale', compte: '57110001' },
  { caisse: 'Dépenses', codes: ['CAD', 'CDE', 'CA2'], intitule: 'Caisse des dépenses', compte: '57110004' },
];
// Journaux que la mise à jour de la comptabilité crée aussi d'elle-même.
const JOURNAUX_GESTION = [
  { code: 'VEN', intitule: 'Journal des ventes', type: 'Ventes' },
  { code: 'ACH', intitule: 'Journal des achats', type: 'Achats' },
  { code: 'OD', intitule: 'Opérations diverses', type: 'Opérations diverses' },
];
const BANQUE = { codes: ['BQ', 'BQ1', 'BQ2'], intitule: 'Banque', compte: '52110001' };

async function preparerCaisses(client) {
  // Le même verrou que la création des sous-comptes.
  await client.query('SELECT pg_advisory_xact_lock(424243)');
  const { rows: comptes } = await client.query('SELECT code, nature FROM plan_comptable');
  const { rows: journaux } = await client.query('SELECT code, intitule, type, compte_tresorerie FROM journaux ORDER BY cree_le, code');
  const { rows: caisses } = await client.query('SELECT code, journal_code FROM caisses FOR UPDATE');

  const creerCompte = async ({ code, libelle, nature }) => {
    await client.query('INSERT INTO plan_comptable (id, code, libelle, nature) VALUES ($1, $2, $3, $4)', [
      `compte-${crypto.randomUUID()}`, code, libelle, nature,
    ]);
    comptes.push({ code, nature });
  };
  // Un compte de trésorerie par journal : celui prévu, sinon le suivant libre.
  const compteTresorerie = async (code, libelle, nature) => {
    for (let n = Number(code); ; n += 1) {
      const candidat = String(n);
      const existant = comptes.find((c) => c.code === candidat);
      if (!existant) {
        await creerCompte({ code: candidat, libelle, nature });
        return candidat;
      }
      if (existant.nature === nature && !journaux.some((j) => j.compte_tresorerie === candidat)) return candidat;
    }
  };
  const completer = async (journal, modele) => {
    if (journal.compte_tresorerie) return;
    journal.compte_tresorerie = await compteTresorerie(modele.compte, modele.intitule, journal.type);
    await client.query('UPDATE journaux SET compte_tresorerie = $2, modifie_le = now() WHERE code = $1', [
      journal.code, journal.compte_tresorerie,
    ]);
  };
  // Un journal déjà créé et encore libre (pour les dépenses, son intitulé le dit),
  // sinon un nouveau.
  const trouverOuCreer = async (modele, type, pris) => {
    const libre = journaux.find(
      (j) =>
        j.type === type &&
        !pris.has(j.code) &&
        (modele.codes.includes(j.code) ||
          /d[ée]pense/i.test(j.intitule) === (modele.caisse === 'Dépenses')),
    );
    if (libre) return libre;
    for (const code of modele.codes) {
      if (journaux.some((j) => j.code === code)) continue;
      await client.query('INSERT INTO journaux (code, intitule, type) VALUES ($1, $2, $3)', [
        code, modele.intitule, type,
      ]);
      const journal = { code, intitule: modele.intitule, type, compte_tresorerie: null };
      journaux.push(journal);
      return journal;
    }
    return null;
  };

  for (const modele of COLLECTIFS) {
    if (!comptes.some((c) => c.code.startsWith(modele.racine))) await creerCompte(modele);
  }
  for (const modele of COMPTES) {
    if (!comptes.some((c) => c.code === modele.code)) await creerCompte(modele);
  }
  for (const { code, intitule, type } of JOURNAUX_GESTION) {
    if (journaux.some((j) => j.type === type || j.code === code)) continue;
    await client.query('INSERT INTO journaux (code, intitule, type) VALUES ($1, $2, $3)', [code, intitule, type]);
  }
  const pris = new Set(caisses.map((c) => c.journal_code).filter(Boolean));
  for (const modele of JOURNAUX_CAISSE) {
    const caisse = caisses.find((c) => c.code === modele.caisse);
    const journal = caisse.journal_code
      ? journaux.find((j) => j.code === caisse.journal_code)
      : await trouverOuCreer(modele, 'Caisse', pris);
    if (!journal) continue;
    await completer(journal, modele);
    if (!caisse.journal_code) {
      pris.add(journal.code);
      await client.query('UPDATE caisses SET journal_code = $2, modifie_le = now() WHERE code = $1', [
        modele.caisse, journal.code,
      ]);
    }
  }
  if (!journaux.some((j) => j.type === 'Banque')) {
    const journal = await trouverOuCreer(BANQUE, 'Banque', pris);
    if (journal) await completer(journal, BANQUE);
  }
}

module.exports = { preparerCaisses };
