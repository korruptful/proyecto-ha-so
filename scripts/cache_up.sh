#!/usr/bin/env bash
# =============================================================================
# cache_up.sh · Levanta Redis HA (primario → réplica + 3 Sentinels)
# -----------------------------------------------------------------------------
# Responsable: Edward Liu (Módulo II)
#
# Uso:
#   ./scripts/cache_up.sh            # levanta y verifica la topología
#   ./scripts/cache_up.sh --help
#
# Pasos:
#   1. Levantar redis-primary con --io-threads ${REDIS_IO_THREADS},
#      --requirepass ${REDIS_PASSWORD}.
#   2. Esperar a que primary esté READY (redis-cli PING).
#   3. Levantar redis-replica con replicaof redis-primary 6379.
#   4. Verificar que la réplica esté SYNCED (INFO replication).
#   5. Levantar sentinel-1, sentinel-2, sentinel-3 (quorum ${SENTINEL_QUORUM}).
#   6. Verificar que los Sentinels se vean entre sí.
#   7. Reportar topología.
#
# Idempotente: si ya hubo un failover (redis-replica es el primario actual),
# los pasos 4 y 6 validan la topología vigente sin asumir quién es primario.
#
# Evidencia que debe producir (Módulo II):
#   - ps -L del contenedor redis-primary (hilos io-threads y bio_*).
#   - cpu.stat y memory.current de redis-primary (de /sys/fs/cgroup/...).
#   - Prueba de promoción: tumbar redis-primary y verificar que la réplica
#     sube en < 10 s (SENTINEL failover).
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMPOSE_FILE="$PROJECT_DIR/compose/docker-compose.yml"
ENV_FILE="$PROJECT_DIR/.env"

usage() {
    sed -n '2,29p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

case "${1:-}" in
    -h|--help) usage 0 ;;
    "") ;;
    *) echo "[cache_up] Opción desconocida: $1" >&2; usage 1 ;;
esac

# ---- Validaciones pre-vuelo ------------------------------------------------
command -v docker >/dev/null 2>&1 || { echo "[cache_up] ERROR: docker no está en el PATH." >&2; exit 1; }
docker compose version >/dev/null 2>&1 || { echo "[cache_up] ERROR: docker compose (v2) no disponible." >&2; exit 1; }
if [[ ! -f "$ENV_FILE" ]]; then
    echo "[cache_up] ERROR: falta $ENV_FILE  (corre: cp .env.example .env)" >&2
    exit 1
fi
for f in primary replica sentinel-1 sentinel-2 sentinel-3; do
    [[ -f "$PROJECT_DIR/config/redis/$f.conf" ]] || { echo "[cache_up] ERROR: falta config/redis/$f.conf" >&2; exit 1; }
done

# shellcheck disable=SC1090
set -a; source "$ENV_FILE"; set +a
MASTER_NAME="${REDIS_MASTER_NAME:-mymaster}"
QUORUM="${SENTINEL_QUORUM:-2}"
TIMEOUT=30   # segundos máximos de espera por cada paso

DC=(docker compose --project-directory "$PROJECT_DIR" -f "$COMPOSE_FILE" --profile cache)
SENTINELS=(sentinel-1 sentinel-2 sentinel-3)

# redis-cli dentro de los contenedores (REDISCLI_AUTH ya viene del compose
# en los nodos Redis; los Sentinels no tienen password propio).
rcli() { docker exec "$1" redis-cli "${@:2}" 2>/dev/null | tr -d '\r'; }
scli() { docker exec "$1" redis-cli -p 26379 "${@:2}" 2>/dev/null | tr -d '\r'; }
info_field() { rcli "$1" INFO replication | awk -F: -v k="$2" '$1==k {print $2}'; }

# wait_for "descripción" comando...  → reintenta cada 1 s hasta TIMEOUT
wait_for() {
    local desc="$1"; shift
    local t0=$SECONDS
    printf "[cache_up]   esperando %s... " "$desc"
    until "$@"; do
        if (( SECONDS - t0 >= TIMEOUT )); then
            echo "TIMEOUT (${TIMEOUT}s)"
            return 1
        fi
        sleep 1
    done
    echo "OK ($((SECONDS - t0))s)"
}

