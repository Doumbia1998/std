const crypto = require('node:crypto');
const bcrypt = require('bcryptjs');
const { ApiError, forbidden } = require('./errors');

const SESSION_HOURS = 12;
const BCRYPT_ROUNDS = 11;
const MAX_FAILURES = 5;
const LOCK_MINUTES = 15;
const MIN_PASSWORD_LENGTH = 8;
const ADMIN_ROLE = 'Administrateur';
// Au-dessus de l'administrateur : il masque des modules et voit toujours tout.
const SUPER_ADMIN_ROLE = 'SuperAdmin';
const MODULES = [
  'Gestion',
  'Prestataire & Client',
  'Factures',
  'Recouvrement',
  'Dossier',
  'Transport',
  'Transitaire',
  'Comptabilité',
  'RH & Paie',
  'Frontière',
  'Bureau DD',
  'Enquête',
  'Dépenses & Frais',
  'Caisse',
  'Suivi logistique',
];

// Sert à comparer un mot de passe même quand l'identifiant n'existe pas (temps constant).
const dummyHash = bcrypt.hashSync('mot-de-passe-factice', BCRYPT_ROUNDS);

const hashPassword = (password) => bcrypt.hash(password, BCRYPT_ROUNDS);
const hashToken = (token) =>
  crypto.createHash('sha256').update(token).digest('hex');
const normalizeLogin = (login) =>
  String(login ?? '').trim().toLowerCase().replace(/\s+/g, ' ');

// Tentatives échouées (mémoire du processus, suffisant pour une instance). La
// limite stricte vaut pour un identifiant depuis une même adresse : un inconnu
// qui se trompe exprès ne bloque pas le vrai utilisateur, connecté d'ailleurs.
const MAX_FAILURES_IP = 50;
const MAX_FAILURES_LOGIN = 100;
const MAX_TRACKED = 10000;
const failures = new Map();

// Une adresse IPv6 compte pour tout son réseau (/64), donné à un seul abonné.
function network(ip = '') {
  const v4 = /^(?:::ffff:)?(\d+\.\d+\.\d+\.\d+)$/i.exec(ip);
  if (v4) return v4[1];
  const [debut, fin] = ip.toLowerCase().split('::');
  const gauche = debut ? debut.split(':') : [];
  const droite = fin ? fin.split(':') : [];
  const milieu = fin === undefined ? [] : Array(Math.max(0, 8 - gauche.length - droite.length)).fill('0');
  return [...gauche, ...milieu, ...droite].slice(0, 4).join(':');
}

const limitsFor = (login, ip) => [
  [JSON.stringify([login, network(ip)]), MAX_FAILURES],
  [`ip:${network(ip)}`, MAX_FAILURES_IP],
  [`compte:${login}`, MAX_FAILURES_LOGIN],
];

function currentFailures(key) {
  const entry = failures.get(key);
  if (entry && entry.until <= Date.now()) {
    failures.delete(key);
    return null;
  }
  return entry ?? null;
}

const isLocked = (limits) =>
  limits.some(([key, max]) => (currentFailures(key)?.count ?? 0) >= max);

function recordFailure(limits) {
  const until = Date.now() + LOCK_MINUTES * 60 * 1000;
  if (failures.size > MAX_TRACKED) [...failures.keys()].forEach(currentFailures);
  for (const [key, max] of limits) {
    const entry = currentFailures(key) ?? { count: 0, until };
    entry.count += 1;
    if (entry.count === max) entry.until = until;
    failures.set(key, entry);
  }
}

// Connexion réussie : la tentative comptée d'avance est retirée.
function forgetFailure(limits) {
  failures.delete(limits[0][0]);
  for (const [key] of limits.slice(1)) {
    const entry = failures.get(key);
    if (entry) entry.count -= 1;
  }
}

const isSuperAdmin = (user) => user.role === SUPER_ADMIN_ROLE;
const isAdmin = (user) => user.role === ADMIN_ROLE || isSuperAdmin(user);

const publicUser = (row) => ({
  id: row.id,
  nom: row.nom,
  identifiant: row.identifiant,
  role: row.role,
  modules: row.modules,
  photo: row.photo ?? null,
});

// Utilisateur connecté, avec les modules qu'il peut vraiment ouvrir : ceux que
// le SuperAdmin a masqués sont retirés, sauf pour lui.
const sessionUser = (row, masques) =>
  isSuperAdmin(row)
    ? { ...publicUser(row), modules: MODULES, modulesInterdits: [] }
    : {
        ...publicUser(row),
        modules: row.modules.filter((m) => !masques.includes(m)),
        modulesInterdits: masques,
      };

