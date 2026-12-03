#!/usr/bin/env bash
# =============================================================================
# load.sh · Genera carga HTTP contra el LB y guarda métricas
# -----------------------------------------------------------------------------
# Responsable: Jose Luis (coordinador)
#
# Usa `hey` (herramienta Go para benchmark HTTP). Si no está instalada:
#   # Opción A - via apt (Ubuntu 24.04):
#   sudo apt install hey
#   # Opción B - via Go (si no está en apt):
#   go install github.com/rakyll/hey@latest
#   # Opción C - via snap:
#   sudo snap install hey
#
# Alternativa: wrk (más capacidad, sintaxis distinta).
#
# Uso:
#   ./scripts/load.sh                       # defaults: 60s, 50 conexiones
#   ./scripts/load.sh -d 120 -c 100         # 120 segundos, 100 conexiones
#   ./scripts/load.sh -q 500                # cap de 500 QPS
#   ./scripts/load.sh -e /cache-test        # endpoint distinto (ej. tocar Redis)
#   ./scripts/load.sh -n run_baseline       # nombre del run (para el CSV y log)
#
# IMPORTANTE: el enunciado exige ≥3 repeticiones por cada escenario.
# Corre este script 3 veces seguidas para cada combinación y después se
# promedia + se reporta el p99 en el informe.
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$PROJECT_DIR/.env"

[[ -f "$ENV_FILE" ]] && { set -a; source "$ENV_FILE"; set +a; }

# Defaults
DURATION=60
CONNS=50
QPS=""
ENDPOINT="/"
RUN_NAME=""
HOST="localhost"
PORT="${LB_PORT:-8080}"

usage() {
    sed -n '2,27p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

while getopts "d:c:q:e:n:p:h" opt; do
    case "$opt" in
        d) DURATION="$OPTARG" ;;
        c) CONNS="$OPTARG" ;;
        q) QPS="$OPTARG" ;;
        e) ENDPOINT="$OPTARG" ;;
        n) RUN_NAME="$OPTARG" ;;
        p) PORT="$OPTARG" ;;
        h) usage 0 ;;
        *) usage 1 ;;
    esac
done

# Verificar hey
if ! command -v hey >/dev/null 2>&1; then
    echo "[load] ERROR: 'hey' no está instalado." >&2
    echo "        Instalación rápida en Ubuntu:" >&2
    echo "          sudo apt update && sudo apt install -y hey" >&2
    echo "        O desde Go:" >&2
    echo "          go install github.com/rakyll/hey@latest" >&2
    exit 1
fi

# Timestamp + nombre
TS=$(date +%Y%m%d_%H%M%S)
[[ -z "$RUN_NAME" ]] && RUN_NAME="run_${TS}"

OUT_DIR="$PROJECT_DIR/mediciones"
mkdir -p "$OUT_DIR"
OUT_FILE="$OUT_DIR/${RUN_NAME}.txt"

URL="http://${HOST}:${PORT}${ENDPOINT}"

# Construir flags de hey
HEY_FLAGS=(-z "${DURATION}s" -c "$CONNS")
[[ -n "$QPS" ]] && HEY_FLAGS+=(-q "$QPS")

echo "[load] =========================================="
echo "[load] URL:      $URL"
echo "[load] Duración: ${DURATION}s"
echo "[load] Conexiones: $CONNS"
[[ -n "$QPS" ]] && echo "[load] QPS cap:  $QPS"
echo "[load] Salida:   $OUT_FILE"
echo "[load] =========================================="
echo ""

# Ejecutar y guardar salida completa
hey "${HEY_FLAGS[@]}" "$URL" | tee "$OUT_FILE"

echo ""
echo "[load] Run completo. Métricas guardadas en:"
echo "       $OUT_FILE"
echo ""
echo "[load] Para recordar: el enunciado pide >=3 repeticiones por escenario."
echo '       Sugerencia: ./scripts/load.sh -n baseline_rep1  (y rep2, rep3)'
