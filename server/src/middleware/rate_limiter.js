'use strict';

/**
 * In-memory sliding-window rate limiter.
 * Tracks request counts per bucket (IP or authenticated userId).
 * Returns HTTP 429 Too Many Requests with standard Retry-After header.
 */
class RateLimiter {
  constructor({ windowMs = 60 * 1000, max = 100, name = 'default', keyGenerator = null } = {}) {
    this.windowMs = windowMs;
    this.max = max;
    this.name = name;
    this.keyGenerator = keyGenerator;
    this.hits = new Map(); // key -> { count, resetTime }

    // Periodic sweep every 5 minutes to avoid memory leaks
    this._cleanupInterval = setInterval(() => this._cleanup(), 5 * 60 * 1000);
    if (this._cleanupInterval && this._cleanupInterval.unref) {
      this._cleanupInterval.unref();
    }
  }

  _cleanup() {
    const now = Date.now();
    for (const [key, record] of this.hits.entries()) {
      if (now > record.resetTime) {
        this.hits.delete(key);
      }
    }
  }

  middleware() {
    return (req, res, next) => {
      // Allow bypass in test mode unless X-Test-Rate-Limit header is explicitly set
      if (process.env.NODE_ENV === 'test' && !req.headers['x-test-rate-limit']) {
        return next();
      }

      let clientKey = null;
      if (typeof this.keyGenerator === 'function') {
        clientKey = this.keyGenerator(req);
      }
      if (!clientKey) {
        clientKey = _resolveDefaultClientKey(req);
      }
      const key = `${this.name}:${clientKey}`;
      const now = Date.now();

      let record = this.hits.get(key);
      if (!record || now > record.resetTime) {
        record = { count: 0, resetTime: now + this.windowMs };
        this.hits.set(key, record);
      }

      if (record.count >= this.max) {
        const retryAfterSec = Math.max(1, Math.ceil((record.resetTime - now) / 1000));
        res.setHeader('Retry-After', retryAfterSec);
        return res.status(429).json({
          error: {
            code: 'RATE_LIMIT_EXCEEDED',
            message: `Too many requests for ${this.name}. Please retry after ${retryAfterSec} seconds.`,
            retryAfterSeconds: retryAfterSec,
          },
        });
      }

      record.count += 1;
      next();
    };
  }

  reset() {
    this.hits.clear();
  }
}

function _resolveSessionUserId(req) {
  if (req?.user?.id) return req.user.id;
  try {
    const authHeader = req?.headers?.authorization;
    if (typeof authHeader === 'string' && authHeader.startsWith('Bearer ')) {
      const token = authHeader.substring(7).trim();
      if (token) {
        const { db } = require('../db/database');
        const session = db.findOne('sessions', (s) => s.token === token);
        if (session?.userId) {
          return session.userId;
        }
      }
    }
  } catch (_) {}
  return null;
}

function _resolveDefaultClientKey(req) {
  const sessionUserId = _resolveSessionUserId(req);
  if (sessionUserId) return `user:${sessionUserId}`;
  return req?.ip || req?.connection?.remoteAddress || 'unknown_client';
}

function _resolveAuthSessionKey(req) {
  const sessionUserId = _resolveSessionUserId(req);
  if (sessionUserId) return `user:${sessionUserId}`;

  const ip = req?.ip || req?.connection?.remoteAddress || 'unknown_client';
  const kithId = typeof req?.body?.kithId === 'string'
    ? req.body.kithId.trim().toUpperCase()
    : (typeof req?.query?.kithId === 'string' ? req.query.kithId.trim().toUpperCase() : '');
  const bodyUserId = typeof req?.body?.userId === 'string'
    ? req.body.userId.trim()
    : (typeof req?.body?.id === 'string'
        ? req.body.id.trim()
        : (typeof req?.query?.userId === 'string' ? req.query.userId.trim() : ''));
  const identityHint = kithId || bodyUserId;
  if (identityHint) {
    try {
      const { db } = require('../db/database');
      const knownUser = db.findOne(
        'users',
        (u) => (kithId && u.kithId === kithId) || (bodyUserId && u.id === bodyUserId),
      );
      if (knownUser?.id) {
        return `ip:${ip}:user:${knownUser.id}`;
      }
    } catch (_) {}
    if (/^[a-zA-Z0-9_-]{3,64}$/.test(identityHint)) {
      return bodyUserId && /^[a-zA-Z0-9_-]{3,64}$/.test(bodyUserId)
          ? `ip:${ip}:user:${bodyUserId}`
          : `ip:${ip}:id:${identityHint}`;
    }
  }
  return `ip:${ip}`;
}

// Configured Tiered Rate Limiters (short 1-minute windows prevent multi-minute lockouts)
const authLoginLimiter = new RateLimiter({
  name: 'auth_login',
  windowMs: 60 * 1000, // 1 minute
  max: 120, // Allows shared hostel/college Wi-Fi NAT install bursts without false 429s
  keyGenerator: (req) => `ip:${req?.ip || req?.connection?.remoteAddress || 'unknown_client'}`,
});

const authSessionLimiter = new RateLimiter({
  name: 'auth_session',
  windowMs: 60 * 1000, // 1 minute (never 156s/660s)
  max: 240, // High headroom for silent session refresh & status checks
  keyGenerator: _resolveAuthSessionKey,
});

const mutationLimiter = new RateLimiter({
  name: 'mutation',
  windowMs: 60 * 1000, // 1 minute
  max: 240, // 240 mutations / min per user/IP
});

const syncLimiter = new RateLimiter({
  name: 'sync',
  windowMs: 60 * 1000, // 1 minute
  max: 180, // 180 sync requests / min per user/IP
});

const readLimiter = new RateLimiter({
  name: 'read',
  windowMs: 60 * 1000, // 1 minute
  max: 600, // 600 reads / min per user/IP
});

module.exports = {
  RateLimiter,
  authLimiter: authSessionLimiter.middleware(),
  authLoginLimiter: authLoginLimiter.middleware(),
  authSessionLimiter: authSessionLimiter.middleware(),
  mutationLimiter: mutationLimiter.middleware(),
  syncLimiter: syncLimiter.middleware(),
  readLimiter: readLimiter.middleware(),
  instances: {
    authLimiter: authSessionLimiter,
    authLoginLimiter,
    authSessionLimiter,
    mutationLimiter,
    syncLimiter,
    readLimiter,
  },
};
