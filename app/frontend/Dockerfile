# ---------- Etapa 1: build do React (Node 18) ----------
# O build gera só arquivos estáticos, então roda uma vez na arquitetura da máquina
# que constrói ($BUILDPLATFORM) e serve para as imagens amd64 e arm64.
ARG NODE_VERSION=18.17.0
ARG NGINX_VERSION=1.28-alpine
FROM --platform=$BUILDPLATFORM node:${NODE_VERSION}-alpine AS build

WORKDIR /app
# O Cypress é devDependency: não baixar o binário dele no build
ENV CYPRESS_INSTALL_BINARY=0

COPY package.json package-lock.json ./
RUN npm ci

COPY . .
# O frontend chama ${REACT_APP_BACKEND_URL}/create e /guess/<id>.
# O caminho relativo /api é encaminhado pelo próprio NGINX ao Service do backend.
ARG REACT_APP_BACKEND_URL=/api
ENV REACT_APP_BACKEND_URL=${REACT_APP_BACKEND_URL}
RUN npm run build

# ---------- Etapa 2: NGINX sem root servindo o build ----------
# nginx-unprivileged roda com o usuário 101 e escuta na porta 8080.
FROM nginxinc/nginx-unprivileged:${NGINX_VERSION}

COPY --from=build /app/build /usr/share/nginx/html
# Configuração padrão: só arquivos estáticos. No Kubernetes, um ConfigMap
# substitui este arquivo e adiciona o proxy de /api para o backend.
COPY default.conf /etc/nginx/conf.d/default.conf

EXPOSE 8080
