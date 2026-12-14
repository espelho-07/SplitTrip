const express = require('express');
const cors = require('cors');
const authRoutes = require('./routes/auth_routes');
const tripRoutes = require('./routes/trip_routes');
const expenseRoutes = require('./routes/expense_routes');
const personalRoutes = require('./routes/personal_routes');
const notificationRoutes = require('./routes/notification_routes');
const versionRoutes = require('./routes/version_routes');
const webRoutes = require('./routes/web_routes');
const { errorHandler } = require('./middleware/error_handler');
const { authSessionLimiter, mutationLimiter, syncLimiter, readLimiter } = require('./middleware/rate_limiter');
const { dbManager } = require('./db/db_manager');
const { storageRetentionService } = require('./services/storage_retention_service');
const env = require('./config/env');

const app = express();
app.set('trust proxy', 1);
app.disable('x-powered-by');
app.use((req, res, next) => {
  res.setHeader('X-Content-Type-Options', 'nosniff');
  res.setHeader('X-Frame-Options', 'DENY');
  next();
});

// Health Probes for Cloud Load Balancers & Render Deployments
const healthHandler = async (req, res) => {
  const start = process.hrtime();
  const isTestRunner =
    env.NODE_ENV === 'test' ||
    process.env.NODE_ENV === 'test' ||
    process.execArgv.some((arg) => arg.includes('--test')) ||
    process.argv.some((arg) => arg.includes('test'));
  const isProd = process.env.NODE_ENV === 'production' && !isTestRunner;
  const pgAdapter = dbManager.getAdapter();

  if ((pgAdapter && dbManager.isPostgresActive) || isProd) {
    try {
      if (!pgAdapter) {
        throw new Error('PostgreSQL adapter not configured in production');
      }
      await Promise.race([
        pgAdapter.query('SELECT 1'),
        new Promise((_, reject) =>
          setTimeout(() => reject(new Error('PostgreSQL health check timed out')), 3000)
        ),
      ]);
      res.status(200).json({
        status: 'ok',
        db: 'postgres_connected',
        service: 'kith-backend',
        environment: env.NODE_ENV,
        version: '1.0.0',
        timestamp: new Date().toISOString(),
        uptimeSeconds: Math.floor(process.uptime()),
      });
    } catch (err) {
      res.status(503).json({
        status: 'error',
        db: 'disconnected',
        error: isProd ? 'Database unavailable' : err.message,
      });
    }
  } else {
    res.status(200).json({
      status: 'ok',
      db: 'local_dev',
      ok: true,
      service: 'kith-backend',
      environment: env.NODE_ENV,
      version: '1.0.0',
      timestamp: new Date().toISOString(),
      uptimeSeconds: Math.floor(process.uptime()),
    });
  }

  if (env.NODE_ENV !== 'test') {
    const diff = process.hrtime(start);
    const ms = (diff[0] * 1e3 + diff[1] * 1e-6).toFixed(2);
    console.log(`[Health] ${req.method} ${req.path} ${res.statusCode} (${ms}ms)`);
  }
};

app.get('/health', healthHandler);
app.get('/healthz', healthHandler);
app.get('/api/health', healthHandler);
app.get('/api/healthz', healthHandler);
app.head('/health', healthHandler);
app.head('/healthz', healthHandler);

// Environment-aware CORS configuration
const corsOptions = {
  origin: env.NODE_ENV === 'production'
    ? (process.env.CORS_ORIGIN ? process.env.CORS_ORIGIN.split(',') : false)
    : '*',
  methods: ['GET', 'POST', 'PUT', 'PATCH', 'DELETE', 'OPTIONS', 'HEAD'],
  allowedHeaders: ['Content-Type', 'Authorization', 'X-Requested-With', 'Accept', 'X-Test-Rate-Limit', 'X-Idempotency-Key'],
};

app.use(cors(corsOptions));

// Explicit Request Body & Payload Protection (Prevents memory exhaustion attacks)
app.use(express.json({ limit: '1mb' }));
app.use(express.urlencoded({ extended: true, limit: '1mb' }));

// Structured Request Logging (omitted during unit tests to keep test output clean)
if (env.NODE_ENV !== 'test') {
  app.use((req, res, next) => {
    const start = Date.now();
    res.on('finish', () => {
      const duration = Date.now() - start;
      const path = req.path;
      // Skip noisy health and ping logs in production
      const isHealthPath = path === '/health' || path === '/healthz' || path === '/api/health' || path === '/api/healthz' || path === '/';
      if (!isHealthPath) {
        const logEntry = {
          timestamp: new Date().toISOString(),
          method: req.method,
          path: req.originalUrl,
          statusCode: res.statusCode,
          durationMs: duration,
        };
        process.stdout.write(`${JSON.stringify(logEntry)}\n`);
      }
    });
    next();
  });
}

