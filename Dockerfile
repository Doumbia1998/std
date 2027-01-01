# Interface web Flutter de Sylla Transit Dakar (voir DEPLOIEMENT.md)

FROM ghcr.io/cirruslabs/flutter:3.41.3 AS build
WORKDIR /app
COPY pubspec.yaml pubspec.lock ./
RUN flutter pub get
COPY . .
# Adresse de l’API, obligatoire : sans elle, la construction s’arrête.
ARG API_BASE_URL
RUN test -n "$API_BASE_URL" || (echo "API_BASE_URL manquant" >&2; exit 1)
RUN flutter build web --release --dart-define=API_BASE_URL=$API_BASE_URL
# Fichiers compressés d'avance, servis par nginx (gzip_static).
RUN find build/web -type f \( -name '*.js' -o -name '*.wasm' -o -name '*.json' -o -name '*.otf' -o -name '*.ttf' \) -exec gzip -9 -k {} +

FROM nginx:1.27-alpine
COPY deploy/nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=build /app/build/web /usr/share/nginx/html
EXPOSE 80
