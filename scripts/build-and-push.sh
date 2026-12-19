#!/usr/bin/env bash
# Constrói as imagens para amd64 e arm64 e publica no Docker Hub.
# Uso: DOCKERHUB_USER=seuusuario VERSION=1.1.0 ./scripts/build-and-push.sh
# Antes, faça login: docker login
set -euo pipefail

: "${DOCKERHUB_USER:?Defina DOCKERHUB_USER com o seu usuário do Docker Hub}"
VERSION="${VERSION:-1.1.0}"
PLATFORMS="${PLATFORMS:-linux/amd64,linux/arm64}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# O driver padrão do Docker não publica imagens multi-arquitetura: usa um builder próprio.
docker buildx inspect guess-builder >/dev/null 2>&1 || docker buildx create --name guess-builder --driver docker-container
docker buildx use guess-builder

docker buildx build --platform "$PLATFORMS" \
  -t "$DOCKERHUB_USER/guess-game-backend:$VERSION" --push "$ROOT/app/backend"

docker buildx build --platform "$PLATFORMS" \
  -t "$DOCKERHUB_USER/guess-game-frontend:$VERSION" --push "$ROOT/app/frontend"

echo "Publicado: $DOCKERHUB_USER/guess-game-backend:$VERSION e $DOCKERHUB_USER/guess-game-frontend:$VERSION"
