const { describe, test, beforeEach } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');
const { db } = require('../src/db/database');
const authService = require('../src/services/auth_service');
const { instances } = require('../src/middleware/rate_limiter');

async function withServer(fn) {
  const server = http.createServer(app);
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const addr = server.address();
  const baseUrl = `http://127.0.0.1:${addr.port}`;
  try {
    await fn(baseUrl);
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
}

describe('Session Refresh & Rate-Limiter Lockout Guard', () => {
  beforeEach(() => {
    db.clearAll();
    instances.authSessionLimiter.reset();
    instances.authLoginLimiter.reset();
  });

  test('1. POST /api/auth/refresh renews session cleanly and allows subsequent DELETE /api/account', async () => {
    const { user } = authService.createGuest({ displayName: 'Darpan' });
    const recoveryKey = user.recoveryKey;

    await withServer(async (baseUrl) => {
      const refreshRes = await fetch(`${baseUrl}/api/auth/refresh`, {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          recoveryKey,
          kithId: user.kithId,
          userId: user.id,
        }),
      });
      assert.equal(refreshRes.status, 200);
      const refreshBody = await refreshRes.json();
      assert.ok(refreshBody.data.token);

      const delRes = await fetch(`${baseUrl}/api/account`, {
        method: 'DELETE',
        headers: { Authorization: `Bearer ${refreshBody.data.token}` },
      });
      assert.equal(delRes.status, 200);
    });
  });

  test('2. authSessionLimiter uses 60s window (never 660s) and permits > 35 refresh requests/min without lockout', async () => {
    const { user } = authService.createGuest({ displayName: 'BurstUser' });
    const recoveryKey = user.recoveryKey;

    await withServer(async (baseUrl) => {
      for (let i = 0; i < 35; i++) {
        const res = await fetch(`${baseUrl}/api/auth/refresh`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'x-test-rate-limit': '1',
          },
          body: JSON.stringify({
            recoveryKey,
            kithId: user.kithId,
            userId: user.id,
          }),
        });
        assert.equal(res.status, 200, `Request ${i + 1} should not be rate limited`);
      }

      assert.ok(instances.authSessionLimiter.windowMs <= 60 * 1000);
      assert.ok(instances.authLoginLimiter.windowMs <= 60 * 1000);
    });
  });
});
