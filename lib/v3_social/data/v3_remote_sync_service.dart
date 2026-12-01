import 'dart:convert';
import 'dart:io';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/config/app_config.dart';
import '../../core/config/supabase_config.dart';
import '../../domain/models/expense.dart';
import '../../domain/models/trip.dart';
import '../models/v3_models.dart';
import 'v3_social_local_store.dart';

class V3JoinedTripBundle {
  final Trip trip;
  final List<TripStayPlan> stays;
  final List<TripPlaceItem> places;
  final List<Expense> expenses;
  final List<Map<String, dynamic>> settlements;
  final List<DiaryEntry> diaryEntries;

  const V3JoinedTripBundle({
    required this.trip,
    this.stays = const [],
    this.places = const [],
    this.expenses = const [],
    this.settlements = const [],
    this.diaryEntries = const [],
  });
}

class V3SyncDelta {
  final DateTime serverTime;
  final List<Trip> trips;
  final List<TripStayPlan> stays;
  final List<TripPlaceItem> places;
  final List<Expense> expenses;
  final List<Map<String, dynamic>> settlements;
  final List<TripMoment> moments;

  const V3SyncDelta({
    required this.serverTime,
    this.trips = const [],
    this.stays = const [],
    this.places = const [],
    this.expenses = const [],
    this.settlements = const [],
    this.moments = const [],
  });
}

abstract class V3SyncTransport {
  Future<List<String>> pushMutations(List<V3OutboxMutation> mutations);
  Future<V3SyncDelta?> pullDelta({DateTime? since}) async => null;
  Future<V3JoinedTripBundle?> joinTripByCode({
    required String inviteCode,
    required String userId,
    required String displayName,
  });
  Future<String?> uploadMedia({
    required String localPath,
    required Uint8List bytes,
    required String storageKey,
  });
}

class HttpSupabaseV3Transport implements V3SyncTransport {
  final http.Client _client;
  final String _baseUrl;

  HttpSupabaseV3Transport({http.Client? client, String? baseUrl})
      : _client = client ?? http.Client(),
        _baseUrl = baseUrl ?? AppConfig.baseUrl;

  @override
  Future<List<String>> pushMutations(List<V3OutboxMutation> mutations) async {
    if (mutations.isEmpty) return const [];
    final uri = Uri.parse('$_baseUrl/v3/social/sync');
    final resp = await _client
        .post(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'mutations': [
              for (final m in mutations)
                {
                  'clientMutationId': m.clientMutationId,
                  'entityType': m.entityType,
                  'entityId': m.entityId,
                  'payload': m.payload,
                },
            ],
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException('Sync failed with status ${resp.statusCode}');
    }
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final synced = decoded['synced'] as List<dynamic>? ?? const [];
    return [
      for (final item in synced)
        if (item is Map<String, dynamic> &&
            (item['status'] == 'synced' || item['status'] == 'already_processed') &&
            item['clientMutationId'] is String)
          item['clientMutationId'] as String,
    ];
  }

  @override
  Future<V3SyncDelta?> pullDelta({DateTime? since}) async {
    final query = since != null ? '?since=${Uri.encodeComponent(since.toIso8601String())}' : '';
    final uri = Uri.parse('$_baseUrl/v3/social/sync/delta$query');
    final resp = await _client.get(uri).timeout(const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 300) return null;

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final serverTime = DateTime.tryParse(data['serverTime'] as String? ?? '') ?? DateTime.now();

    final trips = (data['trips'] as List<dynamic>? ?? const [])
        .map((t) => Trip.fromJson(t as Map<String, dynamic>))
        .toList();
    final stays = (data['stays'] as List<dynamic>? ?? const [])
        .map((s) {
          final m = s as Map<String, dynamic>;
          return TripStayPlan(
            id: m['id'] as String,
            tripId: m['trip_id'] as String? ?? '',
            stayName: m['stay_name'] as String? ?? '',
            area: m['area'] as String? ?? '',
            checkInLabel: m['check_in_label'] as String? ?? '',
            checkOutLabel: m['check_out_label'] as String? ?? '',
            bookingNote: m['booking_note'] as String? ?? '',
          );
        })
        .toList();
    final places = (data['places'] as List<dynamic>? ?? const [])
        .map((pl) {
          final m = pl as Map<String, dynamic>;
          return TripPlaceItem(
            id: m['id'] as String,
            tripId: m['trip_id'] as String? ?? '',
            name: m['name'] as String? ?? '',
            shortTip: m['short_tip'] as String? ?? '',
            isVisited: m['is_visited'] as bool? ?? false,
            sourceCommunitySlug: m['source_community_slug'] as String?,
          );
        })
        .toList();
    final expenses = (data['expenses'] as List<dynamic>? ?? const [])
        .map((e) => Expense.fromJson(e as Map<String, dynamic>))
        .toList();
    final settlements = (data['settlements'] as List<dynamic>? ?? const [])
        .map((s) => Map<String, dynamic>.from(s as Map))
        .toList();

    return V3SyncDelta(
      serverTime: serverTime,
      trips: trips,
      stays: stays,
      places: places,
      expenses: expenses,
      settlements: settlements,
    );
  }

