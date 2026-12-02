#!/usr/bin/env bash
# =============================================================================
# falla.sh · Inyecta fallos en el stack para probar HA
# -----------------------------------------------------------------------------
# Responsables:
#   - fallos de app      → Jose Luis
#   - fallos de Redis    → Edward
#   - fallos de BD       → Abdullah
#
# Uso:
#   ./falla.sh app-1              # mata una réplica de la app
#   ./falla.sh redis-primary      # mata el Redis primario (debe promover réplica)
#   ./falla.sh mysql-primary      # mata la BD primaria (debe promover réplica)
#   ./falla.sh app-1 --duration 30s   # lo mata y lo revive en 30s
#
# Para cada fallo, el script:
#   1. Marca t0.
#   2. docker kill o docker stop del contenedor objetivo.
#   3. Deja corriendo sondeo.sh en otra terminal mientras ocurre.
#   4. Espera a que el stack "se cure" (LB responde sin 5xx consistentemente).
#   5. Marca t1 y reporta MTTR = t1 - t0.
#
# Evidencia:
#   - dmesg de quién cayó (si fue OOM).
#   - sondeo.sh produjo 0 errores HTTP 5xx.
#   - redis-cli INFO replication muestra la nueva topología.
#   - SHOW REPLICA STATUS \G en MySQL muestra la promoción.
# =============================================================================

set -euo pipefail

TARGET="${1:?Uso: $0 <contenedor> [--duration SECS]}"

# TODO: parsear --duration, hacer la inyección, medir MTTR.
echo "[falla] TODO — implementar. Objetivo: $TARGET"
