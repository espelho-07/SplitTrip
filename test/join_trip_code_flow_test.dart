import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/network/api_client.dart';
import 'package:kith_app/core/network/api_exceptions.dart';
import 'package:kith_app/data/repositories/trip_repository.dart';
import 'package:kith_app/data/services/local_storage_service.dart';
import 'package:kith_app/data/services/sync_service.dart';
import 'package:kith_app/domain/models/guest_user.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/presentation/views/trip/join_trip_code_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeJoinApiClient extends ApiClient {
  bool failGetWith404 = false;
  bool failJoinWith404 = false;
  final List<Map<String, dynamic>> postedTrips = [];

  _FakeJoinApiClient() : super();

  @override
  Future<dynamic> get(String path, {Map<String, dynamic>? queryParams}) async {
    if (failGetWith404) {
      throw NotFoundException(message: 'Not found');
    }
    return {};
  }

  @override
  Future<dynamic> post(String path, {dynamic body}) async {
    if (path == '/trips' && body is Map<String, dynamic>) {
      postedTrips.add(body);
      return body;
    }
    if (path == '/trips/join' && failJoinWith404) {
      throw NotFoundException(message: 'No trip found');
    }
    return {};
  }
}

void main() {
  final now = DateTime(2026, 12, 3, 18, 0);

  testWidgets('JoinTripCodeView normalizes lowercase/padded code before submitting', (tester) async {
    String? submitted;
    await tester.pumpWidget(
      MaterialApp(
        home: JoinTripCodeView(
          onSubmitCode: (code) async {
            submitted = code;
          },
        ),
      ),
    );

    await tester.enterText(find.byKey(const ValueKey('join_trip_code_input')), ' mnl123 ');
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey('join_trip_submit_btn')));
    await tester.pump(const Duration(milliseconds: 100));

    expect(submitted, 'MNL123');
  });

  test('TripRepository auto-publishes unsynced legacy host trip on 404 and surfaces clear host-sync error on join 404', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final storage = LocalStorageService(prefs);
    final syncService = SyncService(storage);
    final api = _FakeJoinApiClient()
      ..failGetWith404 = true
      ..failJoinWith404 = true;

    final repo = TripRepository(
      apiClient: api,
      storage: storage,
      syncService: syncService,
    );

    final legacyTrip = Trip(
      id: 'trip_legacy_host',
      name: 'Old Kasol Trip',
      currencyCode: 'INR',
      creatorId: 'u_host',
      inviteCode: 'KSL789',
      createdAt: now,
      updatedAt: now,
      members: [
        TripMember(id: 'm1', userId: 'u_host', displayName: 'Host', joinedAt: now),
      ],
    );
    await storage.saveTrips([legacyTrip.toJson()]);

    final hydrated = await repo.getTripById('trip_legacy_host');
    expect(hydrated?.inviteCode, 'KSL789');
    expect(api.postedTrips.length, 1);
    expect(api.postedTrips.first['inviteCode'], 'KSL789');

    final joiner = GuestUser(
      id: 'u_joiner',
      displayName: 'Joiner',
      recoveryKey: 'RK-1',
      anonymousToken: 'tok-1',
      createdAt: now,
    );

    await expectLater(
      () => repo.joinTrip(inviteCodeOrId: 'zzz999', user: joiner),
      throwsA(
        isA<NotFoundException>().having(
          (e) => e.message,
          'message',
          contains('ask the host to open the trip while online'),
        ),
      ),
    );

    syncService.dispose();
  });
}
