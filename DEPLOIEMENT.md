# Mettre en ligne sylla-transit-dakar

Installation neuve : nouveau VPS, nouveau domaine, nouvelle base vide.
Ce projet ne doit utiliser aucune adresse, base ou serveur de l'ancien projet
(attention, `std-ml.com` et l'ancien domaine ne diffèrent que d'une lettre).

- **VPS** : Hostinger, **Ubuntu 24.04 LTS** sans panneau, IP `191.45.25.80`
- **Application** : `https://erp.std-ml.com`
- **API** : `https://api.std-ml.com`

## 1. Adresses (DNS)

Dans la zone DNS de `std-ml.com`, créez deux enregistrements :

| Type | Nom | Valeur |
|---|---|---|
| A | `erp` | `191.45.25.80` |
| A | `api` | `191.45.25.80` |

S'il existe déjà un enregistrement `erp` ou `api` (A, AAAA ou CNAME), remplacez-le.
Si le VPS a un pare-feu, ouvrez les ports 22, 80 et 443.

## 2. Installer

Connectez-vous au VPS en `root` (`ssh root@191.45.25.80`, ou le terminal du navigateur
chez Hostinger), puis collez :

```bash
apt-get update && apt-get install -y git curl openssl cron
git clone https://github.com/Doumbia1998/std.git /opt/sylla
bash /opt/sylla/deploy/installer.sh
```

Le script installe Docker, crée les mots de passe, construit l'application, démarre tout
et programme une sauvegarde chaque nuit. À la fin, il affiche le mot de passe du compte
`admin` : notez-le et ne le partagez pas.

Le certificat HTTPS est créé automatiquement dès que le DNS mène au VPS.

## 3. Vérifier

Ouvrez `https://api.std-ml.com/ready`, puis `https://erp.std-ml.com`, et connectez-vous
avec le compte `admin`.

## 4. Mettre à jour

Après une fusion dans `main` :

```bash
cd /opt/sylla && git pull && bash deploy/installer.sh
```

La base est sauvegardée avant chaque mise à jour, et les mots de passe ne changent pas.

## Sauvegardes

Les 14 dernières copies sont dans `/root/sauvegardes`, sur le VPS lui-même.
Téléchargez-en une régulièrement ailleurs, sinon une panne du VPS les emporterait aussi.
Le fichier `/opt/sylla/deploy/.env` contient les mots de passe : ne le supprimez pas.
