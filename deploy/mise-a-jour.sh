#!/usr/bin/env bash
# Installe la dernière version de main si son contrôle GitHub a réussi.
# Lancé toutes les 5 minutes par /etc/cron.d/sylla-mise-a-jour. N'écrit que s'il se passe quelque chose.
set -euo pipefail

etat=/var/lib/sylla

dire() { echo "$(date '+%F %T') $*"; }

# Répond ok, attente ou echec pour un commit, d'après les contrôles GitHub.
controle() {
  local adresse depot
  adresse="$(git remote get-url origin)"
  case "$adresse" in
    https://github.com/*) ;;
    *) echo ok; return ;; # dépôt local, pour les tests
  esac
  depot="${adresse#https://github.com/}"
  depot="${depot%.git}"
  curl -fsSL -m 30 "https://api.github.com/repos/$depot/commits/$1/check-runs" | python3 -c '
import json, sys
runs = json.load(sys.stdin)["check_runs"]
if any(r["conclusion"] not in (None, "success", "neutral", "skipped") for r in runs):
    print("echec")
elif not runs or any(r["status"] != "completed" for r in runs):
    print("attente")
else:
    print("ok")
'
}

# Tout est dans une fonction : bash la lit en entier avant que git ne remplace ce fichier.
principal() {
  cd "$(dirname "$0")/.."
  mkdir -p "$etat"
  exec 9> "$etat/verrou"
  flock -n 9 || exit 0

  git fetch -q origin main
  local nouvelle ancienne
  nouvelle="$(git rev-parse FETCH_HEAD)"
  ancienne="$(cat "$etat/version")"
  [ "$nouvelle" != "$ancienne" ] || exit 0
  [ "$nouvelle" != "$(cat "$etat/echec" 2>/dev/null || true)" ] || exit 0

  case "$(controle "$nouvelle")" in
    ok) ;;
    echec)
      dire "Version ${nouvelle:0:7} ignorée : son contrôle GitHub a échoué."
      echo "$nouvelle" > "$etat/echec"
      exit 0
      ;;
    *) exit 0 ;;
  esac

  dire "Installation de la version ${nouvelle:0:7}..."
  git reset -q --hard "$nouvelle"
  if SYLLA_VERROU=oui bash deploy/installer.sh; then
    dire "Version ${nouvelle:0:7} en ligne."
    exit 0
  fi

  echo "$nouvelle" > "$etat/echec"
  dire "La version ${nouvelle:0:7} ne démarre pas. Retour à ${ancienne:0:7}..."
  git reset -q --hard "$ancienne"
  if SYLLA_VERROU=oui bash deploy/installer.sh; then
    dire "Version ${ancienne:0:7} remise en ligne."
  else
    dire "ERREUR : le retour à ${ancienne:0:7} a échoué. Intervention nécessaire."
  fi
  exit 1
}

principal
