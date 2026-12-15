// =============================================================================
// server.js · API Node.js del stack HA
// -----------------------------------------------------------------------------
// Este archivo es el núcleo del Módulo I (procesos e hilos):
//
//   - cluster:  forkea N PROCESOS hijos (workers) para aprovechar varias CPUs.
//               Cada worker es un proceso independiente con su propio PID.
//   - libuv:    cada worker tiene además HILOS internos para I/O bloqueante
//               (DNS, fs, crypto). El tamaño del pool lo controla UV_THREADPOOL_SIZE.
//
// Para la sustentación (Módulo I), este archivo responde a:
//   - ¿Cuántos procesos corre una app Node bajo cluster?   → 1 primary + N workers
//   - ¿Cuántos hilos tiene cada worker?                    → 1 main + UV_THREADPOOL_SIZE
//   - ¿Cómo se ven en ps -L / top -H / /proc/$PID/task?    → se demuestra con evidencias
// =============================================================================

import cluster from 'node:cluster';
import process from 'node:process';
import express from 'express';
import Redis from 'ioredis';
import mysql from 'mysql2/promise';

// ---- Configuración desde .env ----------------------------------------------
const PORT              = parseInt(process.env.PORT || '3000', 10);
const CLUSTER_WORKERS   = parseInt(process.env.APP_CLUSTER_WORKERS || '2', 10);
const INSTANCE_ID       = process.env.INSTANCE_ID || 'app-?';

const REDIS_HOST        = process.env.REDIS_HOST || 'redis-primary';
const REDIS_PORT_INT    = parseInt(process.env.REDIS_PORT_INTERNAL || '6379', 10);
const REDIS_PASSWORD    = process.env.REDIS_PASSWORD || undefined;

// Lista comma-separated "host:port" de Sentinels. Si está definida, el cliente
// Redis descubre el master vía Sentinel y sobrevive al failover sin errores
// (requisito del escenario 5.4.2 del Módulo HA, capa Edward). Vacío = modo
// legacy con conexión directa a REDIS_HOST.
const REDIS_SENTINELS   = (process.env.REDIS_SENTINELS || '').trim();
const REDIS_MASTER_NAME = process.env.REDIS_MASTER_NAME || 'mymaster';

const MYSQL_HOST        = process.env.MYSQL_HOST || 'mysql-primary';
const MYSQL_PORT_INT    = parseInt(process.env.MYSQL_PORT_INTERNAL || '3306', 10);
const MYSQL_USER        = process.env.MYSQL_USER || 'app';
const MYSQL_PASSWORD    = process.env.MYSQL_PASSWORD || '';
const MYSQL_DATABASE    = process.env.MYSQL_DATABASE || 'app';

