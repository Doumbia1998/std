const express = require('express');
const { badRequest } = require('../errors');
const { MODULES, requireSuperAdmin } = require('../auth');

// Modules masqués : seul le SuperAdmin les voit encore et peut les réafficher.
const loadModulesMasques = async (pool) =>
  (await pool.query('SELECT module FROM modules_masques ORDER BY module')).rows.map((r) => r.module);

function modulesRouter(pool) {
  const router = express.Router();
  router.put('/modules-masques/:module', requireSuperAdmin, async (req, res, next) => {
    try {
      const { module } = req.params;
      const masque = req.body?.masque;
      if (!MODULES.includes(module)) throw badRequest('Module inconnu.');
      if (typeof masque !== 'boolean') throw badRequest('Indiquez si le module est masqué.');
      if (masque) {
        await pool.query(
          'INSERT INTO modules_masques (module, masque_par) VALUES ($1, $2) ON CONFLICT DO NOTHING',
          [module, req.user.nom],
        );
      } else {
        await pool.query('DELETE FROM modules_masques WHERE module = $1', [module]);
      }
      res.json({ modulesMasques: await loadModulesMasques(pool) });
    } catch (error) {
      next(error);
    }
  });
  return router;
}

module.exports = { modulesRouter, loadModulesMasques };
