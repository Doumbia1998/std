# Mettre en ligne sylla-transit-dakar

Installation neuve : nouveau VPS, nouveau domaine, nouvelle base vide.
Ce projet ne doit utiliser aucune adresse, base ou serveur de l'ancien projet.
Remplacez partout `VOTRE-DOMAINE` par le domaine acheté.

## 1. Acheter

- **VPS** : 4 vCPU, 8 Go de RAM, 80 Go de disque SSD, Ubuntu 24.04 LTS (64 bits).
  Coolify demande au minimum 2 vCPU, 2 Go de RAM et 10 Go de disque ; la marge sert
  à construire l'interface Flutter sur le serveur et à la base de données.
- **Domaine** : un seul suffit, les adresses ci-dessous sont des sous-domaines gratuits.

## 2. Adresses (DNS)

Chez le vendeur du domaine, créez ces enregistrements vers l'adresse IP du nouveau VPS :

| Type | Nom | Usage |
|---|---|---|
| A | `erp` | Application : `https://erp.VOTRE-DOMAINE` |
| A | `api` | API : `https://api.VOTRE-DOMAINE` |
| A | `coolify` | Tableau de bord Coolify (facultatif) |

## 3. Installer Coolify

Sur le VPS, en `root` :

```bash
curl -fsSL https://cdn.coollabs.io/coolify/install.sh | bash
```

Ouvrez ensuite `http://IP-DU-VPS:8000` et créez tout de suite le compte administrateur :
la première personne qui s'inscrit devient administrateur.

## 4. Base de données

Dans Coolify, créez une base **PostgreSQL** neuve. Ne la rendez pas publique.
Copiez son URL **interne**. Activez les sauvegardes planifiées.

## 5. API

- Dépôt : `Doumbia1998/sylla-transit-dakar`, branche `main`
- Base Directory : `/backend`
- Build pack : Nixpacks, commande de démarrage `npm start`
- Port interne : `3000`
- Domaine : `https://api.VOTRE-DOMAINE`
- Variables :
  - `DATABASE_URL` : URL interne de la nouvelle base (secrète)
  - `DATABASE_SSL` : `false`
  - `CORS_ORIGINS` : `https://erp.VOTRE-DOMAINE`
  - `ADMIN_INITIAL_PASSWORD` : mot de passe du compte `admin` (secret, 8 caractères minimum)

Les tables sont créées automatiquement au premier démarrage.
Vérifiez `https://api.VOTRE-DOMAINE/health`, puis `/ready`.

## 6. Application web

- Même dépôt, même branche, Base Directory : `/`
- Build pack : Dockerfile
- Port interne : `80`
- Domaine : `https://erp.VOTRE-DOMAINE`
- Variable disponible pendant la construction : `API_BASE_URL` = `https://api.VOTRE-DOMAINE`
  (sans `/` à la fin)

Sans `API_BASE_URL`, la construction s'arrête : l'application ne peut pas se connecter
à une autre API par défaut.

Ouvrez `https://erp.VOTRE-DOMAINE` et connectez-vous avec le compte `admin`.
