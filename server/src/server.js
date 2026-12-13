const http = require('http');
const app = require('./app');
const env = require('./config/env');
const { dbManager } = require('./db/db_manager');
const { dbMaintenanceService } = require('./services/db_maintenance_service');
const { realtimeHub } = require('./realtime/websocket_hub');

console.log('[Kith] Starting server...');

const server = http.createServer(app);

// Attach WebSocket Hub to HTTP server (does not block HTTP health probes)
realtimeHub.attach(server);

async function startServer() {
  const port = Number(process.env.PORT) || env.PORT || 10000;
  const host = process.env.HOST || '0.0.0.0';

  // Bind and start listening immediately so Render health checks succeed without startup race conditions
  server.listen(port, host, async () => {
    console.log(`[Kith] HTTP server listening on http://${host}:${port}`);
    console.log(`[Kith] Health endpoint available at /health`);
    console.log(`[Kith] WebSocket Hub active at ws://${host}:${port}/ws`);

    // Perform database initialization and migrations asynchronously with timeout protection
    try {
      await dbManager.init();
      dbMaintenanceService.start();
      console.log('[Kith] Application ready');
    } catch (err) {
      console.error('[Kith] Database initialization error:', err.stack || err.message);
      if (process.env.NODE_ENV === 'production') {
        console.error(
          '[Kith] FATAL: Refusing to serve production traffic without initialized PostgreSQL.\n' +
          '  -> Check DATABASE_URL in Render Dashboard -> Environment.\n' +
          '  -> If using Supabase pooler, ensure the connection string is valid and reachable.'
        );
        process.exit(1);
      }
    }
  });

  server.on('error', (err) => {
    console.error('[Kith] Fatal server error:', err);
    process.exit(1);
  });
}

// Global process exception safety handlers — log full stack traces cleanly
// without crashing the entire Render instance on transient single-request errors.
process.on('unhandledRejection', (reason) => {
  const detail = reason instanceof Error ? (reason.stack || reason.message) : String(reason);
  console.error(`[Kith] [${new Date().toISOString()}] Unhandled Rejection:`, detail);
});

process.on('uncaughtException', (err) => {
  console.error(
    `[Kith] [${new Date().toISOString()}] Uncaught Exception:`,
    err && err.stack ? err.stack : err
  );
});

// Graceful shutdown handling
async function shutdownGracefully(signal) {
  console.log(`[Kith] ${signal} received, shutting down gracefully...`);
  const forceTimer = setTimeout(() => {
    console.error('[Kith] Forced shutdown after 10s timeout');
    process.exit(1);
  }, 10000);
  if (forceTimer.unref) forceTimer.unref();

  try {
    dbMaintenanceService.stop();
  } catch (_) {}

  try {
    realtimeHub.close();
  } catch (_) {}

  try {
    await dbManager.pgAdapter?.close();
  } catch (_) {}

  server.close(() => {
    console.log('[Kith] HTTP server closed.');
    process.exit(0);
  });
}

process.on('SIGTERM', () => shutdownGracefully('SIGTERM'));
process.on('SIGINT', () => shutdownGracefully('SIGINT'));

if (require.main === module) {
  startServer();
}

module.exports = server;