// Readiness Check (Reports application and database subsystem readiness)
app.get('/ready', async (req, res) => {
  try {
    const result = await dbManager.checkReadiness();
    if (result.status === 'ready') {
      res.status(200).json(result);
    } else {
      res.status(503).json(result);
    }
  } catch (err) {
    const isProd = process.env.NODE_ENV === 'production';
    res.status(503).json({
      status: 'not_ready',
      service: 'kith-backend',
      error: isProd ? 'Service unavailable' : err.message,
    });
  }
});

// Periodic Storage Retention & Compaction (Every 12 hours)
if (env.NODE_ENV !== 'test') {
  setInterval(() => {
    try {
      const summary = storageRetentionService.runRetentionCycle();
      console.log('[StorageRetention] Maintenance cycle completed:', summary);
    } catch (e) {
      console.error('[StorageRetention] Maintenance error:', e.message);
    }
  }, 12 * 60 * 60 * 1000).unref?.();
}

// Mount Routes with Tiered Rate Limiting
app.use('/', webRoutes);
app.use('/api/auth', authRoutes);
app.patch('/api/users/me', mutationLimiter, require('./middleware/auth').authMiddleware, (req, res, next) => {
  try {
    const authService = require('./services/auth_service');
    const updated = authService.updateProfile(req.user.id, req.body || {});
    res.status(200).json({ data: updated });
  } catch (e) {
    next(e);
  }
});
app.patch('/api/users/me/push-token', authSessionLimiter, require('./middleware/auth').authMiddleware, (req, res, next) => {
  try {
    const { token, deviceId, platform } = req.body || {};
    if (!token) {
      return res.status(400).json({ error: { code: 'MISSING_TOKEN', message: 'FCM token required' } });
    }
    const userId = req.user.id;
    const { db } = require('./db/database');
    const now = new Date().toISOString();

    const staleTokens = db.find(
      'user_fcm_tokens',
      (r) => (r.token === token || (deviceId && r.deviceId === deviceId)) && r.userId !== userId && !r.deleted
    );
    for (const stale of staleTokens) {
      db.update('user_fcm_tokens', stale.id, { deleted: true, deletedAt: now });
    }

    const existing = db.findOne(
      'user_fcm_tokens',
      (r) => r.userId === userId && (r.deviceId === deviceId || r.token === token)
    );
    if (existing) {
      db.update('user_fcm_tokens', existing.id, {
        token,
        deviceId: deviceId || existing.deviceId,
        platform: platform || existing.platform,
        updatedAt: now,
        deleted: false,
        deletedAt: null,
      });
    } else {
      const { v4: uuidv4 } = require('uuid');
      db.insert('user_fcm_tokens', {
        id: uuidv4(),
        userId,
        token,
        deviceId: deviceId || `device_${Date.now()}`,
        platform: platform || 'android',
        createdAt: now,
        updatedAt: now,
        deleted: false,
      });
    }
    res.status(200).json({ data: { registered: true } });
  } catch (e) {
    next(e);
  }
});
app.use('/api/trips', mutationLimiter, tripRoutes);
app.use('/api/trips/:tripId/expenses', mutationLimiter, expenseRoutes);
app.use('/api/personal', mutationLimiter, personalRoutes);
app.use('/api/notifications', readLimiter, notificationRoutes);
if (process.env.ENABLE_IPO_MODULE === 'true') {
  const ipoRoutes = require('./routes/ipo_routes');
  app.use('/api/ipos', readLimiter, ipoRoutes);
  app.use('/api/ipo', readLimiter, ipoRoutes);
}
app.use('/api/app/version', versionRoutes);
app.use('/api/version', versionRoutes);

// DELETE /api/account - Canonical Google Play account & cloud data deletion endpoint
app.delete('/api/account', require('./middleware/auth').authMiddleware, (req, res, next) => {
  try {
    const authService = require('./services/auth_service');
    const { realtimeHub } = require('./realtime/websocket_hub');
    const result = authService.deleteAccount(req.user.id, realtimeHub);
    res.status(200).json({
      status: result.status,
      deletedAt: result.deletedAt,
      data: result,
    });
  } catch (e) {
    next(e);
  }
});

// GET /api/settlements/pending - User pending settlement verifications
app.get('/api/settlements/pending', require('./middleware/auth').authMiddleware, (req, res, next) => {
  try {
    const notificationService = require('./services/notification_service');
    const result = notificationService.getPendingSettlementsForUser(req.user.id);
    res.status(200).json({ data: result });
  } catch (e) {
    next(e);
  }
});

// Fallback 404 for unhandled API routes
app.use('/api/*', (req, res) => {
  res.status(404).json({
    error: {
      code: 'ROUTE_NOT_FOUND',
      message: `The requested path ${req.originalUrl} was not found on this server.`,
    },
  });
});

// Central Error Handler
app.use(errorHandler);

module.exports = app;
