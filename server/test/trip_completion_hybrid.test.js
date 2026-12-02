const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const app = require('../src/app');

async function req(baseUrl, method, path, body = null, token = null) {
  const headers = { 'Content-Type': 'application/json' };
  if (token) headers.Authorization = `Bearer ${token}`;
  const res = await fetch(`${baseUrl}${path}`, {
    method,
    headers,
    body: body ? JSON.stringify(body) : undefined,
  });
  const json = await res.json();
  return { status: res.status, json };
}

describe('Smart Hybrid Trip Completion Endpoints', () => {
  it('supports POST /api/trips/:id/request-completion-sync and POST /api/trips/:id/complete with skippedMemberIds & forceComplete', async () => {
    const server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    const { port } = server.address();
    const baseUrl = `http://127.0.0.1:${port}`;

    try {
      const hostRes = await req(baseUrl, 'POST', '/api/auth/guest', { displayName: 'Host' });
      const hostToken = hostRes.json.data.token;

      const f1Res = await req(baseUrl, 'POST', '/api/auth/guest', { displayName: 'Friend1' });
      const f1Token = f1Res.json.data.token;
      const f1UserId = f1Res.json.data.user.id;

      const lostRes = await req(baseUrl, 'POST', '/api/auth/guest', { displayName: 'LostFriend' });
      const lostUserId = lostRes.json.data.user.id;

      const createRes = await req(
        baseUrl,
        'POST',
        '/api/trips',
        { name: 'Spiti Hybrid Test', emoji: '🏔️' },
        hostToken
      );
      assert.equal(createRes.status, 201);
      const tripId = createRes.json.data.id;
      const inviteCode = createRes.json.data.inviteCode;

      await req(baseUrl, 'POST', '/api/trips/join', { inviteCode }, f1Token);
      await req(baseUrl, 'POST', '/api/trips/join', { inviteCode }, lostRes.json.data.token);

      const tripRes = await req(baseUrl, 'GET', `/api/trips/${tripId}`, null, hostToken);
      const tripMembers = tripRes.json.data.members;
      const f1Member = tripMembers.find((m) => m.userId === f1UserId);
      const lostMember = tripMembers.find((m) => m.userId === lostUserId);

      // 1. Host requests completion sync (skipping lostMember)
      const syncReqRes = await req(
        baseUrl,
        'POST',
        `/api/trips/${tripId}/request-completion-sync`,
        {
          unSyncedMemberIds: [f1Member.id],
          skippedMemberIds: [lostMember.id],
        },
        hostToken
      );
      assert.equal(syncReqRes.status, 200);
      assert.equal(syncReqRes.json.data.requested, true);
      assert.deepEqual(syncReqRes.json.data.targetMemberIds, [f1Member.id]);
      assert.deepEqual(syncReqRes.json.data.skippedMemberIds, [lostMember.id]);

      // 2. Host force-completes with skippedMemberIds & forceComplete audit metadata
      const completeRes = await req(
        baseUrl,
        'POST',
        `/api/trips/${tripId}/complete`,
        {
          skippedMemberIds: [lostMember.id],
          forceComplete: true,
        },
        hostToken
      );
      assert.equal(completeRes.status, 200);
      assert.equal(completeRes.json.data.lifecycleState, 'completed_with_pending_changes');
      assert.deepEqual(completeRes.json.data.skippedMemberIds, [lostMember.id]);
      assert.equal(completeRes.json.data.forceComplete, true);
    } finally {
      await new Promise((resolve) => server.close(resolve));
    }
  });
});
