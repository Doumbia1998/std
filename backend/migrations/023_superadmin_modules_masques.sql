-- Modules masqués par le SuperAdmin : plus personne d'autre ne les voit.
CREATE TABLE modules_masques (
  module TEXT PRIMARY KEY,
  masque_par TEXT NOT NULL DEFAULT '',
  masque_le TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Le premier SuperAdmin : le membre « superadmin » s'il a été créé comme
-- administrateur, sinon le compte « admin », sinon le plus ancien administrateur.
UPDATE utilisateurs SET role = 'SuperAdmin'
WHERE id = (
  SELECT id FROM utilisateurs
  WHERE role = 'Administrateur'
  ORDER BY (lower(identifiant) = 'superadmin') DESC, (id = 'admin') DESC, cree_le, id
  LIMIT 1
);
