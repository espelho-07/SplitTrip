import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/expense.dart';
import 'package:kith_app/domain/models/expense_split.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/v3_social/data/v3_remote_sync_service.dart';
import 'package:kith_app/v3_social/data/v3_social_local_store.dart';
import 'package:kith_app/v3_social/models/v3_models.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';

class _EndToEndFakeTransport implements V3SyncTransport {
  final Set<String> processedMutationIds = {};
  final List<V3OutboxMutation> serverMutations = [];
  final Map<String, V3JoinedTripBundle> remoteTripsByCode = {};
  final List<String> uploadedStorageKeys = [];
  V3SyncDelta? nextDelta;

  @override
  Future<List<String>> pushMutations(List<V3OutboxMutation> mutations) async {
    final acked = <String>[];
    for (final m in mutations) {
      if (!processedMutationIds.contains(m.clientMutationId)) {
        processedMutationIds.add(m.clientMutationId);
        serverMutations.add(m);
      }
      acked.add(m.clientMutationId);
    }
    return acked;
  }

  @override
  Future<V3SyncDelta?> pullDelta({DateTime? since}) async => nextDelta;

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
  group('Kith v3 End-to-End Persistence, Media Sync, Delta Pull & Trip Join', () {
    test(
      'All 10 offline mutation types queue with SHA-256 IDs and flush idempotently',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('kith_e2e_outbox_');
        final dbPath = '${tempDir.path}/e2e_outbox.db';
        addTearDown(() {
          try {
            if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
          } catch (_) {}
        });

        bool online = false;
        final store = V3SocialLocalStore(dbPathOverride: dbPath);
        final transport = _EndToEndFakeTransport();
        final syncService = V3RemoteSyncService(
          localStore: store,
          transport: transport,
          reachabilityCheck: () async => online,
        );
        final controller = V3SocialController(
          localStore: store,
          syncService: syncService,
          isOnlineProvider: () => online,
          seedDemoData: true,
        );
        await controller.initializeFromCache();

        final trip = controller.trips.first;
        final m1 = trip.members.first;
        final m2 = trip.members.length > 1 ? trip.members[1] : trip.members.first;

        final post = controller.publishTravelPost(
          destinationName: 'Goa',
          tag: V3PostTag.hiddenGem,
          title: 'Chapora Sunset',
          caption: 'Quiet ridge above the fort',
        );
        controller.votePost(post.id, 1);
        controller.dropMoment(
          locationSpot: 'Anjuna Cliff',
          caption: 'Golden hour breeze',
          photoPath: 'gradient:1',
        );
        controller.addDiaryEntry(
          tripId: trip.id,
          title: 'Day 1 Arrival',
          bodyNote: 'Checked in near Vagator',
          visibility: DiaryVisibility.privateOnly,
        );
        controller.addOrUpdateStay(
          TripStayPlan(
            id: 'stay_e2e_1',
            tripId: trip.id,
            stayName: 'Sea Breeze Villa',
            area: 'Vagator',
            checkInLabel: 'Fri 2 PM',
            checkOutLabel: 'Sun 11 AM',
          ),
        );
        controller.addPlaceToTrip(
          tripId: trip.id,
          name: 'Ashwem Beach',
          shortTip: 'Calm morning swim',
        );
        final addedPlace = controller.staysForTrip(trip.id).isNotEmpty
            ? controller.placesForTrip(trip.id).last
            : controller.placesForTrip(trip.id).first;
        controller.togglePlaceVisited(trip.id, addedPlace.id);
        controller.addCustomExpense(
          trip: trip,
          title: 'Scooter Rental',
          totalPaise: 120000,
          paidByMemberId: m1.id,
          splitType: SplitType.equal,
          isPartialPaymentEnabled: true,
          initialPaidPaise: 60000,
        );
        final addedExpense = controller.expensesForTrip(trip.id).first;
        controller.addPartialInstallment(
          tripId: trip.id,
          expenseId: addedExpense.id,
          paidByMemberId: m2.id,
          amountInPaise: 60000,
        );
        controller.recordSettlement(
          trip: trip,
          fromMemberId: m2.id,
          toMemberId: m1.id,
          amountInPaise: 30000,
        );

        await Future<void>.delayed(const Duration(milliseconds: 250));
        final pendingOffline = await store.loadPendingOutboxMutations();
        expect(pendingOffline.length, greaterThanOrEqualTo(10));
        for (final mut in pendingOffline) {
          expect(mut.clientMutationId.length, 64); // SHA-256 hex
        }

        // Still offline -> 0 flushed
        expect(await controller.syncPendingChanges(), 0);

        // Come online -> flush once
        online = true;
        final flushedCount = await controller.syncPendingChanges();
        expect(flushedCount, pendingOffline.length);
        expect(await store.loadPendingOutboxMutations(), isEmpty);
        expect(transport.serverMutations.length, flushedCount);

        // Idempotent replay check: re-enqueuing same clientMutationId does not duplicate server log
        await store.enqueueOutboxMutation(pendingOffline.first);
        await controller.syncPendingChanges();
        expect(transport.serverMutations.length, flushedCount);

        await store.close();
      },
    );

    test(
      'Delta pull merges remote entities without duplication across repeated syncs',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('kith_e2e_delta_');
        final dbPath = '${tempDir.path}/e2e_delta.db';
        addTearDown(() {
          try {
            if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
          } catch (_) {}
        });

        final store = V3SocialLocalStore(dbPathOverride: dbPath);
        final transport = _EndToEndFakeTransport();
        final syncService = V3RemoteSyncService(
          localStore: store,
          transport: transport,
          reachabilityCheck: () async => true,
        );
        final controller = V3SocialController(
          localStore: store,
          syncService: syncService,
          isOnlineProvider: () => true,
          seedDemoData: true,
        );
        await controller.initializeFromCache();

        final now = DateTime.now();
        final remoteTrip = Trip(
          id: 'trip_remote_spiti',
          name: 'Spiti Remote Sync',
          description: 'Spiti • 2 travelers',
          emoji: '⛰️',
          coverGradientIndex: 1,
          currencyCode: 'INR',
          creatorId: 'usr_aanya',
          members: [
            TripMember(
              id: 'mbr_aanya_1',
              userId: 'usr_aanya',
              displayName: 'Aanya',
              joinedAt: now,
            ),
          ],
          lifecycleState: TripLifecycle.active,
          inviteCode: 'SPI404',
          startedAt: now,
          createdAt: now,
          updatedAt: now,
        );
        final remoteMoment = TripMoment(
          id: 'mom_remote_1',
          authorId: 'usr_aanya',
          authorName: 'Aanya',
          tripId: remoteTrip.id,
          destinationSlug: 'spiti-valley',
          locationSpot: 'Key Monastery',
          caption: 'Morning prayer flags',
          photoPath: 'gradient:2',
          createdAt: now,
        );
        final remoteStay = TripStayPlan(
          id: 'stay_remote_1',
          tripId: remoteTrip.id,
          stayName: 'Zostel Spiti',
          area: 'Kaza',
          checkInLabel: 'Mon 1 PM',
          checkOutLabel: 'Wed 10 AM',
        );
        final remotePlace = TripPlaceItem(
          id: 'plc_remote_1',
          tripId: remoteTrip.id,
          name: 'Chicham Bridge',
          shortTip: 'Highest suspension bridge',
        );
        final remoteExpense = Expense(
          id: 'exp_remote_1',
          tripId: remoteTrip.id,
          title: 'Kaza Cafe Lunch',
          amountInPaise: 85000,
          paidById: 'mbr_aanya_1',
          category: ExpenseCategory.food,
          splitType: SplitType.equal,
          splits: [
            ExpenseSplit(
              memberId: 'mbr_aanya_1',
              amountInPaise: 85000,
            ),
          ],
          createdAt: now,
          updatedAt: now,
        );

        transport.nextDelta = V3SyncDelta(
          serverTime: now,
          trips: [remoteTrip],
          stays: [remoteStay],
          places: [remotePlace],
          expenses: [remoteExpense],
          settlements: const [],
          moments: [remoteMoment],
        );

        await controller.syncPendingChanges();
        await controller.syncPendingChanges(); // Pull same delta a second time

        expect(controller.trips.where((t) => t.id == 'trip_remote_spiti').length, 1);
        expect(controller.livePostcards.where((m) => m.id == 'mom_remote_1').length, 1);
        expect(controller.staysForTrip('trip_remote_spiti').length, 1);
        expect(controller.placesForTrip('trip_remote_spiti').length, 1);
        expect(controller.expensesForTrip('trip_remote_spiti').length, 1);

        await store.close();
      },
    );

