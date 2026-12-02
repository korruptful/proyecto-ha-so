#!/usr/bin/env bash
# =============================================================================
# load.sh · Genera carga contra el LB y recoge métricas
# -----------------------------------------------------------------------------
# Responsable: Jose Luis (coordinador; Edward y Abdullah lo reutilizan)
#
# Flags:
#   -d SECS      duración (default 60)
#   -c CONNS     conexiones concurrentes (default 50)
#   -q QPS       QPS objetivo (default sin límite)
#   -o FILE      archivo de salida (default mediciones/run_<timestamp>.txt)
#
# Herramientas:
#   - hey  (https://github.com/rakyll/hey)        — HTTP
#   - wrk  (apt install wrk)                      — HTTP (alternativa)
#   - redis-benchmark (incluido en redis-tools)   — stress de Redis
#
# Siempre correr ≥3 veces (el enunciado exige ≥3 repeticiones con p99).
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
set -a; source "$PROJECT_DIR/.env"; set +a

DURATION=60
CONNS=50
QPS=""
OUT=""

while getopts "d:c:q:o:" opt; do
    case "$opt" in
        d) DURATION="$OPTARG" ;;
        c) CONNS="$OPTARG" ;;
        q) QPS="-q $OPTARG" ;;
        o) OUT="$OPTARG" ;;
    esac
done

[[ -z "$OUT" ]] && OUT="$PROJECT_DIR/mediciones/run_$(date +%Y%m%d_%H%M%S).txt"

echo "[load] TODO — implementar (hey -z ${DURATION}s -c $CONNS $QPS http://localhost:${LB_PORT}/)"
echo "[load] Salida: $OUT"
