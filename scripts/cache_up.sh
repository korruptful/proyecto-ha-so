#!/usr/bin/env bash
# =============================================================================
# cache_up.sh · Levanta Redis HA (primario → réplica + 3 Sentinels)
# -----------------------------------------------------------------------------
# Responsable: Edward Liu (Módulo II)
#
# Pasos:
#   1. Levantar redis-primary con --io-threads ${REDIS_IO_THREADS},
#      --requirepass ${REDIS_PASSWORD}.
#   2. Esperar a que primary esté READY (redis-cli PING).
#   3. Levantar redis-replica con replicaof redis-primary 6379.
#   4. Verificar que la réplica esté SYNCED (INFO replication).
#   5. Levantar sentinel-1, sentinel-2, sentinel-3 (quorum ${SENTINEL_QUORUM}).
#   6. Verificar que los Sentinels se vean entre sí.
#   7. Reportar topología.
#
# Evidencia que debe producir (Módulo II):
#   - ps -L del contenedor redis-primary (hilos io-threads y bio_*).
#   - cpu.stat y memory.current de redis-primary (de /sys/fs/cgroup/...).
#   - Prueba de promoción: tumbar redis-primary y verificar que la réplica
#     sube en < 10 s (SENTINEL failover).
# =============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

# TODO (Edward): implementar.
echo "[cache_up] TODO — implementar pasos del encabezado."