// =============================================================================
// PROCESO PRIMARIO (cluster primary): solo forkea workers y los vigila.
// =============================================================================
if (cluster.isPrimary) {
    console.log(`[primary:${INSTANCE_ID}] PID ${process.pid} — forkeando ${CLUSTER_WORKERS} workers`);

    for (let i = 0; i < CLUSTER_WORKERS; i++) {
        cluster.fork();
    }

    // Si un worker muere (ej. por OOM dentro del pid.max), lo reemplazamos.
    cluster.on('exit', (worker, code, signal) => {
        console.log(
            `[primary:${INSTANCE_ID}] worker ${worker.process.pid} murió ` +
            `(code=${code}, signal=${signal}). Forkeando reemplazo.`
        );
        cluster.fork();
    });

    // Apagado ordenado (SIGTERM — importante para el falla.sh)
    process.on('SIGTERM', () => {
        console.log(`[primary:${INSTANCE_ID}] SIGTERM recibido — cerrando workers.`);
        for (const id in cluster.workers) {
            cluster.workers[id].kill('SIGTERM');
        }
    });

    // NOTA: el primary no hace process.exit; se queda vigilando hasta que
    // todos los workers mueran.

} else {

// =============================================================================
// PROCESO WORKER: cada worker es un Express independiente.
// =============================================================================
    const app = express();
    const workerId = cluster.worker.id;

    // ---- Redis (lazy — el stack arranca aunque Redis no esté listo) --------
    // Si REDIS_SENTINELS está definido, usamos el cliente Sentinel-aware:
    // ioredis consulta los sentinels para descubrir el master actual y
    // reconecta automáticamente tras una promoción (~6-7s con quorum=2,
    // down-after=5s). Durante esa ventana enableOfflineQueue encola los
    // comandos y maxRetriesPerRequest=null evita que aborten por timeout,
    // para sostener el objetivo de 0 errores del escenario 5.4.2.
    // Si REDIS_SENTINELS está vacío, cae a conexión directa (modo legacy).
    const redisConfig = REDIS_SENTINELS
        ? {
            sentinels: REDIS_SENTINELS.split(',').map((s) => {
                const [host, port] = s.trim().split(':');
                return { host, port: parseInt(port || '26379', 10) };
            }),
            name: REDIS_MASTER_NAME,
            password: REDIS_PASSWORD,
            // Nota: los sentinels del proyecto no usan requirepass propio,
            // así que no se pasa sentinelPassword.
        }
        : {
            host: REDIS_HOST,
            port: REDIS_PORT_INT,
            password: REDIS_PASSWORD,
        };

    const redis = new Redis({
        ...redisConfig,
        lazyConnect: true,
        enableOfflineQueue: true,
        maxRetriesPerRequest: null,
        retryStrategy: (times) => Math.min(times * 100, 1000),
        // Durante el failover hay una micro-ventana en la que el master viejo
        // ya fue degradado a réplica solo-lectura pero el cliente todavía tiene
        // conexión viva con él; las escrituras (p.ej. INCR) en ese instante
        // reciben "-READONLY" y, sin esto, aflorarían como error (500) de
        // cliente. Devolver 2 hace que ioredis reconecte (redescubra el nuevo
        // master vía Sentinel) Y reenvíe el comando que falló, cerrando la
        // ventana a 0 errores de cliente (requisito HA 5.4.2).
        reconnectOnError: (err) => (err.message.includes('READONLY') ? 2 : false),
    });
    redis.on('error', (err) => {
        // No tumbamos la app por errores de caché; degradamos.
        if (!redis._warnedOnce) {
            console.warn(`[worker ${workerId}] redis error: ${err.message}`);
            redis._warnedOnce = true;
        }
    });
    redis.on('+switch-master', (master) => {
        // Evento emitido por ioredis cuando los sentinels promueven un nuevo
        // master. Útil para la evidencia del Módulo HA 5.4.2.
        console.log(`[worker ${workerId}] sentinel +switch-master → ${master}`);
    });
    redis.connect().catch(() => { /* ya se loguea arriba */ });

    // ---- MySQL (pool lazy — mismo criterio que Redis) ----------------------
    const dbPool = mysql.createPool({
        host: MYSQL_HOST,
        port: MYSQL_PORT_INT,
        user: MYSQL_USER,
        password: MYSQL_PASSWORD,
        database: MYSQL_DATABASE,
        connectionLimit: 5,
        waitForConnections: true,
        queueLimit: 0,
        allowPublicKeyRetrieval: true,
    });

    // -----------------------------------------------------------------------
    // ENDPOINTS
    // -----------------------------------------------------------------------

    // Health check para el LB nginx (y para sondeo.sh).
    // Responde rápido y sin tocar Redis ni MySQL.
    app.get('/health', (_req, res) => {
        res.json({
            status: 'ok',
            instance: INSTANCE_ID,
            pid: process.pid,
            worker_id: workerId,
        });
    });

    // Página raíz con info del proceso que atendió — útil para verificar
    // que el LB está rotando entre réplicas.
    app.get('/', (_req, res) => {
        res.json({
            message: `Hola desde ${INSTANCE_ID}`,
            instance: INSTANCE_ID,
            pid: process.pid,
            worker_id: workerId,
            total_workers: CLUSTER_WORKERS,
            uv_threadpool_size: process.env.UV_THREADPOOL_SIZE || '4 (default)',
            hostname: process.env.HOSTNAME || 'unknown',
        });
    });

    // Prueba de Redis: incrementa un contador.
    // Sirve como escenario del Módulo II (cuando Redis tenga memory.high / max)
    // y como objetivo del escenario HA 5.4.2 (failover del primario de caché).
    //
    // NO chequeamos redis.status antes del INCR a propósito. Durante la
    // promoción Sentinel (~3-6 s con down-after=1500 y quorum=2), el status
    // pasa por 'close' → 'reconnecting' → 'ready', pero el cliente tiene
    // enableOfflineQueue:true y maxRetriesPerRequest:null, así que ioredis
    // encola el comando y lo resuelve solo cuando el nuevo master acepta
    // conexiones. Cortar con 503 en el guard previo nos haría perder esa
    // propiedad y romper el objetivo de 0 errores de cliente del enunciado.
    app.get('/cache-test', async (_req, res) => {
        try {
            const hits = await redis.incr('hits:global');
            res.json({ hits, instance: INSTANCE_ID, worker_id: workerId });
        } catch (err) {
            res.status(500).json({ error: err.message });
        }
    });

    // Prueba de MySQL: SELECT NOW() + ID de conexión.
    // Sirve para el Módulo III (cada petición abre una conexión = un hilo en MySQL).
    app.get('/db-test', async (_req, res) => {
        try {
            const [rows] = await dbPool.query(
                'SELECT NOW() AS server_time, CONNECTION_ID() AS mysql_conn_id'
            );
            res.json({ rows, instance: INSTANCE_ID, worker_id: workerId });
        } catch (err) {
            res.status(503).json({ error: err.message, instance: INSTANCE_ID });
        }
    });

    // Prueba con carga sintética (CPU-bound) — útil para ver uso de CPU por
    // worker en top -H durante load.sh.
    app.get('/cpu-burn/:ms', (req, res) => {
        const target = Math.min(parseInt(req.params.ms || '10', 10), 500);
        const start = Date.now();
        while (Date.now() - start < target) { /* busy-wait */ }
        res.json({
            burned_ms: target,
            instance: INSTANCE_ID,
            pid: process.pid,
            worker_id: workerId,
        });
    });

    // -----------------------------------------------------------------------
    // Arranque del worker
    // -----------------------------------------------------------------------
    const server = app.listen(PORT, () => {
        console.log(
            `[worker ${workerId}:${INSTANCE_ID}] PID ${process.pid} ` +
            `escuchando en :${PORT} (threadpool=${process.env.UV_THREADPOOL_SIZE || '4'})`
        );
    });

    // Apagado ordenado del worker al recibir SIGTERM del primary.
    process.on('SIGTERM', () => {
        console.log(`[worker ${workerId}:${INSTANCE_ID}] SIGTERM — cerrando server y conexiones.`);
        server.close(() => {
            redis.disconnect();
            dbPool.end().finally(() => process.exit(0));
        });
    });
}
