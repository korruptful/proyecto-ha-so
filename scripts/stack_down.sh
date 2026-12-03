#!/usr/bin/env bash
# =============================================================================
# stack_down.sh · Baja el stack completo y limpia (opcional)
# -----------------------------------------------------------------------------
# Responsable: Jose Luis
#
# Uso:
#   ./scripts/stack_down.sh                 # baja contenedores, deja volúmenes y red
#   ./scripts/stack_down.sh --volumes       # también borra volúmenes (¡perdés datos MySQL!)
#   ./scripts/stack_down.sh --full          # volúmenes + imágenes custom
#   ./scripts/stack_down.sh --help
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
COMPOSE_FILE="$PROJECT_DIR/compose/docker-compose.yml"
ENV_FILE="$PROJECT_DIR/.env"

WITH_VOLUMES=false
WITH_IMAGES=false

usage() {
    sed -n '2,10p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
    exit "${1:-0}"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --volumes) WITH_VOLUMES=true; shift ;;
        --full)    WITH_VOLUMES=true; WITH_IMAGES=true; shift ;;
        -h|--help) usage 0 ;;
        *)         echo "[stack_down] Opción desconocida: $1" >&2; usage 1 ;;
    esac
done

[[ -f "$ENV_FILE" ]] && { set -a; source "$ENV_FILE"; set +a; }

DC=(docker compose --project-directory "$PROJECT_DIR" -f "$COMPOSE_FILE")

# Incluir TODOS los profiles para que `down` limpie todo lo que esté arriba.
DC_ALL=("${DC[@]}" --profile scale-3 --profile cache --profile db --profile full)

echo "[stack_down] Bajando el stack..."
if $WITH_VOLUMES; then
    "${DC_ALL[@]}" down --volumes --remove-orphans
    echo "[stack_down] Volúmenes eliminados (datos MySQL/Redis perdidos)."
else
    "${DC_ALL[@]}" down --remove-orphans
    echo "[stack_down] Contenedores eliminados. Volúmenes preservados."
fi

if $WITH_IMAGES; then
    echo "[stack_down] Eliminando imagen custom proyecto-ha-so/app..."
    docker image rm proyecto-ha-so/app:latest 2>/dev/null || true
fi

echo "[stack_down] Listo."
