const { describe, it, beforeEach, afterEach } = require('node:test');
const assert = require('node:assert/strict');

const { db } = require('../src/db/database');
const tripService = require('../src/services/trip_service');
const authService = require('../src/services/auth_service');
const { DatabaseManager } = require('../src/db/db_manager');

describe('Cloud-Canonical Single-Trip & Multi-Device Sync Engine', () => {
  const originalEnv = process.env.NODE_ENV;
  const originalDbUrl = process.env.DATABASE_URL;
  const originalDbEngine = process.env.DB_ENGINE;

  beforeEach(() => {
    db.clearAll();
  });

  afterEach(() => {
    process.env.NODE_ENV = originalEnv;
    if (originalDbUrl === undefined) {
      delete process.env.DATABASE_URL;
    } else {
      process.env.DATABASE_URL = originalDbUrl;
    }
    if (originalDbEngine === undefined) {
      delete process.env.DB_ENGINE;
    } else {
      process.env.DB_ENGINE = originalDbEngine;
    }
  });

  it('1. Production fail-fast PostgreSQL guard refuses ephemeral JSON fallback when DATABASE_URL is missing', async () => {
    process.env.NODE_ENV = 'production';
    delete process.env.DATABASE_URL;
    delete process.env.DB_ENGINE;

    const mgr = new DatabaseManager();
    await assert.rejects(
      async () => mgr.init(),
      /DATABASE_URL is required when NODE_ENV=production/
    );
    assert.equal(mgr.isReady, false);
  });

  it('2. Offline-created trip promotes idempotently by canonical trip.id with zero duplicate trips or members', () => {
    const alice = authService.createGuest({ displayName: 'Alice' }).user;
    const bob = authService.createGuest({ displayName: 'Bob' }).user;

    const canonicalTripId = 'trip_offline_canon_1';
    const membersPayload = [
      { id: 'mbr_alice_canon', userId: alice.id, displayName: 'Alice', role: 'creator', isClaimed: true, status: 'claimed' },
      { id: 'mbr_neel_canon', userId: 'unclaimed_neel', displayName: 'Neel', role: 'member', isClaimed: false, isVirtual: true, status: 'unclaimed' },
    ];

    // Phone A comes online first and pushes CREATE_TRIP
    const first = tripService.createTrip(alice, {
      id: canonicalTripId,
      inviteCode: 'CANON1',
      name: 'Spiti Valley',
      currencyCode: 'INR',
      members: membersPayload,
    });

    // Phone B (after offline QR sync) also pushes CREATE_TRIP with same canonical ID
    const second = tripService.createTrip(bob, {
      id: canonicalTripId,
      inviteCode: 'CANON1',
      name: 'Spiti Valley',
      currencyCode: 'INR',
      members: membersPayload,
    });

    assert.equal(first.id, canonicalTripId);
    assert.equal(second.id, canonicalTripId);

    const allTrips = db.find('trips', (t) => t.id === canonicalTripId);
    assert.equal(allTrips.length, 1);

    const allMembers = db.find('trip_members', (m) => m.tripId === canonicalTripId);
    assert.equal(allMembers.length, 2);
  });

  it('3. Claiming a virtual member via joinTripByCode preserves canonical member.id primary key', () => {
    const alice = authService.createGuest({ displayName: 'Alice' }).user;
    const neelUser = authService.createGuest({ displayName: 'Neel' }).user;

    const trip = tripService.createTrip(alice, {
      id: 'trip_claim_preserve',
      inviteCode: 'CLM777',
      name: 'Ladakh Ride',
      members: [
        { id: 'mbr_alice_p', userId: alice.id, displayName: 'Alice', role: 'creator', isClaimed: true, status: 'claimed' },
        { id: 'mbr_neel_p', userId: 'unclaimed_neel_p', displayName: 'Neel', role: 'member', isClaimed: false, isVirtual: true, status: 'unclaimed', claimToken: 'clm_neel_1' },
      ],
    });

    const joined = tripService.joinTripByCode(neelUser, trip.inviteCode, {
      claimMemberId: 'mbr_neel_p',
      claimToken: 'clm_neel_1',
    });

    const neelMembers = joined.members.filter((m) => m.userId === neelUser.id);
    assert.equal(neelMembers.length, 1);
    assert.equal(neelMembers[0].id, 'mbr_neel_p');
    assert.equal(neelMembers[0].isVirtual, false);
    assert.equal(neelMembers[0].isClaimed, true);
    assert.equal(joined.members.length, 2);
  });
});
