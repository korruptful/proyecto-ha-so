#!/usr/bin/env bash
# =============================================================================
# sondeo.sh · Sondea continuamente el LB y mide disponibilidad + MTTR
# -----------------------------------------------------------------------------
# Responsable: Jose Luis (coordinador)
#
# Este script es el que te da la evidencia de "0 errores de cliente"
# durante los failover (sección 5.4 del enunciado).
#
# Corre en paralelo con falla.sh:
#   Terminal 1: ./scripts/sondeo.sh
#   Terminal 2: ./scripts/falla.sh app-1   (inyecta el fallo)
#   Terminal 1: Ctrl+C                     (cuando termines, imprime resumen)
#
# Flags:
#   -u URL        URL a sondear (default http://localhost:${LB_PORT}/lb-health)
#   -i INTERVAL   intervalo entre sondeos en ms (default 200)
#   -n NAME       nombre del run (default timestamp)
#   -h            ayuda
#
# Salida:
#   mediciones/sondeo_<nombre>.csv con timestamp,status,latency_ms
#   Al salir (Ctrl+C): resumen con totales, errores y MTTR aproximado.
# =============================================================================

set -uo pipefail       # SIN -e: queremos que curl que falle no mate el loop

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
ENV_FILE="$PROJECT_DIR/.env"

[[ -f "$ENV_FILE" ]] && { set -a; source "$ENV_FILE"; set +a; }

# Defaults
LB_PORT="${LB_PORT:-8080}"
URL="http://localhost:${LB_PORT}/lb-health"
INTERVAL_MS=200
RUN_NAME=""

usage() {
    sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

while getopts "u:i:n:h" opt; do
    case "$opt" in
        u) URL="$OPTARG" ;;
        i) INTERVAL_MS="$OPTARG" ;;
        n) RUN_NAME="$OPTARG" ;;
        h) usage 0 ;;
        *) usage 1 ;;
    esac
done

TS=$(date +%Y%m%d_%H%M%S)
[[ -z "$RUN_NAME" ]] && RUN_NAME="$TS"

OUT_DIR="$PROJECT_DIR/mediciones"
mkdir -p "$OUT_DIR"
OUT_CSV="$OUT_DIR/sondeo_${RUN_NAME}.csv"

# ---- Estado del sondeo -----------------------------------------------------
TOTAL=0
OK_2XX=0
ERR_4XX=0
ERR_5XX=0
ERR_CONN=0
FIRST_ERROR_EPOCH=""
LAST_ERROR_EPOCH=""

# ---- Trap para imprimir resumen al terminar --------------------------------
summary() {
    echo ""
    echo ""
    echo "===================== RESUMEN DEL SONDEO ====================="
    echo "URL sondeada:       $URL"
    echo "Intervalo:          ${INTERVAL_MS} ms"
    echo "Total peticiones:   $TOTAL"
    echo "  2xx (éxito):      $OK_2XX"
    echo "  4xx (client err): $ERR_4XX"
    echo "  5xx (server err): $ERR_5XX"
    echo "  Conexión falló:   $ERR_CONN"

    if [[ $TOTAL -gt 0 ]]; then
        local total_errors=$((ERR_4XX + ERR_5XX + ERR_CONN))
        local avail=$(awk -v ok="$OK_2XX" -v tot="$TOTAL" 'BEGIN {printf "%.3f", (ok/tot)*100}')
        echo "  Disponibilidad:   ${avail}%  (meta HA: 100%)"

        if [[ -n "$FIRST_ERROR_EPOCH" && -n "$LAST_ERROR_EPOCH" ]]; then
            local mttr=$((LAST_ERROR_EPOCH - FIRST_ERROR_EPOCH))
            echo "  Ventana de errores (MTTR aprox): ${mttr}s"
            echo "    primer error: $(date -d "@$FIRST_ERROR_EPOCH" '+%H:%M:%S')"
            echo "    último error: $(date -d "@$LAST_ERROR_EPOCH" '+%H:%M:%S')"
        else
            echo "  Sin errores detectados. MTTR = 0 ✓"
        fi
    fi

    echo "=============================================================="
    echo "CSV detallado:      $OUT_CSV"
    exit 0
}

trap summary INT TERM

# ---- Inicio del loop -------------------------------------------------------
echo "timestamp,status,latency_ms" > "$OUT_CSV"

echo "[sondeo] URL:       $URL"
echo "[sondeo] Intervalo: ${INTERVAL_MS} ms"
echo "[sondeo] CSV:       $OUT_CSV"
echo "[sondeo] Ctrl+C para terminar y ver el resumen."
echo ""

# Convertir intervalo a segundos (bash sleep acepta decimales)
SLEEP_SEC=$(awk -v ms="$INTERVAL_MS" 'BEGIN {printf "%.3f", ms/1000}')

while true; do
    EPOCH=$(date +%s)
    # curl silencioso: salida con status y latencia en ms
    RESULT=$(curl -o /dev/null -s -w "%{http_code},%{time_total}" \
                  --max-time 10 "$URL" 2>/dev/null || echo "000,0")

    STATUS="${RESULT%,*}"
    LATENCY_S="${RESULT#*,}"
    LATENCY_MS=$(awk -v s="$LATENCY_S" 'BEGIN {printf "%.1f", s*1000}')

    echo "${EPOCH},${STATUS},${LATENCY_MS}" >> "$OUT_CSV"
    TOTAL=$((TOTAL + 1))

    case "$STATUS" in
        2??)  OK_2XX=$((OK_2XX + 1)) ;;
        4??)  ERR_4XX=$((ERR_4XX + 1))
              [[ -z "$FIRST_ERROR_EPOCH" ]] && FIRST_ERROR_EPOCH=$EPOCH
              LAST_ERROR_EPOCH=$EPOCH ;;
        5??)  ERR_5XX=$((ERR_5XX + 1))
              [[ -z "$FIRST_ERROR_EPOCH" ]] && FIRST_ERROR_EPOCH=$EPOCH
              LAST_ERROR_EPOCH=$EPOCH ;;
        000|*) ERR_CONN=$((ERR_CONN + 1))
              [[ -z "$FIRST_ERROR_EPOCH" ]] && FIRST_ERROR_EPOCH=$EPOCH
              LAST_ERROR_EPOCH=$EPOCH ;;
    esac

    # Imprimir cada 20 peticiones un contador en vivo
    if (( TOTAL % 20 == 0 )); then
        printf "\r[sondeo] n=%d  2xx=%d  4xx=%d  5xx=%d  conn=%d  " \
               "$TOTAL" "$OK_2XX" "$ERR_4XX" "$ERR_5XX" "$ERR_CONN"
    fi

    sleep "$SLEEP_SEC"
done
