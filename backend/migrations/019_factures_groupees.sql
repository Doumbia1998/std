-- Facture groupée : un numéro pour les factures clients de plusieurs BL. Les
-- montants restent dans les factures clients des dossiers (table factures) :
-- soldes, caisse et comptabilité les lisent comme avant.
CREATE TABLE factures_groupees (
  id TEXT PRIMARY KEY,
  reference TEXT NOT NULL UNIQUE,
  -- Société à qui la facture est adressée (NULL : le client des dossiers).
  societe_id TEXT REFERENCES clients (id) ON DELETE SET NULL,
  date_emission DATE NOT NULL,
  observations TEXT NOT NULL DEFAULT '',
  auteur TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1,
  cree_le TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE facture_groupee_dossiers (
  dossier_id TEXT PRIMARY KEY REFERENCES dossiers (id) ON DELETE CASCADE,
  facture_id TEXT NOT NULL REFERENCES factures_groupees (id) ON DELETE CASCADE,
  position INTEGER NOT NULL
);
CREATE INDEX facture_groupee_dossiers_facture ON facture_groupee_dossiers (facture_id);
