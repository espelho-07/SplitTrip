import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/v3_social/data/v3_remote_sync_service.dart';
import 'package:kith_app/v3_social/data/v3_social_local_store.dart';
import 'package:kith_app/v3_social/models/v3_models.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';

class _FakeV3SyncTransport implements V3SyncTransport {
  final Set<String> processedMutationIds = {};
  final List<V3OutboxMutation> serverLog = [];
  final Map<String, V3JoinedTripBundle> remoteTripsByCode = {};
  final List<String> uploadedStorageKeys = [];

  @override
  Future<List<String>> pushMutations(List<V3OutboxMutation> mutations) async {
    final acked = <String>[];
    for (final m in mutations) {
      if (!processedMutationIds.contains(m.clientMutationId)) {
        processedMutationIds.add(m.clientMutationId);
        serverLog.add(m);
      }
      // Both newly synced and already_processed are idempotently acknowledged
      acked.add(m.clientMutationId);
    }
    return acked;
  }

  @override
  Future<V3SyncDelta?> pullDelta({DateTime? since}) async => null;

  @override
  Future<V3JoinedTripBundle?> joinTripByCode({
    required String inviteCode,
    required String userId,
    required String displayName,
  }) async {
    return remoteTripsByCode[inviteCode.trim().toUpperCase()];
  }

  @override
  Future<String?> uploadMedia({
    required String localPath,
    required Uint8List bytes,
    required String storageKey,
  }) async {
    uploadedStorageKeys.add(storageKey);
    return 'https://example.supabase.co/storage/v1/object/public/kith-v3-media/$storageKey';
  }
}

