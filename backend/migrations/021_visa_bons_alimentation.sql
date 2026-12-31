-- Bon de caisse : visé par le responsable, puis validé, avant tout paiement.
ALTER TABLE bons_caisse
  ADD COLUMN vise_par TEXT NOT NULL DEFAULT '',
  ADD COLUMN vise_le DATE,
  ADD COLUMN valide_par TEXT NOT NULL DEFAULT '',
  ADD COLUMN valide_le DATE,
  ADD COLUMN refuse_par TEXT NOT NULL DEFAULT '',
  ADD COLUMN refuse_le DATE,
  ADD COLUMN refuse_motif TEXT NOT NULL DEFAULT '';

-- Personnes choisies par la Direction (une seule ligne). NULL : la Direction.
CREATE TABLE bons_caisse_parametres (
  id BOOLEAN PRIMARY KEY DEFAULT true CHECK (id),
  visa_frais_id TEXT REFERENCES utilisateurs (id) ON DELETE SET NULL,
  visa_admin_id TEXT REFERENCES utilisateurs (id) ON DELETE SET NULL,
  validation_id TEXT REFERENCES utilisateurs (id) ON DELETE SET NULL
);
INSERT INTO bons_caisse_parametres DEFAULT VALUES;

-- Alimentation d'une caisse par la banque ou la direction, avec un reçu.
ALTER TABLE caisse_mouvements DROP CONSTRAINT caisse_mouvements_type_check;
ALTER TABLE caisse_mouvements
  ADD COLUMN caisse TEXT CHECK (caisse IN ('Principale', 'Dépenses')),
  ADD COLUMN provenance TEXT NOT NULL DEFAULT '',
  ADD CONSTRAINT caisse_mouvements_type_check CHECK (
    type IN ('Encaissement', 'Paiement bon', 'Approvisionnement', 'Reversement', 'Alimentation')
  ),
  ADD CONSTRAINT caisse_mouvements_alimentation CHECK ((type = 'Alimentation') = (caisse IS NOT NULL));
