#!/usr/bin/env bash
# Installe ou met à jour Sylla Transit Dakar sur un VPS Ubuntu neuf.
# À lancer en root. Relancer le script ne change ni les mots de passe ni les données.
set -euo pipefail
cd "$(dirname "$0")"

DOMAINE="${DOMAINE:-std-ml.com}"

if [ "$(id -u)" -ne 0 ]; then
  echo "Lancez ce script en root (sudo -i)." >&2
  exit 1
fi

# Une seule installation à la fois ; mise-a-jour.sh tient déjà ce verrou quand il nous lance.
etat=/var/lib/sylla
mkdir -p "$etat"
if [ "${SYLLA_VERROU:-non}" != oui ]; then
  exec 9> "$etat/verrou"
  flock -n 9 || { echo "Une mise à jour est déjà en cours. Réessayez dans quelques minutes." >&2; exit 1; }
fi

if ! docker compose version >/dev/null 2>&1; then
  echo "Installation de Docker..."
  curl -fsSL https://get.docker.com | sh
fi

# La construction de l'application demande beaucoup de mémoire : on ajoute 4 Go d'échange.
if [ -z "$(swapon --show --noheadings)" ]; then
  fallocate -l 4G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
  swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

premiere_installation=non
if [ ! -f .env ]; then
  premiere_installation=oui
  mot_de_passe_admin="$(openssl rand -hex 8)"
  (
    umask 077
    printf 'DOMAINE=%s\nPOSTGRES_PASSWORD=%s\nADMIN_INITIAL_PASSWORD=%s\n' \
      "$DOMAINE" "$(openssl rand -hex 24)" "$mot_de_passe_admin" > .env
  )
fi
DOMAINE="$(sed -n 's/^DOMAINE=//p' .env)"

# Avant une mise à jour, on garde une copie de la base.
if [ -n "$(docker compose ps -q --status running db)" ]; then
  ./sauvegarde.sh avant-maj
fi

APP_VERSION="$(git rev-parse HEAD)"
export APP_VERSION
echo "Construction et démarrage (plusieurs minutes la première fois)..."
docker compose build
docker compose up -d --remove-orphans

echo "Vérification de l'API et de l'application..."
pret=non
for _ in $(seq 1 30); do
  if docker compose exec -T api wget -qO- http://127.0.0.1:3000/ready >/dev/null 2>&1 &&
    docker compose exec -T web wget -qO /dev/null http://127.0.0.1/main.dart.js 2>/dev/null; then
    pret=oui
    break
  fi
  sleep 2
done
if [ "$pret" != oui ]; then
  echo "L'API ou l'application ne répond pas. Derniers messages :" >&2
  docker compose logs --tail 40 api web >&2
  exit 1
fi

# Sauvegarde chaque nuit à 2 h.
printf '0 2 * * * root %s/sauvegarde.sh\n' "$PWD" > /etc/cron.d/sylla-sauvegarde

# Mise à jour automatique : le VPS cherche une nouvelle version toutes les 5 minutes.
printf '*/5 * * * * root %s/mise-a-jour.sh >> /var/log/sylla-mise-a-jour.log 2>&1\n' "$PWD" \
  > /etc/cron.d/sylla-mise-a-jour

echo "$APP_VERSION" > "$etat/version"
# Les anciennes images et les vieux restes de construction finiraient par remplir le disque.
docker image prune -f >/dev/null
docker builder prune -f --filter until=336h >/dev/null

for nom in erp api; do
  getent ahostsv4 "$nom.$DOMAINE" >/dev/null ||
    echo "Attention : $nom.$DOMAINE ne mène encore nulle part. Vérifiez le DNS."
done

echo
echo "Installation terminée : https://erp.$DOMAINE (version ${APP_VERSION:0:7})"
echo "Les prochaines mises à jour se feront automatiquement."
if [ "$premiere_installation" = oui ]; then
  echo "Identifiant : admin"
  echo "Mot de passe : $mot_de_passe_admin"
  echo "Notez-le, puis changez-le dans l'application."
fi
