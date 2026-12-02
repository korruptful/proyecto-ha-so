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

# TODO (Abdullah): implementar.
echo "[db_up] TODO — implementar pasos del encabezado."