# ---- Condiciones de READY ---------------------------------------------------
is_pong()      { [[ "$(rcli "$1" PING)" == "PONG" ]]; }
sentinel_pong() { [[ "$(scli "$1" PING)" == "PONG" ]]; }

# La replicación está sana si uno de los dos nodos es master con >=1 réplica
# y el otro es slave con master_link_status:up (sirve antes y después de un failover).
replication_ok() {
    local n role
    for n in redis-primary redis-replica; do
        role=$(info_field "$n" role)
        if [[ "$role" == "slave" && "$(info_field "$n" master_link_status)" != "up" ]]; then
            return 1
        fi
        if [[ "$role" == "master" && "$(info_field "$n" connected_slaves)" -lt 1 ]]; then
            return 1
        fi
        [[ -n "$role" ]] || return 1
    done
}

# Cada Sentinel debe ver a los otros 2 y a 1 réplica del master vigilado.
sentinel_field() {
    scli "$1" SENTINEL master "$MASTER_NAME" | awk -v k="$2" 'prev==k {print; exit} {prev=$0}'
}
sentinels_meshed() {
    local s
    for s in "${SENTINELS[@]}"; do
        [[ "$(sentinel_field "$s" num-other-sentinels)" == "2" ]] || return 1
        [[ "$(sentinel_field "$s" num-slaves)" -ge 1 ]] 2>/dev/null || return 1
    done
}

echo "[cache_up] Project dir: $PROJECT_DIR"
echo "[cache_up] Master: $MASTER_NAME · quorum $QUORUM de ${#SENTINELS[@]} · io-threads ${REDIS_IO_THREADS:-2}"

# ---- 1-2. Primario ----------------------------------------------------------
echo "[cache_up] [1/7] docker compose up -d redis-primary"
"${DC[@]}" up -d redis-primary
echo "[cache_up] [2/7] redis-primary READY"
wait_for "PONG de redis-primary" is_pong redis-primary

# ---- 3-4. Réplica -----------------------------------------------------------
echo "[cache_up] [3/7] docker compose up -d redis-replica"
"${DC[@]}" up -d redis-replica
wait_for "PONG de redis-replica" is_pong redis-replica
echo "[cache_up] [4/7] replicación SYNCED"
wait_for "master_link_status:up" replication_ok

# ---- 5-6. Sentinels ---------------------------------------------------------
echo "[cache_up] [5/7] docker compose up -d ${SENTINELS[*]}"
"${DC[@]}" up -d "${SENTINELS[@]}"
for s in "${SENTINELS[@]}"; do
    wait_for "PONG de $s" sentinel_pong "$s"
done
echo "[cache_up] [6/7] descubrimiento mutuo de Sentinels"
wait_for "3 Sentinels + réplica visibles" sentinels_meshed

# ---- 7. Topología -----------------------------------------------------------
echo "[cache_up] [7/7] Topología"
echo ""
MASTER_ADDR=$(scli sentinel-1 SENTINEL get-master-addr-by-name "$MASTER_NAME" | paste -sd: -)
echo "  Primario según Sentinel: $MASTER_ADDR"
for n in redis-primary redis-replica; do
    printf "  %-14s role=%-6s link=%s\n" "$n" "$(info_field "$n" role)" \
        "$(info_field "$n" master_link_status || true)"
done
echo ""
echo "  SENTINEL masters (sentinel-1):"
scli sentinel-1 SENTINEL masters | paste - - | \
    grep -E "^(name|ip|port|flags|num-slaves|num-other-sentinels|quorum|down-after-milliseconds|failover-timeout)\s" | \
    sed 's/^/    /'
echo ""
"${DC[@]}" ps redis-primary redis-replica "${SENTINELS[@]}"
echo ""
echo "[cache_up] Listo. Prueba de failover:"
echo "  Terminal 1: ./scripts/sondeo.sh -u http://localhost:${LB_PORT:-8080}/cache-test -n failover_redis"
echo "  Terminal 2: ./scripts/falla.sh redis-primary"
