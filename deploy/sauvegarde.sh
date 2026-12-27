#!/bin/sh
# Sauvegarde la base dans /root/sauvegardes et garde les 14 dernières copies.
set -eu
cd "$(dirname "$0")"
dossier=/root/sauvegardes
mkdir -p "$dossier"
chmod 700 "$dossier"
fichier="$dossier/sylla-$(date +%F-%H%M).dump"
docker compose exec -T db pg_dump -U sylla -Fc sylla > "$fichier.tmp"
mv "$fichier.tmp" "$fichier"
ls -1t "$dossier"/sylla-*.dump | tail -n +15 | xargs -r rm --
