const crypto = require('crypto');
const { db } = require('../db/database');
const { dbManager } = require('../db/db_manager');
const { AppError } = require('../middleware/error_handler');

class AuthService {
  constructor(adapter = null) {
    this.adapter = adapter || dbManager.getAdapter();
  }

  _normalizeRecoveryKey(rawKey) {
    if (!rawKey) return '';
    const trimmed = String(rawKey).trim().toUpperCase();
    let clean = trimmed.replace(/[\s\-_:\r\n]/g, '');
    if (clean.startsWith('KITH')) {
      clean = clean.substring(4);
    }
    if (clean.length === 8) {
      return `KITH-${clean.substring(0, 4)}-${clean.substring(4, 8)}`;
    }
    if (clean.length === 12) {
      return `KITH-${clean.substring(0, 4)}-${clean.substring(4, 8)}-${clean.substring(8, 12)}`;
    }
    if (clean.length === 16) {
      return `KITH-${clean.substring(0, 4)}-${clean.substring(4, 8)}-${clean.substring(8, 12)}-${clean.substring(12, 16)}`;
    }
    return clean ? `KITH-${clean}` : '';
  }

  _hashKey(key) {
    const normalized = this._normalizeRecoveryKey(key);
    return crypto.createHash('sha256').update(normalized).digest('hex');
  }

