-- Attribution : chaque dossier est suivi par une personne. La facturation puis
-- la clôture passent à la personne choisie par la Direction.
ALTER TABLE suivi_dossiers
  ADD COLUMN responsable_id TEXT REFERENCES utilisateurs (id) ON DELETE SET NULL;

-- Une seule ligne de réglages.
CREATE TABLE suivi_parametres (
  id BOOLEAN PRIMARY KEY DEFAULT true CHECK (id),
  facturation_id TEXT REFERENCES utilisateurs (id) ON DELETE SET NULL,
  cloture_id TEXT REFERENCES utilisateurs (id) ON DELETE SET NULL
);
INSERT INTO suivi_parametres DEFAULT VALUES;
