#!/usr/bin/env bash
# =============================================================================
# sondeo.sh · Sondea continuamente el LB y registra errores
# -----------------------------------------------------------------------------
# Responsable: Jose Luis (coordinador)
#
# Corre en segundo plano mientras falla.sh inyecta fallos. Si el failover
# funciona, este sondeo debe terminar con 0 errores HTTP 5xx.
#
# Flags:
#   -u URL       URL a sondear (default http://localhost:${LB_PORT}/health)
#   -i INTERVAL  intervalo entre sondeos en ms (default 100)
#   -o FILE      archivo CSV de salida (timestamp,status,ms)
#
# Al salir (Ctrl+C) imprime un resumen: total, 2xx, 4xx, 5xx, timeouts, MTTR
# aproximado si hubo una ventana de error.
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
set -a; source "$PROJECT_DIR/.env"; set +a

URL="http://localhost:${LB_PORT:-8080}/health"
INTERVAL_MS=100
OUT="$PROJECT_DIR/mediciones/sondeo_$(date +%Y%m%d_%H%M%S).csv"

while getopts "u:i:o:" opt; do
    case "$opt" in
        u) URL="$OPTARG" ;;
        i) INTERVAL_MS="$OPTARG" ;;
        o) OUT="$OPTARG" ;;
    esac
done

# TODO: loop con curl -w, registrar status y latencia, resumen al salir (trap EXIT).
echo "[sondeo] TODO — implementar loop contra $URL cada ${INTERVAL_MS}ms → $OUT"