  _generateRecoveryKey() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    let p1 = '';
    let p2 = '';
    for (let i = 0; i < 4; i++) {
      p1 += chars.charAt(crypto.randomInt(0, chars.length));
      p2 += chars.charAt(crypto.randomInt(0, chars.length));
    }
    return `KITH-${p1}-${p2}`;
  }

  _normalizeKithId(raw) {
    if (!raw || typeof raw !== 'string') return null;
    const candidate = raw.trim().toUpperCase();
    return /^KITH-[A-Z0-9]{4}-[A-Z0-9]{4}$/.test(candidate) ? candidate : null;
  }

  _generateUniqueKithId(excludeKey = null) {
    return db._generateUniqueKithId(excludeKey);
  }

  _ensureUserKithId(user) {
    if (!user) return null;
    const latest = (user.id ? db.get('users', user.id) : null) || user;
    const valid = this._normalizeKithId(latest.kithId);
    if (valid) return latest;
    const assigned = this._generateUniqueKithId(latest.recoveryKey);
    return db.update('users', latest.id, { kithId: assigned }) || { ...latest, kithId: assigned };
  }

  _createSession(userId) {
    const token = `kith_sess_${crypto.randomBytes(24).toString('hex')}`;
    const session = {
      id: crypto.randomUUID(),
      token,
      userId,
      createdAt: new Date().toISOString(),
      expiresAt: new Date(Date.now() + 365 * 24 * 60 * 60 * 1000).toISOString(),
    };
    db.insert('sessions', session);
    return session;
  }

  createGuest({ displayName, avatarUrl }) {
    if (!displayName || !displayName.trim()) {
      throw AppError.badRequest('Display name is required');
    }

    const trimmedName = displayName.trim();
    const recoveryKey = this._generateRecoveryKey();
    const normalizedKey = this._normalizeRecoveryKey(recoveryKey);
    const recoveryKeyHash = this._hashKey(normalizedKey);
    const userId = `usr_${crypto.randomUUID().replace(/-/g, '').substring(0, 12)}`;
    const kithId = this._generateUniqueKithId(normalizedKey);

    const user = {
      id: userId,
      kithId,
      displayName: trimmedName,
      avatarUrl: avatarUrl || null,
      recoveryKeyHash,
      isGuest: true,
      email: null,
      createdAt: new Date().toISOString(),
      lastActiveAt: new Date().toISOString(),
    };

    const inserted = db.insert('users', user);
    const session = this._createSession(userId);

    return {
      user: {
        id: inserted.id,
        kithId: inserted.kithId,
        kith_id: inserted.kithId,
        displayName: inserted.displayName,
        avatarUrl: inserted.avatarUrl,
        recoveryKey: normalizedKey,
        anonymousToken: session.token,
        isGuest: inserted.isGuest,
        createdAt: inserted.createdAt,
      },
      token: session.token,
    };
  }

  recoverGuest({ recoveryKey, kithId = null }) {
    if (!recoveryKey || !String(recoveryKey).trim()) {
      throw AppError.badRequest('Recovery key is required');
    }

    const normalizedKey = this._normalizeRecoveryKey(recoveryKey);
    const rawClean = String(recoveryKey).trim().toUpperCase();
    const noSpecial = rawClean.replace(/[\s\-_:\r\n]/g, '');
    const strippedKith = noSpecial.startsWith('KITH') ? noSpecial.substring(4) : noSpecial;

    const candidateHashes = new Set([
      this._hashKey(recoveryKey),
      this._hashKey(normalizedKey),
      crypto.createHash('sha256').update(rawClean).digest('hex'),
      crypto.createHash('sha256').update(noSpecial).digest('hex'),
      crypto.createHash('sha256').update(normalizedKey).digest('hex'),
      crypto.createHash('sha256').update(`KITH-${strippedKith}`).digest('hex'),
      crypto.createHash('sha256').update(strippedKith).digest('hex'),
    ]);

    const user = db.findOne('users', (u) => {
      if (u.recoveryKeyHash && candidateHashes.has(u.recoveryKeyHash)) return true;
      if (u.recoveryKey) {
        const uNorm = this._normalizeRecoveryKey(u.recoveryKey);
        const uRaw = String(u.recoveryKey).trim().toUpperCase();
        const uNoSpecial = uRaw.replace(/[\s\-_:\r\n]/g, '');
        const uStripped = uNoSpecial.startsWith('KITH') ? uNoSpecial.substring(4) : uNoSpecial;
        if (
          uNorm === normalizedKey ||
          uRaw === rawClean ||
          uNoSpecial === noSpecial ||
          uStripped === strippedKith
        ) {
          return true;
        }
      }
      return false;
    });

    // Check if account was deleted
    const deletedMatch = db.findOne('deleted_accounts', (d) => {
      if (d.recoveryKeyHash && candidateHashes.has(d.recoveryKeyHash)) return true;
      if (d.recoveryKey && candidateHashes.has(this._hashKey(d.recoveryKey))) return true;
      if (d.account_id && (d.account_id === rawClean || d.account_id === recoveryKey.trim())) return true;
      if (d.userId && (d.userId === rawClean || d.userId === recoveryKey.trim())) return true;
      return false;
    });

    if (deletedMatch) {
      throw AppError.accountDeleted('This account has been permanently deleted. Please create a new account.');
    }

    if (!user) {
      throw AppError.unauthorized('Invalid recovery key. No active account matches this recovery key.');
    }

    const session = this._createSession(user.id);
    const updates = { lastActiveAt: new Date().toISOString() };
    const normalizedInputKith = this._normalizeKithId(kithId);
    if (!this._normalizeKithId(user.kithId) &&
        normalizedInputKith &&
        normalizedInputKith !== normalizedKey &&
        !db.indexes.users.byKithId.has(normalizedInputKith)) {
      updates.kithId = normalizedInputKith;
    }
    const updatedUser = this._ensureUserKithId(
      db.update('users', user.id, updates) || user
    );

    return {
      user: {
        id: updatedUser.id,
        kithId: updatedUser.kithId,
        kith_id: updatedUser.kithId,
        displayName: updatedUser.displayName,
        avatarUrl: updatedUser.avatarUrl,
        recoveryKey: updatedUser.recoveryKey || normalizedKey,
        anonymousToken: session.token,
        isGuest: updatedUser.isGuest,
        email: updatedUser.email,
        createdAt: updatedUser.createdAt,
      },
      token: session.token,
    };
  }

  refreshSessionByUserId(userId) {
    if (!userId) return null;
    const isDeleted = db.findOne(
      'deleted_accounts',
      (d) => d.userId === userId || d.account_id === userId,
    );
    if (isDeleted) {
      throw AppError.accountDeleted('This account has been permanently deleted. Please create a new account.');
    }
    const user = db.get('users', userId);
    if (!user) return null;
    const session = this._createSession(user.id);
    const updatedUser = this._ensureUserKithId(
      db.update('users', user.id, { lastActiveAt: new Date().toISOString() }) || user,
    );
    return {
      user: {
        id: updatedUser.id,
        kithId: updatedUser.kithId,
        kith_id: updatedUser.kithId,
        displayName: updatedUser.displayName,
        avatarUrl: updatedUser.avatarUrl,
        recoveryKey: updatedUser.recoveryKey,
        anonymousToken: session.token,
        isGuest: updatedUser.isGuest,
        email: updatedUser.email,
        createdAt: updatedUser.createdAt,
      },
      token: session.token,
    };
  }

  syncGuest({ id, kithId, kith_id, displayName, recoveryKey, token, avatarUrl, fcmToken, deviceId, platform = 'android', authUserId = null }) {
    if (!id || !displayName) {
      throw AppError.badRequest('User ID and display name are required');
    }

    const normalizedKey = recoveryKey ? this._normalizeRecoveryKey(recoveryKey) : null;
    const recoveryKeyHash = normalizedKey ? this._hashKey(normalizedKey) : null;
    const requestedKithId = this._normalizeKithId(kithId || kith_id);
    const now = new Date().toISOString();

    let user = db.get('users', id);
    if (!user) {
      const canUseRequested =
        requestedKithId &&
        requestedKithId !== normalizedKey &&
        !db.indexes.users.byKithId.has(requestedKithId);
      const assignedKithId = canUseRequested
        ? requestedKithId
        : this._generateUniqueKithId(normalizedKey);

      user = {
        id,
        kithId: assignedKithId,
        displayName: displayName.trim(),
        avatarUrl: avatarUrl || null,
        recoveryKey: normalizedKey,
        recoveryKeyHash,
        isGuest: true,
        email: null,
        createdAt: now,
        lastActiveAt: now,
      };
      user = db.insert('users', user);
    } else {
      const hasValidSessionProof = authUserId && authUserId === id;
      const hasValidKeyProof =
        (user.recoveryKeyHash &&
          recoveryKeyHash &&
          user.recoveryKeyHash === recoveryKeyHash) ||
        (!user.recoveryKeyHash &&
          user.recoveryKey &&
          normalizedKey &&
          this._normalizeRecoveryKey(user.recoveryKey) === normalizedKey);
      if (!hasValidSessionProof && !hasValidKeyProof) {
        throw AppError.forbidden('Proof of account possession is required to sync an existing user');
      }
      const effectiveDisplayName = this.hasActiveTrips(id)
        ? user.displayName
        : displayName.trim();
      const updates = {
        displayName: effectiveDisplayName,
        lastActiveAt: now,
      };
      if (avatarUrl) updates.avatarUrl = avatarUrl;
      if (normalizedKey) {
        updates.recoveryKey = normalizedKey;
        updates.recoveryKeyHash = recoveryKeyHash;
      }
      if (!this._normalizeKithId(user.kithId)) {
        const canUseRequested =
          requestedKithId &&
          requestedKithId !== normalizedKey &&
          (!db.indexes.users.byKithId.has(requestedKithId) ||
            db.indexes.users.byKithId.get(requestedKithId) === id);
        updates.kithId = canUseRequested
          ? requestedKithId
          : this._generateUniqueKithId(normalizedKey);
      }
      db.update('users', id, updates);
      user = this._ensureUserKithId(db.get('users', id));
    }

    if (token) {
      const existingSession = db.findOne('sessions', (s) => s.token === token);
      if (!existingSession) {
        db.insert('sessions', {
          id: crypto.randomUUID(),
          token,
          userId: id,
          createdAt: now,
          expiresAt: new Date(Date.now() + 365 * 24 * 60 * 60 * 1000).toISOString(),
        });
      }
    }

    // Register active FCM Token for this user & device
    if (fcmToken) {
      const staleTokens = db.find('user_fcm_tokens', (r) => (r.token === fcmToken || (deviceId && r.deviceId === deviceId)) && r.userId !== id && !r.deleted);
      for (const stale of staleTokens) {
        db.update('user_fcm_tokens', stale.id, { deleted: true, deletedAt: now });
      }
      const existingToken = db.findOne('user_fcm_tokens', (r) => r.userId === id && (r.deviceId === deviceId || r.token === fcmToken));
      if (existingToken) {
        db.update('user_fcm_tokens', existingToken.id, { token: fcmToken, deviceId: deviceId || existingToken.deviceId, platform: platform || existingToken.platform, updatedAt: now, deleted: false, deletedAt: null });
      } else {
        db.insert('user_fcm_tokens', {
          id: crypto.randomUUID(),
          userId: id,
          token: fcmToken,
          deviceId: deviceId || `device_${Date.now()}`,
          platform: platform || 'android',
          createdAt: now,
          updatedAt: now,
          deleted: false,
        });
      }
    }

    return {
      success: true,
      user: {
        id: user.id,
        kithId: user.kithId,
        kith_id: user.kithId,
        displayName: user.displayName,
        avatarUrl: user.avatarUrl,
        recoveryKey: user.recoveryKey || normalizedKey,
        isGuest: user.isGuest,
        email: user.email,
        createdAt: user.createdAt,
      },
    };
  }

  linkAccount(userId, { email, displayName }) {
    if (!userId) {
      throw AppError.unauthorized('User ID required');
    }
    if (!email || !email.includes('@')) {
      throw AppError.badRequest('A valid email address is required');
    }

    let user = db.get('users', userId);
    if (!user) {
      user = {
        id: userId,
        displayName: displayName ? displayName.trim() : 'Traveler',
        avatarUrl: null,
        recoveryKeyHash: null,
        isGuest: false,
        email: email.trim().toLowerCase(),
        createdAt: new Date().toISOString(),
        lastActiveAt: new Date().toISOString(),
      };
      db.insert('users', user);
    } else {
      const updates = {
        email: email.trim().toLowerCase(),
        isGuest: false,
        lastActiveAt: new Date().toISOString(),
      };
      if (displayName && displayName.trim()) {
        updates.displayName = displayName.trim();
      }
      db.update('users', userId, updates);
      user = db.get('users', userId);
    }

    return {
      user: {
        id: user.id,
        displayName: user.displayName,
        avatarUrl: user.avatarUrl,
        email: user.email,
        isGuest: user.isGuest,
        isLinkedToAccount: true,
        createdAt: user.createdAt,
      },
    };
  }

  loginWithNirniq({ email, displayName, photoUrl, nirniqId, googleId, supabaseUserId, currentGuestUserId }) {
    if (!email || !email.includes('@')) {
      throw AppError.badRequest('A valid Google email or Nirniq Account address is required');
    }

    const cleanEmail = email.trim().toLowerCase();
    const cleanNirniqId = nirniqId ? nirniqId.trim() : null;
    const cleanGoogleId = googleId ? googleId.trim() : null;
    const cleanSupabaseUserId = supabaseUserId ? supabaseUserId.trim() : null;
    const now = new Date().toISOString();

    // 1. Check for existing canonical user by nirniqId, googleId, supabaseUserId, or email
    let user = db.findOne('users', (u) => {
      if (cleanNirniqId && (u.nirniqId === cleanNirniqId || u.id === cleanNirniqId)) return true;
      if (cleanGoogleId && u.googleId === cleanGoogleId) return true;
      if (cleanSupabaseUserId && (u.supabaseUserId === cleanSupabaseUserId || u.id === cleanSupabaseUserId)) return true;
      if (u.email && u.email.toLowerCase() === cleanEmail) return true;
      return false;
    });

    const canonicalNirniqId = cleanNirniqId || cleanSupabaseUserId || (cleanGoogleId ? `nrn_${cleanGoogleId}` : `nrn_${crypto.createHash('sha256').update(cleanEmail).digest('hex').substring(0, 16)}`);

    if (user) {
      // Existing canonical user found
      const updates = {
        lastActiveAt: now,
        isGuest: false,
        email: cleanEmail,
      };
      if (!user.nirniqId) updates.nirniqId = canonicalNirniqId;
      if (cleanGoogleId && !user.googleId) updates.googleId = cleanGoogleId;
      if (cleanSupabaseUserId && !user.supabaseUserId) updates.supabaseUserId = cleanSupabaseUserId;
      if (displayName && displayName.trim()) updates.displayName = displayName.trim();
      if (photoUrl && !user.avatarUrl) updates.avatarUrl = photoUrl;
      if (!user.recoveryKeyHash || !user.recoveryKey) {
        const generatedKey = user.recoveryKey || this._generateRecoveryKey();
        updates.recoveryKey = generatedKey;
        updates.recoveryKeyHash = this._hashKey(generatedKey);
      }

      db.update('users', user.id, updates);
      user = this._ensureUserKithId(db.get('users', user.id));

      // If guest session was passed and is distinct from canonical user, migrate local data
      if (currentGuestUserId && currentGuestUserId !== user.id) {
        this._migrateGuestData(currentGuestUserId, user.id);
      }
    } else {
      // 2. Check if we should upgrade the current active guest user
      const guestUser = currentGuestUserId ? db.get('users', currentGuestUserId) : null;
      if (guestUser && guestUser.isGuest) {
        const generatedKey = guestUser.recoveryKey || this._generateRecoveryKey();
        db.update('users', guestUser.id, {
          email: cleanEmail,
          nirniqId: canonicalNirniqId,
          googleId: cleanGoogleId,
          supabaseUserId: cleanSupabaseUserId,
          displayName: displayName && displayName.trim() ? displayName.trim() : guestUser.displayName,
          avatarUrl: photoUrl || guestUser.avatarUrl,
          recoveryKey: generatedKey,
          recoveryKeyHash: this._hashKey(generatedKey),
          isGuest: false,
          lastActiveAt: now,
        });
        user = this._ensureUserKithId(db.get('users', guestUser.id));
      } else {
        // Create new permanent canonical user with stable ID and recovery key
        const newId = cleanSupabaseUserId || (cleanGoogleId ? `usr_g_${cleanGoogleId}` : `usr_nrn_${crypto.randomUUID().replace(/-/g, '').substring(0, 12)}`);
        const generatedKey = this._generateRecoveryKey();
        const kithId = this._generateUniqueKithId(generatedKey);
        user = db.insert('users', {
          id: newId,
          kithId,
          nirniqId: canonicalNirniqId,
          displayName: displayName && displayName.trim() ? displayName.trim() : cleanEmail.split('@')[0],
          avatarUrl: photoUrl || null,
          googleId: cleanGoogleId,
          supabaseUserId: cleanSupabaseUserId,
          recoveryKey: generatedKey,
          recoveryKeyHash: this._hashKey(generatedKey),
          isGuest: false,
          email: cleanEmail,
          createdAt: now,
          lastActiveAt: now,
        });
      }
    }

    user = this._ensureUserKithId(user);
    const session = this._createSession(user.id);

    return {
      user: {
        id: user.id,
        kithId: user.kithId,
        kith_id: user.kithId,
        nirniqId: user.nirniqId || canonicalNirniqId,
        displayName: user.displayName,
        avatarUrl: user.avatarUrl,
        email: user.email,
        recoveryKey: user.recoveryKey,
        googleId: user.googleId,
        supabaseUserId: user.supabaseUserId,
        isGuest: user.isGuest,
        isLinkedToAccount: true,
        anonymousToken: session.token,
        createdAt: user.createdAt,
      },
      token: session.token,
    };
  }

  loginWithGoogle(params) {
    return this.loginWithNirniq(params);
  }

  _migrateGuestData(guestUserId, canonicalUserId) {
    try {
      // Migrate personal expenses
      const personalExpenses = db.find('personal_expenses', (e) => e.userId === guestUserId);
      for (const exp of personalExpenses) {
        db.update('personal_expenses', exp.id, { userId: canonicalUserId });
      }

      // Migrate personal debts
      const personalDebts = db.find('personal_debts', (d) => d.userId === guestUserId);
      for (const debt of personalDebts) {
        db.update('personal_debts', debt.id, { userId: canonicalUserId });
      }

      // Migrate personal repayments
      const personalRepayments = db.find('personal_repayments', (r) => r.userId === guestUserId);
      for (const rep of personalRepayments) {
        db.update('personal_repayments', rep.id, { userId: canonicalUserId });
      }

      // Migrate personal budgets
      const personalBudgets = db.find('personal_budgets', (b) => b.userId === guestUserId);
      for (const b of personalBudgets) {
        db.update('personal_budgets', b.id, { userId: canonicalUserId });
      }

      // Migrate trips created by guest
      const trips = db.find('trips', (t) => t.creatorId === guestUserId || t.createdBy === guestUserId);
      for (const t of trips) {
        db.update('trips', t.id, { creatorId: canonicalUserId, createdBy: canonicalUserId });
      }

      // Migrate trip members
      const members = db.find('trip_members', (m) => m.userId === guestUserId);
      for (const m of members) {
        db.update('trip_members', m.id, { userId: canonicalUserId });
      }

      // Migrate trip expenses paidById
      const expenses = db.find('expenses', (e) => e.paidById === guestUserId);
      for (const exp of expenses) {
        db.update('expenses', exp.id, { paidById: canonicalUserId });
      }

      // Migrate trip journey moments
      const moments = db.find('trip_journey_moments', (m) => m.userId === guestUserId || m.creatorId === guestUserId);
      for (const mom of moments) {
        db.update('trip_journey_moments', mom.id, { userId: canonicalUserId, creatorId: canonicalUserId });
      }

      // Migrate activity logs
      const logs = db.find('activity_logs', (l) => l.userId === guestUserId);
      for (const log of logs) {
        db.update('activity_logs', log.id, { userId: canonicalUserId });
      }
    } catch (e) {
      console.error('[AuthService] Guest data migration warning:', e.message);
    }
  }

  logout(token) {
    if (!token) return { success: true };
    const cleanToken = token.startsWith('Bearer ') ? token.substring(7).trim() : token.trim();
    const session = db.findOne('sessions', (s) => s.token === cleanToken);
    if (session) {
      db.delete('sessions', session.id);
    }
    return { success: true };
  }

  deleteAccount(userId, realtimeHub = null) {
    if (!userId) {
      throw AppError.badRequest('User ID is required');
    }

    const alreadyDeleted = db.findOne('deleted_accounts', (d) => d.userId === userId || d.account_id === userId);
    const deletedAt = alreadyDeleted?.deletedAt || new Date().toISOString();

    const user = db.get('users', userId);
    const recoveryKey = user ? user.recoveryKey : null;
    const recoveryKeyHash = user ? (user.recoveryKeyHash || (recoveryKey ? this._hashKey(recoveryKey) : null)) : null;
    const email = user ? user.email : null;

    db.runInTransaction(() => {
      // 0. Register tombstone to permanently invalidate recovery key & user identity (hashes only, no plaintext PII)
      if (!alreadyDeleted) {
        const emailHash = email
          ? crypto.createHash('sha256').update(String(email).trim().toLowerCase()).digest('hex')
          : null;
        db.insert('deleted_accounts', {
          id: crypto.randomUUID(),
          account_id: userId,
          userId,
          recoveryKeyHash,
          emailHash,
          reason: 'USER_REQUESTED',
          deletedAt,
        });
      }

      // 1. Delete all user sessions, FCM push tokens, and notifications
      for (const s of db.find('sessions', (s) => s.userId === userId)) {
        db.delete('sessions', s.id);
      }
      for (const t of db.find('user_fcm_tokens', (t) => t.userId === userId)) {
        db.delete('user_fcm_tokens', t.id);
      }
      for (const n of db.find('notifications', (n) => n.userId === userId)) {
        db.delete('notifications', n.id);
      }

      // 2. Delete personal records
      for (const exp of db.find('personal_expenses', (e) => e.userId === userId)) {
        db.delete('personal_expenses', exp.id);
      }
      for (const debt of db.find('personal_debts', (d) => d.userId === userId)) {
        db.delete('personal_debts', debt.id);
      }
      for (const rep of db.find('personal_repayments', (r) => r.userId === userId)) {
        db.delete('personal_repayments', rep.id);
      }
      for (const b of db.find('personal_budgets', (b) => b.userId === userId)) {
        db.delete('personal_budgets', b.id);
      }

      // 3. Delete sole-member trips completely; preserve shared trips cleanly without FK breaks
      const userTripMemberships = db.find('trip_members', (m) => m.userId === userId);
      const affectedTripIds = new Set(userTripMemberships.map((m) => m.tripId).filter(Boolean));
      const deletedSoleTripIds = new Set();

      for (const tripId of affectedTripIds) {
        const allMembers = db.find('trip_members', (m) => m.tripId === tripId);
        const remainingOtherMembers = allMembers.filter((m) => m.userId !== userId);

        if (remainingOtherMembers.length === 0) {
          deletedSoleTripIds.add(tripId);
          for (const pp of db.find('expense_partial_payments', (p) => p.tripId === tripId)) {
            db.delete('expense_partial_payments', pp.id);
          }
          for (const exp of db.find('expenses', (e) => e.tripId === tripId)) {
            db.delete('expenses', exp.id);
          }
          for (const stl of db.find('settlements', (s) => s.tripId === tripId)) {
            db.delete('settlements', stl.id);
          }
          for (const jm of db.find('trip_journey_moments', (j) => j.tripId === tripId)) {
            db.delete('trip_journey_moments', jm.id);
          }
          for (const tm of allMembers) {
            db.delete('trip_members', tm.id);
          }
          if (db.get('trips', tripId)) {
            db.delete('trips', tripId);
          }
        } else {
          // Shared trip: reassign creator if needed, then convert deleted user's membership in-place to Virtual Member
          const trip = db.get('trips', tripId);
          if (trip && trip.creatorId === userId) {
            const nextOwner = remainingOtherMembers.find((m) => m.userId && !m.isVirtualMember && !m.isVirtual) || remainingOtherMembers[0];
            if (nextOwner && nextOwner.userId) {
              db.update('trips', tripId, { creatorId: nextOwner.userId });
            }
          }
          for (const tm of allMembers.filter((m) => m.userId === userId)) {
            const rawTmName = (tm.displayName || '').trim().replace(/\s*\(fast\)$/i, '').trim();
            const isPlaceholder = !rawTmName || /^Member(\s+[a-zA-Z0-9_-]{4,})?$/i.test(rawTmName);
            const rawUserName = (user?.displayName || '').trim().replace(/\s*\(fast\)$/i, '').trim();
            const preservedName = !isPlaceholder ? rawTmName : (rawUserName || rawTmName || 'Former Member');
            db.update('trip_members', tm.id, {
              displayName: preservedName,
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
            if (realtimeHub) {
              try {
                realtimeHub.broadcastToTrip(tripId, 'member_converted_to_virtual', {
                  type: 'MEMBER_CONVERTED_TO_VIRTUAL',
                  tripId,
                  memberId: tm.id,
                  displayName: preservedName,
                  status: 'VIRTUAL_CONVERTED',
                });
              } catch (_) {}
            }
          }
          if (trip) {
            db.update('trips', tripId, {
              revision: (trip.revision || 1) + 1,
              updatedAt: new Date().toISOString(),
            });
          }
        }
      }

      // 4. Purge processed_mutations tied to the deleted user or deleted sole-member trips
      for (const pm of db.find('processed_mutations', (m) => m.actorUserId === userId || (m.tripId && deletedSoleTripIds.has(m.tripId)))) {
        db.delete('processed_mutations', pm.clientMutationId || pm.id);
      }

      // 5. Delete the user record
      if (user) {
        db.delete('users', userId);
      }
    });

    // Proactive real-time push: broadcast account_deleted and close sockets for all user's devices
    if (realtimeHub) {
      try {
        realtimeHub.broadcastToUser(userId, 'account_deleted', {
          userId,
          reason: 'ACCOUNT_DELETED',
        });
        realtimeHub.terminateUser(userId);
      } catch (err) {
        console.error('[AuthService] Realtime broadcast error on deleteAccount:', err.message);
      }
    }

    return {
      status: 'deleted',
      deletedAt,
      success: true,
      message: 'Account and associated personal/cloud data permanently deleted.',
      alreadyDeleted: !!alreadyDeleted,
    };
  }

  deleteAccountByEmailOrKey(identifier, realtimeHub = null, { authUserId = null } = {}) {
    if (!identifier || typeof identifier !== 'string') {
      throw AppError.badRequest('Email address or Recovery Key is required.');
    }
    const clean = identifier.trim();

    if (clean.includes('@')) {
      const cleanEmail = clean.toLowerCase();
      if (authUserId) {
        const authedUser = db.get('users', authUserId);
        if (authedUser && authedUser.email && authedUser.email.toLowerCase() === cleanEmail) {
          return this.deleteAccount(authedUser.id, realtimeHub);
        }
      }
      // Never delete an account unauthenticated using only an email address
      return {
        success: true,
        requiresVerification: true,
        message: 'For your security, email-based account deletion requires signing in to the app or entering your Recovery Key.',
      };
    }

    const keyHash = this._hashKey(clean);
    const user = db.findOne('users', (u) => u.recoveryKeyHash === keyHash);
    if (user) {
      return this.deleteAccount(user.id, realtimeHub);
    }

    return {
      success: true,
      message: 'Deletion request processed. No active cloud data found for the provided identifier.',
    };
  }

  checkAccountStatus({ userId, recoveryKey }) {
    if (!userId && !recoveryKey) {
      throw AppError.badRequest('userId or recoveryKey is required');
    }

    let candidateHashes = null;
    let rawClean = null;
    if (recoveryKey) {
      const normalizedKey = this._normalizeRecoveryKey(recoveryKey);
      rawClean = String(recoveryKey).trim().toUpperCase();
      const noSpecial = rawClean.replace(/[\s\-_:\r\n]/g, '');
      const strippedKith = noSpecial.startsWith('KITH') ? noSpecial.substring(4) : noSpecial;
      candidateHashes = new Set([
        this._hashKey(recoveryKey),
        this._hashKey(normalizedKey),
        crypto.createHash('sha256').update(rawClean).digest('hex'),
        crypto.createHash('sha256').update(noSpecial).digest('hex'),
        crypto.createHash('sha256').update(normalizedKey).digest('hex'),
        crypto.createHash('sha256').update(`KITH-${strippedKith}`).digest('hex'),
        crypto.createHash('sha256').update(strippedKith).digest('hex'),
      ]);
    }

    const deletedMatch = db.findOne('deleted_accounts', (d) => {
      if (userId && (d.userId === userId || d.account_id === userId)) return true;
      if (candidateHashes) {
        if (d.recoveryKeyHash && candidateHashes.has(d.recoveryKeyHash)) return true;
        if (d.recoveryKey && candidateHashes.has(this._hashKey(d.recoveryKey))) return true;
      }
      if (rawClean && (d.account_id === rawClean || d.userId === rawClean)) return true;
      return false;
    });

    if (deletedMatch) {
      return {
        isDeleted: true,
        status: 'DELETED',
        deletedAt: deletedMatch.deletedAt || new Date().toISOString(),
      };
    }

    const user = userId ? db.get('users', userId) : (candidateHashes ? db.findOne('users', (u) => u.recoveryKeyHash && candidateHashes.has(u.recoveryKeyHash)) : null);
    if (user) {
      return {
        isDeleted: false,
        status: 'ACTIVE',
        userId: user.id,
      };
    }

    return {
      isDeleted: false,
      status: 'NOT_FOUND',
    };
  }

  loginReviewerAccount(email = 'review.nirniq@gmail.com') {
    const isTestRunner =
      process.env.NODE_ENV === 'test' ||
      process.execArgv.some((arg) => arg.includes('--test'));
    if (process.env.NODE_ENV === 'production' && !isTestRunner && process.env.ENABLE_REVIEWER_LOGIN !== 'true') {
      throw AppError.forbidden('Reviewer login is disabled in production');
    }
    const cleanEmail = (email || 'review.nirniq@gmail.com').trim().toLowerCase();
    if (cleanEmail !== 'review.nirniq@gmail.com') {
      throw AppError.forbidden('Reviewer login is restricted to the designated reviewer account');
    }
    const now = new Date().toISOString();

    let user = db.findOne('users', (u) => u.email && u.email.toLowerCase() === cleanEmail);
    if (!user) {
      const generatedKey = this._generateRecoveryKey();
      user = db.insert('users', {
        id: 'usr_play_reviewer_nirniq',
        kithId: this._generateUniqueKithId(generatedKey),
        displayName: 'Google Play Reviewer',
        avatarUrl: 'https://lh3.googleusercontent.com/a/default-user',
        email: cleanEmail,
        googleId: 'google_reviewer_nirniq_001',
        supabaseUserId: 'sub_reviewer_nirniq_001',
        recoveryKeyHash: this._hashKey(generatedKey),
        isGuest: false,
        createdAt: now,
        lastActiveAt: now,
      });
    } else {
      db.update('users', user.id, { lastActiveAt: now, isGuest: false });
      user = db.get('users', user.id);
    }

    // Seed realistic reviewer trip and expenses if none exist
    this._seedReviewerDataIfEmpty(user.id);

    const session = this._createSession(user.id);
    user = this._ensureUserKithId(user);

    return {
      user: {
        id: user.id,
        kithId: user.kithId,
        kith_id: user.kithId,
        displayName: user.displayName,
        avatarUrl: user.avatarUrl,
        email: user.email,
        googleId: user.googleId,
        supabaseUserId: user.supabaseUserId,
        isGuest: false,
        isLinkedToAccount: true,
        anonymousToken: session.token,
        createdAt: user.createdAt,
      },
      token: session.token,
    };
  }

  _seedReviewerDataIfEmpty(userId) {
    try {
      const existingMemberships = db.find('trip_members', (m) => m.userId === userId);
      if (existingMemberships.length > 0) return; // Already seeded

      const now = new Date().toISOString();
      const tripId = 'trip_goa_reviewer_2026';

      // 1. Create Trip
      const trip = {
        id: tripId,
        name: 'Goa Beach Getaway 🌴',
        description: 'Annual vacation and beach exploration trip with friends',
        joinCode: 'GOA202',
        creatorId: userId,
        currency: 'INR',
        mode: 'split_and_journey',
        status: 'active',
        createdAt: now,
        updatedAt: now,
      };
      db.insert('trips', trip);

      // 2. Members
      const members = [
        { id: `tm_${userId}`, tripId, userId, displayName: 'Google Play Reviewer', role: 'creator', joinedAt: now },
        { id: 'tm_member_priya', tripId, userId: 'usr_priya_demo', displayName: 'Priya Sharma', role: 'member', joinedAt: now },
        { id: 'tm_member_rahul', tripId, userId: 'usr_rahul_demo', displayName: 'Rahul Verma', role: 'member', joinedAt: now },
        { id: 'tm_member_alex', tripId, userId: 'usr_alex_demo', displayName: 'Alex Chen', role: 'member', joinedAt: now },
      ];
      for (const m of members) db.insert('trip_members', m);

      // 3. Trip Expenses
      const exp1Id = 'exp_villa_stay';
      db.insert('expenses', {
        id: exp1Id,
        tripId,
        description: 'Luxury Heritage Villa Booking (3 Nights)',
        amountPaise: 2400000, // ₹24,000
        category: 'Stay',
        paidById: userId,
        splitType: 'EQUAL',
        splitWith: [userId, 'usr_priya_demo', 'usr_rahul_demo', 'usr_alex_demo'],
        createdAt: now,
      });

      const exp2Id = 'exp_shack_dinner';
      db.insert('expenses', {
        id: exp2Id,
        tripId,
        description: 'Curlies Beach Shack Dinner & Drinks',
        amountPaise: 480000, // ₹4,800
        category: 'Food',
        paidById: 'usr_priya_demo',
        splitType: 'EQUAL',
        splitWith: [userId, 'usr_priya_demo', 'usr_rahul_demo', 'usr_alex_demo'],
        createdAt: now,
      });

      // 4. Personal Expenses for reviewer
      db.insert('personal_expenses', {
        id: 'pexp_flight_tickets',
        userId,
        title: 'Mumbai to Goa Flight Tickets',
        amountPaise: 650000, // ₹6,500
        category: 'Travel',
        date: now.split('T')[0],
        notes: 'IndiGo 6E-243',
        createdAt: now,
      });

      db.insert('personal_expenses', {
        id: 'pexp_airport_coffee',
        userId,
        title: 'Blue Tokai Airport Coffee',
        amountPaise: 32000, // ₹320
        category: 'Food & Dining',
        date: now.split('T')[0],
        notes: 'Iced Latte & Croissant',
        createdAt: now,
      });

      // 5. Personal Budget
      db.insert('personal_budgets', {
        id: `pbudg_${userId}`,
        userId,
        monthlyLimitPaise: 5000000, // ₹50,000
        month: now.substring(0, 7),
        createdAt: now,
        updatedAt: now,
      });

      // 6. Personal Debt
      db.insert('personal_debts', {
        id: 'pdebt_alex_lend',
        userId,
        counterpartyName: 'Alex Chen',
        type: 'lent',
        amountPaise: 500000, // ₹5,000
        note: 'Advance for scuba diving gear',
        createdAt: now,
      });

      db.insert('personal_repayments', {
        id: 'prep_alex_part',
        debtId: 'pdebt_alex_lend',
        userId,
        amountPaise: 200000, // ₹2,000 repaid
        date: now,
        note: 'UPI transfer back',
        createdAt: now,
      });
    } catch (_) {}
  }

  updatePaymentInfo(userId, { upiId, upiQr } = {}, realtimeHub = null) {
    const user = db.get('users', userId);
    if (!user) {
      throw AppError.notFound('User not found');
    }
    const normalizedUpi = upiId ? upiId.trim().toLowerCase() : null;
    const now = new Date().toISOString();
    const updates = {
      upiId: normalizedUpi,
      upiQr: upiQr || null,
      updatedAt: now,
    };
    db.update('users', userId, updates);

    // Also update all trip_members for this user so all trips have the new receiving UPI
    const memberships = db.find('trip_members', (m) => m.userId === userId);
    for (const m of memberships) {
      db.update('trip_members', m.id, { upiId: normalizedUpi });
      if (realtimeHub) {
        realtimeHub.broadcastToTrip(m.tripId, 'member_updated', {
          tripId: m.tripId,
          memberId: m.id,
          userId,
          upiId: normalizedUpi,
        });
      }
    }

    return {
      id: user.id,
      displayName: user.displayName,
      upiId: normalizedUpi,
      upiQr: upiQr || null,
    };
  }

  getUserUpi(userId, requesterUserId = null) {
    if (!userId) throw AppError.badRequest('User ID is required');
    if (requesterUserId && requesterUserId !== userId) {
      const requesterTrips = new Set(
        db
          .find('trip_members', (m) => m.userId === requesterUserId && !m.isMerged)
          .map((m) => m.tripId)
      );
      const sharesTrip = db.findOne(
        'trip_members',
        (m) => (m.userId === userId || m.id === userId) && !m.isMerged && requesterTrips.has(m.tripId)
      );
      if (!sharesTrip) {
        throw AppError.forbidden('You can only view UPI details for members in your trips');
      }
    }
    const user = db.get('users', userId);
    if (!user) {
      const member = db.findOne('trip_members', (m) => m.userId === userId || m.id === userId);
      return {
        userId,
        displayName: member?.displayName || 'Traveler',
        upiId: member?.upiId || null,
        upiQr: null,
      };
    }
    return {
      userId: user.id,
      displayName: user.displayName,
      upiId: user.upiId || null,
      upiQr: user.upiQr || null,
    };
  }

  hasActiveTrips(userId) {
    if (!userId) return false;
    const memberships = db.find(
      'trip_members',
      (m) =>
        m.userId === userId &&
        !m.isMerged &&
        m.status !== 'merged' &&
        !m.isVirtual &&
        !m.isVirtualMember &&
        m.isClaimed !== false &&
        m.status !== 'unclaimed' &&
        m.status !== 'left_virtual' &&
        m.status !== 'VIRTUAL_CONVERTED'
    );
    for (const m of memberships) {
      const trip = db.get('trips', m.tripId);
      if (!trip) continue;
      const state = (trip.lifecycleState || trip.status || 'active').toString().toLowerCase();
      if (state === 'active') {
        return true;
      }
    }
    return false;
  }

  updateProfile(userId, payload = {}) {
    let user = db.get('users', userId);
    if (!user) {
      throw AppError.notFound('User not found');
    }
    user = this._ensureUserKithId(user);

    const rawName = payload.displayName ?? payload.display_name;
    const incomingName = rawName !== undefined && rawName !== null ? String(rawName).trim() : null;
    const currentName = (user.displayName || '').trim();

    if (incomingName !== null && incomingName.length > 0 && incomingName !== currentName) {
      if (this.hasActiveTrips(userId)) {
        throw new AppError(
          409,
          'ACTIVE_TRIP_NAME_LOCKED',
          'Name locked during active trips — Complete or leave your active trip(s) to change your display name.'
        );
      }
    }

    const updates = {
      lastActiveAt: new Date().toISOString(),
    };
    if (incomingName !== null && incomingName.length > 0) {
      updates.displayName = incomingName;
    }
    if (payload.avatarUrl !== undefined) {
      updates.avatarUrl = payload.avatarUrl || null;
    }
    if (payload.email !== undefined) {
      updates.email = payload.email ? String(payload.email).trim() : null;
    }
    if (payload.upiId !== undefined) {
      updates.upiId = payload.upiId ? String(payload.upiId).trim() : null;
    }

    const updatedUser = db.update('users', userId, updates);

    // Propagate updated displayName/avatar/upiId cleanly to trip_members without altering id/userId/kithId
    for (const tm of db.find('trip_members', (m) => m.userId === userId && !m.isMerged)) {
      db.update('trip_members', tm.id, {
        displayName: updatedUser.displayName,
        ...(payload.avatarUrl !== undefined ? { avatarUrl: updatedUser.avatarUrl } : {}),
        ...(payload.upiId !== undefined ? { upiId: updatedUser.upiId } : {}),
      });
    }

    return {
      id: updatedUser.id,
      kithId: updatedUser.kithId,
      kith_id: updatedUser.kithId,
      displayName: updatedUser.displayName,
      avatarUrl: updatedUser.avatarUrl || null,
      isGuest: updatedUser.isGuest,
      email: updatedUser.email || null,
      upiId: updatedUser.upiId || null,
      upiQr: updatedUser.upiQr || null,
      hasActiveTrips: this.hasActiveTrips(userId),
      createdAt: updatedUser.createdAt,
    };
  }

  getProfile(userId) {
    let user = db.get('users', userId);
    if (!user) {
      throw AppError.notFound('User not found');
    }
    user = this._ensureUserKithId(user);
    return {
      id: user.id,
      kithId: user.kithId,
      kith_id: user.kithId,
      displayName: user.displayName,
      avatarUrl: user.avatarUrl,
      isGuest: user.isGuest,
      email: user.email,
      upiId: user.upiId || null,
      upiQr: user.upiQr || null,
      createdAt: user.createdAt,
    };
  }

  lookupByKithId(rawKithId) {
    const normalized = this._normalizeKithId(rawKithId);
    if (!normalized) {
      throw AppError.badRequest('Invalid Kith ID format. Expected KITH-XXXX-XXXX');
    }
    const userId = db.indexes.users.byKithId.get(normalized);
    const user = userId ? db.get('users', userId) : db.findOne('users', (u) => u.kithId === normalized);
    if (!user) {
      throw AppError.notFound('No account found for the provided Kith ID');
    }
    return {
      id: user.id,
      kithId: user.kithId,
      kith_id: user.kithId,
      displayName: user.displayName,
      avatarUrl: user.avatarUrl || null,
    };
  }
}

module.exports = new AuthService();