void main() {
  group('Kith v3 Offline Outbox, Photo Compression, Media Queue & Join Trip Sync', () {
    test('Offline writes enqueue into v3_mutation_outbox, survive restart, and flush idempotently on reconnect', () async {
      final tempDir = await Directory.systemTemp.createTemp('kith_v3_sync_test_');
      final dbPath = '${tempDir.path}/kith_v3_test.db';
      addTearDown(() async {
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      bool isOnline = false;
      final store = V3SocialLocalStore(dbPathOverride: dbPath);
      final transport = _FakeV3SyncTransport();
      final syncService = V3RemoteSyncService(
        localStore: store,
        transport: transport,
        reachabilityCheck: () async => isOnline,
      );

      final controller = V3SocialController(
        localStore: store,
        syncService: syncService,
        isOnlineProvider: () => isOnline,
        seedDemoData: true,
      );
      await controller.initializeFromCache();

      final trip = controller.trips.first;

      // Perform offline writes across posts, votes, stays, places, and expenses
      final post = controller.publishTravelPost(
        destinationName: 'Goa',
        tag: V3PostTag.hiddenGem,
        title: 'Offline Palolem Cove',
        caption: 'Saved while offline on the coastal road.',
      );
      controller.votePost(post.id, 1);
      controller.addOrUpdateStay(
        TripStayPlan(
          id: 'stay_offline_1',
          tripId: trip.id,
          stayName: 'Anjuna Garden Loft',
          area: 'Anjuna',
          checkInLabel: 'Day 2',
          checkOutLabel: 'Day 4',
        ),
      );
      controller.addPlaceToTrip(
        tripId: trip.id,
        name: 'Vagator Red Cliffs',
      );
      controller.addCustomExpense(
        trip: trip,
        title: 'Offline Ferry & Snacks',
        totalPaise: 60000,
        paidByMemberId: trip.members.first.id,
        splitType: SplitType.equal,
        category: ExpenseCategory.transport,
      );

      // Allow async SQLite enqueueing microtasks to settle
      await Future<void>.delayed(const Duration(milliseconds: 80));

      final pendingBeforeReconnect = await store.loadPendingOutboxMutations();
      expect(pendingBeforeReconnect.length, 5);
      expect(controller.pendingOutboxCount, 5);
      expect(transport.serverLog, isEmpty);

      // Reconnect & flush outbox
      isOnline = true;
      final flushedCount = await controller.syncPendingChanges();
      expect(flushedCount, 5);
      expect(controller.pendingOutboxCount, 0);
      expect(transport.serverLog.length, 5);

      // Re-push same mutation IDs directly to verify server-side idempotency
      await transport.pushMutations(pendingBeforeReconnect);
      expect(transport.serverLog.length, 5);

      await store.close();

      // Re-open fresh store & controller from same SQLite DB -> offline writes persist
      final store2 = V3SocialLocalStore(dbPathOverride: dbPath);
      final controller2 = V3SocialController(
        localStore: store2,
        syncService: V3RemoteSyncService(
          localStore: store2,
          transport: transport,
          reachabilityCheck: () async => true,
        ),
        seedDemoData: false,
      );
      await controller2.initializeFromCache();

      expect(
        controller2.allPosts.any((p) => p.title == 'Offline Palolem Cove'),
        isTrue,
      );
      expect(
        controller2.staysForTrip(trip.id).any((s) => s.stayName == 'Anjuna Garden Loft'),
        isTrue,
      );
      expect(
        controller2.placesForTrip(trip.id).any((pl) => pl.name == 'Vagator Red Cliffs'),
        isTrue,
      );
      expect(
        controller2.expensesForTrip(trip.id).any((e) => e.title == 'Offline Ferry & Snacks'),
        isTrue,
      );

      await store2.close();
    });

    test('Local photo compression resizes >1280px images and media queue replaces local path with remote URL on sync', () async {
      final tempDir = await Directory.systemTemp.createTemp('kith_v3_media_test_');
      final dbPath = '${tempDir.path}/kith_v3_media.db';
      final photoPath = '${tempDir.path}/wide_photo.png';
      addTearDown(() async {
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      // Generate a 1600x900 PNG image to verify compression & 1280px resize
      final wideImg = img.Image(width: 1600, height: 900);
      img.fill(wideImg, color: img.ColorRgb8(13, 148, 136));
      await File(photoPath).writeAsBytes(img.encodePng(wideImg));

      bool isOnline = false;
      final store = V3SocialLocalStore(dbPathOverride: dbPath);
      final transport = _FakeV3SyncTransport();
      final syncService = V3RemoteSyncService(
        localStore: store,
        transport: transport,
        reachabilityCheck: () async => isOnline,
      );

      final compressedBytes = await syncService.compressLocalPhotoBytes(photoPath);
      expect(compressedBytes, isNotNull);
      final decodedCompressed = img.decodeJpg(compressedBytes!);
      expect(decodedCompressed, isNotNull);
      expect(decodedCompressed!.width, 1280);

      final controller = V3SocialController(
        localStore: store,
        syncService: syncService,
        isOnlineProvider: () => isOnline,
        seedDemoData: true,
      );
      await controller.initializeFromCache();

      final post = controller.publishTravelPost(
        destinationName: 'Goa',
        tag: V3PostTag.story,
        title: 'Photo Sync Post',
        caption: 'Attached local wide photo.',
        photoPaths: [photoPath],
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));

      expect((await store.loadPendingMediaUploads()).length, 1);

      // Go online & sync
      isOnline = true;
      await controller.syncPendingChanges();

      expect(transport.uploadedStorageKeys.length, 1);
      expect((await store.loadPendingMediaUploads()).length, 0);
      final updatedPost = controller.allPosts.firstWhere((p) => p.id == post.id);
      expect(updatedPost.photoPaths.first, startsWith('https://example.supabase.co/'));

      await store.close();
    });

    test('Second device joins shared trip via 6-char invite code and receives stays, places & expenses', () async {
      final tempDir = await Directory.systemTemp.createTemp('kith_v3_join_test_');
      final dbPath = '${tempDir.path}/kith_v3_join.db';
      addTearDown(() async {
        try {
          if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final now = DateTime.now();
      final sharedTrip = Trip(
        id: 'trip_ladakh_shared',
        name: 'Ladakh Bike Loop',
        description: 'Leh to Pangong',
        emoji: '🏔️',
        creatorId: 'u_rahul',
        inviteCode: 'LAD888',
        members: [
          TripMember(
            id: 'mbr_rahul',
            userId: 'u_rahul',
            displayName: 'Rahul',
            joinedAt: now,
          ),
          TripMember(
            id: 'mbr_darpan',
            userId: 'usr_v3_darpan',
            displayName: 'Darpan',
            joinedAt: now,
          ),
        ],
        createdAt: now,
        updatedAt: now,
      );

      final transport = _FakeV3SyncTransport();
      transport.remoteTripsByCode['LAD888'] = V3JoinedTripBundle(
        trip: sharedTrip,
        stays: [
          const TripStayPlan(
            id: 'stay_leh_1',
            tripId: 'trip_ladakh_shared',
            stayName: 'Leh Eco Homestay',
            area: 'Changspa Road',
            checkInLabel: 'Day 1',
            checkOutLabel: 'Day 3',
          ),
        ],
        places: [
          const TripPlaceItem(
            id: 'plc_leh_1',
            tripId: 'trip_ladakh_shared',
            name: 'Pangong Lake',
            shortTip: 'Carry windproof layers',
          ),
        ],
        expenses: [
          Expense(
            id: 'exp_leh_1',
            tripId: 'trip_ladakh_shared',
            title: 'Himalayan Bike Rental',
            amountInPaise: 400000,
            category: ExpenseCategory.transport,
            paidById: 'mbr_rahul',
            splits: const [
              ExpenseSplit(memberId: 'mbr_rahul', amountInPaise: 200000),
              ExpenseSplit(memberId: 'mbr_darpan', amountInPaise: 200000),
            ],
            createdAt: now,
            updatedAt: now,
          ),
        ],
      );

      final store = V3SocialLocalStore(dbPathOverride: dbPath);
      final controller = V3SocialController(
        localStore: store,
        syncService: V3RemoteSyncService(
          localStore: store,
          transport: transport,
          reachabilityCheck: () async => true,
        ),
        seedDemoData: true,
      );
      await controller.initializeFromCache();

      final joined = await controller.joinTripByInviteCode('lad888');
      expect(joined, isNotNull);
      expect(joined!.id, 'trip_ladakh_shared');
      expect(controller.staysForTrip('trip_ladakh_shared').length, 1);
      expect(controller.placesForTrip('trip_ladakh_shared').length, 1);
      expect(controller.expensesForTrip('trip_ladakh_shared').length, 1);

      await store.close();
    });
  });
}
