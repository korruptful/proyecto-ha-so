#!/usr/bin/env bash
# =============================================================================
# falla.sh · Inyecta fallos en el stack para probar alta disponibilidad
# -----------------------------------------------------------------------------
# Responsables:
#   - fallos de app      → Jose Luis  (implementado)
#   - fallos de Redis    → Edward     (TODO)
#   - fallos de BD       → Abdullah   (TODO)
#
# Uso:
#   ./scripts/falla.sh app-1              # tumba app-1 por 15s y lo revive
#   ./scripts/falla.sh app-2 -d 30        # tumba app-2 por 30s y lo revive
#   ./scripts/falla.sh redis-primary      # (TODO Edward)
#   ./scripts/falla.sh mysql-primary      # (TODO Abdullah)
#
# Diseño:
#   Usa 'docker stop -t 0' en vez de 'docker kill' para evitar que la política
#   restart: unless-stopped reinicie el contenedor automáticamente. Luego hace
#   'docker start' explícito tras el DOWN_DURATION. Esto da control preciso
#   del timing del fallo para medir MTTR.
#
# Para la prueba completa, correr en paralelo:
#   Terminal 1: ./scripts/sondeo.sh -n failover_<servicio>
#   Terminal 2: ./scripts/falla.sh <servicio>
#   Terminal 1: Ctrl+C tras ~45 s para ver el resumen con MTTR
# =============================================================================

set -euo pipefail

TARGET="${1:-}"
if [[ -z "$TARGET" ]]; then
    echo "Uso: $0 <contenedor> [-d SECS]" >&2
    echo "Contenedores soportados: app-1, app-2, app-3, redis-primary, mysql-primary" >&2
    exit 1
fi
shift

DOWN_DURATION=15
while getopts "d:" opt; do
    case "$opt" in
        d) DOWN_DURATION="$OPTARG" ;;
        *) echo "Opción desconocida: -$opt" >&2; exit 1 ;;
    esac
done

# Verificar que el contenedor existe y está corriendo
if ! docker ps --format '{{.Names}}' | grep -q "^${TARGET}\$"; then
    echo "[falla] ERROR: el contenedor '$TARGET' no está corriendo" >&2
    echo "[falla] Contenedores activos:" >&2
    docker ps --format '  - {{.Names}}' >&2
    exit 1
fi

case "$TARGET" in

    # =========================================================================
    # Caso: réplica de la app (Jose Luis — Módulo HA 5.4.1)
    # =========================================================================
    app-1|app-2|app-3)

        T0_EPOCH=$(date +%s)
        T0_HUMAN=$(date '+%H:%M:%S')
        echo "[falla] ================================================"
        echo "[falla] t0=$T0_HUMAN - tumbando $TARGET (docker stop -t 0)"
        echo "[falla] ================================================"
        docker stop -t 0 "$TARGET" >/dev/null

        echo "[falla] $TARGET caído. El LB debería retirar la réplica del pool"
        echo "[falla]   tras 2 fallos (max_fails=2 fail_timeout=10s)."
        echo "[falla] Esperando ${DOWN_DURATION}s antes de reiniciarlo..."
        sleep "$DOWN_DURATION"

        T1_EPOCH=$(date +%s)
        T1_HUMAN=$(date '+%H:%M:%S')
        echo ""
        echo "[falla] t1=$T1_HUMAN - reiniciando $TARGET (docker start)"
        docker start "$TARGET" >/dev/null

        # Esperar que esté listo y responda (bypass del LB en su puerto propio)
        case "$TARGET" in
            app-1) PORT=3001 ;;
            app-2) PORT=3002 ;;
            app-3) PORT=3003 ;;
        esac

        echo "[falla] Esperando a que $TARGET responda en puerto $PORT..."
        for i in {1..15}; do
            if curl -sf "http://localhost:${PORT}/health" >/dev/null 2>&1; then
                T2_EPOCH=$(date +%s)
                T2_HUMAN=$(date '+%H:%M:%S')
                echo "[falla] t2=$T2_HUMAN - $TARGET respondiendo (${i}s)"
                break
            fi
            sleep 1
            if [[ $i -eq 15 ]]; then
                echo "[falla] WARN: $TARGET no respondió en 15 s tras reiniciar"
                T2_EPOCH=$T1_EPOCH
                T2_HUMAN="no verificado"
            fi
        done

        DOWN=$((T1_EPOCH - T0_EPOCH))
        TOTAL=$((T2_EPOCH - T0_EPOCH))

        echo ""
        echo "===================== RESUMEN DEL FALLO ====================="
        echo "Objetivo:              $TARGET"
        echo "Caída (t0):            $T0_HUMAN"
        echo "Reiniciado (t1):       $T1_HUMAN   (+${DOWN}s)"
        echo "Respondiendo (t2):     $T2_HUMAN   (+${TOTAL}s)"
        echo "============================================================="
        echo "MTTR del lado del cliente: revisar el resumen de sondeo.sh"
        echo "(idealmente 0 s por proxy_next_upstream del LB)"
        ;;

    # =========================================================================
    # Caso: Redis primario (TODO — Edward, Módulo HA 5.4.2)
    # =========================================================================
    redis-primary|redis-replica)
        echo "[falla] TODO (Edward): implementar failover de Redis"
        echo "        Pasos sugeridos:"
        echo "          1. docker stop -t 0 $TARGET"
        echo "          2. esperar a que uno de los Sentinels detecte la caída"
        echo "             (down-after-milliseconds, por defecto 5s)"
        echo "          3. esperar la promoción (SENTINEL failover mymaster)"
        echo "          4. verificar con SENTINEL get-master-addr-by-name mymaster"
        echo "          5. docker start $TARGET (reincorporación como replica)"
        exit 1
        ;;

    # =========================================================================
    # Caso: MySQL primario (TODO — Abdullah, Módulo HA 5.4.3)
    # =========================================================================
    mysql-primary|mysql-replica)
        echo "[falla] TODO (Abdullah): implementar failover de MySQL"
        echo "        Pasos sugeridos:"
        echo "          1. docker stop -t 0 $TARGET"
        echo "          2. en mysql-replica: STOP REPLICA; RESET REPLICA ALL;"
        echo "                                SET GLOBAL read_only=0;"
        echo "          3. verificar con SHOW REPLICA STATUS\\G"
        echo "          4. docker start $TARGET (reincorporación como nueva replica)"
        exit 1
        ;;

    *)
        echo "[falla] Objetivo desconocido: $TARGET" >&2
        echo "[falla] Soportados: app-1, app-2, app-3, redis-primary, redis-replica, mysql-primary, mysql-replica" >&2
        exit 1
        ;;
esac
