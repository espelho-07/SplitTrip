const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');
const { createV3SocialRouter } = require('../src/v3_social/social_router');

function createMockDb() {
  const state = {
    mutations: new Set(),
    trips: new Map(),
    stays: [],
    places: [],
    expenses: new Map(),
    settlements: [],
    diary: [],
    moments: [],
    posts: [],
  };

  return {
    async query(sql, params = []) {
      const s = sql.trim();
      if (s.startsWith('INSERT INTO v3_idempotent_mutations')) {
        const [id] = params;
        if (state.mutations.has(id)) return { rows: [] };
        state.mutations.add(id);
        return { rows: [{ client_mutation_id: id }] };
      }
      if (s.startsWith('INSERT INTO v3_trips')) {
        const [id, inviteCode, name, destinationSlug, tripJson] = params;
        state.trips.set(id, {
          id,
          invite_code: inviteCode,
          name,
          destination_slug: destinationSlug,
          trip_json: JSON.parse(tripJson),
          updated_at: new Date().toISOString(),
        });
        return { rows: [] };
      }
      if (s.startsWith('UPDATE v3_trips SET trip_json')) {
        const [tripJson, id] = params;
        const row = state.trips.get(id);
        if (row) {
          row.trip_json = JSON.parse(tripJson);
          row.updated_at = new Date().toISOString();
        }
        return { rows: [] };
      }
      if (s.startsWith('SELECT trip_json FROM v3_trips WHERE UPPER(invite_code)')) {
        const code = String(params[0]).toUpperCase();
        const found = [...state.trips.values()].find((r) => r.invite_code === code);
        return { rows: found ? [{ trip_json: found.trip_json }] : [] };
      }
      if (s.startsWith('SELECT trip_json FROM v3_trips WHERE updated_at >=')) {
        const since = params[0];
        return {
          rows: [...state.trips.values()]
            .filter((r) => r.updated_at >= since)
            .map((r) => ({ trip_json: r.trip_json })),
        };
      }
      if (s.startsWith('INSERT INTO v3_trip_expenses')) {
        const [id, tripId, expenseJson] = params;
        state.expenses.set(id, {
          id,
          trip_id: tripId,
          expense_json: JSON.parse(expenseJson),
          updated_at: new Date().toISOString(),
        });
        return { rows: [] };
      }
      if (s.startsWith('SELECT expense_json FROM v3_trip_expenses WHERE trip_id')) {
        return {
          rows: [...state.expenses.values()]
            .filter((r) => r.trip_id === params[0])
            .map((r) => ({ expense_json: r.expense_json })),
        };
      }
      if (s.startsWith('SELECT expense_json FROM v3_trip_expenses WHERE updated_at >=')) {
        return {
          rows: [...state.expenses.values()]
            .filter((r) => r.updated_at >= params[0])
            .map((r) => ({ expense_json: r.expense_json })),
        };
      }
      if (s.startsWith('INSERT INTO v3_trip_moments')) {
        const [id, authorId, authorName, tripId, destinationSlug, locationSpot, caption, photoPath, visibility] = params;
        if (!state.moments.some((m) => m.id === id)) {
          state.moments.push({
            id,
            author_id: authorId,
            author_name: authorName,
            trip_id: tripId,
            destination_slug: destinationSlug,
            location_spot: locationSpot,
            caption,
            photo_path: photoPath,
            visibility,
            created_at: new Date().toISOString(),
          });
        }
        return { rows: [] };
      }
      if (s.startsWith('SELECT * FROM v3_trip_moments WHERE trip_id')) {
        return { rows: state.moments.filter((m) => m.trip_id === params[0]) };
      }
      if (s.startsWith('SELECT * FROM v3_trip_moments WHERE created_at >=')) {
        return { rows: state.moments.filter((m) => m.created_at >= params[0]) };
      }
      if (s.includes('v3_trip_stays')) return { rows: state.stays };
      if (s.includes('v3_trip_places')) return { rows: state.places };
      if (s.includes('v3_trip_settlements')) return { rows: state.settlements };
      if (s.includes('v3_diary_entries')) return { rows: state.diary };
      if (s.includes('v3_social_posts')) return { rows: state.posts };
      return { rows: [] };
    },
  };
}

