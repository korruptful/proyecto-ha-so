#!/usr/bin/env bash
# =============================================================================
# stack_up.sh · Levanta el stack completo con alta disponibilidad
# -----------------------------------------------------------------------------
# Responsable: Jose Luis (integración)
#
# Uso:
#   ./scripts/stack_up.sh                  # solo capa de app (lb + app-1,2 + assets)
#   ./scripts/stack_up.sh --scale-3        # con 3 réplicas de la app (sección 5.2)
#   ./scripts/stack_up.sh --with-cache     # incluye Redis (requiere trabajo de Edward)
#   ./scripts/stack_up.sh --with-db        # incluye MySQL (requiere trabajo de Abdullah)
#   ./scripts/stack_up.sh --full           # todo: app + cache + db + 3 réplicas
#   ./scripts/stack_up.sh --help           # ayuda
#
# Después de correr:
#   curl http://localhost:${LB_PORT}/        → rota entre réplicas
#   curl http://localhost:${ASSETS_PORT}/    → página de estáticos
#
# Evidencias que puedes capturar aquí mismo (Módulo I):
#   docker exec app-1 ps -L -o pid,tid,psr,pcpu,comm
#   docker exec app-1 ls /proc/1/task/
#   docker exec app-1 cat /sys/fs/cgroup/cpu.max
#   docker exec app-1 cat /sys/fs/cgroup/memory.max
#   docker exec app-1 cat /sys/fs/cgroup/pids.max
# =============================================================================

set -euo pipefail

# ---- Resolución de rutas (funciona desde cualquier cwd) --------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMPOSE_FILE="$PROJECT_DIR/compose/docker-compose.yml"
ENV_FILE="$PROJECT_DIR/.env"

# ---- Flags -----------------------------------------------------------------
WITH_CACHE=false
WITH_DB=false
WITH_SCALE3=false

usage() {
    sed -n '2,20p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --with-cache) WITH_CACHE=true; shift ;;
        --with-db)    WITH_DB=true; shift ;;
        --scale-3)    WITH_SCALE3=true; shift ;;
        --full)       WITH_CACHE=true; WITH_DB=true; WITH_SCALE3=true; shift ;;
        -h|--help)    usage 0 ;;
        *)            echo "[stack_up] Opción desconocida: $1" >&2; usage 1 ;;
    esac
done

# ---- Validaciones pre-vuelo ------------------------------------------------
if ! command -v docker >/dev/null 2>&1; then
    echo "[stack_up] ERROR: docker no está instalado o no está en el PATH." >&2
    exit 1
fi

if ! docker compose version >/dev/null 2>&1; then
    echo "[stack_up] ERROR: docker compose (v2) no disponible." >&2
    exit 1
fi

if [[ ! -f "$ENV_FILE" ]]; then
    echo "[stack_up] ERROR: falta $ENV_FILE" >&2
    echo "            Corre: cp .env.example .env" >&2
    exit 1
fi

if [[ ! -f "$COMPOSE_FILE" ]]; then
    echo "[stack_up] ERROR: falta $COMPOSE_FILE" >&2
    exit 1
fi

# ---- Cargar variables del .env ---------------------------------------------
# shellcheck disable=SC1090
set -a; source "$ENV_FILE"; set +a

# ---- Construir comando docker compose --------------------------------------
DC=(docker compose --project-directory "$PROJECT_DIR" -f "$COMPOSE_FILE")

# ---- Determinar servicios a levantar ---------------------------------------
SERVICES=(lb app-1 app-2 assets)
$WITH_SCALE3 && SERVICES+=(app-3)
$WITH_CACHE  && SERVICES+=(redis-primary redis-replica sentinel-1 sentinel-2 sentinel-3)
$WITH_DB     && SERVICES+=(mysql-primary mysql-replica)

# Profiles (para que compose incluya los servicios bajo profile si aplica)
PROFILES=()
$WITH_SCALE3 && PROFILES+=(--profile scale-3)
$WITH_CACHE  && PROFILES+=(--profile cache)
$WITH_DB     && PROFILES+=(--profile db)

echo "[stack_up] Project dir: $PROJECT_DIR"
echo "[stack_up] Servicios a levantar: ${SERVICES[*]}"

# ---- Build (solo rebuilda lo que cambió gracias al cache de Docker) --------
echo "[stack_up] Build de imágenes..."
"${DC[@]}" "${PROFILES[@]}" build "${SERVICES[@]}" 2>&1 | grep -v "^#" | tail -5 || true

# ---- Up --------------------------------------------------------------------
echo "[stack_up] docker compose up -d..."
"${DC[@]}" "${PROFILES[@]}" up -d "${SERVICES[@]}"

# ---- Espera al LB ----------------------------------------------------------
LB_PORT="${LB_PORT:-8080}"
echo -n "[stack_up] Esperando a que el LB responda en :${LB_PORT}... "
for i in {1..20}; do
    if curl -sf "http://localhost:${LB_PORT}/lb-health" >/dev/null 2>&1; then
        echo "OK (${i}s)"
        break
    fi
    sleep 1
    if [[ $i -eq 20 ]]; then
        echo "TIMEOUT"
        echo "[stack_up] El LB no respondió en 20s. Revisa: docker logs lb" >&2
        exit 1
    fi
done

# ---- Estado final ----------------------------------------------------------
echo ""
echo "[stack_up] Estado del stack:"
"${DC[@]}" ps

echo ""
echo "[stack_up] Listo. Prueba con:"
echo "  curl http://localhost:${LB_PORT}/"
echo "  curl http://localhost:${ASSETS_PORT:-8081}/"
