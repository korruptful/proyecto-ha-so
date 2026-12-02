# Proyecto Semestral · Sistemas Operativos (0689)

> **Stack web con Alta Disponibilidad a nivel de kernel**
> UTP · Facultad de Ingeniería de Sistemas Computacionales · Grupo **1SF134**
> Prof. **Isacio Manuel Tamayo Rodríguez** · II Semestre 2026

Preparar un stack web de producción (LB → App ×N → Redis + MySQL + Assets) y auditarlo a nivel de kernel: procesos e hilos, cgroups v2, OOM Killer, almacenamiento y E/S. Demostrar que sobrevive a fallos de réplica, caché primaria y base primaria con **0 errores de cliente** y **MTTR medible**.

---

## Equipo y división de responsabilidades

| Integrante | Capa que construye | Módulo que defiende en sustentación |
|------------|--------------------|--------------------------------------|
| **Jose Luis Silvera** (coordinador) | LB nginx + App Node.js + Assets nginx + integración (`stack_up.sh`, `load.sh`, `sondeo.sh`) | **Módulo I** — Procesos e hilos (`ps -L`, `top -H`, `/proc/$PID/task`) |
| **Edward Liu** | Redis HA (primario → réplica + Sentinel para promoción automática) + `cache_up.sh` + fallos de Redis en `falla.sh` | **Módulo II** — cgroups v2 + OOM Killer (`memory.high` vs `memory.max`, `oom_score_adj`) |
| **Abdullah Patel** | MySQL HA (replicación primario → réplica con promoción) + volúmenes persistentes + `db_up.sh` + fallos de BD en `falla.sh` | **Módulo III** — Almacenamiento y E/S (`iostat`, `await`, `%util`, volúmenes vs overlay, page cache) |

El informe final lo redactan los tres (cada uno su capa + su módulo). El coordinador hace el ensamble.

---

## Convenciones del proyecto (contrato entre los 3)

Estas convenciones son **vinculantes**: si alguien las cambia, se discute antes y se actualiza este README.

### Entorno base

- **Host**: WSL2 Ubuntu 24.04 LTS (los 3 integrantes, misma versión)
- **Docker Engine**: 27.x (o Docker Desktop 4.34+ con integración WSL2)
- **Imágenes base**: `nginx:1.27-alpine`, `node:22-alpine`, `redis:7.4-alpine`, `mysql:8.4`
- **cgroups v2**: habilitado por defecto en Ubuntu 24.04

### Red Docker

- Nombre de la red: `ha-net`
- Subred: `172.28.0.0/16`
- Todos los servicios se comunican por nombre de contenedor (DNS interno de Docker).

### Puertos (expuestos al host solo para pruebas y demo)

| Servicio | Puerto host | Puerto contenedor |
|----------|-------------|-------------------|
| LB nginx | `8080` | 80 |
| Assets nginx | `8081` | 80 |
| App Node.js (réplicas) | `3001-3003` | 3000 |
| Redis primario | `6379` | 6379 |
| Redis réplica | `6380` | 6379 |
| Redis Sentinel | `26379-26381` | 26379 |
| MySQL primario | `3306` | 3306 |
| MySQL réplica | `3307` | 3306 |

### Nombres de contenedores (fijos)

`lb`, `app-1`, `app-2`, `app-3`, `assets`, `redis-primary`, `redis-replica`, `sentinel-1`, `sentinel-2`, `sentinel-3`, `mysql-primary`, `mysql-replica`

### Variables de entorno

Todas las credenciales y parámetros viven en `.env` (ignorado por git). Hay un `.env.example` versionado con valores de ejemplo — **cada integrante copia `.env.example` a `.env` en su máquina** antes de levantar nada.

---

## Estructura del repositorio

```
proyecto-ha-so/
├── README.md                  # Este archivo
├── CLAUDE.md                  # Contexto para sesiones de Claude Code
├── .env.example               # Contrato de variables (copiar a .env)
├── .gitignore
├── compose/
│   └── docker-compose.yml     # Orquestación principal
├── config/                    # Configs de cada servicio
│   ├── nginx/{lb.conf, assets.conf}
│   ├── redis/{primary.conf, replica.conf, sentinel.conf}
│   ├── mysql/{primary.cnf, replica.cnf}
│   └── app/
├── app/                       # Código de la API Node.js
│   ├── package.json
│   ├── server.js
│   └── Dockerfile
├── scripts/
│   ├── stack_up.sh            # Levanta todo
│   ├── stack_down.sh          # Baja todo y limpia
│   ├── cache_up.sh            # Levanta Redis HA (Edward)
│   ├── db_up.sh               # Levanta MySQL HA (Abdullah)
│   ├── load.sh                # Genera carga con hey/wrk
│   ├── falla.sh               # Inyecta fallos (app, Redis, BD)
│   └── sondeo.sh              # Sonda continua de disponibilidad
├── cgroups/
│   └── limits.sh              # Definición y justificación de límites
├── evidencias/                # Capturas con PS1 personalizado
│   ├── modulo1/               # ps -L, top -H, /proc, pstree
│   ├── modulo2/               # cpu.stat, memory.current, dmesg, OOM
│   └── modulo3/               # iostat, df, pidstat, await, %util
├── mediciones/
│   └── resultados.csv         # p99, errores, MTTR (3 repeticiones)
└── informe/
    └── Grupo_Proyecto.pdf     # Informe final (12-20 páginas)
```

---

## Cómo arrancar (local)

> Requisitos: WSL2 Ubuntu 24.04, Docker Engine 27+, 8 GB RAM libre recomendado.

```bash
# 1. Clonar el repo (ajustar URL después de crear en GitHub)
git clone <URL-del-repo> proyecto-ha-so
cd proyecto-ha-so

# 2. Copiar variables de ejemplo y ajustar si hace falta
cp .env.example .env

# 3. Levantar el stack completo
./scripts/stack_up.sh

# 4. Verificar que el LB responde
curl -i http://localhost:8080/health

# 5. Lanzar carga
./scripts/load.sh

# 6. En otra terminal, correr el sondeo
./scripts/sondeo.sh

# 7. Inyectar un fallo (ejemplo: tumbar Redis primario)
./scripts/falla.sh redis-primary

# 8. Bajar todo cuando termines
./scripts/stack_down.sh
```

---

## Flujo de trabajo en git

Rama `main` solo tiene código que ya funciona integrado. Cada uno trabaja en su rama:

- `feat/app-lb` — Jose Luis
- `feat/redis-ha` — Edward
- `feat/mysql-ha` — Abdullah
- `feat/fallos-mediciones` — rotativo

Al terminar su parte, el integrante abre un **Pull Request** hacia `main`. Otro del grupo lo revisa y hace merge.

Todos los lunes (o cuando acordemos) los 3 hacen `git pull origin main` y corren el stack completo para verificar integración.

---

## Referencias

- Enunciado oficial: carpeta de la clase en Teams.
- Repositorio: `https://github.com/korruptful/proyecto-ha-so` (privado)
- Entrega: semanas 16–17 del semestre II-2026 (2 al 11 de diciembre).
- Evaluación: scripts reproducibles + evidencias + informe PDF + sustentación individual sobre 1 tema aleatorio de cada módulo.
