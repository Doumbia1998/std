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
  ./sauvegarde.sh
fi

echo "Construction et démarrage (plusieurs minutes la première fois)..."
docker compose build
docker compose up -d --remove-orphans

echo "Vérification de l'API..."
pret=non
for _ in $(seq 1 30); do
  if docker compose exec -T api wget -qO- http://127.0.0.1:3000/ready >/dev/null 2>&1; then
    pret=oui
    break
  fi
  sleep 2
done
if [ "$pret" != oui ]; then
  echo "L'API ne répond pas. Derniers messages :" >&2
  docker compose logs --tail 40 api >&2
  exit 1
fi

# Sauvegarde chaque nuit à 2 h.
printf '0 2 * * * root %s/sauvegarde.sh\n' "$PWD" > /etc/cron.d/sylla-sauvegarde

for nom in erp api; do
  getent ahostsv4 "$nom.$DOMAINE" >/dev/null ||
    echo "Attention : $nom.$DOMAINE ne mène encore nulle part. Vérifiez le DNS."
done

echo
echo "Installation terminée : https://erp.$DOMAINE"
if [ "$premiere_installation" = oui ]; then
  echo "Identifiant : admin"
  echo "Mot de passe : $mot_de_passe_admin"
  echo "Notez-le, puis changez-le dans l'application."
fi
