const crypto = require('crypto');
const { db } = require('../db/database');
const { dbManager } = require('../db/db_manager');
const { AppError } = require('../middleware/error_handler');
const notificationService = require('./notification_service');

class TripService {
  constructor(adapter = null) {
    this.adapter = adapter || dbManager.getAdapter();
  }

  _generateInviteCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    let code = '';
    for (let i = 0; i < 6; i++) {
      code += chars.charAt(crypto.randomInt(0, chars.length));
    }
    return code;
  }

  _getMembersForTrip(tripId) {
    const raw = db.find('trip_members', (m) => m.tripId === tripId && m.status !== 'merged');
    const nameSet = new Set();
    let hasDuplicates = false;
    for (const m of raw) {
      const n = (m.displayName || '').trim().toLowerCase();
      if (n && n !== 'member' && n !== 'traveler') {
        if (nameSet.has(n)) {
          hasDuplicates = true;
          break;
        }
        nameSet.add(n);
      }
    }
    if (hasDuplicates) {
      this.reconcileDuplicateMembers(tripId, false);
      return db.find('trip_members', (m) => m.tripId === tripId && m.status !== 'merged');
    }
    return raw;
  }

  _enrichTrip(trip) {
    if (!trip) return null;
    const members = this._getMembersForTrip(trip.id);
    return {
      ...trip,
      revision: trip.revision || 1,
      completionMode: trip.completionMode || null,
      startedAt: trip.startedAt || trip.createdAt,
      completedAt: trip.completedAt || null,
      completedBy: trip.completedBy || null,
      isDeletedByCreator: Boolean(trip.isDeletedByCreator),
      deletedAt: trip.deletedAt || null,
      hiddenForUserIds: Array.isArray(trip.hiddenForUserIds) ? trip.hiddenForUserIds : [],
      members: members.map((m) => {
        const u = m.userId ? (db.get('users', m.userId) || {}) : {};
        const hasRealUid = m.userId && !m.userId.startsWith('unclaimed_') && !m.userId.startsWith('virtual_');
        const isDepartedOrVirtualStatus =
          m.status === 'unclaimed' ||
          m.status === 'left_virtual' ||
          m.status === 'VIRTUAL_CONVERTED' ||
          m.isVirtual === true ||
          m.isVirtualMember === true ||
          m.role === 'virtual';
        const isClaimed = isDepartedOrVirtualStatus
          ? false
          : (typeof m.isClaimed === 'boolean' ? m.isClaimed : Boolean(hasRealUid));
        const isVirtual = (hasRealUid && isClaimed && !isDepartedOrVirtualStatus)
          ? false
          : true;
        const rawDisplayName = (m.displayName || '').trim();
        const isSyntheticPlaceholder = !rawDisplayName || /^Member(\s+[a-zA-Z0-9_-]{4,})?(\s*\(fast\))?$/i.test(rawDisplayName);
        const resolvedDisplayName = !isSyntheticPlaceholder
          ? rawDisplayName
          : ((u.displayName && u.displayName.trim()) ? u.displayName.trim() : (rawDisplayName || 'Member'));
        return {
          id: m.id,
          userId: (m.status === 'left_virtual' || m.status === 'VIRTUAL_CONVERTED') ? null : m.userId,
          displayName: resolvedDisplayName,
          avatarUrl: m.avatarUrl || null,
          role: m.role || 'member',
          status: m.status || (isClaimed ? 'claimed' : 'unclaimed'),
          isClaimed: isClaimed,
          claimToken: m.claimToken || null,
          isVirtual: isVirtual,
          isVirtualMember: isVirtual,
          mergedIntoMemberId: m.mergedIntoMemberId || null,
          joinedAt: m.joinedAt,
          lastSeenAt: m.lastSeenAt || m.joinedAt || null,
          lastSyncedRevision: m.lastSyncedRevision || trip.revision || 1,
          pendingMutationsCount: m.pendingMutationsCount || 0,
          upiId: m.upiId || u.upiId || null,
        };
      }),
    };
  }


  createTrip(user, { id, inviteCode: customInviteCode, name, description, emoji, coverGradientIndex, currencyCode, initialFriendNames = [], tripMode = 'split_only', members } = {}, realtimeHub = null) {
    if (!name || !name.trim()) {
      throw AppError.badRequest('Trip name is required');
    }

    // Check if trip with client-provided ID already exists (idempotent create / UPSERT)
    if (id) {
      const existingTrip = db.get('trips', id);
      if (existingTrip) {
        const isCreatorOrMember =
          existingTrip.creatorId === user.id ||
          !!db.findOne(
            'trip_members',
            (m) => m.tripId === id && m.userId === user.id && !m.isMerged
          );
        const knowsInviteCode =
          customInviteCode &&
          existingTrip.inviteCode &&
          this._normalizeCode(customInviteCode) === this._normalizeCode(existingTrip.inviteCode);
        if (!isCreatorOrMember && !knowsInviteCode) {
          throw AppError.forbidden('Not authorized to access or modify this existing trip');
        }
        if (Array.isArray(members) && members.length > 0) {
          const currentMembers = db.find('trip_members', (m) => m.tripId === id);
          const existingIds = new Set(currentMembers.map((m) => m.id));
          const now = new Date().toISOString();
          for (const m of members) {
            if (m && m.id && !existingIds.has(m.id)) {
              db.insert('trip_members', {
                id: m.id,
                tripId: id,
                userId: m.userId || `unclaimed_${crypto.randomUUID().replace(/-/g, '').substring(0, 8)}`,
                displayName: (m.displayName || 'Friend').trim(),
                avatarUrl: m.avatarUrl || null,
                role: m.role === 'creator' ? 'member' : (m.role || 'member'),
                status: m.status || 'unclaimed',
                isClaimed: m.isClaimed === true,
                isVirtual: m.isVirtualMember === true || m.isVirtual === true || m.isClaimed === false,
                claimToken: m.claimToken || null,
                joinedAt: m.joinedAt || now,
                lastSeenAt: now,
                lastSyncedRevision: existingTrip.revision || 1,
                pendingMutationsCount: 0,
                upiId: m.upiId || null,
              });
              existingIds.add(m.id);
            }
          }
        }
        return this._enrichTrip(existingTrip);
      }
    }

    const tripId = id && id.trim() ? id.trim() : `trip_${crypto.randomUUID().replace(/-/g, '').substring(0, 12)}`;
    let inviteCode = customInviteCode ? customInviteCode.trim().toUpperCase() : this._generateInviteCode();

    // Ensure code uniqueness (if collision with a different trip, generate unique code)
    while (db.findOne('trips', (t) => t.inviteCode === inviteCode && t.id !== tripId)) {
      inviteCode = this._generateInviteCode();
    }

    const now = new Date().toISOString();
    const trip = {
      id: tripId,
      name: name.trim(),
      description: description ? description.trim() : null,
      emoji: emoji || '✈️',
      coverGradientIndex: typeof coverGradientIndex === 'number' ? coverGradientIndex : 0,
      currencyCode: (currencyCode || 'INR').toUpperCase(),
      creatorId: user.id,
      inviteCode,
      tripMode: tripMode === 'split_and_journey' ? 'split_and_journey' : 'split_only',
      lifecycleState: 'active',
      revision: 1,
      completionMode: null,
      startedAt: now,
      completedAt: null,
      completedBy: null,
      createdAt: now,
      updatedAt: now,
    };

    db.insert('trips', trip);

    // Determine creator member ID (preserving client-generated ID when supplied)
    let creatorMemberId = `mbr_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`;
    if (Array.isArray(members) && members.length > 0) {
      const clientCreator = members.find((m) => m.userId === user.id || m.role === 'creator');
      if (clientCreator && clientCreator.id && typeof clientCreator.id === 'string' && clientCreator.id.startsWith('mbr_')) {
        creatorMemberId = clientCreator.id;
      }
    }

    // Creator membership
    const creatorMember = {
      id: creatorMemberId,
      tripId,
      userId: user.id,
      displayName: user.displayName,
      avatarUrl: user.avatarUrl || null,
      role: 'creator',
      status: 'claimed',
      isClaimed: true,
      joinedAt: now,
      lastSeenAt: now,
      lastSyncedRevision: 1,
      pendingMutationsCount: 0,
      upiId: user.upiId || null,
    };
    db.insert('trip_members', creatorMember);

    // Initial friends (unclaimed placeholders, preserving client-generated IDs and claimTokens)
    if (Array.isArray(initialFriendNames) && initialFriendNames.length > 0) {
      for (const friendName of initialFriendNames) {
        if (friendName && friendName.trim()) {
          const cleanName = friendName.trim();
          let friendMemberId = `mbr_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`;
          let friendClaimToken = `clm_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`;
          let friendUserId = `unclaimed_${crypto.randomUUID().replace(/-/g, '').substring(0, 8)}`;

          if (Array.isArray(members) && members.length > 0) {
            const clientFriend = members.find(
              (m) => m.displayName && m.displayName.trim().toLowerCase() === cleanName.toLowerCase() && m.id !== creatorMemberId
            );
            if (clientFriend) {
              if (clientFriend.id && typeof clientFriend.id === 'string' && clientFriend.id.startsWith('mbr_')) {
                friendMemberId = clientFriend.id;
              }
              if (clientFriend.claimToken) {
                friendClaimToken = clientFriend.claimToken;
              }
              if (clientFriend.userId) {
                friendUserId = clientFriend.userId;
              }
            }
          }

          const placeholderMember = {
            id: friendMemberId,
            tripId,
            userId: friendUserId,
            displayName: cleanName,
            avatarUrl: null,
            role: 'member',
            status: 'unclaimed',
            isClaimed: false,
            claimToken: friendClaimToken,
            joinedAt: now,
            lastSeenAt: now,
            lastSyncedRevision: 1,
            pendingMutationsCount: 0,
          };
          db.insert('trip_members', placeholderMember);
        }
      }
    } else if (Array.isArray(members) && members.length > 0) {
      for (const m of members) {
        if (!m || !m.displayName || m.id === creatorMemberId || m.userId === user.id || m.role === 'creator') {
          continue;
        }
        const memberId = m.id && typeof m.id === 'string' && m.id.trim()
          ? m.id.trim()
          : `mbr_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`;
        const alreadyExists = db.findOne('trip_members', (row) => row.tripId === tripId && row.id === memberId);
        if (alreadyExists) continue;
        const isClaimed = m.isClaimed === true || m.status === 'claimed';
        db.insert('trip_members', {
          id: memberId,
          tripId,
          userId: m.userId || `unclaimed_${crypto.randomUUID().replace(/-/g, '').substring(0, 8)}`,
          displayName: m.displayName.trim(),
          avatarUrl: m.avatarUrl || null,
          role: m.role || 'member',
          status: m.status || (isClaimed ? 'claimed' : 'unclaimed'),
          isClaimed,
          claimToken: m.claimToken || `clm_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`,
          joinedAt: m.joinedAt || now,
          lastSeenAt: now,
          lastSyncedRevision: 1,
          pendingMutationsCount: 0,
        });
      }
    }

    this.logActivity(tripId, {
      type: 'trip_created',
      actorId: user.id,
      actorName: user.displayName,
      description: `${user.displayName} created the trip "${name.trim()}"`,
      metadata: { tripId, emoji: trip.emoji },
    });

    const enriched = this._enrichTrip(trip);

    if (realtimeHub) {
      realtimeHub.broadcastToUser(user.id, 'trip_created', { trip: enriched });
    }

    return enriched;
  }

  logActivity(tripId, { type, actorId, actorName, description, metadata = {} }) {
    const id = `act_${crypto.randomUUID().replace(/-/g, '').substring(0, 12)}`;
    const activity = {
      id,
      tripId,
      type, // 'trip_created', 'member_joined', 'expense_added', 'expense_updated', 'expense_deleted', 'settlement_recorded', 'lifecycle_updated'
      actorId,
      actorName: actorName || 'Member',
      description,
      metadata,
      createdAt: new Date().toISOString(),
    };
    db.insert('activity_logs', activity);
    return activity;
  }

  getActivityLogs(tripId, userId, { limit = 100, offset = 0 } = {}) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === userId);
    if (!authMember) throw AppError.forbidden('Not authorized to view activity logs for this trip');

    const logs = db.find('activity_logs', (a) => a.tripId === tripId);
    const sorted = logs.sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
    const safeLimit = Math.min(200, Math.max(1, parseInt(limit, 10) || 100));
    const safeOffset = Math.max(0, parseInt(offset, 10) || 0);
    return sorted.slice(safeOffset, safeOffset + safeLimit);
  }

  getTripById(tripId, userId) {
    const trip = db.get('trips', tripId);
    if (!trip) {
      throw AppError.notFound('Trip not found');
    }
    if (Array.isArray(trip.hiddenForUserIds) && trip.hiddenForUserIds.includes(userId)) {
      throw AppError.notFound('Trip not found');
    }

    const membership = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === userId);
    if (!membership) {
      throw AppError.forbidden('You are not a member of this trip');
    }

    return this._enrichTrip(trip);
  }

  getUserTrips(userId) {
    const memberships = db.find('trip_members', (m) => m.userId === userId);
    const tripIds = new Set(memberships.map((m) => m.tripId));

    const trips = [];
    for (const tripId of tripIds) {
      const trip = db.get('trips', tripId);
      if (trip && !(Array.isArray(trip.hiddenForUserIds) && trip.hiddenForUserIds.includes(userId))) {
        trips.push(this._enrichTrip(trip));
      }
    }

    // Sort newest first
    return trips.sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
  }

  /**
   * Returns creator-deleted trips residing in the creator's Deleted Trips bin.
   */
  getDeletedTripsForCreator(userId) {
    const deletedTrips = db.find('trips', (t) => {
      if (!t || !t.isDeletedByCreator) return false;
      if (t.creatorId === userId) return true;
      const creatorMember = db.findOne(
        'trip_members',
        (m) => m.tripId === t.id && m.userId === userId && m.role === 'creator'
      );
      return Boolean(creatorMember);
    });
    return deletedTrips
      .map((t) => this._enrichTrip(t))
      .sort((a, b) => new Date(b.deletedAt || b.updatedAt) - new Date(a.deletedAt || a.updatedAt));
  }

  /**
   * Creator-only: Reopens a deleted (or completed) trip back to `active`,
   * clearing `isDeletedByCreator` / `deletedAt` and restoring access for everyone.
   */
  reopenTrip(tripId, currentUserId, { requestId = null } = {}, realtimeHub = null) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne(
      'trip_members',
      (m) => m.tripId === tripId && m.userId === currentUserId && !m.isMerged && m.status !== 'merged'
    );
    const isCreator = trip.creatorId === currentUserId || (authMember && authMember.role === 'creator');
    if (!isCreator) {
      throw AppError.forbidden('Only the trip creator can reopen this trip');
    }

    const now = new Date().toISOString();
    const hiddenSet = new Set(Array.isArray(trip.hiddenForUserIds) ? trip.hiddenForUserIds : []);
    hiddenSet.delete(currentUserId);

    let updatedTrip;
    db.runInTransaction(() => {
      updatedTrip = db.update('trips', tripId, {
        lifecycleState: 'active',
        isDeletedByCreator: false,
        deletedAt: null,
        hiddenForUserIds: Array.from(hiddenSet),
        revision: (trip.revision || 1) + 1,
        updatedAt: now,
      });

      const pendingRequests = db.find(
        'trip_reopening_requests',
        (r) => r.tripId === tripId && r.status === 'PENDING' && (!requestId || r.id === requestId)
      );
      for (const req of pendingRequests) {
        db.update('trip_reopening_requests', req.id, {
          status: 'APPROVED',
          reviewedBy: currentUserId,
          reviewedAt: now,
          updatedAt: now,
        });
      }

      db.insert('trip_lifecycle_history', {
        id: 'tlh_' + crypto.randomUUID().replace(/-/g, '').substring(0, 12),
        tripId,
        previousStatus: trip.isDeletedByCreator ? 'deleted' : (trip.lifecycleState || 'completed'),
        newStatus: 'active',
        changedBy: currentUserId,
        reason: 'Reopened by trip creator',
        relatedRequestId: requestId || null,
        createdAt: now,
      });
    });

    const actorName = (authMember && authMember.displayName) || (db.get('users', currentUserId) || {}).displayName || 'Trip Owner';
    const enriched = this._enrichTrip(updatedTrip);

    this.logActivity(tripId, {
      type: 'trip_reopened',
      actorId: currentUserId,
      actorName,
      description: `${actorName} reopened "${trip.name}"`,
      metadata: { tripId, requestId: requestId || null },
    });

    notificationService.notifyTripReopened({
      trip: enriched,
      actor: { id: currentUserId, displayName: actorName },
      realtimeHub,
    });

    if (realtimeHub) {
      const payload = {
        tripId,
        reviewedByUserId: currentUserId,
        reviewedByName: actorName,
        trip: enriched,
        timestamp: now,
      };
      realtimeHub.broadcastToTrip(tripId, 'trip_reopened', payload);
      for (const m of enriched.members || []) {
        if (m.userId && m.userId !== currentUserId && !m.isVirtual && !m.userId.startsWith('unclaimed_')) {
          realtimeHub.broadcastToUser(m.userId, 'trip_reopened', payload);
        }
      }
    }

    return enriched;
  }

  _normalizeCode(raw) {
    if (!raw) return '';
    return raw.toString().trim().toUpperCase().replace(/[\s\-]/g, '');
  }

  _findTripByAnyCode(cleanCode) {
    if (!cleanCode) return null;
    const found = db.findOne('trips', (t) => {
      const inv = this._normalizeCode(t.inviteCode || t.invite_code);
      const legacy = this._normalizeCode(t.tripCode || t.trip_code);
      const idNorm = this._normalizeCode(t.id);
      return (
        (inv && inv === cleanCode) ||
        (legacy && legacy === cleanCode) ||
        (idNorm && idNorm === cleanCode)
      );
    });
    if (found && !found.inviteCode) {
      return db.update('trips', found.id, { inviteCode: cleanCode });
    }
    return found;
  }

  getTripPreviewByCode(inviteCode) {
    if (!inviteCode || !inviteCode.toString().trim()) {
      throw AppError.badRequest('Join code is required');
    }

    const cleanCode = this._normalizeCode(inviteCode);
    const trip = this._findTripByAnyCode(cleanCode);

    if (!trip) {
      throw AppError.notFound('No trip found for this invite code');
    }

    const state = (trip.lifecycleState || trip.status || 'active').toLowerCase();
    if (
      state === 'completed' ||
      state === 'completed_with_pending_changes' ||
      trip.isDeletedByCreator === true
    ) {
      throw new AppError(410, 'TRIP_ALREADY_COMPLETED', 'This trip has already been completed');
    }

    const creator = db.get('users', trip.creatorId);
    const members = this._getMembersForTrip(trip.id);

    const unclaimedMembers = members
      .filter((m) =>
        !m.isMerged &&
        m.status !== 'merged' &&
        (
          m.status === 'unclaimed' ||
          m.status === 'left_virtual' ||
          m.status === 'VIRTUAL_CONVERTED' ||
          m.isClaimed === false ||
          m.isVirtual === true ||
          m.isVirtualMember === true ||
          !m.userId ||
          (m.userId && (m.userId.startsWith('unclaimed_') || m.userId.startsWith('virtual_')))
        )
      )
      .map((m) => ({
        id: m.id,
        displayName: m.displayName,
        avatarUrl: m.avatarUrl || null,
        isVirtual: Boolean(
          m.isVirtual ||
          m.isVirtualMember ||
          m.status === 'left_virtual' ||
          m.status === 'VIRTUAL_CONVERTED'
        ),
      }));

    return {
      id: trip.id,
      tripId: trip.id,
      name: trip.name,
      emoji: trip.emoji,
      coverGradientIndex: trip.coverGradientIndex,
      currencyCode: trip.currencyCode,
      creatorName: creator?.displayName || 'A Kith user',
      memberCount: members.length,
      lifecycleState: trip.lifecycleState,
      inviteCode: trip.inviteCode,
      unclaimedMembers,
    };
  }

  joinTripByCode(user, inviteCode, { claimMemberId, claimToken, joinAsNewMember = false, autoClaimByName = false } = {}, realtimeHub = null) {
    if (!inviteCode || !inviteCode.toString().trim()) {
      throw AppError.badRequest('Join code is required');
    }

    const cleanCode = this._normalizeCode(inviteCode);
    const trip = this._findTripByAnyCode(cleanCode);

    if (!trip) {
      throw AppError.notFound('No trip found with this code. Please check and try again.');
    }

    // Check if trip is settled/locked
    if (trip.lifecycleState === 'settled') {
      throw AppError.badRequest('This trip is already settled and closed.');
    }

    // 1. Idempotency Check: if user is already a member, return existing trip
    const existingMember = db.findOne('trip_members', (m) => m.tripId === trip.id && m.userId === user.id);
    if (existingMember) {
      return this._enrichTrip(trip);
    }

    const now = new Date().toISOString();
    let activeMember;

    // 2. Authoritative Claim Flow: claim a specific unclaimed participant placeholder
    if (claimMemberId) {
      const targetMember = db.findOne('trip_members', (m) => m.tripId === trip.id && m.id === claimMemberId);
      if (!targetMember) {
        throw AppError.notFound('Target member not found in this trip.');
      }

      // 2a. Concurrency & double claim prevention / token reuse prevention
      const isTargetClaimedByAnother =
        targetMember.status === 'claimed' &&
        targetMember.isClaimed === true &&
        targetMember.isVirtual !== true &&
        targetMember.isVirtualMember !== true &&
        targetMember.userId &&
        !targetMember.userId.startsWith('unclaimed_') &&
        !targetMember.userId.startsWith('virtual_') &&
        targetMember.userId !== user.id;
      if (isTargetClaimedByAnother) {
        throw AppError.conflict('This member participant has already been claimed.');
      }

      // 2b. Claim Token Validation:
      // If a specific claimToken was passed in the request, verify it matches
      if (claimToken && typeof claimToken === 'string' && claimToken.trim().length > 0) {
        if (targetMember.claimToken && typeof targetMember.claimToken === 'string' && targetMember.claimToken.trim().length > 0) {
          if (claimToken.trim() !== targetMember.claimToken.trim()) {
            throw AppError.forbidden('Invalid or missing claim token for this participant.');
          }
        }
      }
      // If no claimToken was passed, possession of the valid trip inviteCode authorizes
      // claiming any unclaimed participant placeholder in this trip.

      // Atomically link user identity to the existing participant record
      // Invalidate claimToken upon successful claim to prevent token reuse
      const rawTargetName = (targetMember.displayName || '').trim();
      const isTargetPlaceholder = !rawTargetName || /^Member(\s+[a-zA-Z0-9_-]{4,})?(\s*\(fast\))?$/i.test(rawTargetName);
      const claimedDisplayName = !isTargetPlaceholder
        ? rawTargetName
        : ((user.displayName && user.displayName.trim()) ? user.displayName.trim() : rawTargetName);
      db.update('trip_members', targetMember.id, {
        userId: user.id,
        kithId: user.kithId || targetMember.kithId || null,
        displayName: claimedDisplayName,
        avatarUrl: user.avatarUrl || targetMember.avatarUrl || null,
        status: 'claimed',
        isClaimed: true,
        isVirtual: false,
        isVirtualMember: false,
        leftAt: null,
        claimToken: null,
        joinedAt: now,
        lastSeenAt: now,
        upiId: user.upiId || targetMember.upiId || null,
      });
      activeMember = db.get('trip_members', targetMember.id);

      this.logActivity(trip.id, {
        type: 'member_joined',
        actorId: user.id,
        actorName: user.displayName,
        description: `${user.displayName} joined as ${targetMember.displayName}`,
        metadata: { memberId: activeMember.id, claimed: true, originalDisplayName: targetMember.displayName },
      });
    } else {
      // 3. Only auto-claim by displayName if explicitly requested AND NOT joining as new member.
      // When user taps "Join as New Member" (claimMemberId == null / joinAsNewMember == true),
      // ALWAYS insert a brand-new trip_members row (even if another member shares the same name).
      const candidateVirtual = (autoClaimByName && !joinAsNewMember)
        ? db.findOne('trip_members', (m) =>
            m.tripId === trip.id &&
            !m.isMerged &&
            m.status !== 'merged' &&
            (
              m.status === 'unclaimed' ||
              m.status === 'left_virtual' ||
              m.status === 'VIRTUAL_CONVERTED' ||
              (m.userId && (m.userId.startsWith('unclaimed_') || m.userId.startsWith('virtual_'))) ||
              !m.userId ||
              m.isClaimed === false ||
              m.isVirtual === true ||
              m.isVirtualMember === true
            ) &&
            m.displayName &&
            user.displayName &&
            m.displayName.trim().toLowerCase() === user.displayName.trim().toLowerCase()
          )
        : null;

      if (candidateVirtual) {
        // Automatically claim the matching placeholder to prevent duplicate members
        db.update('trip_members', candidateVirtual.id, {
          userId: user.id,
          kithId: user.kithId || candidateVirtual.kithId || null,
          avatarUrl: user.avatarUrl || candidateVirtual.avatarUrl || null,
          status: 'claimed',
          isClaimed: true,
          isVirtual: false,
          isVirtualMember: false,
          leftAt: null,
          claimToken: null,
          joinedAt: now,
          lastSeenAt: now,
          upiId: user.upiId || candidateVirtual.upiId || null,
        });
        activeMember = db.get('trip_members', candidateVirtual.id);

        this.logActivity(trip.id, {
          type: 'member_joined',
          actorId: user.id,
          actorName: user.displayName,
          description: `${user.displayName} joined as ${candidateVirtual.displayName}`,
          metadata: { memberId: activeMember.id, claimed: true, originalDisplayName: candidateVirtual.displayName },
        });
      } else {
        // Create fresh member record
        activeMember = {
          id: `mbr_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`,
          tripId: trip.id,
          userId: user.id,
          displayName: user.displayName,
          avatarUrl: user.avatarUrl || null,
          role: 'member',
          status: 'claimed',
          isClaimed: true,
          isVirtual: false,
          joinedAt: now,
          lastSeenAt: now,
          lastSyncedRevision: 1,
          pendingMutationsCount: 0,
          upiId: user.upiId || null,
        };
        db.insert('trip_members', activeMember);

        this.logActivity(trip.id, {
          type: 'member_joined',
          actorId: user.id,
          actorName: user.displayName,
          description: `${user.displayName} joined the trip`,
          metadata: { memberId: activeMember.id, claimed: false },
        });
      }
    }

    db.update('trips', trip.id, { updatedAt: now });

    const enriched = this._enrichTrip(trip);

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(trip.id, 'member_joined', {
        tripId: trip.id,
        member: activeMember,
        trip: enriched,
      });
      realtimeHub.broadcastToUser(user.id, 'trip_joined', {
        trip: enriched,
      });
    }

    // Dispatch member joined notifications and push alerts
    notificationService.notifyMemberJoined({
      trip: enriched,
      member: activeMember,
      actor: user,
      realtimeHub,
    });

    return enriched;
  }

  addMember(tripId, currentUserId, { id: memberId, userId: explicitUserId, displayName, claimToken: explicitClaimToken, isVirtual = true, clientMutationId = null }, realtimeHub = null) {
    return db.runInTransaction(() => {
    const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
    if (cleanMutationId) {
      const processed = db.getProcessedMutation(cleanMutationId);
      if (processed) {
        const currentTrip = db.get('trips', tripId);
        if (currentTrip) {
          return this._enrichTrip(currentTrip);
        }
      }
    }
    if (!displayName || !displayName.trim()) {
      throw AppError.badRequest('Member display name is required');
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const now = new Date().toISOString();

    let authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) {
      // Auto-heal: If user is the creator of the trip (trip.creatorId === currentUserId)
      // or if there is an unclaimed/unlinked creator or member placeholder, auto-link them!
      const isCreator = trip.creatorId === currentUserId;
      const creatorMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.role === 'creator');
      if (isCreator || (creatorMember && (!creatorMember.userId || creatorMember.userId.startsWith('unclaimed_')))) {
        if (creatorMember) {
          creatorMember.userId = currentUserId;
          creatorMember.status = 'claimed';
          creatorMember.isClaimed = true;
          db.update('trip_members', creatorMember.id, creatorMember);
          authMember = creatorMember;
        } else {
          authMember = {
            id: `mbr_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`,
            tripId,
            userId: currentUserId,
            displayName: displayName || 'Creator',
            role: 'creator',
            status: 'claimed',
            isClaimed: true,
            joinedAt: now,
          };
          db.insert('trip_members', authMember);
        }
      } else {
        throw AppError.forbidden('You are not authorized to add members to this trip');
      }
    }

    if (trip.lifecycleState === 'settled') {
      throw AppError.badRequest('Cannot add members to a settled trip');
    }

    const addingVirtual = Boolean(isVirtual) || !explicitUserId || String(explicitUserId).startsWith('unclaimed_');
    const isCreator = trip.creatorId === currentUserId || authMember.role === 'creator';
    if (addingVirtual && !isCreator) {
      throw AppError.forbidden('Only the trip creator can add virtual members');
    }
    const finalId = memberId || `mbr_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`;

    // Check if member already exists by ID (idempotency)
    const existing = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === finalId);
    if (existing) {
      if (cleanMutationId) {
        db.recordProcessedMutation({
          clientMutationId: cleanMutationId,
          tripId,
          entityId: existing.id,
          entityType: 'trip_member',
          operationType: 'addMember',
          actorUserId: currentUserId,
          result: { memberId: existing.id },
        });
      }
      return this._enrichTrip(trip);
    }

    // Check if member already exists by explicit user ID (idempotency)
    if (explicitUserId) {
      const existingByUid = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === explicitUserId);
      if (existingByUid) {
        if (cleanMutationId) {
          db.recordProcessedMutation({
            clientMutationId: cleanMutationId,
            tripId,
            entityId: existingByUid.id,
            entityType: 'trip_member',
            operationType: 'addMember',
            actorUserId: currentUserId,
            result: { memberId: existingByUid.id },
          });
        }
        return this._enrichTrip(trip);
      }
    }

    // Check if a member with the same display name already exists (idempotency & duplicate prevention)
    const cleanName = displayName.trim().toLowerCase();
    const existingByName = db.findOne('trip_members', (m) => 
      m.tripId === tripId && 
      m.status !== 'merged' &&
      (m.displayName || '').trim().toLowerCase() === cleanName
    );
    if (existingByName) {
      if (cleanMutationId) {
        db.recordProcessedMutation({
          clientMutationId: cleanMutationId,
          tripId,
          entityId: existingByName.id,
          entityType: 'trip_member',
          operationType: 'addMember',
          actorUserId: currentUserId,
          result: { memberId: existingByName.id },
        });
      }
      return this._enrichTrip(trip);
    }

    const hasRealUid = explicitUserId && !explicitUserId.startsWith('unclaimed_') && !explicitUserId.startsWith('virtual_');
    const memberIsClaimed = hasRealUid || isVirtual === false;
    const memberStatus = memberIsClaimed ? 'claimed' : 'unclaimed';
    const memberIsVirtual = memberIsClaimed ? false : (isVirtual !== false);

    const newMember = {
      id: finalId,
      tripId,
      userId: explicitUserId || `unclaimed_${crypto.randomUUID().replace(/-/g, '').substring(0, 8)}`,
      displayName: displayName.trim(),
      avatarUrl: null,
      role: 'member',
      status: memberStatus,
      isClaimed: memberIsClaimed,
      isVirtual: memberIsVirtual,
      claimToken: memberIsClaimed ? null : (explicitClaimToken || `clm_${crypto.randomUUID().replace(/-/g, '').substring(0, 10)}`),
      clientMutationId: cleanMutationId,
      joinedAt: now,
      lastSeenAt: now,
      lastSyncedRevision: 1,
      pendingMutationsCount: 0,
    };

    db.insert('trip_members', newMember);
    db.update('trips', tripId, { updatedAt: now });

    this.logActivity(tripId, {
      type: 'member_joined',
      actorId: currentUserId,
      actorName: authMember.displayName,
      description: `${authMember.displayName} added "${displayName.trim()}"`,
      metadata: { memberId: newMember.id, isUnclaimed: true },
    });

    const enriched = this._enrichTrip(trip);

    if (cleanMutationId) {
      db.recordProcessedMutation({
        clientMutationId: cleanMutationId,
        tripId,
        entityId: newMember.id,
        entityType: 'trip_member',
        operationType: 'addMember',
        actorUserId: currentUserId,
        result: { memberId: newMember.id },
      });
    }

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'member_added', {
        tripId,
        member: newMember,
        trip: enriched,
      });
    }

    return enriched;
    });
  }

  /**
   * Leave a trip without deleting expenses/splits/settlements.
   * Converts the user's trip_members row into an unclaimed VIRTUAL member (zero ledger loss).
   */
  leaveTrip(tripId, currentUserId, { clientMutationId = null } = {}, realtimeHub = null) {
    return db.runInTransaction(() => {
      const trip = db.get('trips', tripId);
      if (!trip) throw AppError.notFound('Trip not found');

      const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
      if (cleanMutationId) {
        const processed = db.getProcessedMutation(cleanMutationId);
        if (processed && processed.tripId === tripId && processed.actorUserId === currentUserId) {
          return {
            left: true,
            tripId,
            memberId: processed.entityId || null,
            convertedToVirtual: true,
            idempotent: true,
          };
        }
      }

      const userRecord = db.get('users', currentUserId);
      const userKithId = userRecord?.kithId || null;
      const member = db.findOne(
        'trip_members',
        (m) =>
          m.tripId === tripId &&
          !m.isMerged &&
          (m.userId === currentUserId || (userKithId && m.kithId === userKithId))
      );
      if (!member) {
        throw AppError.forbidden('You are not an active member of this trip');
      }

      if (
        trip.creatorId === currentUserId ||
        trip.hostId === currentUserId ||
        member.role === 'creator'
      ) {
        throw AppError.forbidden(
          "Uff! You can't leave as you are the creator",
          'CREATOR_CANNOT_LEAVE'
        );
      }

      const now = new Date().toISOString();

      // Convert leaving user's member record in-place to VIRTUAL_CONVERTED (preserves member.id & displayName)
      const rawMemberName = (member.displayName || '').trim().replace(/\s*\(fast\)$/i, '').trim();
      const isPlaceholder = !rawMemberName || /^Member(\s+[a-zA-Z0-9_-]{4,})?$/i.test(rawMemberName);
      const rawUserName = (userRecord?.displayName || '').trim().replace(/\s*\(fast\)$/i, '').trim();
      const preservedName = !isPlaceholder ? rawMemberName : (rawUserName || rawMemberName || 'Member');
      const updatedMember = {
        ...member,
        displayName: preservedName,
        userId: null,
        kithId: null,
        avatarUrl: null,
        upiId: null,
        role: 'member',
        status: 'VIRTUAL_CONVERTED',
        isClaimed: false,
        isVirtual: true,
        isVirtualMember: true,
        leftAt: now,
      };
      db.update('trip_members', member.id, updatedMember);
      db.update('trips', tripId, {
        ...trip,
        revision: (trip.revision || 1) + 1,
        updatedAt: now,
      });

      if (cleanMutationId) {
        db.recordProcessedMutation({
          clientMutationId: cleanMutationId,
          tripId,
          entityId: member.id,
          entityType: 'trip_member',
          operationType: 'leaveTrip',
          actorUserId: currentUserId,
          result: { memberId: member.id, convertedToVirtual: true },
        });
      }

      const enriched = this._enrichTrip(db.get('trips', tripId));

      if (realtimeHub) {
        // Evict leaving user's sockets from the trip room so they stop receiving updates
        const tripSockets = realtimeHub.tripRooms?.get(tripId);
        if (tripSockets) {
          for (const ws of Array.from(tripSockets)) {
            if (ws.user && ws.user.id === currentUserId) {
              tripSockets.delete(ws);
              realtimeHub.clientSubscriptions?.get(ws)?.delete(`trip:${tripId}`);
            }
          }
        }
        realtimeHub.broadcastToTrip(tripId, 'member_converted_to_virtual', {
          tripId,
          memberId: member.id,
          displayName: preservedName,
          trip: enriched,
        });
      }

      try {
        notificationService.notifyMemberLeft({
          trip: enriched,
          member: updatedMember,
          actor: userRecord || { id: currentUserId, displayName: preservedName },
        });
      } catch (err) {
        console.warn('[TripService] notifyMemberLeft notice:', err.message);
      }

      return {
        left: true,
        tripId,
        memberId: member.id,
        convertedToVirtual: true,
        trip: enriched,
      };
    });
  }

  renameMember(tripId, currentUserId, memberId, newDisplayName, realtimeHub = null, { clientMutationId = null } = {}) {
    return db.runInTransaction(() => {
    const cleanMutationId = clientMutationId ? String(clientMutationId).trim() : null;
    if (cleanMutationId) {
      const processed = db.getProcessedMutation(cleanMutationId);
      if (processed) {
        const currentTrip = db.get('trips', tripId);
        if (currentTrip) {
          return this._enrichTrip(currentTrip);
        }
      }
    }
    if (!newDisplayName || !newDisplayName.trim()) {
      throw AppError.badRequest('Member display name is required');
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not authorized for this trip');

    if (trip.creatorId !== currentUserId && authMember.role !== 'creator') {
      throw AppError.forbidden('Only the trip creator can rename members');
    }

    const targetMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === memberId);
    if (!targetMember) throw AppError.notFound('Member not found in this trip');

    const isRealUser =
      targetMember.userId &&
      !targetMember.userId.startsWith('unclaimed_') &&
      !targetMember.userId.startsWith('virtual_') &&
      targetMember.isVirtual !== true &&
      targetMember.isVirtualMember !== true &&
      targetMember.status !== 'VIRTUAL_CONVERTED' &&
      targetMember.status !== 'left_virtual';
    if (isRealUser && targetMember.isClaimed !== false && targetMember.status !== 'unclaimed') {
      throw AppError.forbidden('Cannot rename registered Kith users. Their identity belongs to their Kith profile.');
    }

    const oldName = targetMember.displayName;
    const now = new Date().toISOString();
    db.update('trip_members', memberId, {
      displayName: newDisplayName.trim(),
      ...(cleanMutationId ? { clientMutationId: cleanMutationId } : {}),
      updatedAt: now,
    });
    db.update('trips', tripId, { updatedAt: now });

    this.logActivity(tripId, {
      type: 'member_renamed',
      actorId: currentUserId,
      actorName: authMember.displayName,
      description: `${authMember.displayName} renamed "${oldName}" to "${newDisplayName.trim()}"`,
      metadata: { memberId, oldName, newName: newDisplayName.trim() },
    });

    const enriched = this._enrichTrip(db.get('trips', tripId));

    if (cleanMutationId) {
      db.recordProcessedMutation({
        clientMutationId: cleanMutationId,
        tripId,
        entityId: memberId,
        entityType: 'trip_member',
        operationType: 'renameMember',
        actorUserId: currentUserId,
        result: { memberId, displayName: newDisplayName.trim() },
      });
    }

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'member_renamed', {
        tripId,
        memberId,
        oldName,
        displayName: newDisplayName.trim(),
        trip: enriched,
      });
    }

    return enriched;
    });
  }

  convertMemberToVirtual(tripId, currentUserId, memberId, realtimeHub = null) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not authorized for this trip');

    if (trip.creatorId !== currentUserId && authMember.role !== 'creator') {
      throw AppError.forbidden('Only the trip creator can convert members to virtual');
    }

    const targetMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === memberId);
    if (!targetMember) throw AppError.notFound('Member not found in this trip');

    if (targetMember.id === authMember.id || targetMember.userId === trip.creatorId || targetMember.role === 'creator') {
      throw AppError.forbidden('Cannot convert the trip creator to a virtual member');
    }

    db.update('trip_members', targetMember.id, {
      isVirtual: true,
      isVirtualMember: true,
      isClaimed: false,
      status: 'VIRTUAL_CONVERTED',
      userId: null,
      kithId: null,
      avatarUrl: null,
      upiId: null,
      role: 'member',
    });

    db.update('trips', tripId, {
      revision: (trip.revision || 1) + 1,
      updatedAt: new Date().toISOString(),
    });

    if (realtimeHub) {
      try {
        realtimeHub.broadcastToTrip(tripId, 'member_converted_to_virtual', {
          type: 'MEMBER_CONVERTED_TO_VIRTUAL',
          tripId,
          memberId: targetMember.id,
          displayName: targetMember.displayName,
          status: 'VIRTUAL_CONVERTED',
        });
      } catch (_) {}
    }

    return this.getTripById(tripId, currentUserId);
  }

  removeMember(tripId, currentUserId, memberId, realtimeHub = null) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not authorized for this trip');

    if (trip.creatorId !== currentUserId && authMember.role !== 'creator') {
      throw AppError.forbidden('Only the trip creator can remove members');
    }

    const targetMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === memberId);
    if (!targetMember) throw AppError.notFound('Member not found in this trip');

    if (targetMember.id === authMember.id || targetMember.userId === trip.creatorId || targetMember.role === 'creator') {
      throw AppError.forbidden('Cannot remove the trip creator');
    }

    // Financial Safety Check: verify no expenses paid, no splits, and no settlements
    const expenses = db.find('expenses', (e) => e.tripId === tripId && !e.isDeleted);
    const hasExpensesPaid = expenses.some((e) => e.paidById === memberId);
    const hasExpenseSplits = expenses.some((e) =>
      (e.splits || []).some((s) => s.memberId === memberId && (s.amountInPaise > 0 || s.amount > 0))
    );
    const settlements = db.find('settlements', (s) => s.tripId === tripId);
    const hasSettlements = settlements.some((s) => s.fromMemberId === memberId || s.toMemberId === memberId);

    if (hasExpensesPaid || hasExpenseSplits || hasSettlements) {
      throw AppError.badRequest(
        'Cannot remove member with financial activity. Expenses or settlements are linked to this member. Settle all debts and reassign or merge their activity first.'
      );
    }

    // Safe deletion of participant with zero financial footprint
    db.delete('trip_members', memberId);

    const now = new Date().toISOString();
    const newRevision = (trip.revision || 1) + 1;
    db.update('trips', tripId, { revision: newRevision, updatedAt: now });

    this.logActivity(tripId, {
      type: 'member_removed',
      actorId: currentUserId,
      actorName: authMember.displayName,
      description: `${authMember.displayName} removed "${targetMember.displayName}"`,
      metadata: { memberId, removedDisplayName: targetMember.displayName },
    });

    const enriched = this._enrichTrip(db.get('trips', tripId));

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'member_removed', {
        tripId,
        memberId,
        displayName: targetMember.displayName,
        trip: enriched,
      });
    }

    return enriched;
  }

  /**
   * Lifecycle-aware trip deletion:
   * - Case A (Active trip): Creator-only. If other real members exist, hides for creator
   *   and auto-completes (`isDeletedByCreator = true`, `completedAt = now`) for joined members.
   *   If no other real members exist, permanently purges the trip.
   * - Case B (Completed trip): Any real participant can delete. If other real members remain,
   *   hides only for this user (`hiddenForUserIds`). If all remaining members are virtual
   *   (or last real member deletes), permanently purges the trip.
   */
  deleteTrip(tripId, currentUserId, { clientMutationId = null, permanent = false } = {}, realtimeHub = null) {
    if (clientMutationId) {
      const existingMutation = db.get('processed_mutations', clientMutationId);
      if (existingMutation && existingMutation.tripId === tripId && existingMutation.type === 'delete_trip') {
        return {
          deleted: true,
          mode: existingMutation.mode || 'purged',
          tripId,
          deletedAt: existingMutation.createdAt || new Date().toISOString(),
          idempotentReplay: true,
        };
      }
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne(
      'trip_members',
      (m) => m.tripId === tripId && m.userId === currentUserId && !m.isMerged && m.status !== 'merged'
    );
    const isCreator = trip.creatorId === currentUserId || (authMember && authMember.role === 'creator');
    const isParticipant = Boolean(authMember) || trip.creatorId === currentUserId;

    const state = (trip.lifecycleState || 'active').toLowerCase();
    const isCompleted =
      state === 'completed' ||
      state === 'completed_with_pending_changes' ||
      state === 'settled';

    if (!isCompleted && !isCreator) {
      throw AppError.forbidden('Only the trip creator can delete an active trip');
    }
    if (isCompleted && !isParticipant) {
      throw AppError.forbidden('You are not a participant of this trip');
    }

    const hiddenSet = new Set(Array.isArray(trip.hiddenForUserIds) ? trip.hiddenForUserIds : []);
    const otherRealMembers = db.find('trip_members', (m) => {
      if (m.tripId !== tripId || m.isMerged || m.status === 'merged') return false;
      if (!m.userId || m.userId.startsWith('unclaimed_') || m.userId.startsWith('virtual_')) return false;
      if (m.userId === currentUserId) return false;
      if (m.isVirtual === true || m.isVirtualMember === true || m.isClaimed === false) return false;
      if (m.status === 'unclaimed' || m.status === 'left_virtual' || m.status === 'VIRTUAL_CONVERTED') return false;
      if (hiddenSet.has(m.userId)) return false;
      return true;
    });

    const now = new Date().toISOString();

    const recordMutation = (mode) => {
      if (clientMutationId) {
        db.insert('processed_mutations', {
          id: clientMutationId,
          tripId,
          type: 'delete_trip',
          mode,
          actorUserId: currentUserId,
          status: 'completed',
          createdAt: now,
        });
      }
    };

    const purgeTripCompletely = () => {
      db.runInTransaction(() => {
        const childTables = [
          'notifications',
          'settlements',
          'expense_partial_payments',
          'expenses',
          'trip_journey_moments',
          'activity_logs',
          'trip_completion_requests',
          'trip_reopening_requests',
          'trip_lifecycle_history',
          'processed_operations',
          'trip_members',
        ];
        for (const table of childTables) {
          const rows = db.find(table, (r) => r.tripId === tripId);
          for (const row of rows) {
            db.delete(table, row.id);
          }
        }
        db.delete('trips', tripId);
        recordMutation('purged');
      });

      if (realtimeHub) {
        realtimeHub.broadcastToTrip(tripId, 'trip_deleted', {
          tripId,
          mode: 'purged',
          deletedBy: currentUserId,
          deletedAt: now,
        });
      }

      return {
        deleted: true,
        mode: 'purged',
        tripId,
        deletedAt: now,
      };
    };

    // Permanent purge requested explicitly by creator ("Delete Forever")
    if (permanent) {
      if (!isCreator) {
        throw AppError.forbidden('Only the trip creator can permanently delete this trip');
      }
      return purgeTripCompletely();
    }

    // If no other real members remain (only virtuals or solo), permanently purge completed trips
    // (Active trips deleted by creator move to the creator's Deleted Trips bin so they can be reopened!)
    if (otherRealMembers.length === 0 && isCompleted) {
      return purgeTripCompletely();
    }

    // Other real members remain (or creator soft-deleting an active trip into the Deleted Trips bin):
    if (!isCompleted) {
      // Case A: Creator deletes active trip -> move to Deleted Trips bin for creator,
      // auto-complete with isDeletedByCreator for joined members
      let updatedTrip;
      db.runInTransaction(() => {
        hiddenSet.add(currentUserId);
        updatedTrip = db.update('trips', tripId, {
          lifecycleState: 'completed',
          isDeletedByCreator: true,
          deletedAt: now,
          completedAt: trip.completedAt || now,
          completedBy: trip.completedBy || currentUserId,
          hiddenForUserIds: Array.from(hiddenSet),
          revision: (trip.revision || 1) + 1,
          updatedAt: now,
        });
        const creatorNotifs = db.find(
          'notifications',
          (n) => n.tripId === tripId && n.recipientUserId === currentUserId
        );
        for (const n of creatorNotifs) {
          db.delete('notifications', n.id);
        }
        recordMutation('auto_completed_for_members');
      });

      const enriched = this._enrichTrip(updatedTrip);
      if (realtimeHub) {
        const payload = {
          tripId,
          mode: 'auto_completed_for_members',
          isDeletedByCreator: true,
          deletedAt: now,
          completedAt: enriched.completedAt,
          deletedBy: currentUserId,
          trip: enriched,
        };
        realtimeHub.broadcastToTrip(tripId, 'trip_deleted_by_creator', payload);
        for (const m of otherRealMembers) {
          realtimeHub.broadcastToUser(m.userId, 'trip_deleted_by_creator', payload);
        }
      }

      try {
        const actorUser = db.get('users', currentUserId);
        notificationService.notifyTripDeletedByCreator({
          trip: enriched,
          actor: actorUser || { id: currentUserId, displayName: 'Creator' },
          targetUserIds: otherRealMembers.map((m) => m.userId).filter(Boolean),
        });
      } catch (err) {
        console.warn('[TripService] notifyTripDeletedByCreator notice:', err.message);
      }

      return {
        deleted: true,
        mode: 'auto_completed_for_members',
        isDeletedByCreator: true,
        tripId,
        deletedAt: now,
        completedAt: enriched.completedAt,
      };
    }

    // Case B: Completed trip with other real members remaining -> hide only for this user
    db.runInTransaction(() => {
      hiddenSet.add(currentUserId);
      db.update('trips', tripId, {
        hiddenForUserIds: Array.from(hiddenSet),
        revision: (trip.revision || 1) + 1,
        updatedAt: now,
      });
      const userNotifs = db.find(
        'notifications',
        (n) => n.tripId === tripId && n.recipientUserId === currentUserId
      );
      for (const n of userNotifs) {
        db.delete('notifications', n.id);
      }
      recordMutation('hidden_for_user');
    });

    return {
      deleted: true,
      mode: 'hidden_for_user',
      tripId,
      deletedAt: now,
    };
  }

  mergeMembers(tripId, currentUserId, { sourceMemberId, canonicalMemberId, operationId } = {}, realtimeHub = null) {
    if (!sourceMemberId || !canonicalMemberId) {
      throw AppError.badRequest('Both sourceMemberId and canonicalMemberId are required');
    }

    if (sourceMemberId === canonicalMemberId) {
      throw AppError.badRequest('Cannot merge a member into themselves');
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not authorized for this trip');

    if (trip.creatorId !== currentUserId && authMember.role !== 'creator') {
      throw AppError.forbidden('Only the trip creator can merge members');
    }

    const sourceMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === sourceMemberId);
    const canonicalMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === canonicalMemberId);

    if (!sourceMember || !canonicalMember) {
      throw AppError.notFound('One or both members not found in this trip');
    }

    // Idempotent replay guard: already merged into the same canonical member
    if (
      sourceMember.status === 'merged' &&
      sourceMember.mergedIntoMemberId === canonicalMemberId
    ) {
      return this._enrichTrip(trip);
    }

    if (sourceMember.role === 'creator' || sourceMember.userId === trip.creatorId) {
      throw AppError.forbidden('Cannot merge the trip creator away. The creator must remain canonical.');
    }

    // Protect against silently merging two distinct authenticated Kith users
    const isSourceReal = sourceMember.userId && !sourceMember.userId.startsWith('unclaimed_');
    const isCanonicalReal = canonicalMember.userId && !canonicalMember.userId.startsWith('unclaimed_');
    if (isSourceReal && isCanonicalReal && sourceMember.userId !== canonicalMember.userId) {
      throw AppError.badRequest(
        'Cannot merge two distinct authenticated Kith accounts. Merging is reserved for unclaimed members and duplicate profiles.'
      );
    }

    const now = new Date().toISOString();

    // 1. Repoint all Expenses & Splits atomically
    const expenses = db.find('expenses', (e) => e.tripId === tripId);
    for (const exp of expenses) {
      let expModified = false;
      let updatedPayer = exp.paidById;

      if (exp.paidById === sourceMemberId) {
        updatedPayer = canonicalMemberId;
        expModified = true;
      }

      let updatedPaidByMap = exp.paidByMap;
      if (exp.paidByMap && exp.paidByMap[sourceMemberId] !== undefined) {
        updatedPaidByMap = { ...exp.paidByMap };
        const srcAmt = updatedPaidByMap[sourceMemberId];
        delete updatedPaidByMap[sourceMemberId];
        updatedPaidByMap[canonicalMemberId] = (updatedPaidByMap[canonicalMemberId] || 0) + srcAmt;
        expModified = true;
      }

      let updatedCustodian = exp.remainingCustodianMemberId;
      if (exp.remainingCustodianMemberId === sourceMemberId) {
        updatedCustodian = canonicalMemberId;
        expModified = true;
      }

      let updatedSplits = [...(exp.splits || [])];
      const sourceSplitIdx = updatedSplits.findIndex((s) => s.memberId === sourceMemberId);
      const canonSplitIdx = updatedSplits.findIndex((s) => s.memberId === canonicalMemberId);

      if (sourceSplitIdx !== -1) {
        expModified = true;
        if (canonSplitIdx !== -1) {
          // Combine shares for same expense
          const sSplit = updatedSplits[sourceSplitIdx];
          const cSplit = updatedSplits[canonSplitIdx];
          updatedSplits[canonSplitIdx] = {
            ...cSplit,
            amountInPaise: (cSplit.amountInPaise || 0) + (sSplit.amountInPaise || 0),
            amount: (cSplit.amount || 0) + (sSplit.amount || 0),
          };
          updatedSplits.splice(sourceSplitIdx, 1);
        } else {
          // Repoint source split to canonical member
          updatedSplits[sourceSplitIdx] = {
            ...updatedSplits[sourceSplitIdx],
            memberId: canonicalMemberId,
          };
        }
      }

      if (expModified) {
        db.update('expenses', exp.id, {
          paidById: updatedPayer,
          paidByMap: updatedPaidByMap,
          remainingCustodianMemberId: updatedCustodian,
          splits: updatedSplits,
          updatedAt: now,
        });
      }
    }

    // 1b. Repoint all Expense Partial Payments atomically
    const partialPayments = db.find('expense_partial_payments', (p) => p.tripId === tripId);
    for (const pp of partialPayments) {
      if (pp.paidByMemberId === sourceMemberId) {
        db.update('expense_partial_payments', pp.id, {
          paidByMemberId: canonicalMemberId,
          updatedAt: now,
        });
      }
    }

    // 2. Repoint all Settlements atomically (dropping self-settlements)
    const settlements = db.find('settlements', (s) => s.tripId === tripId);
    for (const s of settlements) {
      let sMod = false;
      let fromM = s.fromMemberId;
      let toM = s.toMemberId;

      if (s.fromMemberId === sourceMemberId) {
        fromM = canonicalMemberId;
        sMod = true;
      }
      if (s.toMemberId === sourceMemberId) {
        toM = canonicalMemberId;
        sMod = true;
      }

      if (sMod) {
        if (fromM === toM) {
          db.delete('settlements', s.id);
        } else {
          db.update('settlements', s.id, {
            fromMemberId: fromM,
            toMemberId: toM,
            updatedAt: now,
          });
        }
      }
    }

    // 3. Mark source member as merged tombstone (excluded from active roster)
    db.update('trip_members', sourceMemberId, {
      status: 'merged',
      mergedIntoMemberId: canonicalMemberId,
      isVirtual: false,
      claimToken: null,
      updatedAt: now,
    });

    // 4. Increment trip revision and log activity
    const newRevision = (trip.revision || 1) + 1;
    db.update('trips', tripId, { revision: newRevision, updatedAt: now });

    this.logActivity(tripId, {
      type: 'members_merged',
      actorId: currentUserId,
      actorName: authMember.displayName,
      description: `${authMember.displayName} merged "${sourceMember.displayName}" into "${canonicalMember.displayName}"`,
      metadata: {
        sourceMemberId,
        canonicalMemberId,
        sourceDisplayName: sourceMember.displayName,
        canonicalDisplayName: canonicalMember.displayName,
        operationId: operationId || null,
      },
    });

    const enriched = this._enrichTrip(db.get('trips', tripId));

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'members_merged', {
        tripId,
        sourceMemberId,
        canonicalMemberId,
        trip: enriched,
      });
      realtimeHub.broadcastToTrip(tripId, 'trip_updated', {
        tripId,
        trip: enriched,
      });
    }

    return enriched;
  }

  updateLifecycle(tripId, currentUserId, newLifecycle, realtimeHub = null) {

    const validStates = ['draft', 'active', 'completing', 'completed', 'settling', 'settled'];
    if (!validStates.includes(newLifecycle)) {
      throw AppError.badRequest(`Invalid lifecycle state: ${newLifecycle}`);
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    // Only creator can update lifecycle
    if (trip.creatorId !== currentUserId && authMember.role !== 'creator') {
      throw AppError.forbidden('Only the trip creator can complete or change trip lifecycle state');
    }

    const now = new Date().toISOString();
    const newRevision = (trip.revision || 1) + 1;
    const isCompletedState =
      newLifecycle === 'completed' || newLifecycle === 'completed_with_pending_changes';
    const nextCompletedAt = isCompletedState
      ? (trip.completedAt || now)
      : (newLifecycle === 'active' ? null : (trip.completedAt || null));
    const updated = db.update('trips', tripId, {
      lifecycleState: newLifecycle,
      completedAt: nextCompletedAt,
      revision: newRevision,
      updatedAt: now,
    });

    this.logActivity(tripId, {
      type: 'lifecycle_updated',
      actorId: currentUserId,
      actorName: authMember.displayName,
      description: `${authMember.displayName} changed trip state to ${newLifecycle.toUpperCase()}`,
      metadata: { lifecycleState: newLifecycle },
    });

    const enriched = this._enrichTrip(updated);

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'lifecycle_updated', {
        tripId,
        lifecycleState: newLifecycle,
        trip: enriched,
      });
    }

    return enriched;
  }

  _formatLastSync(date) {
    if (!date) return 'Unknown';
    const diffMs = Date.now() - new Date(date).getTime();
    if (diffMs < 0) return 'Just now';
    const diffSec = Math.floor(diffMs / 1000);
    if (diffSec < 45) return 'Just now';
    const diffMin = Math.floor(diffSec / 60);
    if (diffMin < 60) return `${diffMin}m ago`;
    const diffHr = Math.floor(diffMin / 60);
    if (diffHr < 24) return `${diffHr}h ago`;
    const diffDay = Math.floor(diffHr / 24);
    return `${diffDay}d ago`;
  }

  recordHeartbeat(tripId, currentUserId) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    const now = new Date().toISOString();
    db.update('trip_members', authMember.id, {
      lastHeartbeatAt: now,
      lastSeenAt: now,
    });

    return {
      tripId,
      userId: currentUserId,
      memberId: authMember.id,
      timestamp: now,
    };
  }

  getTripSyncStatus(tripId, currentUserId, realtimeHub = null) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    // Update current user's lastSeenAt and heartbeat
    const now = new Date().toISOString();
    db.update('trip_members', authMember.id, { lastSeenAt: now, lastHeartbeatAt: now });

    const members = this._getMembersForTrip(tripId);
    const tripRevision = trip.revision || 1;
    const nowDate = new Date();

    // Fetch active completion requests for this trip
    const activeRequests = db.find('trip_completion_requests', (r) => r.tripId === tripId);

    const participants = members.map((m) => {
      const isCurrentUser = m.userId === currentUserId || (authMember && m.id === authMember.id);
      const isVirtual = m.isVirtual === true || m.isClaimed === false || !m.userId || (m.userId && (m.userId.startsWith('unclaimed_') || m.userId.startsWith('virtual_'))) || m.role === 'virtual' || Boolean(m.claimToken);
      const isConnected = realtimeHub ? realtimeHub.isTripMemberConnected(tripId, m.userId) : false;
      const isOnline = isCurrentUser || isVirtual ? true : isConnected;
      const memberRevision = isVirtual ? tripRevision : (m.lastSyncedRevision || 1);
      const pendingCount = isVirtual ? 0 : (m.pendingMutationsCount || 0);

      // Presence Status Calculation (Server-Authoritative):
      // < 45 seconds: ONLINE
      // 45 seconds - 5 minutes: RECENTLY_ACTIVE
      // > 5 minutes: OFFLINE
      // No heartbeat recorded: UNKNOWN
      let presenceStatus = 'UNKNOWN';
      const lastActiveTime = Math.max(
        m.lastHeartbeatAt ? new Date(m.lastHeartbeatAt).getTime() : 0,
        m.lastSeenAt ? new Date(m.lastSeenAt).getTime() : 0
      );

      if (isVirtual) {
        presenceStatus = 'VIRTUAL_ACCOUNTED';
      } else if (isCurrentUser || isConnected) {
        presenceStatus = 'ONLINE';
      } else if (lastActiveTime > 0) {
        const diffSec = (nowDate.getTime() - lastActiveTime) / 1000;
        if (diffSec < 45) {
          presenceStatus = 'ONLINE';
        } else if (diffSec <= 300) {
          presenceStatus = 'RECENTLY_ACTIVE';
        } else {
          presenceStatus = 'OFFLINE';
        }
      } else {
        presenceStatus = 'UNKNOWN';
      }

      // Check member consent request status
      const memberReq = activeRequests
        .filter((r) => r.memberId === m.id)
        .sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt))[0];

      let consentStatus = 'NONE';
      let activeRequestId = null;
      let consentResponseNote = null;

      if (memberReq) {
        activeRequestId = memberReq.id;
        consentResponseNote = memberReq.responseNote || null;
        if (memberReq.status === 'PENDING') {
          if (nowDate > new Date(memberReq.expiresAt)) {
            consentStatus = 'EXPIRED';
          } else {
            consentStatus = 'PENDING';
          }
        } else if (memberReq.status === 'CONFIRMED_AVAILABLE') {
          consentStatus = 'CONFIRMED_AVAILABLE';
        } else if (memberReq.status === 'UNAVAILABLE') {
          consentStatus = 'UNAVAILABLE';
        } else if (memberReq.status === 'EXPIRED') {
          consentStatus = 'EXPIRED';
        }
      }

      const freshAckMs = 2 * 60 * 1000;
      let syncStatus = 'synced';
      if (isVirtual) {
        syncStatus = 'synced';
      } else if (pendingCount > 0) {
        syncStatus = isOnline ? 'pending' : 'offline';
      } else if (memberRevision < tripRevision) {
        syncStatus = isOnline ? 'pending' : 'offline';
      } else if (!isOnline && !isCurrentUser) {
        const acknowledgedRecently = lastActiveTime > 0 && (nowDate.getTime() - lastActiveTime) <= freshAckMs;
        syncStatus = acknowledgedRecently ? 'synced' : 'unknown';
      }

      return {
        memberId: m.id,
        userId: m.userId,
        displayName: m.displayName,
        avatarUrl: m.avatarUrl || null,
        isCreator: m.role === 'creator',
        isCurrentUser,
        isVirtual,
        isOnline,
        presenceStatus,
        consentStatus,
        activeRequestId,
        consentResponseNote,
        syncStatus,
        acknowledgedRevision: memberRevision,
        pendingCount,
        lastSeenAt: m.lastSeenAt || null,
        lastHeartbeatAt: m.lastHeartbeatAt || null,
        lastSyncFormatted: isVirtual ? 'Virtual member' : this._formatLastSync(m.lastSeenAt || m.lastHeartbeatAt),
      };
    });

    const unsyncedCount = participants.filter((p) => !p.isVirtual && (p.syncStatus !== 'synced' || p.pendingCount > 0)).length;
    const isFullySynced = unsyncedCount === 0;

    // Check if any member blocked completion or has pending consent
    const rejectedMembers = participants.filter((p) => !p.isVirtual && p.consentStatus === 'UNAVAILABLE');
    const pendingConsentMembers = participants.filter((p) => !p.isVirtual && p.consentStatus === 'PENDING');
    const offlineUnconfirmedMembers = participants.filter(
      (p) => !p.isVirtual && !p.isCurrentUser && p.presenceStatus === 'OFFLINE' && p.consentStatus !== 'CONFIRMED_AVAILABLE'
    );

    const isCompletionBlocked = rejectedMembers.length > 0;
    const canCompleteNormally = isFullySynced &&
      !isCompletionBlocked &&
      pendingConsentMembers.length === 0 &&
      offlineUnconfirmedMembers.length === 0 &&
      (trip.lifecycleState === 'active' || trip.lifecycleState === 'completing');

    let blockReason = null;
    if (rejectedMembers.length > 0) {
      blockReason = `Completion blocked by ${rejectedMembers.map((m) => m.displayName).join(', ')}`;
    } else if (pendingConsentMembers.length > 0) {
      blockReason = `Waiting for confirmation from ${pendingConsentMembers.map((m) => m.displayName).join(', ')}`;
    } else if (!isFullySynced) {
      blockReason = 'One or more participants have un-synced changes';
    }

    return {
      tripId: trip.id,
      tripName: trip.name,
      currentRevision: tripRevision,
      lifecycleState: trip.lifecycleState,
      completionMode: trip.completionMode || null,
      completedAt: trip.completedAt || null,
      completedBy: trip.completedBy || null,
      isFullySynced,
      canCompleteNormally,
      isCompletionBlocked,
      blockReason,
      totalParticipants: participants.length,
      syncedParticipantsCount: participants.length - unsyncedCount,
      unsyncedParticipantsCount: unsyncedCount,
      participants,
    };
  }

  acknowledgeSync(tripId, currentUserId, { revision = null, pendingCount = 0 } = {}) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    const now = new Date().toISOString();
    const ackRevision = typeof revision === 'number' ? revision : (trip.revision || 1);

    db.update('trip_members', authMember.id, {
      lastSyncedRevision: ackRevision,
      pendingMutationsCount: typeof pendingCount === 'number' ? pendingCount : 0,
      lastSeenAt: now,
      lastHeartbeatAt: now,
    });

    return {
      tripId,
      userId: currentUserId,
      acknowledgedRevision: ackRevision,
      pendingCount: pendingCount || 0,
      timestamp: now,
    };
  }

  requestTripSync(tripId, currentUserId, realtimeHub = null) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    const now = new Date().toISOString();
    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'trip_sync_requested', {
        tripId,
        requestedByUserId: currentUserId,
        requestedByName: authMember.displayName,
        timestamp: now,
      });
    }

    return {
      tripId,
      requested: true,
      timestamp: now,
    };
  }

  async requestCompletionSync(
    tripId,
    currentUserId,
    { unSyncedMemberIds = [], skippedMemberIds = [] } = {},
    realtimeHub = null
  ) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    if (trip.creatorId !== currentUserId && authMember.role !== 'creator') {
      throw AppError.forbidden('Only the trip owner can request completion sync');
    }

    const skippedSet = new Set(Array.isArray(skippedMemberIds) ? skippedMemberIds.map(String) : []);
    const requestedSet = new Set(Array.isArray(unSyncedMemberIds) ? unSyncedMemberIds.map(String) : []);

    const allMembers = db.find('trip_members', (m) => m.tripId === tripId);
    const targetMembers = allMembers.filter((m) => {
      if (m.isDeleted || m.status === 'merged' || m.mergedIntoMemberId) return false;
      if (m.isVirtual || (m.userId && m.userId.startsWith('unclaimed_'))) return false;
      if (m.userId === currentUserId || m.id === authMember.id) return false;
      if (skippedSet.has(m.id)) return false;
      if (requestedSet.size > 0 && !requestedSet.has(m.id)) return false;
      return true;
    });

    const targetMemberIds = targetMembers.map((m) => m.id);
    const targetUserIds = targetMembers.map((m) => m.userId).filter(Boolean);
    const now = new Date().toISOString();

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'TRIP_COMPLETION_REQUESTED', {
        tripId,
        tripName: trip.name,
        requestedByUserId: currentUserId,
        requestedByName: authMember.displayName,
        targetMemberIds,
        targetUserIds,
        skippedMemberIds: Array.from(skippedSet),
        timestamp: now,
      });
    }

    await notificationService.notifyTripCompletionSyncRequested({
      trip,
      actor: { id: currentUserId, displayName: authMember.displayName },
      targetMembers,
    });

    return {
      tripId,
      tripName: trip.name,
      requested: true,
      targetMemberIds,
      targetUserIds,
      skippedMemberIds: Array.from(skippedSet),
      timestamp: now,
    };
  }

  requestCompletionConsent(tripId, currentUserId, memberId, realtimeHub = null) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    if (trip.creatorId !== currentUserId && authMember.role !== 'creator') {
      throw AppError.forbidden('Only the trip owner can initiate completion or request consent');
    }

    const targetMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.id === memberId);
    if (!targetMember) throw AppError.notFound('Target member not found in trip');

    if (targetMember.id === authMember.id || targetMember.userId === currentUserId) {
      throw AppError.badRequest('Cannot request completion consent from trip owner');
    }

    const isVirtual = targetMember.isVirtual === true || targetMember.isClaimed === false || !targetMember.userId || targetMember.userId.startsWith('unclaimed_');
    if (isVirtual) {
      throw AppError.badRequest('Cannot request consent from virtual or unclaimed members. Their expenses are managed by the trip creator.');
    }

    const now = new Date().toISOString();
    const expiresAt = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString();

    // Expire/cancel any previously existing pending request for this member
    const existingReqs = db.find('trip_completion_requests', (r) => r.tripId === tripId && r.memberId === memberId && r.status === 'PENDING');
    for (const req of existingReqs) {
      db.update('trip_completion_requests', req.id, { status: 'CANCELLED', updatedAt: now });
    }

    const requestId = 'tcr_' + crypto.randomUUID().replace(/-/g, '').substring(0, 12);
    const requestRecord = {
      id: requestId,
      tripId,
      memberId,
      userId: targetMember.userId,
      requestedBy: currentUserId,
      status: 'PENDING',
      response: null,
      responseNote: null,
      createdAt: now,
      expiresAt,
      respondedAt: null,
      version: 1,
    };
    db.insert('trip_completion_requests', requestRecord);

    // Transition trip state to 'completing' if currently active
    if (trip.lifecycleState === 'active') {
      db.update('trips', tripId, { lifecycleState: 'completing', updatedAt: now });
      const historyId = 'tlh_' + crypto.randomUUID().replace(/-/g, '').substring(0, 12);
      db.insert('trip_lifecycle_history', {
        id: historyId,
        tripId,
        previousStatus: 'active',
        newStatus: 'completing',
        changedBy: currentUserId,
        reason: `Owner requested completion consent from ${targetMember.displayName}`,
        relatedRequestId: requestId,
        createdAt: now,
      });

      this.logActivity(tripId, {
        type: 'lifecycle_updated',
        actorId: currentUserId,
        actorName: authMember.displayName,
        description: `${authMember.displayName} initiated trip completion verification`,
        metadata: { lifecycleState: 'completing' },
      });
    }

    // Dispatch in-app notification and push alert
    notificationService.notifyTripCompletionConsentRequested({
      trip,
      member: targetMember,
      actor: { id: currentUserId, displayName: authMember.displayName },
      request: requestRecord,
      realtimeHub,
    });

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'completion_consent_requested', {
        tripId,
        requestId,
        memberId,
        targetUserId: targetMember.userId,
        targetDisplayName: targetMember.displayName,
        requestedByUserId: currentUserId,
        expiresAt,
        timestamp: now,
      });
    }

    return requestRecord;
  }

  batchRequestCompletionConsent(tripId, currentUserId, realtimeHub = null) {
    const syncStatus = this.getTripSyncStatus(tripId, currentUserId, realtimeHub);
    const createdRequests = [];

    // Find all real members who are not the creator and need confirmation
    for (const p of syncStatus.participants) {
      if (p.isVirtual || p.isCurrentUser || p.isCreator) continue;
      if (p.consentStatus !== 'CONFIRMED_AVAILABLE') {
        const req = this.requestCompletionConsent(tripId, currentUserId, p.memberId, realtimeHub);
        createdRequests.push(req);
      }
    }

    return createdRequests;
  }

  respondCompletionConsent(tripId, requestId, currentUserId, { response, note } = {}, realtimeHub = null) {
    const normalizedResponse = (response || '').toUpperCase().trim();
    if (normalizedResponse !== 'YES' && normalizedResponse !== 'NO') {
      throw AppError.badRequest('Response must be either "YES" or "NO"');
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const request = db.get('trip_completion_requests', requestId);
    if (!request || request.tripId !== tripId) {
      throw AppError.notFound('Completion request not found');
    }

    if (request.status !== 'PENDING') {
      throw AppError.badRequest(`Request has already been finalized with status: ${request.status}`);
    }

    const now = new Date().toISOString();
    if (new Date(now) > new Date(request.expiresAt)) {
      db.update('trip_completion_requests', requestId, { status: 'EXPIRED', updatedAt: now });
      throw AppError.badRequest('This completion request has expired');
    }

    // Verify caller is the intended member
    const targetMember = db.get('trip_members', request.memberId);
    if (!targetMember || (targetMember.userId !== currentUserId && request.userId !== currentUserId)) {
      throw AppError.forbidden('You are not authorized to respond to this completion request');
    }

    const isConfirmed = normalizedResponse === 'YES';
    const newStatus = isConfirmed ? 'CONFIRMED_AVAILABLE' : 'UNAVAILABLE';

    const updatedRequest = db.update('trip_completion_requests', requestId, {
      status: newStatus,
      response: normalizedResponse,
      responseNote: note ? note.trim() : null,
      respondedAt: now,
      version: (request.version || 1) + 1,
      updatedAt: now,
    });

    // Update responder's heartbeat and last seen
    db.update('trip_members', targetMember.id, {
      lastSeenAt: now,
      lastHeartbeatAt: now,
    });

    if (isConfirmed) {
      this.logActivity(tripId, {
        type: 'consent_confirmed',
        actorId: currentUserId,
        actorName: targetMember.displayName,
        description: `${targetMember.displayName} confirmed availability for trip completion`,
        metadata: { requestId, memberId: targetMember.id },
      });

      if (realtimeHub) {
        realtimeHub.broadcastToTrip(tripId, 'completion_consent_responded', {
          tripId,
          requestId,
          memberId: targetMember.id,
          userId: currentUserId,
          displayName: targetMember.displayName,
          response: 'YES',
          timestamp: now,
        });
      }
    } else {
      // Member said NO -> completion is blocked!
      // Revert trip lifecycle back to 'active'
      db.update('trips', tripId, {
        lifecycleState: 'active',
        updatedAt: now,
      });

      const historyId = 'tlh_' + crypto.randomUUID().replace(/-/g, '').substring(0, 12);
      db.insert('trip_lifecycle_history', {
        id: historyId,
        tripId,
        previousStatus: 'completing',
        newStatus: 'active',
        changedBy: currentUserId,
        reason: `Member rejected completion: ${note ? note.trim() : 'Marked unavailable'}`,
        relatedRequestId: requestId,
        createdAt: now,
      });

      this.logActivity(tripId, {
        type: 'consent_rejected',
        actorId: currentUserId,
        actorName: targetMember.displayName,
        description: `${targetMember.displayName} rejected trip completion: ${note ? note.trim() : 'Unavailable'}`,
        metadata: { requestId, memberId: targetMember.id, note },
      });

      // Dispatch alert to trip owner
      notificationService.notifyTripCompletionBlocked({
        trip,
        member: targetMember,
        actor: { id: currentUserId, displayName: targetMember.displayName },
        note: note ? note.trim() : null,
        realtimeHub,
      });

      if (realtimeHub) {
        realtimeHub.broadcastToTrip(tripId, 'completion_blocked_by_member', {
          tripId,
          requestId,
          memberId: targetMember.id,
          userId: currentUserId,
          displayName: targetMember.displayName,
          response: 'NO',
          note: note ? note.trim() : null,
          timestamp: now,
        });
      }
    }

    return updatedRequest;
  }

  getCompletionRequests(tripId, currentUserId) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    const requests = db.find('trip_completion_requests', (r) => r.tripId === tripId);
    return requests.sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
  }

  getTripCompletionStatus(tripId, currentUserId, realtimeHub = null) {
    const syncStatus = this.getTripSyncStatus(tripId, currentUserId, realtimeHub);
    const trip = db.get('trips', tripId);

    const completionRequests = db.find('trip_completion_requests', (r) => r.tripId === tripId);
    const reopeningRequests = db.find('trip_reopening_requests', (r) => r.tripId === tripId);
    const lifecycleHistory = db.find('trip_lifecycle_history', (h) => h.tripId === tripId);

    // Calculate metrics
    let onlineCount = 0;
    let recentlyActiveCount = 0;
    let offlineCount = 0;
    let confirmedCount = 0;
    let unavailableCount = 0;
    let pendingConsentCount = 0;
    let virtualCount = 0;

    for (const p of syncStatus.participants) {
      if (p.isVirtual) {
        virtualCount++;
      } else {
        if (p.presenceStatus === 'ONLINE') onlineCount++;
        else if (p.presenceStatus === 'RECENTLY_ACTIVE') recentlyActiveCount++;
        else offlineCount++;

        if (p.consentStatus === 'CONFIRMED_AVAILABLE') confirmedCount++;
        else if (p.consentStatus === 'UNAVAILABLE') unavailableCount++;
        else if (p.consentStatus === 'PENDING') pendingConsentCount++;
      }
    }

    const ownerParticipant = syncStatus.participants.find((p) => p.isCreator);
    const isOwnerOnline = ownerParticipant ? (ownerParticipant.presenceStatus === 'ONLINE' || ownerParticipant.isCurrentUser) : true;

    return {
      tripId: trip.id,
      tripName: trip.name,
      lifecycleState: trip.lifecycleState,
      currentRevision: trip.revision || 1,
      isOwnerOnline,
      canCompleteNormally: syncStatus.canCompleteNormally && isOwnerOnline,
      isCompletionBlocked: syncStatus.isCompletionBlocked,
      blockReason: syncStatus.blockReason,
      summary: {
        totalMembers: syncStatus.participants.length,
        onlineCount,
        recentlyActiveCount,
        offlineCount,
        confirmedCount,
        unavailableCount,
        pendingConsentCount,
        virtualCount,
      },
      participants: syncStatus.participants,
      activeCompletionRequests: completionRequests.filter((r) => r.status === 'PENDING'),
      pendingReopeningRequests: reopeningRequests.filter((r) => r.status === 'PENDING'),
      lifecycleHistory: lifecycleHistory.sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt)),
    };
  }

  completeTrip(
    tripId,
    currentUserId,
    {
      completionMode = 'NORMAL',
      expectedRevision = null,
      isOwnerOnline = true,
      skippedMemberIds = [],
      forceComplete = false,
    } = {},
    realtimeHub = null
  ) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    if (trip.creatorId !== currentUserId && authMember.role !== 'creator') {
      throw AppError.forbidden('Only the trip creator can complete or change trip lifecycle state');
    }

    // Rule: Trip Owner MUST be online to initiate or finalize completion
    if (isOwnerOnline === false) {
      throw AppError.badRequest("You're currently offline. Connect to the internet before completing this trip.");
    }

    // Idempotency: if already completed, return existing trip
    if (trip.lifecycleState === 'completed' || trip.lifecycleState === 'completed_with_pending_changes') {
      return this._enrichTrip(trip);
    }

    const currentRevision = trip.revision || 1;
    // Concurrency conflict check
    if (typeof expectedRevision === 'number' && currentRevision > expectedRevision) {
      throw AppError.conflict(
        `Trip was modified by another member (revision ${currentRevision} > expected ${expectedRevision}) while finalizing. Please review the latest changes.`,
        { currentRevision, expectedRevision }
      );
    }

    const normalizedSkipped = Array.isArray(skippedMemberIds)
      ? Array.from(new Set(skippedMemberIds.map(String).filter(Boolean)))
      : [];
    const skippedSet = new Set(normalizedSkipped);

    const normalizedMode = (completionMode || 'NORMAL').toUpperCase();
    const isForced =
      forceComplete === true ||
      normalizedMode === 'FORCED_WITH_PENDING_SYNC' ||
      normalizedMode === 'FORCED';

    if (!isForced) {
      const syncStatus = this.getTripSyncStatus(tripId, currentUserId, realtimeHub);
      const activeParticipants = syncStatus.participants.filter(
        (p) => !skippedSet.has(p.memberId)
      );

      // Financial Integrity Check: If any non-skipped member has pending mutations / un-synced expenses
      const hasPendingExpenses = activeParticipants.some((p) => (p.pendingCount || 0) > 0);
      if (hasPendingExpenses) {
        throw AppError.badRequest('Some expenses are still waiting to sync. Please synchronize them before completing this trip.');
      }

      // Member Consent Check:
      // 1. If any non-skipped member has explicitly rejected completion (UNAVAILABLE)
      const rejected = activeParticipants.filter((p) => !p.isVirtual && p.consentStatus === 'UNAVAILABLE');
      if (rejected.length > 0) {
        throw AppError.badRequest(
          `Completion blocked: ${rejected.map((m) => m.displayName).join(', ')} indicated they are unavailable or have unsettled expenses.`
        );
      }

      // 2. If any non-skipped member has a pending consent request
      const pending = activeParticipants.filter((p) => !p.isVirtual && p.consentStatus === 'PENDING');
      if (pending.length > 0) {
        throw AppError.badRequest(
          `Cannot complete trip: Waiting for confirmation from ${pending.map((m) => m.displayName).join(', ')}.`
        );
      }

      // 3. If any non-skipped other member is un-synced or offline without consent
      const unsyncedActive = activeParticipants.filter(
        (p) =>
          !p.isVirtual &&
          !(isOwnerOnline !== false && p.userId === currentUserId) &&
          (p.syncStatus !== 'synced' || (p.pendingCount || 0) > 0)
      );
      if (unsyncedActive.length > 0) {
        throw AppError.badRequest(
          'Cannot complete trip normally: one or more participants have un-synced changes. Use forced completion if intended.',
          { unsyncedCount: unsyncedActive.length, participants: syncStatus.participants }
        );
      }
    }

    const now = new Date().toISOString();
    const targetState = isForced ? 'completed_with_pending_changes' : 'completed';
    const targetMode = isForced ? 'forced_with_pending_sync' : 'normal';

    const updated = db.update('trips', tripId, {
      lifecycleState: targetState,
      completionMode: targetMode,
      completedAt: now,
      completedBy: currentUserId,
      skippedMemberIds: normalizedSkipped,
      forceComplete: isForced,
      revision: currentRevision + 1,
      updatedAt: now,
    });

    const historyId = 'tlh_' + crypto.randomUUID().replace(/-/g, '').substring(0, 12);
    db.insert('trip_lifecycle_history', {
      id: historyId,
      tripId,
      previousStatus: trip.lifecycleState,
      newStatus: targetState,
      changedBy: currentUserId,
      reason: isForced ? 'Forced completion with pending sync warnings' : 'All members synced and verified',
      createdAt: now,
    });

    this.logActivity(tripId, {
      type: 'lifecycle_updated',
      actorId: currentUserId,
      actorName: authMember.displayName,
      description: isForced
        ? `${authMember.displayName} marked trip as completed with pending sync warnings`
        : `${authMember.displayName} completed the trip`,
      metadata: {
        lifecycleState: targetState,
        completionMode: targetMode,
        completedAt: now,
      },
    });

    const enriched = this._enrichTrip(updated);

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, 'lifecycle_updated', {
        tripId,
        lifecycleState: targetState,
        completionMode: targetMode,
        trip: enriched,
      });
      realtimeHub.broadcastToTrip(tripId, 'trip_completed', {
        tripId,
        lifecycleState: targetState,
        completionMode: targetMode,
        completedAt: now,
        completedBy: currentUserId,
        trip: enriched,
      });
    }

    // Dispatch trip completed notifications and push alerts
    notificationService.notifyTripCompleted({
      trip: enriched,
      actor: { id: currentUserId, displayName: authMember.displayName },
      realtimeHub,
    });

    return enriched;
  }

  requestTripReopening(tripId, currentUserId, { reasonCategory = 'OTHER', note = null, isDeletedTripRequest = false } = {}, realtimeHub = null) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    const isCompletedOrDeleted =
      Boolean(trip.isDeletedByCreator) ||
      trip.lifecycleState === 'completed' ||
      trip.lifecycleState === 'completed_with_pending_changes' ||
      trip.lifecycleState === 'settled';
    if (!isCompletedOrDeleted) {
      throw AppError.badRequest('Only completed, settled, or deleted trips can be requested for reopening');
    }

    // Prevent duplicate spam when member already has a pending reopen request
    if (isDeletedTripRequest) {
      const existingPending = db.findOne(
        'trip_reopening_requests',
        (r) => r.tripId === tripId && r.requestedBy === currentUserId && r.status === 'PENDING'
      );
      if (existingPending) {
        return { ...existingPending, alreadyPending: true };
      }
    }

    const validCategories = ['MISSING_EXPENSE', 'INCORRECT_PAYER', 'WRONG_SPLIT', 'PAYMENT_DISPUTE', 'OTHER'];
    const cat = (reasonCategory || 'OTHER').toUpperCase().trim();
    if (!validCategories.includes(cat)) {
      throw AppError.badRequest(`Invalid reason category: ${reasonCategory}. Valid options: ${validCategories.join(', ')}`);
    }

    const now = new Date().toISOString();
    const requestId = 'trr_' + crypto.randomUUID().replace(/-/g, '').substring(0, 12);
    const record = {
      id: requestId,
      tripId,
      requestedBy: currentUserId,
      requestedByName: authMember.displayName || 'A member',
      reasonCategory: cat,
      note: note ? note.trim() : null,
      status: 'PENDING',
      reviewedBy: null,
      reviewedAt: null,
      reviewNote: null,
      createdAt: now,
    };
    db.insert('trip_reopening_requests', record);

    const isDeletedTrip = Boolean(isDeletedTripRequest || trip.isDeletedByCreator);
    this.logActivity(tripId, {
      type: isDeletedTrip ? 'trip_reopen_requested' : 'trip_reopening_requested',
      actorId: currentUserId,
      actorName: authMember.displayName,
      description: `${authMember.displayName} requested to reopen the trip${isDeletedTrip ? '' : ` (${cat.replace(/_/g, ' ')})`}`,
      metadata: { requestId, reasonCategory: cat, note, isDeletedTrip },
    });

    notificationService.notifyTripReopeningRequested({
      trip,
      actor: { id: currentUserId, displayName: authMember.displayName },
      reasonCategory: cat,
      note,
      request: record,
      eventType: isDeletedTrip ? 'TRIP_REOPEN_REQUESTED' : 'TRIP_REOPENING_REQUESTED',
      isDeletedTrip,
      realtimeHub,
    });

    if (realtimeHub) {
      realtimeHub.broadcastToTrip(tripId, isDeletedTrip ? 'trip_reopen_requested' : 'trip_reopening_requested', {
        tripId,
        requestId,
        requestedByUserId: currentUserId,
        requestedByName: authMember.displayName,
        reasonCategory: cat,
        note,
        isDeletedTrip,
        timestamp: now,
      });
    }

    return record;
  }

  reviewTripReopening(tripId, requestId, currentUserId, { action, reviewNote } = {}, realtimeHub = null) {
    const normalizedAction = (action || '').toUpperCase().trim();
    if (normalizedAction !== 'APPROVE' && normalizedAction !== 'REJECT') {
      throw AppError.badRequest('Action must be either "APPROVE" or "REJECT"');
    }

    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    if (trip.creatorId !== currentUserId && authMember.role !== 'creator') {
      throw AppError.forbidden('Only the trip owner can review reopening requests');
    }

    const request = db.get('trip_reopening_requests', requestId);
    if (!request || request.tripId !== tripId) {
      throw AppError.notFound('Reopening request not found');
    }

    if (request.status !== 'PENDING') {
      throw AppError.badRequest(`Request has already been reviewed with status: ${request.status}`);
    }

    const now = new Date().toISOString();
    const isApproved = normalizedAction === 'APPROVE';
    const newStatus = isApproved ? 'APPROVED' : 'REJECTED';

    const updatedRequest = db.update('trip_reopening_requests', requestId, {
      status: newStatus,
      reviewedBy: currentUserId,
      reviewedAt: now,
      reviewNote: reviewNote ? reviewNote.trim() : null,
      updatedAt: now,
    });

    if (isApproved) {
      const newRevision = (trip.revision || 1) + 1;
      const updatedTrip = db.update('trips', tripId, {
        lifecycleState: 'active',
        isDeletedByCreator: false,
        deletedAt: null,
        hiddenForUserIds: (Array.isArray(trip.hiddenForUserIds) ? trip.hiddenForUserIds : []).filter((uid) => uid !== currentUserId),
        revision: newRevision,
        updatedAt: now,
      });

      const historyId = 'tlh_' + crypto.randomUUID().replace(/-/g, '').substring(0, 12);
      db.insert('trip_lifecycle_history', {
        id: historyId,
        tripId,
        previousStatus: trip.lifecycleState,
        newStatus: 'active',
        changedBy: currentUserId,
        reason: `Reopening approved: ${request.reasonCategory}${request.note ? ` - ${request.note}` : ''}`,
        relatedRequestId: requestId,
        createdAt: now,
      });

      this.logActivity(tripId, {
        type: 'trip_reopened',
        actorId: currentUserId,
        actorName: authMember.displayName,
        description: `${authMember.displayName} approved reopening "${trip.name}"`,
        metadata: { requestId, reasonCategory: request.reasonCategory },
      });

      const enriched = this._enrichTrip(updatedTrip);

      notificationService.notifyTripReopened({
        trip: enriched,
        actor: { id: currentUserId, displayName: authMember.displayName },
        realtimeHub,
      });

      if (realtimeHub) {
        realtimeHub.broadcastToTrip(tripId, 'trip_reopened', {
          tripId,
          requestId,
          reviewedByUserId: currentUserId,
          reviewedByName: authMember.displayName,
          trip: enriched,
          timestamp: now,
        });
      }

      return { request: updatedRequest, trip: enriched };
    } else {
      this.logActivity(tripId, {
        type: 'trip_reopening_rejected',
        actorId: currentUserId,
        actorName: authMember.displayName,
        description: `${authMember.displayName} rejected reopening request`,
        metadata: { requestId, reviewNote },
      });

      if (realtimeHub) {
        realtimeHub.broadcastToTrip(tripId, 'trip_reopening_reviewed', {
          tripId,
          requestId,
          status: 'REJECTED',
          reviewNote: reviewNote || null,
          timestamp: now,
        });
      }

      return { request: updatedRequest, trip: this._enrichTrip(trip) };
    }
  }

  getReopeningRequests(tripId, currentUserId) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    const requests = db.find('trip_reopening_requests', (r) => r.tripId === tripId);
    return requests.sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
  }

  getLifecycleHistory(tripId, currentUserId) {
    const trip = db.get('trips', tripId);
    if (!trip) throw AppError.notFound('Trip not found');

    const authMember = db.findOne('trip_members', (m) => m.tripId === tripId && m.userId === currentUserId);
    if (!authMember) throw AppError.forbidden('Not a member of this trip');

    const history = db.find('trip_lifecycle_history', (h) => h.tripId === tripId);
    return history.sort((a, b) => new Date(b.createdAt) - new Date(a.createdAt));
  }

  reconcileDuplicateMembers(tripId, enrichAtEnd = true) {
    const trip = db.get('trips', tripId);
    if (!trip) return null;

    let changed = false;

    // Helper to merge duplicate member into primary member
    const mergeDuplicate = (primary, dup) => {
      if (primary.id === dup.id) return;

      // Re-attach any expenses, paidByMap, or splits pointing to duplicate member
      const expenses = db.find('expenses', (e) => e.tripId === tripId);
      for (const exp of expenses) {
        let expModified = false;
        let updatedPayer = exp.paidById;
        if (exp.paidById === dup.id) {
          updatedPayer = primary.id;
          expModified = true;
        }

        let updatedPaidByMap = exp.paidByMap;
        if (exp.paidByMap && exp.paidByMap[dup.id] !== undefined) {
          updatedPaidByMap = { ...exp.paidByMap };
          const dupAmt = updatedPaidByMap[dup.id];
          delete updatedPaidByMap[dup.id];
          updatedPaidByMap[primary.id] = (updatedPaidByMap[primary.id] || 0) + dupAmt;
          expModified = true;
        }

        const updatedSplits = (exp.splits || []).map((s) => {
          if (s.memberId === dup.id) {
            expModified = true;
            return { ...s, memberId: primary.id };
          }
          return s;
        });

        if (expModified) {
          db.update('expenses', exp.id, {
            paidById: updatedPayer,
            paidByMap: updatedPaidByMap,
            splits: updatedSplits,
          });
        }
      }

      // Re-attach settlements
      const settlements = db.find('settlements', (s) => s.tripId === tripId);
      for (const set of settlements) {
        let setModified = false;
        let updatedFrom = set.fromMemberId;
        let updatedTo = set.toMemberId;
        if (set.fromMemberId === dup.id) {
          updatedFrom = primary.id;
          setModified = true;
        }
        if (set.toMemberId === dup.id) {
          updatedTo = primary.id;
          setModified = true;
        }
        if (setModified) {
          db.update('settlements', set.id, {
            fromMemberId: updatedFrom,
            toMemberId: updatedTo,
          });
        }
      }

      // Delete the duplicate member record
      db.delete('trip_members', dup.id);
      changed = true;
    };

    // 1. Deduplicate by explicit authenticated userId
    const membersByUid = db.find('trip_members', (m) => m.tripId === tripId && m.status !== 'merged');
    const byUserId = new Map();
    for (const m of membersByUid) {
      if (!m.userId || m.userId.startsWith('unclaimed_') || m.userId.startsWith('virtual_')) continue;
      if (!byUserId.has(m.userId)) {
        byUserId.set(m.userId, []);
      }
      byUserId.get(m.userId).push(m);
    }

    for (const [userId, userMembers] of byUserId.entries()) {
      if (userMembers.length > 1) {
        userMembers.sort((a, b) => new Date(a.joinedAt || 0) - new Date(b.joinedAt || 0));
        const primary = userMembers[0];
        const duplicates = userMembers.slice(1);
        for (const dup of duplicates) {
          mergeDuplicate(primary, dup);
        }
      }
    }

    // NOTE: Do NOT deduplicate by displayName! Two distinct members (e.g., an existing
    // virtual "Darpan" and a real user "Darpan" who tapped "Join as New Member", or two
    // departed virtual "Darpan" records) must remain separate rows with their own memberId.

    if (changed) {
      db.update('trips', tripId, { updatedAt: new Date().toISOString() });
    }

    return enrichAtEnd ? this._enrichTrip(db.get('trips', tripId)) : null;
  }
}

module.exports = new TripService();
