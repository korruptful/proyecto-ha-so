#!/usr/bin/env bash
# =============================================================================
# falla.sh · Inyecta fallos en el stack para probar alta disponibilidad
# -----------------------------------------------------------------------------
# Responsables:
#   - fallos de app      → Jose Luis  (implementado)
#   - fallos de Redis    → Edward     (implementado)
#   - fallos de BD       → Abdullah   (implementado)
#
# Uso:
#   ./scripts/falla.sh app-1              # tumba app-1 por 15s y lo revive
#   ./scripts/falla.sh app-2 -d 30        # tumba app-2 por 30s y lo revive
#   ./scripts/falla.sh redis-primary      # tumba el primario Redis y mide la promoción
#   ./scripts/falla.sh mysql-primary      # tumba el primario MySQL, promueve la réplica y mide pérdida de datos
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
    # Caso: Redis (Edward — Módulo HA 5.4.2)
    # -------------------------------------------------------------------------
    # Si el objetivo es el primario ACTUAL (según Sentinel), mide el tiempo de
    # promoción de la réplica. Si es una réplica, solo mide su resincronización.
    # Tras DOWN_DURATION lo reinicia y verifica que se reincorpore como réplica
    # (Sentinel lo reconvierte: +convert-to-slave).
    # =========================================================================
    redis-primary|redis-replica)

        MASTER_NAME="${REDIS_MASTER_NAME:-mymaster}"
        PROMO_TIMEOUT=30
        now_ms() { date +%s%3N; }
        master_host() {
            docker exec sentinel-1 redis-cli -p 26379 \
                SENTINEL get-master-addr-by-name "$MASTER_NAME" 2>/dev/null | head -1 | tr -d '\r'
        }
        repl_field() {
            docker exec "$1" redis-cli INFO replication 2>/dev/null | tr -d '\r' | \
                awk -F: -v k="$2" '$1==k {print $2}'
        }

        if ! docker ps --format '{{.Names}}' | grep -q '^sentinel-1$'; then
            echo "[falla] ERROR: sentinel-1 no está corriendo (corre ./scripts/cache_up.sh)" >&2
            exit 1
        fi

        MASTER_BEFORE=$(master_host)
        IS_MASTER=false
        [[ "$MASTER_BEFORE" == "$TARGET" ]] && IS_MASTER=true

        echo "[falla] Primario actual según Sentinel: $MASTER_BEFORE"
        $IS_MASTER || echo "[falla] $TARGET es réplica: no se espera promoción."

        T0_MS=$(now_ms)
        T0_HUMAN=$(date '+%H:%M:%S.%3N')
        T0_ISO=$(date -u '+%Y-%m-%dT%H:%M:%SZ')
        echo "[falla] ================================================"
        echo "[falla] t0=$T0_HUMAN - congelando $TARGET (docker pause)"
        echo "[falla] ================================================"
        # Usamos 'docker pause' en vez de 'docker stop' a propósito: Sentinel
        # monitorea por nombre DNS (resolve-hostnames yes). Un 'docker stop'
        # saca al contenedor del DNS interno de Docker y Sentinel ya no puede
        # resolver 'redis-primary' ("Failed to resolve hostname"), así que no
        # lo marca caído y NO hay failover. 'docker pause' congela el proceso
        # (deja de responder PING → +sdown → +odown → promoción) pero mantiene
        # al contenedor en el DNS. Simula un primario colgado, un fallo realista.
        docker pause "$TARGET" >/dev/null

        PROMO_MS=""
        MASTER_AFTER="$MASTER_BEFORE"
        if $IS_MASTER; then
            echo "[falla] Esperando promoción (down-after 1.5s + elección de líder)..."
            while (( $(now_ms) - T0_MS < PROMO_TIMEOUT * 1000 )); do
                MASTER_AFTER=$(master_host)
                if [[ -n "$MASTER_AFTER" && "$MASTER_AFTER" != "$TARGET" ]]; then
                    PROMO_MS=$(( $(now_ms) - T0_MS ))
                    break
                fi
                sleep 0.2
            done
            if [[ -z "$PROMO_MS" ]]; then
                echo "[falla] ERROR: no hubo promoción en ${PROMO_TIMEOUT}s" >&2
            else
                echo "[falla] t_promo=+${PROMO_MS} ms - nuevo primario: $MASTER_AFTER (role=$(repl_field "$MASTER_AFTER" role))"
            fi
            echo ""
            echo "[falla] Eventos de los Sentinels desde t0:"
            for s in sentinel-1 sentinel-2 sentinel-3; do
                # '|| true': si grep no encuentra eventos devuelve 1 y, con
                # 'set -e', eso abortaría el script antes de reiniciar Redis.
                docker logs --since "$T0_ISO" "$s" 2>&1 | \
                    grep -E '\+sdown|\+odown|\+vote-for-leader|\+elected-leader|\+promoted-slave|\+switch-master' | \
                    sed "s/^/  [$s] /" || true
            done
            echo ""
        fi

        ELAPSED=$(( ( $(now_ms) - T0_MS ) / 1000 ))
        REMAIN=$(( DOWN_DURATION - ELAPSED ))
        if (( REMAIN > 0 )); then
            echo "[falla] Esperando ${REMAIN}s más (DOWN_DURATION=${DOWN_DURATION}s)..."
            sleep "$REMAIN"
        fi

        T1_MS=$(now_ms)
        T1_HUMAN=$(date '+%H:%M:%S.%3N')
        echo "[falla] t1=$T1_HUMAN - descongelando $TARGET (docker unpause)"
        docker unpause "$TARGET" >/dev/null

        echo "[falla] Esperando a que $TARGET se reincorpore como réplica..."
        T2_MS=""
        for i in $(seq 1 30); do
            if [[ "$(repl_field "$TARGET" role)" == "slave" && \
                  "$(repl_field "$TARGET" master_link_status)" == "up" ]]; then
                T2_MS=$(now_ms)
                break
            fi
            sleep 1
        done
        T2_HUMAN=$([[ -n "$T2_MS" ]] && date -d "@$((T2_MS / 1000))" '+%H:%M:%S' || echo "no verificado")

        if [[ -n "$PROMO_MS" ]]; then
            PROMO_S=$(awk -v ms="$PROMO_MS" 'BEGIN {printf "%.2f", ms/1000}')
            if (( PROMO_MS < 10000 )); then META="CUMPLE (< 10 s)"; else META="NO CUMPLE (>= 10 s)"; fi
        fi

        echo ""
        echo "===================== RESUMEN DEL FALLO ====================="
        echo "Objetivo:              $TARGET"
        echo "Primario antes:        $MASTER_BEFORE"
        echo "Primario después:      $(master_host)"
        echo "Caída (t0):            $T0_HUMAN"
        if $IS_MASTER; then
            echo "Promoción:             ${PROMO_S:-no ocurrió} s   ${META:-}"
        fi
        echo "Reiniciado (t1):       $T1_HUMAN   (+$(( (T1_MS - T0_MS) / 1000 ))s)"
        if [[ -n "$T2_MS" ]]; then
            echo "Reincorporado (t2):    $T2_HUMAN   (+$(( (T2_MS - T0_MS) / 1000 ))s, role=slave, link=up)"
        else
            echo "Reincorporado (t2):    no verificado en 30 s"
        fi
        echo "============================================================="
        echo "Errores de cliente: revisar el resumen de sondeo.sh (-u .../cache-test)"
        [[ -n "$PROMO_MS" || "$IS_MASTER" == false ]] || exit 1
        ;;

    # =========================================================================
    # Caso: MySQL primario (Abdullah — Módulo HA 5.4.3)
    # =========================================================================
    mysql-primary)
        PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
        # shellcheck disable=SC1091
        set -a; source "$PROJECT_DIR/.env"; set +a

        REPLICA="mysql-replica"
        DB="${MYSQL_DATABASE:-app}"
        # Reloj MONOTÓNICO (/proc/uptime): 'date' puede saltar si WSL2 resincroniza
        # el reloj con Windows a mitad de la prueba y dar tiempos negativos.
        now_ms() { awk '{printf "%d", $1*1000}' /proc/uptime; }
        # mysql dentro de un contenedor (MYSQL_PWD evita el aviso de clave en CLI)
        msql() { local c="$1"; shift; docker exec -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" "$c" mysql -uroot -h127.0.0.1 "$@"; }
        repl_field() { msql "$REPLICA" -e "SHOW REPLICA STATUS\G" 2>/dev/null | awk -v k="$1:" '$1==k {print $2; exit}'; }

        echo "[falla] Verificando que la replicación está sana..."
        if [[ "$(repl_field Replica_IO_Running)" != "Yes" || "$(repl_field Replica_SQL_Running)" != "Yes" ]]; then
            echo "[falla] ERROR: la replicación no está funcionando (corre ./scripts/db_up.sh)." >&2
            exit 1
        fi

        # Tabla para medir pérdida de datos: un escritor inserta filas en el
        # primario y anota el último id CONFIRMADO (ack). Tras el failover se
        # compara con el máximo id presente en la réplica promovida.
        msql mysql-primary "$DB" -e "CREATE TABLE IF NOT EXISTS failover_writes (
            id BIGINT AUTO_INCREMENT PRIMARY KEY,
            ts TIMESTAMP(3) DEFAULT CURRENT_TIMESTAMP(3)
        );"
        for _ in $(seq 1 30); do
            [[ "$(msql "$REPLICA" -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='$DB' AND table_name='failover_writes'" 2>/dev/null)" == "1" ]] && break
            sleep 1
        done

        ACK_FILE="$(mktemp)"
        (
            # UNA conexión que inserta sin parar. 'mysql -n' vacía el buffer tras
            # cada consulta: cada id impreso es una escritura CONFIRMADA (ack).
            yes "INSERT INTO failover_writes () VALUES (); SELECT LAST_INSERT_ID();" | \
                docker exec -i -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql-primary \
                mysql -uroot -h127.0.0.1 -n -N -B "$DB" > "$ACK_FILE" 2>/dev/null
        ) &
        WRITER_PID=$!
        trap 'pkill -P "$WRITER_PID" 2>/dev/null || true; kill "$WRITER_PID" 2>/dev/null || true; rm -f "$ACK_FILE"' EXIT
        echo "[falla] Escritor activo en mysql-primary (3 s de carga previa, 1 conexión continua)..."
        sleep 3

        # t0 se toma justo antes de la caída (no incluye las verificaciones previas).
        T0_MS=$(now_ms)
        T0_HUMAN=$(date '+%H:%M:%S.%3N')
        echo "[falla] ================================================"
        echo "[falla] t0=$T0_HUMAN - tumbando mysql-primary (docker stop -t 0)"
        echo "[falla] ================================================"
        docker stop -t 0 mysql-primary >/dev/null
        wait "$WRITER_PID" 2>/dev/null || true
        ACKED=$(tail -n1 "$ACK_FILE"); ACKED="${ACKED:-0}"

        # Promoción. Antes de RESET REPLICA ALL hay que DRENAR el relay log:
        # se detiene solo el hilo de I/O y se espera a que el hilo SQL aplique
        # todo lo ya recibido; si no, esas transacciones se perderían.
        echo "[falla] Promoviendo $REPLICA (drenando el relay log antes)..."
        msql "$REPLICA" -e "STOP REPLICA IO_THREAD;"
        RECV=$(msql "$REPLICA" -N -B -e "SELECT RECEIVED_TRANSACTION_SET FROM performance_schema.replication_connection_status" 2>/dev/null | tr -d '\n ') || RECV=""
        if [[ -n "$RECV" ]]; then
            APPLIED=$(msql "$REPLICA" -N -B -e "SELECT WAIT_FOR_EXECUTED_GTID_SET('$RECV', 30)" 2>/dev/null) || APPLIED=""
            [[ "$APPLIED" == "0" ]] || echo "[falla] WARN: el relay log no se aplicó completo en 30 s" >&2
        fi
        msql "$REPLICA" -e "STOP REPLICA; RESET REPLICA ALL; SET GLOBAL super_read_only=OFF; SET GLOBAL read_only=OFF;"
        T1_MS=$(now_ms)

        echo "[falla] Comprobando que $REPLICA acepta escrituras..."
        msql "$REPLICA" "$DB" -e "CREATE TABLE IF NOT EXISTS failover_check (
            id INT AUTO_INCREMENT PRIMARY KEY,
            fecha TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        ); INSERT INTO failover_check VALUES ();"
        T2_MS=$(now_ms)

        REPL_MAX=$(msql "$REPLICA" -N -B "$DB" -e "SELECT COALESCE(MAX(id),0) FROM failover_writes" 2>/dev/null)
        LOST=$(( ACKED - REPL_MAX ))
        (( LOST < 0 )) && LOST=0   # una escritura en vuelo puede estar en la réplica sin ack
        PROMO_S=$(awk -v ms="$((T1_MS - T0_MS))" 'BEGIN {printf "%.2f", ms/1000}')

        echo ""
        echo "===================== RESUMEN DEL FAILOVER ====================="
        echo "Primario anterior:           mysql-primary (detenido)"
        echo "Nuevo primario:              $REPLICA"
        echo "Promoción (stop → rw):       $((T1_MS - T0_MS)) ms"
        echo "Primera escritura OK:        $((T2_MS - T0_MS)) ms desde t0"
        echo "Escrituras confirmadas:      $ACKED"
        echo "Escrituras en la réplica:    $REPL_MAX"
        echo "Transacciones perdidas:      $LOST   $([[ $LOST -eq 0 ]] && echo '(0 pérdida de datos)' || echo '(HAY PÉRDIDA: replicación asíncrona)')"
        echo "Antiguo primario:            requiere reincorporación manual"
        echo "Para resultados.csv:         mttr_s=${PROMO_S}"
        echo "Para repetir la prueba:      ./scripts/db_up.sh --reset"
        echo "================================================================"
        ;;

    mysql-replica)
        echo "[falla] ERROR: utiliza mysql-primary para probar el failover." >&2
        exit 1
        ;;
esac
