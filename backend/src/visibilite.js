// Ce que chaque personne reçoit de /donnees : l'écran cache déjà le reste, mais
// le serveur ne doit pas l'envoyer non plus.
const { isAdmin } = require('./auth');
const { MODULES_VOYAGE, voitTousLesVoyages } = require('./routes/voyageAffectations');

// Modules dont les pages lisent tous les mouvements de caisse.
const MODULES_CAISSE = ['Gestion', 'Caisse', 'Comptabilité', 'Recouvrement', 'Dépenses & Frais'];

const vider = (valeur) =>
  Array.isArray(valeur)
    ? []
    : Object.fromEntries(
        Object.entries(valeur).map(([k, v]) => [
          k,
          v && typeof v === 'object' ? vider(v) : '',
        ]),
      );

function limiterDonnees(user, donnees) {
  if (isAdmin(user)) return donnees;
  const a = (module) => user.modules.includes(module);
  const limitees = { ...donnees };

  if (!voitTousLesVoyages(user)) {
    const visible = (x) => a(x.module) && (x.agentId === '' || x.agentId === user.id);
    limitees.affectationsVoyage = donnees.affectationsVoyage.filter(visible);
    limitees.facturesAgent = donnees.facturesAgent.filter(visible);

    // Agent Frontière, Bureau DD ou Enquête seulement : ses voyages, rien d'autre.
    if (user.modules.every((m) => MODULES_VOYAGE.includes(m))) {
      const gardees = ['utilisateur', 'modulesMasques', 'affectationsVoyage', 'facturesAgent', 'agentsVoyage'];
      return Object.fromEntries(
        Object.entries(limitees).map(([k, v]) => [k, gardees.includes(k) ? v : vider(v)]),
      );
    }
  }

  if (!MODULES_CAISSE.some(a)) {
    // Le bilan d'un dossier a seulement besoin de savoir quels bons sont payés.
    limitees.caisse = {
      ...donnees.caisse,
      mouvements: donnees.caisse.mouvements.filter((m) => m.type === 'Paiement bon'),
      clotures: [],
    };
  }
  return limitees;
}

module.exports = { limiterDonnees };
