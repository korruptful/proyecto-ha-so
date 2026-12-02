#!/usr/bin/env bash
# =============================================================================
# stack_up.sh · Levanta el stack completo con alta disponibilidad
# -----------------------------------------------------------------------------
# Responsable: Jose Luis (integración)
# Entrada:  .env del proyecto
# Salida:   stack corriendo + health check OK + reporte de contenedores
#
# Pasos:
#   1. Validar prerrequisitos (docker, docker compose, WSL2, cgroups v2).
#   2. Cargar .env.
#   3. Crear la red ha-net si no existe.
#   4. Levantar capa de datos (MySQL primario → réplica) — llama a db_up.sh.
#   5. Levantar capa de caché (Redis primario → réplica + Sentinels) — llama a cache_up.sh.
#   6. Levantar capa de app (app-1, app-2 por defecto; app-3 con APP_REPLICAS=3).
#   7. Levantar LB y assets.
#   8. Aplicar oom_score_adj por servicio (vía docker exec + /proc/$PID/oom_score_adj).
#   9. Verificar health: curl -i http://localhost:${LB_PORT}/health.
#
# Evidencia que debe producir (Módulo I):
#   - ps -L de cada contenedor (procesos e hilos).
#   - top -H -n1 -b global.
#   - /proc/$PID/task/ para app y Redis.
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMPOSE_FILE="$PROJECT_DIR/compose/docker-compose.yml"

# Cargar variables
if [[ -f "$PROJECT_DIR/.env" ]]; then
    set -a; source "$PROJECT_DIR/.env"; set +a
else
    echo "[stack_up] ERROR: no se encontró $PROJECT_DIR/.env"
    echo "            Copia .env.example a .env antes de correr este script."
    exit 1
fi

echo "[stack_up] TODO — implementar pasos del encabezado."
echo "[stack_up] Mientras tanto: docker compose -f $COMPOSE_FILE up -d"
