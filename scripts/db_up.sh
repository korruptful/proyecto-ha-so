#!/usr/bin/env bash
# =============================================================================
# db_up.sh · Levanta MySQL HA (primario → réplica, con replicación)
# -----------------------------------------------------------------------------
# Responsable: Abdullah Patel (Módulo III)
#
# Pasos:
#   1. Levantar mysql-primary con server-id=1, log-bin, binlog_format=ROW.
#   2. Esperar a que mysql-primary esté READY (mysqladmin ping).
#   3. Crear usuario de replicación: CREATE USER '${MYSQL_REPL_USER}' ...
#   4. Capturar el GTID / posición binlog del primario.
#   5. Levantar mysql-replica con server-id=2, read-only=1.
#   6. Ejecutar CHANGE REPLICATION SOURCE TO ... en la réplica.
#   7. START REPLICA + verificar SHOW REPLICA STATUS \G (Yes/Yes).
#   8. Reportar topología.
#
# Evidencia que debe producir (Módulo III):
#   - ps -L del contenedor mysql-primary (InnoDB threads + 1 por conexión).
#   - iostat -dx 1 5 mientras hay carga → documentar await y %util.
#   - df -h y df -i de los volúmenes mysql-primary-data y mysql-replica-data.
#   - pidstat -d -p $(pidof mysqld) 1 5.
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMPOSE_FILE="$PROJECT_DIR/compose/docker-compose.yml"
ENV_FILE="$PROJECT_DIR/.env"

RESET=false
case "${1:-}" in
    -h|--help) sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --reset) RESET=true ;;
    "") ;;
    *) echo "[db_up] Opción desconocida: $1" >&2; exit 1 ;;
esac

# ---- Validaciones pre-vuelo ------------------------------------------------
command -v docker >/dev/null 2>&1 || { echo "[db_up] ERROR: docker no está en el PATH." >&2; exit 1; }
docker compose version >/dev/null 2>&1 || { echo "[db_up] ERROR: docker compose (v2) no disponible." >&2; exit 1; }
[[ -f "$ENV_FILE" ]] || { echo "[db_up] ERROR: falta $ENV_FILE  (corre: cp .env.example .env)" >&2; exit 1; }
for f in primary.cnf replica.cnf; do
    [[ -f "$PROJECT_DIR/config/mysql/$f" ]] || { echo "[db_up] ERROR: falta config/mysql/$f" >&2; exit 1; }
done

# shellcheck disable=SC1090
set -a; source "$ENV_FILE"; set +a
REPL_USER="${MYSQL_REPL_USER:-repl}"
DB_NAME="${MYSQL_DATABASE:-app}"
TIMEOUT=90   # segundos máximos de espera por cada paso (MySQL tarda en inicializar)

DC=(docker compose --project-directory "$PROJECT_DIR" -f "$COMPOSE_FILE" --profile db)

