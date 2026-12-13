#!/usr/bin/env bash
# =============================================================================
# cgroups/limits.sh · Definición y justificación de límites por servicio
# -----------------------------------------------------------------------------
# Este archivo NO se ejecuta (los límites van en docker-compose.yml vía
# cpus / mem_limit / pids_limit del .env). Vive aquí para dejar
# EXPLÍCITA la justificación de cada número — de aquí sale el marco teórico
# del Módulo II en el informe.
#
# Los números son punto de partida para una máquina típica de 8 GB RAM /
# 4 vCPU. Cada integrante los ajusta a su hardware y documenta el cambio.
# =============================================================================

# -----------------------------------------------------------------------------
# LB nginx (lb)
# -----------------------------------------------------------------------------
# Rol: enruta tráfico, retira réplicas caídas. NO debe caer — sin LB no hay
# acceso al stack.
#
# CPU: 0.5 (nginx es mayormente event-driven; worker_processes = 1 ya alcanza
#           con esta carga académica).
# Memoria: 128 MB (nginx es muy liviano: ~5 MB por worker + buffers).
# PIDs: 64 (1 master + 1 worker + algo de margen).
# oom_score_adj: -500 (crítico — que no lo mate el OOM Killer).
LB_CPUS=0.5
LB_MEMORY=128m
LB_PIDS_LIMIT=64
LB_OOM_SCORE_ADJ=-500

# -----------------------------------------------------------------------------
# App Node.js (app-1, app-2, app-3)
# -----------------------------------------------------------------------------
# Rol: lógica de negocio. Crece horizontalmente (1 → 3 réplicas).
#
# CPU: 1.0 (Node es mono-thread, cluster.fork() aprovecha más de 1).
# Memoria: 512 MB (V8 por defecto ~1.5 GB max-old-space; recortamos).
# PIDs: 256 (cluster de 2 workers + threadpool de libuv de 4 + conexiones).
# oom_score_adj: 0 (neutral — si muere una, la reemplazamos; otras réplicas
#                   siguen sirviendo).
APP_CPUS=1.0
APP_MEMORY=512m
APP_PIDS_LIMIT=256
APP_OOM_SCORE_ADJ=0

# -----------------------------------------------------------------------------
# Assets nginx (assets)
# -----------------------------------------------------------------------------
# Rol: servir estáticos. Aprovecha page cache del kernel (lectura intensiva).
#
# CPU: 0.5
# Memoria: 128 MB (los estáticos viven en page cache del HOST, no de este
#                   contenedor).
# PIDs: 64
# oom_score_adj: -100 (importante pero menos crítico que el LB).
ASSETS_CPUS=0.5
ASSETS_MEMORY=128m
ASSETS_PIDS_LIMIT=64
ASSETS_OOM_SCORE_ADJ=-100

# -----------------------------------------------------------------------------
# Redis primario (redis-primary)
# -----------------------------------------------------------------------------
# Rol: caché. Alta disponibilidad vía Sentinel (promoción automática).
#
# CPU: 1.0 (Redis es monothreaded para comandos; io-threads ayuda con sockets).
# Memoria: 256 MB (es caché, no almacén).
# memory.high: 200 MB — degradación (PSI sube, p99 sube) ANTES del OOM.
#                      ESTE ES EL ESCENARIO CLAVE DEL MÓDULO II.
# memory.max: 256 MB — OOM Killer entra aquí.
# PIDs: 128
# oom_score_adj: +300 (sacrificable — si todo se pone feo, muere este primero
#                      porque la caché se puede reconstruir).
REDIS_CPUS=1.0
REDIS_MEMORY=256m
REDIS_MEMORY_HIGH=200m
REDIS_PIDS_LIMIT=128
REDIS_OOM_SCORE_ADJ=300

# -----------------------------------------------------------------------------
# Redis Sentinel (sentinel-1, sentinel-2, sentinel-3)
# -----------------------------------------------------------------------------
# Rol: vigilar a redis-primary y, con quorum 2 de 3, promover la réplica.
#
# CPU: 0.25 (solo hace PING/INFO periódicos y gossip entre Sentinels).
# Memoria: 64 MB (un Sentinel ocupa unos pocos MB de RSS).
# PIDs: 32 (proceso principal + hilos bio_* + margen).
# oom_score_adj: -200 (protegido — si los Sentinels mueren junto con el
#                     primario, nadie promueve la réplica y se pierde la HA).
#
# NOTA memory.high: Docker/compose NO expone memory.high (mem_reservation
# escribe memory.low). Para la demo de degradación vs OOM del Módulo II se
# escribe REDIS_MEMORY_HIGH a mano en el cgroup del contenedor desde el host.
SENTINEL_CPUS=0.25
SENTINEL_MEMORY=64m
SENTINEL_PIDS_LIMIT=32
SENTINEL_OOM_SCORE_ADJ=-200

# -----------------------------------------------------------------------------
# MySQL primario (mysql-primary)
# -----------------------------------------------------------------------------
# Rol: dato persistente. Replicación primario → réplica.
#
# CPU: 2.0 (InnoDB tiene varios threads: purga, log, I/O, limpieza + 1 por
#           conexión activa).
# Memoria: 1 GB (innodb_buffer_pool_size ~70% de este número es un buen
#                 punto de partida; ajustar en my.cnf).
# PIDs: 512 (hilos fijos + 1 por conexión; dejamos holgura).
# oom_score_adj: -900 (INTOCABLE — si MySQL muere y perdimos datos, estamos
#                      fuera del Objetivo 5.4 "0 pérdida de datos").
MYSQL_CPUS=2.0
MYSQL_MEMORY=1g
MYSQL_PIDS_LIMIT=512
MYSQL_OOM_SCORE_ADJ=-900

# =============================================================================
# Lectura en vivo (para evidencias del Módulo II)
# -----------------------------------------------------------------------------
# Dentro de cada contenedor, los valores reales se leen desde:
#   /sys/fs/cgroup/cpu.max
#   /sys/fs/cgroup/memory.max
#   /sys/fs/cgroup/memory.high
#   /sys/fs/cgroup/pids.max
#   /sys/fs/cgroup/cpu.stat
#   /sys/fs/cgroup/memory.current
#   /sys/fs/cgroup/pids.current
#
# Comando útil:
#   docker exec redis-primary cat /sys/fs/cgroup/memory.max
# =============================================================================
