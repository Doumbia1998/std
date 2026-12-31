-- Suivi logistique : télex et surestaries par BL (dossier), détention par
-- conteneur, appels aux chauffeurs. Les dossiers eux-mêmes ne changent pas.

CREATE TABLE suivi_dossiers (
  dossier_id TEXT PRIMARY KEY REFERENCES dossiers (id) ON DELETE CASCADE,
  compagnie TEXT NOT NULL DEFAULT '',
  -- Ce qui permet de retirer la marchandise : télex, BL original ou waybill.
  type_document TEXT NOT NULL DEFAULT 'telex'
    CHECK (type_document IN ('telex', 'original', 'waybill')),
  -- NULL : télex pas confirmé ou originaux incomplets (rouge). Un waybill
  -- n'attend rien.
  telex_le DATE,
  telex_par TEXT NOT NULL DEFAULT '',
  declaree_le DATE,
  -- Bon à délivrer.
  bad_le DATE,
  -- NULL : date d'arrivée du bateau saisie dans le dossier.
  date_arrivee DATE,
  -- Jours gratuits de la compagnie maritime avant les surestaries.
  jours_franchise INTEGER CHECK (jours_franchise >= 0),
  observations TEXT NOT NULL DEFAULT '',
  modifie_par TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1,
  modifie_le TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Le numéro (majuscules, sans espace) relie la ligne au conteneur du dossier :
-- les lignes de dossier_conteneurs sont recréées à chaque enregistrement.
CREATE TABLE suivi_conteneurs (
  dossier_id TEXT NOT NULL REFERENCES dossiers (id) ON DELETE CASCADE,
  numero TEXT NOT NULL CHECK (numero <> ''),
  date_chargement DATE,
  date_retour DATE,
  plaque TEXT NOT NULL DEFAULT '',
  chauffeur TEXT NOT NULL DEFAULT '',
  telephone TEXT NOT NULL DEFAULT '',
  modifie_par TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1,
  modifie_le TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (dossier_id, numero),
  CHECK (date_retour IS NULL OR date_retour >= date_chargement)
);

CREATE TABLE suivi_appels (
  id BIGSERIAL PRIMARY KEY,
  dossier_id TEXT NOT NULL REFERENCES dossiers (id) ON DELETE CASCADE,
  numero TEXT NOT NULL,
  reponse TEXT NOT NULL,
  auteur TEXT NOT NULL DEFAULT '',
  cree_le TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX suivi_appels_conteneur ON suivi_appels (dossier_id, numero);

-- Nouveau module : ouvert à la Direction, qui le donne ensuite à l'équipe.
UPDATE utilisateurs
SET modules = modules || ARRAY['Suivi logistique']
WHERE role IN ('Administrateur', 'Direction', 'Gérant')
  AND NOT ('Suivi logistique' = ANY (modules));
