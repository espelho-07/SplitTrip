import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/trip.dart';
import '../models/v3_models.dart';

/// Isolated SQLite offline cache & outbox for Kith v3 (`kith_v3_social.db`),
/// storing communities, posts, votes, diary entries, friendships, trips,
/// stays, places, expenses, settlements, `v3_mutation_outbox`, and
/// `v3_media_upload_queue`.
class V3SocialLocalStore {
  static const String _dbName = 'kith_v3_social.db';
  final String? dbPathOverride;
  Database? _db;
  bool _initialized = false;

  V3SocialLocalStore({this.dbPathOverride});

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    try {
      final dbPath = dbPathOverride ??
          p.join((await getApplicationDocumentsDirectory()).path, _dbName);
      final db = sqlite3.open(dbPath);
      db.execute('PRAGMA journal_mode = WAL;');
      _ensureTables(db);
      _db = db;
    } catch (_) {
      _db = null;
    }
  }

  Future<void> close() async {
    _db?.close();
    _db = null;
    _initialized = false;
  }

  void _ensureTables(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_communities (
        id TEXT PRIMARY KEY,
        slug TEXT UNIQUE NOT NULL,
        name TEXT NOT NULL,
        region TEXT NOT NULL,
        tagline TEXT NOT NULL,
        cover_gradient_index INTEGER NOT NULL DEFAULT 0,
        member_count INTEGER NOT NULL DEFAULT 0,
        is_joined INTEGER NOT NULL DEFAULT 0
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_travel_posts (
        id TEXT PRIMARY KEY,
        author_id TEXT NOT NULL,
        author_name TEXT NOT NULL,
        author_kith_id TEXT NOT NULL,
        destination_slug TEXT NOT NULL,
        destination_name TEXT NOT NULL,
        title TEXT NOT NULL,
        caption TEXT NOT NULL,
        photo_paths_json TEXT NOT NULL DEFAULT '[]',
        category_tag TEXT NOT NULL,
        upvotes INTEGER NOT NULL DEFAULT 1,
        downvotes INTEGER NOT NULL DEFAULT 0,
        is_saved INTEGER NOT NULL DEFAULT 0,
        estimated_budget_paise INTEGER,
        created_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_post_votes (
        post_id TEXT PRIMARY KEY,
        vote INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_diary_entries (
        id TEXT PRIMARY KEY,
        trip_id TEXT NOT NULL,
        author_id TEXT NOT NULL,
        author_name TEXT NOT NULL,
        day_number INTEGER NOT NULL,
        entry_date INTEGER NOT NULL,
        title TEXT NOT NULL,
        body_note TEXT NOT NULL,
        location_name TEXT,
        photo_paths_json TEXT NOT NULL DEFAULT '[]',
        visibility TEXT NOT NULL,
        linked_post_id TEXT,
        is_queued_offline INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_friendships (
        user_id TEXT PRIMARY KEY,
        kith_id TEXT NOT NULL,
        display_name TEXT NOT NULL,
        avatar_url TEXT,
        status TEXT NOT NULL,
        shared_trips_count INTEGER NOT NULL DEFAULT 0
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_trips (
        id TEXT PRIMARY KEY,
        invite_code TEXT UNIQUE NOT NULL,
        trip_json TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_trip_stays (
        id TEXT PRIMARY KEY,
        trip_id TEXT NOT NULL,
        stay_name TEXT NOT NULL,
        area TEXT NOT NULL,
        check_in_label TEXT NOT NULL,
        check_out_label TEXT NOT NULL,
        booking_note TEXT NOT NULL DEFAULT '',
        created_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_trip_places (
        id TEXT PRIMARY KEY,
        trip_id TEXT NOT NULL,
        name TEXT NOT NULL,
        short_tip TEXT NOT NULL DEFAULT '',
        is_visited INTEGER NOT NULL DEFAULT 0,
        source_community_slug TEXT,
        created_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_trip_expenses (
        id TEXT PRIMARY KEY,
        trip_id TEXT NOT NULL,
        expense_json TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_trip_settlements (
        id TEXT PRIMARY KEY,
        trip_id TEXT NOT NULL,
        settlement_json TEXT NOT NULL,
        created_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_mutation_outbox (
        client_mutation_id TEXT PRIMARY KEY,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        payload_json TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'pending',
        retry_count INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_media_upload_queue (
        id TEXT PRIMARY KEY,
        local_path TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT NOT NULL,
        remote_url TEXT,
        status TEXT NOT NULL DEFAULT 'pending',
        created_at INTEGER NOT NULL
      );
    ''');
    db.execute('''
      CREATE TABLE IF NOT EXISTS v3_trip_moments (
        id TEXT PRIMARY KEY,
        author_id TEXT NOT NULL,
        author_name TEXT NOT NULL,
        trip_id TEXT,
        destination_slug TEXT NOT NULL,
        location_spot TEXT NOT NULL,
        caption TEXT NOT NULL,
        photo_path TEXT NOT NULL,
        visibility TEXT NOT NULL,
        is_viewed INTEGER NOT NULL DEFAULT 0,
        created_at INTEGER NOT NULL
      );
    ''');
  }

  Future<void> saveCommunities(List<DestinationCommunity> communities) async {
    final db = _db;
    if (db == null) return;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO v3_communities (
        id, slug, name, region, tagline, cover_gradient_index, member_count, is_joined
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    try {
      for (final c in communities) {
        stmt.execute([
          c.id,
          c.slug,
          c.name,
          c.region,
          c.tagline,
          c.coverGradientIndex,
          c.memberCount,
          c.isJoined ? 1 : 0,
        ]);
      }
    } finally {
      stmt.close();
    }
  }

  Future<void> savePosts(List<TravelPost> posts) async {
    final db = _db;
    if (db == null) return;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO v3_travel_posts (
        id, author_id, author_name, author_kith_id, destination_slug,
        destination_name, title, caption, photo_paths_json, category_tag,
        upvotes, downvotes, is_saved, estimated_budget_paise, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    try {
      for (final post in posts) {
        stmt.execute([
          post.id,
          post.authorId,
          post.authorName,
          post.authorKithId,
          post.destinationSlug,
          post.destinationName,
          post.title,
          post.caption,
          jsonEncode(post.photoPaths),
          post.categoryTag.name,
          post.upvotes,
          post.downvotes,
          post.isSaved ? 1 : 0,
          post.estimatedBudgetPaise,
          post.createdAt.millisecondsSinceEpoch,
        ]);
      }
    } finally {
      stmt.close();
    }
  }

  Future<void> saveVote(String postId, int vote) async {
    final db = _db;
    if (db == null) return;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO v3_post_votes (post_id, vote, updated_at)
      VALUES (?, ?, ?)
    ''');
    try {
      stmt.execute([postId, vote, DateTime.now().millisecondsSinceEpoch]);
    } finally {
      stmt.close();
    }
  }

  Future<List<DestinationCommunity>> loadCommunities() async {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select(
      'SELECT * FROM v3_communities ORDER BY member_count DESC',
    );
    return rows
        .map((r) => DestinationCommunity(
              id: r['id'] as String,
              slug: r['slug'] as String,
              name: r['name'] as String,
              region: r['region'] as String? ?? 'India',
              tagline: r['tagline'] as String? ?? '',
              coverGradientIndex: (r['cover_gradient_index'] as int?) ?? 0,
              memberCount: (r['member_count'] as int?) ?? 0,
              isJoined: ((r['is_joined'] as int?) ?? 0) == 1,
            ))
        .toList();
  }

  Future<List<TravelPost>> loadPosts() async {
    final db = _db;
    if (db == null) return const [];
    final voteRows = db.select('SELECT post_id, vote FROM v3_post_votes');
    final votes = <String, int>{
      for (final vr in voteRows) vr['post_id'] as String: vr['vote'] as int,
    };

    final rows = db.select(
      'SELECT * FROM v3_travel_posts ORDER BY created_at DESC',
    );
    return rows.map((r) {
      final rawPhotos = r['photo_paths_json'] as String? ?? '[]';
      final decoded = (jsonDecode(rawPhotos) as List<dynamic>)
          .map((e) => e.toString())
          .toList();
      final id = r['id'] as String;
      return TravelPost(
        id: id,
        authorId: r['author_id'] as String,
        authorName: r['author_name'] as String,
        authorKithId: r['author_kith_id'] as String,
        destinationSlug: r['destination_slug'] as String,
        destinationName: r['destination_name'] as String,
        title: r['title'] as String,
        caption: r['caption'] as String,
        photoPaths: decoded,
        categoryTag: V3PostTag.fromString(r['category_tag'] as String?),
        upvotes: (r['upvotes'] as int?) ?? 1,
        downvotes: (r['downvotes'] as int?) ?? 0,
        userVote: votes[id] ?? 0,
        isSaved: ((r['is_saved'] as int?) ?? 0) == 1,
        estimatedBudgetPaise: r['estimated_budget_paise'] as int?,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
      );
    }).toList();
  }

  Future<void> saveDiaryEntries(List<DiaryEntry> entries) async {
    final db = _db;
    if (db == null) return;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO v3_diary_entries (
        id, trip_id, author_id, author_name, day_number, entry_date,
        title, body_note, location_name, photo_paths_json, visibility,
        linked_post_id, is_queued_offline, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    try {
      for (final e in entries) {
        stmt.execute([
          e.id,
          e.tripId,
          e.authorId,
          e.authorName,
          e.dayNumber,
          e.entryDate.millisecondsSinceEpoch,
          e.title,
          e.bodyNote,
          e.locationName,
          jsonEncode(e.photoPaths),
          e.visibility.name,
          e.linkedPostId,
          e.isQueuedOffline ? 1 : 0,
          e.createdAt.millisecondsSinceEpoch,
        ]);
      }
    } finally {
      stmt.close();
    }
  }

  Future<List<DiaryEntry>> loadDiaryEntries() async {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select(
      'SELECT * FROM v3_diary_entries ORDER BY day_number ASC, created_at ASC',
    );
    return rows.map((r) {
      final rawPhotos = r['photo_paths_json'] as String? ?? '[]';
      final decoded = (jsonDecode(rawPhotos) as List<dynamic>)
          .map((e) => e.toString())
          .toList();
      return DiaryEntry(
        id: r['id'] as String,
        tripId: r['trip_id'] as String,
        authorId: r['author_id'] as String,
        authorName: r['author_name'] as String? ?? 'Darpan',
        dayNumber: (r['day_number'] as int?) ?? 1,
        entryDate: DateTime.fromMillisecondsSinceEpoch(r['entry_date'] as int),
        title: r['title'] as String,
        bodyNote: r['body_note'] as String? ?? '',
        locationName: r['location_name'] as String?,
        photoPaths: decoded,
        visibility: DiaryVisibility.fromString(r['visibility'] as String?),
        linkedPostId: r['linked_post_id'] as String?,
        isQueuedOffline: ((r['is_queued_offline'] as int?) ?? 0) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
      );
    }).toList();
  }

  Future<void> saveFriends(List<TravelerFriend> friends) async {
    final db = _db;
    if (db == null) return;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO v3_friendships (
        user_id, kith_id, display_name, avatar_url, status, shared_trips_count
      ) VALUES (?, ?, ?, ?, ?, ?)
    ''');
    try {
      for (final f in friends) {
        stmt.execute([
          f.userId,
          f.kithId,
          f.displayName,
          f.avatarUrl,
          f.status.name,
          f.sharedTripsCount,
        ]);
      }
    } finally {
      stmt.close();
    }
  }

  Future<List<TravelerFriend>> loadFriends() async {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select('SELECT * FROM v3_friendships ORDER BY display_name ASC');
    return rows
        .map((r) => TravelerFriend(
              userId: r['user_id'] as String,
              kithId: r['kith_id'] as String,
              displayName: r['display_name'] as String,
              avatarUrl: r['avatar_url'] as String?,
              status: TravelerFriendStatus.fromString(r['status'] as String?),
              sharedTripsCount: (r['shared_trips_count'] as int?) ?? 0,
            ))
        .toList();
  }

  Future<void> saveTrips(List<Trip> trips) async {
    final db = _db;
    if (db == null) return;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO v3_trips (id, invite_code, trip_json, updated_at)
      VALUES (?, ?, ?, ?)
    ''');
    try {
      for (final t in trips) {
        stmt.execute([
          t.id,
          t.inviteCode,
          jsonEncode(t.toJson()),
          t.updatedAt.millisecondsSinceEpoch,
        ]);
      }
    } finally {
      stmt.close();
    }
  }

  Future<List<Trip>> loadTrips() async {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select('SELECT trip_json FROM v3_trips ORDER BY updated_at DESC');
    return rows
        .map((r) => Trip.fromJson(jsonDecode(r['trip_json'] as String) as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveStays(List<TripStayPlan> stays) async {
    final db = _db;
    if (db == null) return;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO v3_trip_stays (
        id, trip_id, stay_name, area, check_in_label, check_out_label, booking_note, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    try {
      for (final s in stays) {
        stmt.execute([
          s.id,
          s.tripId,
          s.stayName,
          s.area,
          s.checkInLabel,
          s.checkOutLabel,
          s.bookingNote,
          DateTime.now().millisecondsSinceEpoch,
        ]);
      }
    } finally {
      stmt.close();
    }
  }

  Future<List<TripStayPlan>> loadStays() async {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select('SELECT * FROM v3_trip_stays ORDER BY created_at DESC');
    return rows
        .map((r) => TripStayPlan(
              id: r['id'] as String,
              tripId: r['trip_id'] as String,
              stayName: r['stay_name'] as String,
              area: r['area'] as String,
              checkInLabel: r['check_in_label'] as String,
              checkOutLabel: r['check_out_label'] as String,
              bookingNote: r['booking_note'] as String? ?? '',
            ))
        .toList();
  }

  Future<void> savePlaces(List<TripPlaceItem> places) async {
    final db = _db;
    if (db == null) return;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO v3_trip_places (
        id, trip_id, name, short_tip, is_visited, source_community_slug, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?)
    ''');
    try {
      for (final pItem in places) {
        stmt.execute([
          pItem.id,
          pItem.tripId,
          pItem.name,
          pItem.shortTip,
          pItem.isVisited ? 1 : 0,
          pItem.sourceCommunitySlug,
          DateTime.now().millisecondsSinceEpoch,
        ]);
      }
    } finally {
      stmt.close();
    }
  }

  Future<List<TripPlaceItem>> loadPlaces() async {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select('SELECT * FROM v3_trip_places ORDER BY created_at ASC');
    return rows
        .map((r) => TripPlaceItem(
              id: r['id'] as String,
              tripId: r['trip_id'] as String,
              name: r['name'] as String,
              shortTip: r['short_tip'] as String? ?? '',
              isVisited: ((r['is_visited'] as int?) ?? 0) == 1,
              sourceCommunitySlug: r['source_community_slug'] as String?,
            ))
        .toList();
  }

  Future<void> saveExpenses(List<Expense> expenses) async {
    final db = _db;
    if (db == null) return;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO v3_trip_expenses (id, trip_id, expense_json, updated_at)
      VALUES (?, ?, ?, ?)
    ''');
    try {
      for (final e in expenses) {
        stmt.execute([
          e.id,
          e.tripId,
          jsonEncode(e.toJson()),
          e.updatedAt.millisecondsSinceEpoch,
        ]);
      }
    } finally {
      stmt.close();
    }
  }

  Future<List<Expense>> loadExpenses() async {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select('SELECT expense_json FROM v3_trip_expenses ORDER BY updated_at DESC');
    return rows
        .map((r) => Expense.fromJson(jsonDecode(r['expense_json'] as String) as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveSettlement(String tripId, Map<String, dynamic> settlement) async {
    final db = _db;
    if (db == null) return;
    final id = settlement['id'] as String? ?? 'stl_${DateTime.now().microsecondsSinceEpoch}';
    db.execute(
      'INSERT OR REPLACE INTO v3_trip_settlements (id, trip_id, settlement_json, created_at) VALUES (?, ?, ?, ?)',
      [id, tripId, jsonEncode(settlement), DateTime.now().millisecondsSinceEpoch],
    );
  }

  Future<Map<String, List<Map<String, dynamic>>>> loadSettlements() async {
    final db = _db;
    if (db == null) return const {};
    final rows = db.select('SELECT trip_id, settlement_json FROM v3_trip_settlements ORDER BY created_at ASC');
    final result = <String, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      final tripId = r['trip_id'] as String;
      final decoded = jsonDecode(r['settlement_json'] as String) as Map<String, dynamic>;
      result.putIfAbsent(tripId, () => []).add(decoded);
    }
    return result;
  }

  Future<void> enqueueOutboxMutation(V3OutboxMutation mutation) async {
    final db = _db;
    if (db == null) return;
    db.execute(
      '''
      INSERT OR IGNORE INTO v3_mutation_outbox (
        client_mutation_id, entity_type, entity_id, payload_json, status, retry_count, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        mutation.clientMutationId,
        mutation.entityType,
        mutation.entityId,
        jsonEncode(mutation.payload),
        mutation.status,
        mutation.retryCount,
        mutation.createdAt.millisecondsSinceEpoch,
      ],
    );
  }

  Future<List<V3OutboxMutation>> loadPendingOutboxMutations() async {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select(
      "SELECT * FROM v3_mutation_outbox WHERE status = 'pending' ORDER BY created_at ASC",
    );
    return rows
        .map((r) => V3OutboxMutation(
              clientMutationId: r['client_mutation_id'] as String,
              entityType: r['entity_type'] as String,
              entityId: r['entity_id'] as String,
              payload: jsonDecode(r['payload_json'] as String) as Map<String, dynamic>,
              status: r['status'] as String,
              retryCount: (r['retry_count'] as int?) ?? 0,
              createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
            ))
        .toList();
  }

  Future<void> markOutboxSynced(String clientMutationId) async {
    final db = _db;
    if (db == null) return;
    db.execute(
      "UPDATE v3_mutation_outbox SET status = 'synced' WHERE client_mutation_id = ?",
      [clientMutationId],
    );
  }

  Future<void> incrementOutboxRetry(String clientMutationId) async {
    final db = _db;
    if (db == null) return;
    db.execute(
      'UPDATE v3_mutation_outbox SET retry_count = retry_count + 1 WHERE client_mutation_id = ?',
      [clientMutationId],
    );
  }

  Future<void> enqueueMediaUpload(V3MediaUploadTask task) async {
    final db = _db;
    if (db == null) return;
    db.execute(
      '''
      INSERT OR IGNORE INTO v3_media_upload_queue (
        id, local_path, entity_type, entity_id, remote_url, status, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?)
      ''',
      [
        task.id,
        task.localPath,
        task.entityType,
        task.entityId,
        task.remoteUrl,
        task.status,
        task.createdAt.millisecondsSinceEpoch,
      ],
    );
  }

  Future<List<V3MediaUploadTask>> loadPendingMediaUploads() async {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select(
      "SELECT * FROM v3_media_upload_queue WHERE status = 'pending' ORDER BY created_at ASC",
    );
    return rows
        .map((r) => V3MediaUploadTask(
              id: r['id'] as String,
              localPath: r['local_path'] as String,
              entityType: r['entity_type'] as String,
              entityId: r['entity_id'] as String,
              remoteUrl: r['remote_url'] as String?,
              status: r['status'] as String,
              createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
            ))
        .toList();
  }

  Future<void> markMediaUploaded(String id, String remoteUrl) async {
    final db = _db;
    if (db == null) return;
    db.execute(
      "UPDATE v3_media_upload_queue SET status = 'uploaded', remote_url = ? WHERE id = ?",
      [remoteUrl, id],
    );
  }

  Future<void> saveMoments(List<TripMoment> moments) async {
    final db = _db;
    if (db == null) return;
    final stmt = db.prepare('''
      INSERT OR REPLACE INTO v3_trip_moments (
        id, author_id, author_name, trip_id, destination_slug,
        location_spot, caption, photo_path, visibility, is_viewed, created_at
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''');
    try {
      for (final m in moments) {
        stmt.execute([
          m.id,
          m.authorId,
          m.authorName,
          m.tripId,
          m.destinationSlug,
          m.locationSpot,
          m.caption,
          m.photoPath,
          m.visibility.name,
          m.isViewed ? 1 : 0,
          m.createdAt.millisecondsSinceEpoch,
        ]);
      }
    } finally {
      stmt.close();
    }
  }

  Future<List<TripMoment>> loadMoments() async {
    final db = _db;
    if (db == null) return const [];
    final rows = db.select(
      'SELECT * FROM v3_trip_moments ORDER BY created_at DESC',
    );
    return rows
        .map((r) => TripMoment(
              id: r['id'] as String,
              authorId: r['author_id'] as String,
              authorName: r['author_name'] as String,
              tripId: r['trip_id'] as String?,
              destinationSlug: r['destination_slug'] as String,
              locationSpot: r['location_spot'] as String,
              caption: r['caption'] as String,
              photoPath: r['photo_path'] as String,
              visibility: MomentVisibility.fromString(r['visibility'] as String?),
              isViewed: ((r['is_viewed'] as int?) ?? 0) == 1,
              createdAt: DateTime.fromMillisecondsSinceEpoch(r['created_at'] as int),
            ))
        .toList();
  }
}