function startTestServer() {
  const app = express();
  app.use(express.json());
  app.use('/v3/social', createV3SocialRouter({ db: createMockDb() }));
  const server = http.createServer(app);
  return new Promise((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address();
      resolve({
        server,
        baseUrl: `http://127.0.0.1:${addr.port}/v3/social`,
      });
    });
  });
}

test('Kith v3 social_router: /sync idempotency, /trips/join, and /sync/delta', async (t) => {
  const { server, baseUrl } = await startTestServer();
  t.after(() => server.close());

  const nowIso = new Date().toISOString();

  // 1. Push trip, expense, and moment mutations
  const syncResp = await fetch(`${baseUrl}/sync`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      mutations: [
        {
          clientMutationId: 'mut_trip_1',
          entityType: 'trip',
          entityId: 'trip_goa_e2e',
          payload: {
            id: 'trip_goa_e2e',
            name: 'Goa E2E',
            description: 'Goa • 1 travelers',
            emoji: '🌴',
            inviteCode: 'GOA777',
            creatorId: 'usr_darpan',
            members: [
              { id: 'mbr_1', userId: 'usr_darpan', displayName: 'Darpan', role: 'creator' },
            ],
            createdAt: nowIso,
            updatedAt: nowIso,
          },
        },
        {
          clientMutationId: 'mut_exp_1',
          entityType: 'expense',
          entityId: 'exp_goa_1',
          payload: {
            id: 'exp_goa_1',
            tripId: 'trip_goa_e2e',
            title: 'Beach Dinner',
            amountInPaise: 150000,
            paidByMemberId: 'mbr_1',
            createdAt: nowIso,
            updatedAt: nowIso,
          },
        },
        {
          clientMutationId: 'mut_mom_1',
          entityType: 'moment',
          entityId: 'mom_goa_1',
          payload: {
            authorId: 'usr_darpan',
            authorName: 'Darpan',
            tripId: 'trip_goa_e2e',
            destinationSlug: 'goa',
            locationSpot: 'Baga Sunset',
            caption: 'Warm breeze',
            photoPath: 'gradient:0',
            visibility: 'publicCommunity',
          },
        },
      ],
    }),
  });

  assert.equal(syncResp.status, 200);
  const syncBody = await syncResp.json();
  assert.deepEqual(
    syncBody.synced.map((s) => s.status),
    ['synced', 'synced', 'synced']
  );

  // 2. Replay same clientMutationId -> already_processed
  const replayResp = await fetch(`${baseUrl}/sync`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      mutations: [
        {
          clientMutationId: 'mut_trip_1',
          entityType: 'trip',
          entityId: 'trip_goa_e2e',
          payload: { name: 'Duplicate Attempt' },
        },
      ],
    }),
  });
  assert.equal(replayResp.status, 200);
  const replayBody = await replayResp.json();
  assert.equal(replayBody.synced[0].status, 'already_processed');

  // 3. Join trip by 6-char inviteCode
  const joinResp = await fetch(`${baseUrl}/trips/join`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      inviteCode: 'goa777',
      userId: 'usr_aanya',
      displayName: 'Aanya',
    }),
  });
  assert.equal(joinResp.status, 200);
  const joinBody = await joinResp.json();
  assert.equal(joinBody.trip.id, 'trip_goa_e2e');
  assert.equal(joinBody.trip.members.length, 2);
  assert.equal(joinBody.expenses.length, 1);
  assert.equal(joinBody.moments.length, 1);

  // 4. Delta pull returns synced entities and respects ?since=
  const deltaResp = await fetch(`${baseUrl}/sync/delta`);
  assert.equal(deltaResp.status, 200);
  const deltaBody = await deltaResp.json();
  assert.equal(deltaBody.trips.length, 1);
  assert.equal(deltaBody.expenses.length, 1);
  assert.equal(deltaBody.moments.length, 1);

  const futureIso = new Date(Date.now() + 60_000).toISOString();
  const futureDeltaResp = await fetch(
    `${baseUrl}/sync/delta?since=${encodeURIComponent(futureIso)}`
  );
  assert.equal(futureDeltaResp.status, 200);
  const futureDeltaBody = await futureDeltaResp.json();
  assert.equal(futureDeltaBody.trips.length, 0);
  assert.equal(futureDeltaBody.expenses.length, 0);
  assert.equal(futureDeltaBody.moments.length, 0);
});
