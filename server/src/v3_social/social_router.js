/**
 * Isolated Kith v3 Social Travel Express Router
 * Mountable at `/api/v3/social` without altering v1/v2 SplitTrip endpoints.
 */
const express = require('express');

function computeRedditHotScore(upvotes, downvotes, createdAt) {
  const hoursSincePost = Math.max(0, (Date.now() - new Date(createdAt).getTime()) / 3600000);
  return Number(((upvotes - downvotes) / Math.pow(hoursSincePost + 2, 1.5)).toFixed(7));
}

function buildCommunityGuideSummary(posts) {
  const byTag = (tag) =>
    posts
      .filter((p) => p.category_tag === tag)
      .sort((a, b) => (b.upvotes - b.downvotes) - (a.upvotes - a.downvotes))
      .slice(0, 4);

  return {
    packingEssentials: byTag('packing'),
    hiddenGems: byTag('hidden_gem'),
    recommendedStays: byTag('stay'),
    topActivitiesAndFood: [...byTag('activity'), ...byTag('food')].slice(0, 5),
  };
}

function createV3SocialRouter({ db }) {
  const router = express.Router();

  router.get('/communities', async (_req, res) => {
    try {
      const { rows } = await db.query(
        'SELECT * FROM v3_communities ORDER BY member_count DESC, name ASC'
      );
      res.json({ communities: rows });
    } catch (err) {
      res.status(500).json({ error: 'Failed to load v3 communities', detail: err.message });
    }
  });

  router.get('/communities/:slug/feed', async (req, res) => {
    try {
      const { slug } = req.params;
      const sort = req.query.sort === 'top' ? 'top' : 'hot';
      const orderBy =
        sort === 'top'
          ? '(upvotes - downvotes) DESC, created_at DESC'
          : 'hot_score DESC, created_at DESC';

      const { rows: posts } = await db.query(
        `SELECT p.* FROM v3_social_posts p
         JOIN v3_communities c ON c.id = p.community_id
         WHERE c.slug = $1
         ORDER BY ${orderBy}
         LIMIT 50`,
        [slug]
      );

      res.json({
        posts,
        guideSummary: buildCommunityGuideSummary(posts),
      });
    } catch (err) {
      res.status(500).json({ error: 'Failed to load community feed', detail: err.message });
    }
  });

  router.post('/posts', async (req, res) => {
    try {
      const {
        id,
        authorId,
        authorName,
        authorKithId,
        communityId,
        destinationTag,
        categoryTag,
        title,
        body,
        photoUrls = [],
        estimatedBudgetPaise = null,
      } = req.body;

      const now = new Date().toISOString();
      const hotScore = computeRedditHotScore(1, 0, now);

      const { rows } = await db.query(
        `INSERT INTO v3_social_posts (
          id, author_id, author_name, author_kith_id, community_id,
          destination_tag, category_tag, title, body, photo_urls,
          estimated_budget_paise, upvotes, downvotes, hot_score, created_at
        ) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,1,0,$12,$13)
        ON CONFLICT (id) DO NOTHING
        RETURNING *`,
        [
          id,
          authorId,
          authorName,
          authorKithId,
          communityId,
          destinationTag,
          categoryTag,
          title,
          body,
          JSON.stringify(photoUrls),
          estimatedBudgetPaise,
          hotScore,
          now,
        ]
      );

      res.status(201).json({ post: rows[0] || null });
    } catch (err) {
      res.status(500).json({ error: 'Failed to create post', detail: err.message });
    }
  });

  router.post('/posts/:postId/vote', async (req, res) => {
    try {
      const { postId } = req.params;
      const { userId, vote } = req.body;
      if (![1, -1].includes(vote)) {
        return res.status(400).json({ error: 'vote must be 1 or -1' });
      }

      await db.query(
        `INSERT INTO v3_post_votes (post_id, user_id, vote)
         VALUES ($1, $2, $3)
         ON CONFLICT (post_id, user_id) DO UPDATE SET vote = EXCLUDED.vote, updated_at = NOW()`,
        [postId, userId, vote]
      );

      const { rows: counts } = await db.query(
        `SELECT
           COALESCE(SUM(CASE WHEN vote = 1 THEN 1 ELSE 0 END), 0)::int AS up,
           COALESCE(SUM(CASE WHEN vote = -1 THEN 1 ELSE 0 END), 0)::int AS down
         FROM v3_post_votes WHERE post_id = $1`,
        [postId]
      );

      const { rows: postRows } = await db.query(
        'SELECT created_at FROM v3_social_posts WHERE id = $1',
        [postId]
      );
      if (postRows.length === 0) {
        return res.status(404).json({ error: 'Post not found' });
      }

      const up = 1 + (counts[0]?.up || 0);
      const down = counts[0]?.down || 0;
      const hotScore = computeRedditHotScore(up, down, postRows[0].created_at);

      await db.query(
        'UPDATE v3_social_posts SET upvotes = $1, downvotes = $2, hot_score = $3 WHERE id = $4',
        [up, down, hotScore, postId]
      );

      res.json({ postId, upvotes: up, downvotes: down, hotScore });
    } catch (err) {
      res.status(500).json({ error: 'Failed to cast vote', detail: err.message });
    }
  });

  // Idempotent Outbox Sync Endpoint
  router.post('/sync', async (req, res) => {
    try {
      const mutations = Array.isArray(req.body?.mutations) ? req.body.mutations : [];
      const results = [];

      for (const m of mutations) {
        const mutationId = m.clientMutationId || m.client_mutation_id;
        const entityType = m.entityType || m.entity_type;
        const entityId = m.entityId || m.entity_id;
        const payload = m.payload || {};

        if (!mutationId || !entityType || !entityId) {
          results.push({ clientMutationId: mutationId || null, status: 'invalid' });
          continue;
        }

        const dedup = await db.query(
          `INSERT INTO v3_idempotent_mutations (client_mutation_id, entity_type, entity_id)
           VALUES ($1, $2, $3)
           ON CONFLICT (client_mutation_id) DO NOTHING
           RETURNING client_mutation_id`,
          [mutationId, entityType, entityId]
        );
        if (dedup.rows.length === 0) {
          results.push({ clientMutationId: mutationId, status: 'already_processed' });
          continue;
        }

        if (entityType === 'trip') {
          await db.query(
            `INSERT INTO v3_trips (id, invite_code, name, destination_slug, trip_json, client_mutation_id, updated_at)
             VALUES ($1, $2, $3, $4, $5, $6, NOW())
             ON CONFLICT (id) DO UPDATE SET trip_json = EXCLUDED.trip_json, updated_at = NOW()`,
            [
              entityId,
              (payload.inviteCode || '').toUpperCase(),
              payload.name || 'Trip',
              payload.destinationSlug || 'goa',
              JSON.stringify(payload),
              mutationId,
            ]
          );
        } else if (entityType === 'stay') {
          await db.query(
            `INSERT INTO v3_trip_stays (id, trip_id, stay_name, area, check_in_label, check_out_label, booking_note, client_mutation_id)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8)
             ON CONFLICT (id) DO UPDATE SET stay_name = EXCLUDED.stay_name, area = EXCLUDED.area`,
            [
              entityId,
              payload.tripId,
              payload.stayName,
              payload.area || '',
              payload.checkInLabel || '',
              payload.checkOutLabel || '',
              payload.bookingNote || '',
              mutationId,
            ]
          );
        } else if (entityType === 'place' || entityType === 'place_toggle') {
          await db.query(
            `INSERT INTO v3_trip_places (id, trip_id, name, short_tip, is_visited, source_community_slug, client_mutation_id)
             VALUES ($1, $2, $3, $4, $5, $6, $7)
             ON CONFLICT (id) DO UPDATE SET is_visited = EXCLUDED.is_visited`,
            [
              entityId,
              payload.tripId,
              payload.name || '',
              payload.shortTip || '',
              Boolean(payload.isVisited),
              payload.sourceCommunitySlug || null,
              mutationId,
            ]
          );
        } else if (entityType === 'expense' || entityType === 'installment') {
          await db.query(
            `INSERT INTO v3_trip_expenses (id, trip_id, expense_json, client_mutation_id, updated_at)
             VALUES ($1, $2, $3, $4, NOW())
             ON CONFLICT (id) DO UPDATE SET expense_json = EXCLUDED.expense_json, updated_at = NOW()`,
            [entityId, payload.tripId, JSON.stringify(payload), mutationId]
          );
        } else if (entityType === 'settlement') {
          await db.query(
            `INSERT INTO v3_trip_settlements (id, trip_id, settlement_json, client_mutation_id)
             VALUES ($1, $2, $3, $4)
             ON CONFLICT (id) DO NOTHING`,
            [entityId, payload.tripId, JSON.stringify(payload), mutationId]
          );
        } else if (entityType === 'diary') {
          await db.query(
            `INSERT INTO v3_diary_entries (id, trip_id, author_id, day_number, title, notes, location_pin, photo_paths, privacy, linked_post_id, client_mutation_id)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
             ON CONFLICT (id) DO NOTHING`,
            [
              entityId,
              payload.tripId,
              payload.authorId || 'usr_v3_darpan',
              payload.dayNumber || 1,
              payload.title || '',
              payload.bodyNote || '',
              payload.locationName || null,
              JSON.stringify(payload.photoPaths || []),
              payload.visibility || 'private_only',
              payload.linkedPostId || null,
              mutationId,
            ]
          );
        } else if (entityType === 'post') {
          await db.query(
            `INSERT INTO v3_social_posts (id, author_id, author_name, author_kith_id, community_id, destination_tag, category_tag, title, body, photo_urls, estimated_budget_paise, client_mutation_id)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)
             ON CONFLICT (id) DO NOTHING`,
            [
              entityId,
              payload.authorId || 'usr_v3_darpan',
              payload.authorName || 'Traveler',
              payload.authorKithId || 'KITH-USER',
              payload.communityId || 'comm_goa',
              payload.destinationName || 'Goa',
              payload.categoryTag || 'story',
              payload.title || '',
              payload.caption || '',
              JSON.stringify(payload.photoPaths || []),
              payload.estimatedBudgetPaise || null,
              mutationId,
            ]
          );
        } else if (entityType === 'vote') {
          await db.query(
            `INSERT INTO v3_post_votes (post_id, user_id, vote)
             VALUES ($1, $2, $3)
             ON CONFLICT (post_id, user_id) DO UPDATE SET vote = EXCLUDED.vote, updated_at = NOW()`,
            [entityId, payload.userId || 'usr_v3_darpan', payload.vote || 1]
          );
        } else if (entityType === 'moment') {
          await db.query(
            `INSERT INTO v3_trip_moments (id, author_id, author_name, trip_id, destination_slug, location_spot, caption, photo_path, visibility, client_mutation_id)
             VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
             ON CONFLICT (id) DO NOTHING`,
            [
              entityId,
              payload.authorId || 'usr_v3_darpan',
              payload.authorName || 'Traveler',
              payload.tripId || null,
              payload.destinationSlug || 'goa',
              payload.locationSpot || '',
              payload.caption || '',
              payload.photoPath || 'gradient:0',
              payload.visibility === 'tripOnly' ? 'trip_only' : 'public_community',
              mutationId,
            ]
          );
        }

        results.push({ clientMutationId: mutationId, status: 'synced' });
      }

      res.json({ synced: results });
    } catch (err) {
      res.status(500).json({ error: 'Failed to flush v3 sync batch', detail: err.message });
    }
  });

  // Join shared trip by 6-character invite code
  router.post('/trips/join', async (req, res) => {
    try {
      const code = String(req.body?.inviteCode || '').trim().toUpperCase();
      const userId = String(req.body?.userId || '').trim();
      const displayName = String(req.body?.displayName || 'Traveler').trim();
      if (!code || !userId) {
        return res.status(400).json({ error: 'inviteCode and userId are required' });
      }

      const { rows } = await db.query(
        'SELECT trip_json FROM v3_trips WHERE UPPER(invite_code) = $1 LIMIT 1',
        [code]
      );
      if (rows.length === 0) {
        return res.status(404).json({ error: 'Trip not found for invite code' });
      }

      const trip = typeof rows[0].trip_json === 'string'
        ? JSON.parse(rows[0].trip_json)
        : rows[0].trip_json;

      const members = Array.isArray(trip.members) ? trip.members : [];
      if (!members.some((m) => m.userId === userId)) {
        members.push({
          id: `mbr_${userId}_${Date.now()}`,
          userId,
          displayName,
          role: 'member',
          isClaimed: true,
          isVirtualMember: false,
          joinedAt: new Date().toISOString(),
        });
        trip.members = members;
        trip.updatedAt = new Date().toISOString();
        await db.query(
          'UPDATE v3_trips SET trip_json = $1, updated_at = NOW() WHERE id = $2',
          [JSON.stringify(trip), trip.id]
        );
      }

      const [staysRes, placesRes, expRes, stlRes, diaryRes, momentsRes] = await Promise.all([
        db.query('SELECT * FROM v3_trip_stays WHERE trip_id = $1', [trip.id]),
        db.query('SELECT * FROM v3_trip_places WHERE trip_id = $1', [trip.id]),
        db.query('SELECT expense_json FROM v3_trip_expenses WHERE trip_id = $1', [trip.id]),
        db.query('SELECT settlement_json FROM v3_trip_settlements WHERE trip_id = $1', [trip.id]),
        db.query('SELECT * FROM v3_diary_entries WHERE trip_id = $1', [trip.id]),
        db.query('SELECT * FROM v3_trip_moments WHERE trip_id = $1', [trip.id]),
      ]);

      res.json({
        trip,
        stays: staysRes.rows,
        places: placesRes.rows,
        expenses: expRes.rows.map((r) => r.expense_json),
        settlements: stlRes.rows.map((r) => r.settlement_json),
        diaryEntries: diaryRes.rows,
        moments: momentsRes.rows,
      });
    } catch (err) {
      res.status(500).json({ error: 'Failed to join trip', detail: err.message });
    }
  });

  // Delta pull endpoint for multi-device synchronization without duplicates
  router.get('/sync/delta', async (req, res) => {
    try {
      const sinceIso = req.query.since
        ? new Date(String(req.query.since)).toISOString()
        : new Date(0).toISOString();

      const [tripsRes, staysRes, placesRes, expRes, stlRes, diaryRes, momentsRes, postsRes] =
        await Promise.all([
          db.query('SELECT trip_json FROM v3_trips WHERE updated_at >= $1', [sinceIso]),
          db.query('SELECT * FROM v3_trip_stays WHERE created_at >= $1', [sinceIso]),
          db.query('SELECT * FROM v3_trip_places WHERE created_at >= $1', [sinceIso]),
          db.query('SELECT expense_json FROM v3_trip_expenses WHERE updated_at >= $1', [sinceIso]),
          db.query('SELECT settlement_json FROM v3_trip_settlements WHERE created_at >= $1', [sinceIso]),
          db.query('SELECT * FROM v3_diary_entries WHERE created_at >= $1', [sinceIso]),
          db.query('SELECT * FROM v3_trip_moments WHERE created_at >= $1', [sinceIso]),
          db.query('SELECT * FROM v3_social_posts WHERE created_at >= $1', [sinceIso]),
        ]);

      res.json({
        serverTime: new Date().toISOString(),
        trips: tripsRes.rows.map((r) => r.trip_json),
        stays: staysRes.rows,
        places: placesRes.rows,
        expenses: expRes.rows.map((r) => r.expense_json),
        settlements: stlRes.rows.map((r) => r.settlement_json),
        diaryEntries: diaryRes.rows,
        moments: momentsRes.rows,
        posts: postsRes.rows,
      });
    } catch (err) {
      res.status(500).json({ error: 'Failed to pull v3 delta', detail: err.message });
    }
  });

  return router;
}

module.exports = { createV3SocialRouter, computeRedditHotScore, buildCommunityGuideSummary };
