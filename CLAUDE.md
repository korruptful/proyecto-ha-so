# Contexto para Claude Code / Cowork

Este archivo lo lee Claude al abrir el proyecto para tener contexto sin que el usuario tenga que explicarlo cada vez.

## Qué es este proyecto

Proyecto semestral del curso **Sistemas Operativos (0689)** de la UTP, grupo **1SF134**, prof. **Isacio Manuel Tamayo Rodríguez**. Objetivo: preparar un stack web de producción (LB nginx → App Node.js ×N → Redis + MySQL + assets nginx) auditado a nivel de kernel, con **Alta Disponibilidad** demostrada mediante failover de la app, de Redis primario y de la BD primaria, sosteniendo **0 errores de cliente** y MTTR medible.

Entrega: semanas 16–17 (2 al 11 de diciembre de 2026). Sustentación individual sobre 1 tema aleatorio de cada módulo (I, II, III).

## Equipo

- **Jose Luis Silvera** (coordinador) — Capa de aplicación (LB + App + Assets), integración, defiende Módulo I (procesos/hilos).
- **Edward Liu** — Capa de caché (Redis HA + Sentinel), defiende Módulo II (cgroups v2 + OOM).
- **Abdullah Patel** — Capa de datos (MySQL HA + E/S), defiende Módulo III (almacenamiento y E/S).

## Convenciones técnicas

- Host: **WSL2 Ubuntu 24.04 LTS** + Docker 27.x.
- Red Docker: `ha-net` (172.28.0.0/16). DNS interno por nombre de contenedor.
- Imágenes: `nginx:1.27-alpine`, `node:22-alpine`, `redis:7.4-alpine`, `mysql:8.4`.
- Variables en `.env` (template en `.env.example`).
- cgroups v2 vía flags de `docker run` / `docker compose` (`cpus`, `mem_limit`, `pids_limit`), lectura en `/sys/fs/cgroup/`.
- Evidencias: todas con `PS1` personalizado. Sin PS1 no hay evidencia.

## Requisitos del enunciado que no se pueden omitir

1. **Scripts 100% automatizados, sin pasos manuales**: `stack_up.sh`, `stack_down.sh`, `cache_up.sh`, `db_up.sh`, `load.sh`, `falla.sh`, `sondeo.sh`.
2. **≥3 repeticiones** por cada medición (p99 y MTTR).
3. **Evidencias reales con PS1**: `ps -L`, `top -H`, `/proc/$PID/task`, `cpu.stat`, `memory.current`, `pids.current`, `iostat -dx`, `pidstat -d`, `df -h`/`df -i`, `dmesg`, sondeo con 0 errores.
4. **Informe PDF** `Grupo_Proyecto.pdf` de 12–20 páginas con marco teórico, diseño experimental, resultados y conclusiones.
5. **Sustentación individual**: cada integrante debe dominar su módulo + entender lo suficiente de los otros dos para defender el stack completo.

## Restricciones del enunciado

- Sin IaC (Terraform / Vagrant / Ansible).
- Sin programas en C.
- Solo Bash, Docker, los servicios del stack y herramientas estándar de Linux (`ps`, `top`, `/proc`, `/sys/fs/cgroup`, `systemd` si aplica).

## Estado actual del proyecto

> _Esta sección se actualiza conforme avanza el proyecto._

- [x] Repositorio creado en GitHub (`korruptful/proyecto-ha-so`, privado).
- [x] Estructura base del repo y convenciones acordadas.
- [ ] docker-compose.yml con todos los servicios funcionando.
- [ ] Redis HA con Sentinel y promoción automática.
- [ ] MySQL HA con replicación primario → réplica.
- [ ] Scripts de carga, fallo y sondeo.
- [ ] Baseline medido (Placa inicial del enunciado 5.1).
- [ ] Escalado 1 → 3 réplicas medido.
- [ ] Degradación vs OOM demostrada.
- [ ] Failover con 0 errores validado.
- [ ] Informe PDF redactado.
