# Mettre en ligne sylla-transit-dakar

Installation neuve : nouveau VPS, nouveau domaine, nouvelle base vide.
Ce projet ne doit utiliser aucune adresse, base ou serveur de l'ancien projet.
Remplacez partout `VOTRE-DOMAINE` par le domaine acheté.

GitHub construit l'application et l'API. Le VPS les télécharge et les fait tourner :
un petit serveur comme Hostinger KVM 1 (1 vCPU, 4 Go de RAM) convient pour commencer.
Coolify n'est pas utilisé, car il demande au moins 2 vCPU.

## 1. Acheter

- **VPS** : Hostinger KVM 1, système **Ubuntu 24.04 LTS** sans panneau.
- **Domaine** : un seul suffit, `erp` et `api` sont des sous-domaines gratuits.

## 2. Adresses (DNS)

Chez le vendeur du domaine, créez deux enregistrements vers l'adresse IP du nouveau VPS :

| Type | Nom | Usage |
|---|---|---|
| A | `erp` | Application : `https://erp.VOTRE-DOMAINE` |
| A | `api` | API : `https://api.VOTRE-DOMAINE` |

Si le VPS a un pare-feu, ouvrez les ports 22, 80 et 443.

## 3. Construire sur GitHub

1. Dans le dépôt : **Settings > Secrets and variables > Actions > Variables >
   New repository variable**. Nom : `API_BASE_URL`. Valeur : `https://api.VOTRE-DOMAINE`
   (sans `/` à la fin).
2. **Actions > Images Docker > Run workflow**, sur la branche `main`.
3. Attendez que les deux constructions soient vertes.

## 4. Autoriser le VPS à télécharger les images

Sur GitHub : **Settings (de votre compte) > Developer settings > Personal access tokens >
Tokens (classic)**. Créez un jeton avec le seul droit `read:packages`
(et `repo` si le dépôt est privé). Gardez-le secret.

## 5. Installer sur le VPS

En `root` :

```bash
curl -fsSL https://get.docker.com | sh
docker login ghcr.io -u Doumbia1998        # collez le jeton comme mot de passe
git clone https://github.com/Doumbia1998/sylla-transit-dakar.git /opt/sylla
cd /opt/sylla/deploy
cp .env.example .env && chmod 600 .env
openssl rand -hex 24                       # à copier dans POSTGRES_PASSWORD
nano .env                                  # domaine et mots de passe
docker compose up -d
```

Le certificat HTTPS et les tables de la base sont créés automatiquement.
Vérifiez `https://api.VOTRE-DOMAINE/ready`, puis ouvrez `https://erp.VOTRE-DOMAINE`
et connectez-vous avec le compte `admin`.

Ne changez plus `POSTGRES_PASSWORD` après le premier démarrage : la base garde l'ancien.

## 6. Sauvegarder

Chaque nuit à 2 h (heure du serveur), avec 14 copies conservées :

```bash
(crontab -l 2>/dev/null; echo "0 2 * * * /opt/sylla/deploy/sauvegarde.sh") | crontab -
```

Les copies sont dans `/root/sauvegardes`, sur le VPS lui-même. Téléchargez-en une
régulièrement ailleurs, sinon une panne du VPS les emporterait aussi.

## 7. Mettre à jour

Après une fusion dans `main`, attendez la fin d'« Images Docker » sur GitHub, puis :

```bash
cd /opt/sylla && git pull && cd deploy && ./sauvegarde.sh
docker compose pull && docker compose up -d
```
