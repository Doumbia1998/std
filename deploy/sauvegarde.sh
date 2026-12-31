#!/bin/sh
# Sauvegarde la base dans /root/sauvegardes et garde les 14 dernières copies de chaque sorte :
# « sylla » (chaque nuit, par défaut) et « avant-maj » (avant une mise à jour).
set -eu
cd "$(dirname "$0")"
dossier=/root/sauvegardes
sorte="${1:-sylla}"
mkdir -p "$dossier"
chmod 700 "$dossier"
fichier="$dossier/$sorte-$(date +%F-%H%M).dump"
docker compose exec -T db pg_dump -U sylla -Fc sylla > "$fichier.tmp"
mv "$fichier.tmp" "$fichier"
ls -1t "$dossier/$sorte"-*.dump | tail -n +15 | xargs -r rm --
