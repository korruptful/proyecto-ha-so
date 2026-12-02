#!/usr/bin/env bash
# =============================================================================
# stack_down.sh · Baja el stack completo y limpia (opcional)
# -----------------------------------------------------------------------------
# Responsable: Jose Luis
# Flags:
#   --volumes   también borra los volúmenes nombrados (¡pierdes datos de MySQL!)
#   --network   también borra la red ha-net
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMPOSE_FILE="$PROJECT_DIR/compose/docker-compose.yml"

WITH_VOLUMES=false
WITH_NETWORK=false

for arg in "$@"; do
    case "$arg" in
        --volumes) WITH_VOLUMES=true ;;
        --network) WITH_NETWORK=true ;;
    esac
done

docker compose -f "$COMPOSE_FILE" down ${WITH_VOLUMES:+--volumes}
$WITH_NETWORK && docker network rm "${NETWORK_NAME:-ha-net}" 2>/dev/null || true

echo "[stack_down] Listo."
