# sylla-transit-dakar

ERP de suivi des dossiers de transit : interface Flutter et API Node.js/PostgreSQL.

- Interface web : racine du dépôt, construite avec le `Dockerfile` (port 80).
  L'argument de construction `API_BASE_URL` définit l'adresse de l'API
  (par défaut `https://api.stt-ml.com`).
- API : dossier `backend/`, voir [backend/README.md](backend/README.md).
