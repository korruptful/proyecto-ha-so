# =============================================================================
# Dockerfile · API Node.js del stack HA
# -----------------------------------------------------------------------------
# Imagen base: node:22-alpine
#   - Alpine es liviana (~5 MB base), buena para ver la "piel" del proceso
#     Node sin ruido de distro.
#   - Node 22 tiene cluster y libuv modernos; UV_THREADPOOL_SIZE configurable.
#
# Capas:
#   1. Copiar package*.json y correr npm install (aprovecha cache Docker:
#      mientras package.json no cambie, no reinstala).
#   2. Copiar el código.
#   3. Correr como usuario 'node' (buena práctica; limita lo que podría hacer
#      el proceso si alguien le gana la mano).
# =============================================================================

FROM node:22-alpine

# tini es un init pequeño que reenvía señales correctamente al PID 1
# (sin esto, SIGTERM a veces lo come Node y no cierra limpio).
RUN apk add --no-cache tini

WORKDIR /app

# Capa de dependencias (se cachea aparte del código).
COPY package*.json ./
RUN npm install --omit=dev --no-audit --no-fund && \
    npm cache clean --force

# Capa del código.
COPY server.js ./

# Variables por defecto (el .env del proyecto las sobreescribe).
ENV NODE_ENV=production \
    PORT=3000 \
    UV_THREADPOOL_SIZE=4 \
    APP_CLUSTER_WORKERS=2

EXPOSE 3000

# Correr como usuario no-root (node viene preconfigurado en la imagen).
USER node

# tini como PID 1 → reenvío correcto de SIGTERM/SIGINT al proceso Node.
ENTRYPOINT ["/sbin/tini", "--"]
CMD ["node", "server.js"]