# mysql dentro de un contenedor. MYSQL_PWD evita pasar la clave en la línea de comandos.
msql() { local c="$1"; shift; docker exec -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" "$c" mysql -uroot -h127.0.0.1 "$@"; }
is_ready() { docker exec -e MYSQL_PWD="$MYSQL_ROOT_PASSWORD" "$1" mysqladmin ping -h127.0.0.1 -uroot --silent >/dev/null 2>&1; }
# Campo de SHOW REPLICA STATUS\G de la réplica (8.4: Replica_*, ya no Slave_*)
repl_field() { msql mysql-replica -e "SHOW REPLICA STATUS\G" 2>/dev/null | awk -v k="$1:" '$1==k {print $2; exit}'; }
replication_ok() { [[ "$(repl_field Replica_IO_Running)" == "Yes" && "$(repl_field Replica_SQL_Running)" == "Yes" ]]; }
replica_has_row() { [[ "$(msql mysql-replica -N -B -e "SELECT COUNT(*) FROM ${DB_NAME}.repl_check" 2>/dev/null)" == "1" ]]; }

wait_for() {
    local desc="$1"; shift
    local t0=$SECONDS
    printf "[db_up]   esperando %s... " "$desc"
    until "$@"; do
        if (( SECONDS - t0 >= TIMEOUT )); then echo "TIMEOUT (${TIMEOUT}s)"; return 1; fi
        sleep 1
    done
    echo "OK ($((SECONDS - t0))s)"
}

echo "[db_up] Project dir: $PROJECT_DIR"

# ---- --reset: volver a la topología original (borra datos de prueba) --------
if $RESET; then
    echo "[db_up] --reset: eliminando contenedores y volúmenes de MySQL"
    "${DC[@]}" rm -sf mysql-primary mysql-replica >/dev/null 2>&1 || true
    docker volume rm proyecto-ha-so_mysql-primary-data proyecto-ha-so_mysql-replica-data >/dev/null 2>&1 || true
fi

# ---- 1-2. Primario ----------------------------------------------------------
echo "[db_up] [1/8] docker compose up -d mysql-primary"
"${DC[@]}" up -d mysql-primary
echo "[db_up] [2/8] esperando mysql-primary READY"
wait_for "mysqladmin ping en mysql-primary" is_ready mysql-primary

# ---- 3. Usuario de replicación (permiso mínimo: REPLICATION SLAVE) ----------
echo "[db_up] [3/8] usuario de replicación '$REPL_USER' (REPLICATION SLAVE)"
msql mysql-primary -e "CREATE USER IF NOT EXISTS '${REPL_USER}'@'%' IDENTIFIED BY '${MYSQL_REPL_PASSWORD}';
                       GRANT REPLICATION SLAVE ON *.* TO '${REPL_USER}'@'%';"

# ---- 4. Posición / GTID del primario ---------------------------------------
echo "[db_up] [4/8] posición del binlog del primario"
msql mysql-primary -t -e "SHOW BINARY LOG STATUS;"

# ---- 5. Réplica -------------------------------------------------------------
echo "[db_up] [5/8] docker compose up -d mysql-replica"
"${DC[@]}" up -d mysql-replica
wait_for "mysqladmin ping en mysql-replica" is_ready mysql-replica

# ---- 6. CHANGE REPLICATION SOURCE TO (idempotente) --------------------------
if [[ -n "$(msql mysql-replica -e 'SHOW REPLICA STATUS\G' 2>/dev/null)" ]]; then
    echo "[db_up] [6/8] la réplica ya tiene replicación configurada: se omite CHANGE REPLICATION SOURCE"
else
    echo "[db_up] [6/8] CHANGE REPLICATION SOURCE TO mysql-primary (GTID auto-position)"
    # GET_SOURCE_PUBLIC_KEY=1: en 8.4 el usuario usa caching_sha2_password y,
    # sin TLS, la réplica necesita pedir la clave pública del primario.
    msql mysql-replica -e "CHANGE REPLICATION SOURCE TO
        SOURCE_HOST='mysql-primary', SOURCE_PORT=3306,
        SOURCE_USER='${REPL_USER}', SOURCE_PASSWORD='${MYSQL_REPL_PASSWORD}',
        SOURCE_AUTO_POSITION=1, GET_SOURCE_PUBLIC_KEY=1;"
fi

# ---- 7. START REPLICA + verificación ---------------------------------------
echo "[db_up] [7/8] START REPLICA y verificación"
msql mysql-replica -e "START REPLICA;"
wait_for "Replica_IO_Running=Yes y Replica_SQL_Running=Yes" replication_ok
msql mysql-replica -e "SET GLOBAL super_read_only=ON;"   # la réplica no acepta escrituras ni de root

# Prueba de humo: una fila escrita en el primario debe aparecer en la réplica.
msql mysql-primary -e "CREATE TABLE IF NOT EXISTS ${DB_NAME}.repl_check (id INT PRIMARY KEY, ts TIMESTAMP DEFAULT CURRENT_TIMESTAMP);
                       REPLACE INTO ${DB_NAME}.repl_check (id) VALUES (1);"
wait_for "fila de prueba replicada" replica_has_row

# ---- 8. Topología -----------------------------------------------------------
echo "[db_up] [8/8] Topología"
echo ""
for n in mysql-primary mysql-replica; do
    printf "  %-14s server_id=%s read_only=%s super_read_only=%s\n" "$n" \
        "$(msql "$n" -N -B -e 'SELECT @@server_id' 2>/dev/null)" \
        "$(msql "$n" -N -B -e 'SELECT @@read_only' 2>/dev/null)" \
        "$(msql "$n" -N -B -e 'SELECT @@super_read_only' 2>/dev/null)"
done
echo ""
msql mysql-replica -e "SHOW REPLICA STATUS\G" 2>/dev/null | \
    grep -E "^ *(Source_Host|Replica_IO_Running|Replica_SQL_Running|Seconds_Behind_Source|Retrieved_Gtid_Set|Executed_Gtid_Set|Last_IO_Error|Last_SQL_Error):"
echo ""
"${DC[@]}" ps mysql-primary mysql-replica
echo ""
echo "[db_up] Listo. Prueba de failover:"
echo "  Terminal 1: ./scripts/sondeo.sh -u http://localhost:${LB_PORT:-8080}/db-test -n failover_mysql"
echo "  Terminal 2: ./scripts/falla.sh mysql-primary"