    test(
      'Photo compression resizes to <=1280px JPEG and replaces local paths across posts, diary, expenses & moments',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('kith_e2e_media_');
        final dbPath = '${tempDir.path}/e2e_media.db';
        final photoFile = File('${tempDir.path}/large_photo.png');
        addTearDown(() {
          try {
            if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
          } catch (_) {}
        });

        final bigImage = img.Image(width: 2400, height: 1600);
        img.fill(bigImage, color: img.ColorRgb8(13, 148, 136));
        await photoFile.writeAsBytes(img.encodePng(bigImage));

        final store = V3SocialLocalStore(dbPathOverride: dbPath);
        final transport = _EndToEndFakeTransport();
        final syncService = V3RemoteSyncService(
          localStore: store,
          transport: transport,
          reachabilityCheck: () async => true,
        );

        final compressed = await syncService.compressLocalPhotoBytes(photoFile.path);
        expect(compressed, isNotNull);
        final decoded = img.decodeJpg(compressed!);
        expect(decoded, isNotNull);
        expect(decoded!.width, lessThanOrEqualTo(1280));

        final controller = V3SocialController(
          localStore: store,
          syncService: syncService,
          isOnlineProvider: () => true,
          seedDemoData: true,
        );
        await controller.initializeFromCache();

        final trip = controller.trips.first;
        final post = controller.publishTravelPost(
          destinationName: 'Goa',
          tag: V3PostTag.food,
          title: 'Beach Shack Thali',
          caption: 'Fresh catch',
          photoPaths: [photoFile.path],
        );
        final moment = controller.dropMoment(
          locationSpot: 'Morjim',
          caption: 'Morning waves',
          photoPath: photoFile.path,
        );
        controller.addCustomExpense(
          trip: trip,
          title: 'Shack Bill',
          totalPaise: 90000,
          paidByMemberId: trip.members.first.id,
          splitType: SplitType.equal,
          receiptPhotoPath: photoFile.path,
        );

        await Future<void>.delayed(const Duration(milliseconds: 500));
        await controller.syncPendingChanges();

        expect(transport.uploadedStorageKeys, isNotEmpty);
        final syncedPost = controller.allPosts.firstWhere((p) => p.id == post.id);
        final syncedMoment = controller.livePostcards.firstWhere((m) => m.id == moment.id);
        final syncedExpense = controller.expensesForTrip(trip.id).first;

        expect(syncedPost.photoPaths.first, contains('kith-v3-media'));
        expect(syncedMoment.photoPath, contains('kith-v3-media'));
        expect(syncedExpense.receiptUrl, contains('kith-v3-media'));

        await store.close();
      },
    );

    test(
      '6-character invite code creation is unique and multi-device join hydrates trip bundle',
      () async {
        final tempDir = await Directory.systemTemp.createTemp('kith_e2e_join_');
        final dbPath = '${tempDir.path}/e2e_join.db';
        addTearDown(() {
          try {
            if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
          } catch (_) {}
        });

        final store = V3SocialLocalStore(dbPathOverride: dbPath);
        final transport = _EndToEndFakeTransport();
        final syncService = V3RemoteSyncService(
          localStore: store,
          transport: transport,
          reachabilityCheck: () async => true,
        );
        final controller = V3SocialController(
          localStore: store,
          syncService: syncService,
          isOnlineProvider: () => true,
          seedDemoData: true,
        );
        await controller.initializeFromCache();

        final t1 = controller.createTrip(
          name: 'Jaipur Weekend',
          destinationTag: 'Jaipur',
          startDate: DateTime(2026, 12, 1),
        );
        final t2 = controller.createTrip(
          name: 'Jaipur Redux',
          destinationTag: 'Jaipur',
          startDate: DateTime(2026, 12, 10),
        );
        expect(t1.inviteCode.length, 6);
        expect(t2.inviteCode.length, 6);
        expect(t1.inviteCode, isNot(equals(t2.inviteCode)));

        final now = DateTime.now();
        final sharedTrip = Trip(
          id: 'trip_shared_999',
          name: 'Ladakh Bike Loop',
          description: 'Leh • 3 travelers',
          emoji: '🏍️',
          coverGradientIndex: 2,
          currencyCode: 'INR',
          creatorId: 'usr_rohan',
          members: [
            TripMember(
              id: 'mbr_rohan_1',
              userId: 'usr_rohan',
              displayName: 'Rohan',
              joinedAt: now,
            ),
          ],
          lifecycleState: TripLifecycle.active,
          inviteCode: 'LEH999',
          startedAt: now,
          createdAt: now,
          updatedAt: now,
        );
        transport.remoteTripsByCode['LEH999'] = V3JoinedTripBundle(
          trip: sharedTrip,
          stays: [
            TripStayPlan(
              id: 'stay_leh_1',
              tripId: sharedTrip.id,
              stayName: 'Leh Heritage House',
              area: 'Changspa',
              checkInLabel: 'Day 1',
              checkOutLabel: 'Day 4',
            ),
          ],
          places: [
            TripPlaceItem(
              id: 'plc_leh_1',
              tripId: sharedTrip.id,
              name: 'Pangong Tso',
              shortTip: 'Pack thermal layers',
            ),
          ],
          expenses: const [],
          settlements: const [],
        );

        final joined = await controller.joinTripByInviteCode('leh999');
        expect(joined, isNotNull);
        expect(joined!.id, 'trip_shared_999');
        expect(controller.staysForTrip('trip_shared_999').length, 1);
        expect(controller.placesForTrip('trip_shared_999').length, 1);

        await store.close();
      },
    );
  });
}
