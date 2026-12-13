const test = require('node:test');
const assert = require('node:assert');
const tripService = require('../src/services/trip_service');
const expenseService = require('../src/services/expense_service');
const { db } = require('../src/db/database');

test.beforeEach(() => {
  db.clearAll();
});

test('Membership Sync Resilience & Auto-Healing (Manali Trek Scenario)', async (t) => {
  const darpan = { id: 'usr_darpan', displayName: 'Darpan Parmar', avatarUrl: null };
  const neel = { id: 'usr_neel', displayName: 'Neel Vyas', avatarUrl: null };

  await t.test('1. addMember does NOT create duplicate virtual member if user already joined and claimed', () => {
    // Step 1: Darpan creates trip
    const trip = tripService.createTrip(darpan, {
      name: 'Manali Trek',
    });

    // Step 2: Neel joins via invite code
    const joinedTrip = tripService.joinTripByCode(neel, trip.inviteCode);
    assert.strictEqual(joinedTrip.members.length, 2);

    const neelMember = joinedTrip.members.find((m) => m.displayName === 'Neel Vyas');
    assert.ok(neelMember);
    assert.strictEqual(neelMember.isClaimed, true);
    assert.strictEqual(neelMember.isVirtual, false);
    assert.strictEqual(neelMember.userId, 'usr_neel');

    // Step 3: Darpan's client flushes outbox mutation addMember('Neel Vyas')
    const updatedTrip = tripService.addMember(trip.id, darpan.id, {
      displayName: 'Neel Vyas',
    });

    // Must NOT add a 3rd member or downgrade Neel to virtual!
    assert.strictEqual(updatedTrip.members.length, 2);
    const finalNeel = updatedTrip.members.find((m) => m.displayName === 'Neel Vyas');
    assert.strictEqual(finalNeel.id, neelMember.id);
    assert.strictEqual(finalNeel.isClaimed, true);
    assert.strictEqual(finalNeel.isVirtual, false);
    assert.strictEqual(finalNeel.userId, 'usr_neel');
  });

  await t.test('2. Automatic member deduplication merges duplicate placeholder and re-links expenses', () => {
    const trip = tripService.createTrip(darpan, {
      name: 'Manali Trek',
    });

    // Artificially simulate a legacy state where both claimed and unclaimed Neel existed
    const claimedNeel = {
      id: 'mbr_neel_claimed',
      tripId: trip.id,
      userId: 'usr_neel',
      displayName: 'Neel Vyas',
      role: 'member',
      status: 'claimed',
      isClaimed: true,
      isVirtual: false,
      joinedAt: new Date().toISOString(),
    };
    const virtualNeel = {
      id: 'mbr_neel_virtual',
      tripId: trip.id,
      userId: 'unclaimed_neel',
      displayName: 'Neel Vyas',
      role: 'member',
      status: 'unclaimed',
      isClaimed: false,
      isVirtual: true,
      joinedAt: new Date().toISOString(),
    };
    db.insert('trip_members', claimedNeel);
    db.insert('trip_members', virtualNeel);

    // Stay expense was linked to virtualNeel
    const stayExpense = {
      id: 'exp_stay',
      tripId: trip.id,
      title: 'Stay',
      amountInPaise: 250000,
      paidById: 'mbr_darpan',
      splits: [
        { memberId: 'mbr_darpan', amountInPaise: 125000 },
        { memberId: 'mbr_neel_virtual', amountInPaise: 125000 },
      ],
      createdAt: new Date().toISOString(),
      updatedAt: new Date().toISOString(),
      isDeleted: false,
    };
    db.insert('expenses', stayExpense);

    // Call reconcileDuplicateMembers — must NOT silently merge distinct members by displayName
    const healedTrip = tripService.reconcileDuplicateMembers(trip.id);
    assert.strictEqual(healedTrip.members.length, 3);

    const activeNeel = healedTrip.members.find((m) => m.id === 'mbr_neel_claimed');
    assert.ok(activeNeel);
    assert.strictEqual(activeNeel.isClaimed, true);

    const remainingVirtualNeel = healedTrip.members.find((m) => m.id === 'mbr_neel_virtual');
    assert.ok(remainingVirtualNeel);
    assert.strictEqual(remainingVirtualNeel.isVirtual, true);

    // Original expense remains accurately linked to mbr_neel_virtual
    const updatedExpense = db.get('expenses', 'exp_stay');
    assert.strictEqual(updatedExpense.splits[1].memberId, 'mbr_neel_virtual');
  });

  await t.test('3. updateExpense auto-creates missing expense gracefully without throwing 404', () => {
    const trip = tripService.createTrip(darpan, {
      name: 'Manali Trek',
    });
    tripService.joinTripByCode(neel, trip.inviteCode);
    const darpanMember = db.findOne('trip_members', (m) => m.tripId === trip.id && m.userId === darpan.id);

    // Client sends PUT for an expense that is not yet on server
    const result = expenseService.updateExpense(
      darpan,
      trip.id,
      'exp_new_client_01',
      {
        title: 'Stay in Manali',
        amountInPaise: 250000,
        paidById: darpanMember.id,
        splitType: 'equal',
      }
    );

    assert.ok(result.expense);
    assert.strictEqual(result.expense.id, 'exp_new_client_01');
    assert.strictEqual(result.expense.amountInPaise, 250000);
    assert.strictEqual(result.expense.title, 'Stay in Manali');
  });

  await t.test('4. createExpense resolves split by display name if temporary ID was not translated', () => {
    const trip = tripService.createTrip(darpan, {
      name: 'Manali Trek',
    });
    tripService.joinTripByCode(neel, trip.inviteCode);
    const neelMember = db.findOne('trip_members', (m) => m.tripId === trip.id && m.userId === neel.id);
    const darpanMember = db.findOne('trip_members', (m) => m.tripId === trip.id && m.userId === darpan.id);

    const result = expenseService.createExpense(
      darpan,
      trip.id,
      {
        id: 'exp_dinner_01',
        title: 'Dinner',
        amountInPaise: 100000,
        paidById: darpanMember.id,
        splits: [
          { memberId: darpanMember.id, amountInPaise: 50000 },
          { memberId: 'mbr_temporary_local_id', displayName: 'Neel Vyas', amountInPaise: 50000 },
        ],
      }
    );

    assert.ok(result.expense);
    // Split should have resolved to real neelMember.id, NOT created a new phantom virtual member
    assert.strictEqual(result.expense.splits[1].memberId, neelMember.id);
    const allMembers = db.find('trip_members', (m) => m.tripId === trip.id);
    assert.strictEqual(allMembers.length, 2);
  });
});