  @override
  Future<V3JoinedTripBundle?> joinTripByCode({
    required String inviteCode,
    required String userId,
    required String displayName,
  }) async {
    final uri = Uri.parse('$_baseUrl/v3/social/trips/join');
    final resp = await _client
        .post(
          uri,
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({
            'inviteCode': inviteCode.trim().toUpperCase(),
            'userId': userId,
            'displayName': displayName,
          }),
        )
        .timeout(const Duration(seconds: 15));

    if (resp.statusCode == 404) return null;
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException('Join failed with status ${resp.statusCode}');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final trip = Trip.fromJson(data['trip'] as Map<String, dynamic>);

    final stays = (data['stays'] as List<dynamic>? ?? const [])
        .map((s) {
          final m = s as Map<String, dynamic>;
          return TripStayPlan(
            id: m['id'] as String,
            tripId: m['trip_id'] as String? ?? trip.id,
            stayName: m['stay_name'] as String? ?? '',
            area: m['area'] as String? ?? '',
            checkInLabel: m['check_in_label'] as String? ?? '',
            checkOutLabel: m['check_out_label'] as String? ?? '',
            bookingNote: m['booking_note'] as String? ?? '',
          );
        })
        .toList();

    final places = (data['places'] as List<dynamic>? ?? const [])
        .map((pl) {
          final m = pl as Map<String, dynamic>;
          return TripPlaceItem(
            id: m['id'] as String,
            tripId: m['trip_id'] as String? ?? trip.id,
            name: m['name'] as String? ?? '',
            shortTip: m['short_tip'] as String? ?? '',
            isVisited: m['is_visited'] as bool? ?? false,
            sourceCommunitySlug: m['source_community_slug'] as String?,
          );
        })
        .toList();

    final expenses = (data['expenses'] as List<dynamic>? ?? const [])
        .map((e) => Expense.fromJson(e as Map<String, dynamic>))
        .toList();

    final settlements = (data['settlements'] as List<dynamic>? ?? const [])
        .map((s) => Map<String, dynamic>.from(s as Map))
        .toList();

    return V3JoinedTripBundle(
      trip: trip,
      stays: stays,
      places: places,
      expenses: expenses,
      settlements: settlements,
    );
  }

  @override
  Future<String?> uploadMedia({
    required String localPath,
    required Uint8List bytes,
    required String storageKey,
  }) async {
    if (!SupabaseConfig.isConfigured) return null;
    try {
      final bucket = Supabase.instance.client.storage.from('kith-v3-media');
      await bucket.uploadBinary(
        storageKey,
        bytes,
        fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: true),
      );
      return bucket.getPublicUrl(storageKey);
    } catch (_) {
      return null;
    }
  }
}

/// Offline-first sync & media compression coordinator for Kith v3.
class V3RemoteSyncService {
  static const String mediaBucket = 'kith-v3-media';
  final V3SocialLocalStore localStore;
  final V3SyncTransport transport;
  final Future<bool> Function()? reachabilityCheck;

  V3RemoteSyncService({
    required this.localStore,
    V3SyncTransport? transport,
    this.reachabilityCheck,
  }) : transport = transport ?? HttpSupabaseV3Transport();

