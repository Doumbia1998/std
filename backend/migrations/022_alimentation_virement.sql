-- Alimentation d'une caisse par virement de fonds : l'argent sort d'un journal
-- (caisse ou banque) et entre dans celui de la caisse. Les écritures passent
-- par le compte 585 à la mise à jour de la comptabilité.
ALTER TABLE caisse_mouvements
  ADD COLUMN journal_source TEXT REFERENCES journaux (code) ON UPDATE CASCADE,
  ADD COLUMN journal_destination TEXT REFERENCES journaux (code) ON UPDATE CASCADE,
  -- Quand l'argent vient de l'autre caisse, son solde baisse d'autant.
  ADD COLUMN caisse_source TEXT CHECK (caisse_source IN ('Principale', 'Dépenses'));
