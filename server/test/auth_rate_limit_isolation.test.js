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

describe('Auth Rate-Limiter Isolation & Carrier NAT Burst Guard', () => {
  beforeEach(() => {
    db.clearAll();
    Object.values(instances).forEach((inst) => inst.reset());
  });

  test('1. Brute-force login limit on /kith-login does NOT lock out /api/auth/refresh or /api/auth/status or DELETE /api/account', async () => {
    const { user, token } = authService.createGuest({ displayName: 'Darpan' });
    const recoveryKey = user.recoveryKey;

    await withServer(async (baseUrl) => {
      // Exhaust authLoginLimiter via 120 /kith-login hits on test IP
      for (let i = 0; i < 120; i++) {
        const res = await fetch(`${baseUrl}/api/auth/kith-login`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'x-test-rate-limit': '1',
          },
          body: JSON.stringify({ recoveryKey: 'KITH-FAIL-0000' }),
        });
        assert.notEqual(res.status, 429, `Attempt ${i + 1} should fit inside login burst allowance`);
      }

      // 121st /kith-login -> HTTP 429 with <= 60s Retry-After (never 156s or 660s)
      const blockedLogin = await fetch(`${baseUrl}/api/auth/kith-login`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-test-rate-limit': '1',
        },
        body: JSON.stringify({ recoveryKey: 'KITH-FAIL-0000' }),
      });
      assert.equal(blockedLogin.status, 429);
      const retryAfter = Number(blockedLogin.headers.get('retry-after'));
      assert.ok(retryAfter >= 1 && retryAfter <= 60, `Expected 1..60s Retry-After, got ${retryAfter}`);

      // Meanwhile /api/auth/refresh & /api/auth/status & DELETE /api/account remain accessible!
      const refreshRes = await fetch(`${baseUrl}/api/auth/refresh`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-test-rate-limit': '1',
        },
        body: JSON.stringify({ recoveryKey, kithId: user.kithId, userId: user.id }),
      });
      assert.equal(refreshRes.status, 200);
      const freshToken = (await refreshRes.json()).data.token;

      const statusRes = await fetch(`${baseUrl}/api/auth/status`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-test-rate-limit': '1',
          Authorization: `Bearer ${freshToken}`,
        },
        body: JSON.stringify({ userId: user.id, recoveryKey }),
      });
      assert.equal(statusRes.status, 200);

      const delRes = await fetch(`${baseUrl}/api/account`, {
        method: 'DELETE',
        headers: {
          Authorization: `Bearer ${freshToken || token}`,
          'x-test-rate-limit': '1',
        },
      });
      assert.equal(delRes.status, 200);
    });
  });

  test('2. /api/auth/refresh is single-counted and grants isolated buckets per user on shared carrier NAT IP', async () => {
    const userA = authService.createGuest({ displayName: 'UserA' }).user;
    const userB = authService.createGuest({ displayName: 'UserB' }).user;

    await withServer(async (baseUrl) => {
      // Exhaust User A's 240/min session refresh quota behind NAT
      for (let i = 0; i < 240; i++) {
        const res = await fetch(`${baseUrl}/api/auth/refresh`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'x-test-rate-limit': '1',
          },
          body: JSON.stringify({
            recoveryKey: userA.recoveryKey,
            kithId: userA.kithId,
            userId: userA.id,
          }),
        });
        assert.equal(res.status, 200, `User A refresh #${i + 1} should not be double-counted or blocked`);
      }

      // User A's 241st request -> 429 with <= 60s Retry-After
      const userABlocked = await fetch(`${baseUrl}/api/auth/refresh`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-test-rate-limit': '1',
        },
        body: JSON.stringify({
          recoveryKey: userA.recoveryKey,
          kithId: userA.kithId,
          userId: userA.id,
        }),
      });
      assert.equal(userABlocked.status, 429);
      const retryAfter = Number(userABlocked.headers.get('retry-after'));
      assert.ok(retryAfter >= 1 && retryAfter <= 60);

      // User B on the EXACT SAME IP is unaffected and succeeds cleanly!
      const userBRes = await fetch(`${baseUrl}/api/auth/refresh`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-test-rate-limit': '1',
        },
        body: JSON.stringify({
          recoveryKey: userB.recoveryKey,
          kithId: userB.kithId,
          userId: userB.id,
        }),
      });
      assert.equal(userBRes.status, 200);
    });
  });

  test('3. /api/auth/refresh also supports renewing active Bearer session cleanly', async () => {
    const { token, user } = authService.createGuest({ displayName: 'TokenUser' });

    await withServer(async (baseUrl) => {
      const res = await fetch(`${baseUrl}/api/auth/refresh`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          Authorization: `Bearer ${token}`,
        },
        body: JSON.stringify({ kithId: user.kithId, userId: user.id }),
      });
      assert.equal(res.status, 200);
      const body = await res.json();
      assert.ok(body.data.token);
      assert.equal(body.data.user.kithId, user.kithId);
    });
  });

  test('4. /api/auth/sync-guest isolates buckets per user id on shared carrier NAT IP', async () => {
    await withServer(async (baseUrl) => {
      for (let i = 0; i < 240; i++) {
        const res = await fetch(`${baseUrl}/api/auth/sync-guest`, {
          method: 'POST',
          headers: {
            'Content-Type': 'application/json',
            'x-test-rate-limit': '1',
          },
          body: JSON.stringify({
            id: 'usr_nat_sync_a',
            displayName: 'NatUserA',
            recoveryKey: 'KITH-NATA-0001',
          }),
        });
        assert.equal(res.status, 200);
      }

      const blockedA = await fetch(`${baseUrl}/api/auth/sync-guest`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-test-rate-limit': '1',
        },
        body: JSON.stringify({
          id: 'usr_nat_sync_a',
          displayName: 'NatUserA',
          recoveryKey: 'KITH-NATA-0001',
        }),
      });
      assert.equal(blockedA.status, 429);

      const userBRes = await fetch(`${baseUrl}/api/auth/sync-guest`, {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
          'x-test-rate-limit': '1',
        },
        body: JSON.stringify({
          id: 'usr_nat_sync_b',
          displayName: 'NatUserB',
          recoveryKey: 'KITH-NATB-0002',
        }),
      });
      assert.equal(userBRes.status, 200);
    });
  });
});
