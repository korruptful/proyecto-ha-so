# =============================================================================
# Dockerfile · API Node.js del stack HA
# -----------------------------------------------------------------------------
# Imagen base: node:22-alpine
#   - Alpine es liviana (~5 MB base), buena para ver la "piel" del proceso
#     Node sin ruido de distro.
#   - Node 22 tiene cluster y libuv modernos; UV_THREADPOOL_SIZE configurable.
#
# Paquetes extra instalados:
#   - tini:   init pequeño que reenvía señales correctamente al PID 1 (sin
#             esto, SIGTERM a veces lo come Node y no cierra limpio).
#   - procps: "ps" completo (procps-ng). El ps de BusyBox no soporta -L, y
#             SIN -L no podemos hacer las evidencias del Módulo I (procesos
#             e hilos). También trae pgrep, top completo, etc.
#   - htop:   versión interactiva de top (opcional, útil al defender).
# =============================================================================

FROM node:22-alpine

RUN apk add --no-cache tini procps htop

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
