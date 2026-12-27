# Interface web Flutter de Sylla Transit ERP (déployée sur erp.stt-ml.com via Coolify)

FROM ghcr.io/cirruslabs/flutter:3.41.3 AS build
WORKDIR /app
COPY pubspec.yaml pubspec.lock ./
RUN flutter pub get
COPY . .
# Adresse de l’API utilisée par l’interface (à définir au déploiement).
ARG API_BASE_URL=https://api.stt-ml.com
RUN flutter build web --release --dart-define=API_BASE_URL=$API_BASE_URL

FROM nginx:1.27-alpine
COPY deploy/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/build/web /usr/share/nginx/html
EXPOSE 80