  static String computeClientMutationId({
    required String entityType,
    required String entityId,
    required int timestampMs,
    String salt = '',
  }) {
    final raw = '$entityType|$entityId|$timestampMs|$salt';
    return sha256.convert(utf8.encode(raw)).toString();
  }

  /// Checks network reachability via fast DNS/Supabase lookup (never marking
  /// offline due to Render backend cold starts).
  Future<bool> hasInternetReachability() async {
    if (reachabilityCheck != null) return reachabilityCheck!();
    if (kIsWeb) return true;
    try {
      final conn = await Connectivity().checkConnectivity();
      if (conn.contains(ConnectivityResult.none) && conn.length == 1) {
        return false;
      }
      final host = Uri.tryParse(SupabaseConfig.url)?.host;
      final lookupHost = (host != null && host.isNotEmpty) ? host : '1.1.1.1';
      final result = await InternetAddress.lookup(lookupHost)
          .timeout(const Duration(seconds: 2));
      return result.isNotEmpty && result.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// Compresses a local image to max width 1280px at ~80% JPEG quality.
  Future<Uint8List?> compressLocalPhotoBytes(String sourcePath) async {
    if (kIsWeb || sourcePath.trim().isEmpty) return null;
    try {
      final file = File(sourcePath);
      if (!await file.exists()) return null;
      final rawBytes = await file.readAsBytes();
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return rawBytes;

      final resized = decoded.width > 1280
          ? img.copyResize(decoded, width: 1280)
          : decoded;
      final compressed = Uint8List.fromList(img.encodeJpg(resized, quality: 80));

      // Persist lightweight compressed copy alongside original when writable
      try {
        final ext = p.extension(sourcePath).toLowerCase();
        if (ext != '.jpg' && ext != '.jpeg') {
          final compressedPath = '${p.withoutExtension(sourcePath)}_v3.jpg';
          await File(compressedPath).writeAsBytes(compressed);
        } else if (compressed.length < rawBytes.length) {
          await file.writeAsBytes(compressed);
        }
      } catch (_) {}

      return compressed;
    } catch (_) {
      return null;
    }
  }

  /// Flushes all pending mutations in `v3_mutation_outbox` idempotently.
  Future<int> flushOutbox() async {
    final pending = await localStore.loadPendingOutboxMutations();
    if (pending.isEmpty) return 0;
    if (!await hasInternetReachability()) return 0;

    try {
      final ackedIds = await transport.pushMutations(pending);
      for (final id in ackedIds) {
        await localStore.markOutboxSynced(id);
      }
      return ackedIds.length;
    } catch (_) {
      for (final m in pending) {
        await localStore.incrementOutboxRetry(m.clientMutationId);
      }
      return 0;
    }
  }

  /// Compresses and uploads pending local media files to `kith-v3-media`,
  /// returning a map of `localPath -> remoteUrl` for live UI/DB replacement.
  Future<Map<String, String>> flushMediaUploads() async {
    final pending = await localStore.loadPendingMediaUploads();
    if (pending.isEmpty) return const {};
    if (!await hasInternetReachability()) return const {};

    final replaced = <String, String>{};
    for (final task in pending) {
      final bytes = await compressLocalPhotoBytes(task.localPath);
      if (bytes == null) continue;
      final key = '${task.entityType}/${task.entityId}/${task.id}.jpg';
      final remoteUrl = await transport.uploadMedia(
        localPath: task.localPath,
        bytes: bytes,
        storageKey: key,
      );
      if (remoteUrl != null && remoteUrl.isNotEmpty) {
        await localStore.markMediaUploaded(task.id, remoteUrl);
        replaced[task.localPath] = remoteUrl;
      }
    }
    return replaced;
  }

  Future<V3SyncDelta?> pullRemoteDeltas({DateTime? since}) async {
    if (!await hasInternetReachability()) return null;
    try {
      return await transport.pullDelta(since: since);
    } catch (_) {
      return null;
    }
  }

  Future<V3JoinedTripBundle?> joinTripByInviteCode({
    required String inviteCode,
    required String userId,
    required String displayName,
  }) async {
    if (!await hasInternetReachability()) return null;
    return transport.joinTripByCode(
      inviteCode: inviteCode,
      userId: userId,
      displayName: displayName,
    );
  }
}
