// Écritures des alimentations de caisse (virements de fonds), passées à la mise
// à jour de la comptabilité : une dans le journal qui donne l'argent, une dans
// celui qui le reçoit, avec le compte de virement 585 entre les deux.
const COMPTE_VIREMENT = '58500000';

async function compteVirement(client) {
  const { rows } = await client.query(
    `SELECT code FROM plan_comptable WHERE code LIKE '585%' ORDER BY code <> $1, code LIMIT 1`,
    [COMPTE_VIREMENT],
  );
  if (rows.length > 0) return rows[0].code;
  await client.query(
    `INSERT INTO plan_comptable (id, code, libelle, nature)
     VALUES ('compte-virement-fonds', $1, 'Virements de fonds', 'Aucun')`,
    [COMPTE_VIREMENT],
  );
  return COMPTE_VIREMENT;
}

async function ecrituresAlimentations(client, du, au, { push, ignored }) {
  const { rows } = await client.query(
    `SELECT m.id, m.date, m.montant, m.recu_numero, m.observations, m.journal_source,
       m.journal_destination, s.compte_tresorerie AS compte_source,
       d.compte_tresorerie AS compte_destination
     FROM caisse_mouvements m
     LEFT JOIN journaux s ON s.code = m.journal_source
     LEFT JOIN journaux d ON d.code = m.journal_destination
     WHERE m.type = 'Alimentation' AND m.date BETWEEN $1 AND $2
     ORDER BY m.cree_le, m.id`,
    [du, au],
  );
  if (rows.length === 0) return;
  const virement = await compteVirement(client);
  for (const m of rows) {
    const piece = `RC-${String(m.recu_numero).padStart(5, '0')}`;
    if (!m.compte_source || !m.compte_destination) {
      ignored.push(`Alimentation de caisse sans journal source (${piece}) : à saisir à la main`);
      continue;
    }
    const montant = Math.round(Number(m.montant) * 100) / 100;
    const libelle = m.observations;
    const ecriture = (sens, journal, debit, credit) =>
      push({
        journal,
        categorie: 'reglements',
        date: m.date,
        piece,
        libelle,
        source: `alimentation-caisse:${m.id}:${sens}`,
        lines: [
          { compte: debit, libelle, debit: montant, credit: 0 },
          { compte: credit, libelle, debit: 0, credit: montant },
        ],
      });
    ecriture('sortie', m.journal_source, virement, m.compte_source);
    ecriture('entree', m.journal_destination, m.compte_destination, virement);
  }
}

module.exports = { ecrituresAlimentations };