async function login(pool, identifiant, motDePasse, ip) {
  const key = normalizeLogin(identifiant);
  if (!key || typeof motDePasse !== 'string' || motDePasse === '') {
    throw new ApiError(400, 'Identifiant et mot de passe obligatoires.');
  }
  const limits = limitsFor(key, ip);
  if (isLocked(limits)) {
    throw new ApiError(
      429,
      `Trop de tentatives. Réessayez dans ${LOCK_MINUTES} minutes.`,
    );
  }
  // Comptée avant la vérification : cent essais lancés ensemble ne passent pas.
  recordFailure(limits);
  const { rows } = await pool.query(
    'SELECT * FROM utilisateurs WHERE lower(identifiant) = $1',
    [key],
  );
  const user = rows[0];
  const valid = await bcrypt.compare(
    motDePasse,
    user?.mot_de_passe_hash ?? dummyHash,
  );
  if (!user || !valid) {
    throw new ApiError(401, 'Identifiant ou mot de passe incorrect.');
  }
  forgetFailure(limits);
  const token = crypto.randomBytes(32).toString('base64url');
  await pool.query(
    `INSERT INTO sessions (jeton_hash, utilisateur_id, expire_le)
     VALUES ($1, $2, now() + make_interval(hours => $3))`,
    [hashToken(token), user.id, SESSION_HOURS],
  );
  await pool.query('DELETE FROM sessions WHERE expire_le < now()');
  const { rows: masques } = await pool.query('SELECT module FROM modules_masques');
  const { modulesInterdits, ...utilisateur } = sessionUser(user, masques.map((m) => m.module));
  return { jeton: token, utilisateur };
}

function requireAuth(pool) {
  return async (req, res, next) => {
    try {
      const header = req.get('authorization') ?? '';
      const token = header.startsWith('Bearer ') ? header.slice(7) : '';
      if (!token) throw new ApiError(401, 'Session absente. Reconnectez-vous.');
      const { rows } = await pool.query(
        `SELECT u.*, ARRAY(SELECT module FROM modules_masques) AS masques FROM sessions s
         JOIN utilisateurs u ON u.id = s.utilisateur_id
         WHERE s.jeton_hash = $1 AND s.expire_le > now()`,
        [hashToken(token)],
      );
      if (rows.length === 0) {
        throw new ApiError(401, 'Session expirée. Reconnectez-vous.');
      }
      req.user = sessionUser(rows[0], rows[0].masques);
      req.tokenHash = hashToken(token);
      next();
    } catch (error) {
      next(error);
    }
  };
}

// Autorise l'administrateur, ou tout utilisateur ayant accès à l'un des modules
// donnés. Un module masqué n'ouvre plus rien, même à l'administrateur.
function requireModule(...modules) {
  return (req, _res, next) => {
    const { user } = req;
    const ouverts = modules.filter((m) => !user.modulesInterdits.includes(m));
    if (ouverts.some((m) => isAdmin(user) || user.modules.includes(m))) return next();
    next(forbidden(`Accès réservé au(x) module(s) : ${modules.join(', ')}.`));
  };
}

function requireAdmin(req, _res, next) {
  // Ces actions sont dans le module Gestion : masqué, il ne sert qu'au SuperAdmin.
  if (isAdmin(req.user) && !req.user.modulesInterdits.includes('Gestion')) return next();
  next(forbidden('Réservé aux administrateurs.'));
}

function requireSuperAdmin(req, _res, next) {
  if (isSuperAdmin(req.user)) return next();
  next(forbidden('Réservé au SuperAdmin.'));
}

// Crée le premier compte « admin » si la base ne contient encore aucun utilisateur.
async function ensureInitialAdmin(pool, log = console.log) {
  const { rows } = await pool.query('SELECT count(*)::int AS n FROM utilisateurs');
  if (rows[0].n > 0) return;
  let password = process.env.ADMIN_INITIAL_PASSWORD;
  if (!password || password.length < MIN_PASSWORD_LENGTH) {
    password = crypto.randomBytes(9).toString('base64url');
    log(
      `Aucun utilisateur : compte « admin » créé avec le mot de passe temporaire ${password} — changez-le depuis l’ERP.`,
    );
  } else {
    log('Aucun utilisateur : compte « admin » créé avec ADMIN_INITIAL_PASSWORD.');
  }
  await pool.query(
    `INSERT INTO utilisateurs (id, nom, identifiant, mot_de_passe_hash, role, modules)
     VALUES ('admin', 'Administrateur', 'admin', $1, $2, $3)
     ON CONFLICT DO NOTHING`,
    [await hashPassword(password), SUPER_ADMIN_ROLE, MODULES],
  );
}

module.exports = {
  ADMIN_ROLE,
  SUPER_ADMIN_ROLE,
  MODULES,
  MIN_PASSWORD_LENGTH,
  hashPassword,
  normalizeLogin,
  publicUser,
  login,
  requireAuth,
  requireModule,
  requireAdmin,
  requireSuperAdmin,
  isAdmin,
  isSuperAdmin,
  ensureInitialAdmin,
};
