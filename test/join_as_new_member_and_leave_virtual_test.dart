import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kith_app/core/events/app_event_bus.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_database_service.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Join as New Member vs Claim Virtual & Leave Trip Virtual Conversion', () {
    test('1. Trip.mergeWithDetailed preserves separate real Darpan and virtual Darpan (never auto-merges by name)', () {
      final now = DateTime(2026, 12, 13, 17, 0);
      final localTrip = Trip(
        id: 'trip_dup_name',
        name: 'Squad',
        creatorId: 'u_host',
        inviteCode: 'SQUAD1',
        createdAt: now,
        updatedAt: now,
        members: [
          TripMember(id: 'm_host', userId: 'u_host', displayName: 'Host', role: 'creator', joinedAt: now),
          TripMember(
            id: 'm_v_darpan',
            userId: 'unclaimed_1',
            displayName: 'Darpan',
            role: 'member',
            status: 'unclaimed',
            isClaimed: false,
            isVirtualMember: true,
            joinedAt: now,
          ),
        ],
      );

      final serverTrip = localTrip.copyWith(
        members: [
          ...localTrip.members,
          TripMember(
            id: 'm_real_darpan',
            userId: 'u_darpan',
            displayName: 'Darpan',
            role: 'member',
            status: 'claimed',
            isClaimed: true,
            isVirtualMember: false,
            joinedAt: now,
          ),
        ],
      );

      final merged = localTrip.mergeWithDetailed(serverTrip).mergedTrip;
      expect(merged.members.length, 3);
      expect(merged.members.where((m) => m.displayName == 'Darpan').length, 2);

      // Even after the new Darpan converts to VIRTUAL, both remain separate rows!
      final afterLeave = serverTrip.copyWith(
        members: serverTrip.members.map((m) {
          if (m.id == 'm_real_darpan') {
            return m.copyWith(
              userId: '',
              status: 'VIRTUAL_CONVERTED',
              isClaimed: false,
              isVirtualMember: true,
            );
          }
          return m;
        }).toList(),
      );
      final mergedAfterLeave = merged.mergeWithDetailed(afterLeave).mergedTrip;
      expect(mergedAfterLeave.members.length, 3);
      expect(mergedAfterLeave.members.where((m) => m.displayName == 'Darpan' && m.isVirtual).length, 2);
    });

    test('2. TripRepository.joinTrip sends joinAsNewMember=true when joining as new member, and claimMemberId when claiming', () async {
      final db = LocalDatabaseService.inMemory();
      final storage = await LocalStorageService.init(dbService: db);
      final now = DateTime.now();

      final user = GuestUser(
        id: 'u_darpan',
        kithId: 'KITH-DARP-0001',
        displayName: 'Darpan',
        recoveryKey: 'KITH-DARP-1111',
        anonymousToken: 'tok_darpan',
        createdAt: now,
      );
      await storage.saveUser(user.toJson());

      final capturedBodies = <Map<String, dynamic>>[];
      final tripJson = Trip(
        id: 'trip_join_test',
        name: 'Goa',
        creatorId: 'u_host',
        inviteCode: 'GOAJOIN',
        createdAt: now,
        updatedAt: now,
        members: [
          TripMember(id: 'm_host', userId: 'u_host', displayName: 'Host', role: 'creator', joinedAt: now),
          TripMember(
            id: 'm_v_darpan',
            userId: 'unclaimed_d',
            displayName: 'Darpan',
            role: 'member',
            status: 'unclaimed',
            isClaimed: false,
            isVirtualMember: true,
            joinedAt: now,
          ),
          TripMember(
            id: 'm_new_darpan',
            userId: user.id,
            displayName: 'Darpan',
            role: 'member',
            status: 'claimed',
            isClaimed: true,
            isVirtualMember: false,
            joinedAt: now,
          ),
        ],
      ).toJson();

      final mockHttp = MockClient((req) async {
        if (req.url.path.endsWith('/trips/join')) {
          final parsed = req.body.isNotEmpty ? jsonDecode(req.body) : {};
          capturedBodies.add(Map<String, dynamic>.from(parsed as Map));
          return http.Response(
            jsonEncode({'data': tripJson}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(
          jsonEncode({'data': {'left': true}}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final apiClient = ApiClient(httpClient: mockHttp);
      final syncService = SyncService(storage);
      final eventBus = AppEventBus();
      final repo = TripRepository(
        storage: storage,
        syncService: syncService,
        apiClient: apiClient,
        eventBus: eventBus,
      );

      // A) Join as New Member
      final joined = await repo.joinTrip(
        inviteCodeOrId: 'GOAJOIN',
        user: user,
        joinAsNewMember: true,
      );
      expect(capturedBodies.first['joinAsNewMember'], isTrue);
      expect(capturedBodies.first.containsKey('claimMemberId'), isFalse);
      expect(joined.members.length, 3);

      // B) Leave Trip -> converts in-place to VIRTUAL with displayName preserved, removes from user's active list
      final converted = await repo.leaveTrip(tripId: joined.id, currentUserId: user.id);
      final convertedMember = converted.members.firstWhere((m) => m.id == 'm_new_darpan');
      expect(convertedMember.isVirtual, isTrue);
      expect(convertedMember.displayName, 'Darpan');
      expect(convertedMember.userId, isEmpty);
      expect(repo.getCachedTrips(), isEmpty);

      // C) Claim existing virtual spot sends claimMemberId without joinAsNewMember
      await repo.joinTrip(
        inviteCodeOrId: 'GOAJOIN',
        user: user,
        claimMemberId: 'm_v_darpan',
      );
      expect(capturedBodies[1]['claimMemberId'], 'm_v_darpan');
      expect(capturedBodies[1].containsKey('joinAsNewMember'), isFalse);

      syncService.dispose();
      eventBus.dispose();
      db.dispose();
    });
  });
}
