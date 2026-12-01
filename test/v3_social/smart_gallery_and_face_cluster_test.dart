import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/domain/enums/trip_lifecycle.dart';
import 'package:kith_app/domain/models/trip.dart';
import 'package:kith_app/domain/models/trip_member.dart';
import 'package:kith_app/v3_social/data/v3_social_local_store.dart';
import 'package:kith_app/v3_social/engine/on_device_face_clusterer.dart';
import 'package:kith_app/v3_social/engine/smart_gallery_scanner.dart';
import 'package:kith_app/v3_social/models/v3_models.dart';
import 'package:kith_app/v3_social/state/v3_social_controller.dart';
import 'package:kith_app/v3_social/views/trip/trip_v3_workspace.dart';
import 'package:provider/provider.dart';

class _FakeMediaAssetProvider implements MediaAssetProvider {
  final List<RawGalleryAsset> assets;

  _FakeMediaAssetProvider({
    required this.assets,
  });

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<List<RawGalleryAsset>> queryAssetsInRange({
    required DateTime start,
    required DateTime end,
  }) async {
    return assets
        .where((a) => !a.capturedAt.isBefore(start) && !a.capturedAt.isAfter(end))
        .toList();
  }
}

class _FakeFaceDetectionProvider implements FaceDetectionProvider {
  final Map<String, List<DetectedFaceDescriptor>> facesByPath;

  _FakeFaceDetectionProvider(this.facesByPath);

  @override
  Future<List<DetectedFaceDescriptor>> detectFaces({
    required String mediaId,
    required String mediaPath,
  }) async {
    return facesByPath[mediaPath] ?? const [];
  }

  @override
  Future<void> close() async {}
}

void main() {
  group('On-Device Smart Trip Media Scanner & Face-Clustered Memory Vault', () {
    test(
      'SmartTripGalleryScanner filters by 10–12 Jan date window and 50km Goa Haversine radius',
      () async {
        final trip = Trip(
          id: 'trip_goa_jan',
          name: 'Goa Beach Escape',
          description: 'Goa • 3 travelers',
          emoji: '🌴',
          currencyCode: 'INR',
          creatorId: 'usr_darpan',
          members: [
            TripMember(
              id: 'm1',
              userId: 'usr_darpan',
              displayName: 'Darpan',
              joinedAt: DateTime(2026, 1, 10),
            ),
          ],
          lifecycleState: TripLifecycle.active,
          inviteCode: 'GOA101',
          startedAt: DateTime(2026, 1, 10, 9, 0),
          completedAt: DateTime(2026, 1, 12, 22, 0),
          createdAt: DateTime(2026, 1, 10),
          updatedAt: DateTime(2026, 1, 12),
        );

        const goaPin = TripGeoPin(
          tripId: 'trip_goa_jan',
          tripName: 'Goa Beach Escape',
          destinationSlug: 'goa',
          destinationName: 'Goa',
          lat: 15.4909,
          lng: 73.8278,
          dateLabel: '10–12 Jan',
        );

        final provider = _FakeMediaAssetProvider(
          assets: [
            // Inside Goa + date window (Day 1)
            RawGalleryAsset(
              id: 'a1',
              localPath: '/mock/goa_anjuna.jpg',
              capturedAt: DateTime(2026, 1, 10, 17, 30),
              lat: 15.5736,
              lng: 73.7407,
            ),
            // Date-matched, stripped GPS (Day 2)
            RawGalleryAsset(
              id: 'a2',
              localPath: '/mock/goa_no_exif.mp4',
              isVideo: true,
              capturedAt: DateTime(2026, 1, 11, 14, 0),
            ),
            // Date-matched, out-of-range city (Delhi ~1500km away) -> excluded
            RawGalleryAsset(
              id: 'a3',
              localPath: '/mock/delhi_office.jpg',
              capturedAt: DateTime(2026, 1, 11, 16, 0),
              lat: 28.6139,
              lng: 77.2090,
            ),
            // Outside date window (15 Jan) -> excluded
            RawGalleryAsset(
              id: 'a4',
              localPath: '/mock/goa_late.jpg',
              capturedAt: DateTime(2026, 1, 15, 11, 0),
              lat: 15.4909,
              lng: 73.8278,
            ),
          ],
        );

        final scanner = SmartTripGalleryScanner(assetProvider: provider);
        final result = await scanner.scanForTrip(
          trip: trip,
          destinationPin: goaPin,
        );

        expect(result.permissionGranted, isTrue);
        expect(result.items.length, 2);
        expect(result.items[0].id, 'a1');
        expect(result.items[0].tripDay, 1);
        expect(result.items[0].matchReason, GalleryMatchReason.gpsAndDate);
        expect(result.items[0].matchBadge('Goa'), '📍 Matched in Goa');

        expect(result.items[1].id, 'a2');
        expect(result.items[1].isVideo, isTrue);
        expect(result.items[1].tripDay, 2);
        expect(result.items[1].matchReason, GalleryMatchReason.dateOnly);
        expect(result.items[1].matchBadge('Goa'), 'Matched by Date');
      },
    );

    test(
      'OnDeviceFaceClusterer clusters recurring faces, assigns member name, and filters diary entries',
      () async {
        final fakeFaces = _FakeFaceDetectionProvider({
          'photo_1': [
            const DetectedFaceDescriptor(
              mediaId: 'photo_1',
              mediaPath: 'photo_1',
              boundingBox: Rect.fromLTWH(10, 10, 100, 120),
              signatureVector: [0.83, 0.42, 0.25, 0.0, 0.0],
            ),
          ],
          'photo_2': [
            const DetectedFaceDescriptor(
              mediaId: 'photo_2',
              mediaPath: 'photo_2',
              boundingBox: Rect.fromLTWH(12, 14, 102, 122),
              signatureVector: [0.84, 0.43, 0.24, 0.02, 0.0],
            ),
          ],
          'photo_3': [
            const DetectedFaceDescriptor(
              mediaId: 'photo_3',
              mediaPath: 'photo_3',
              boundingBox: Rect.fromLTWH(30, 20, 90, 80),
              signatureVector: [1.12, 0.65, 0.45, 0.35, 0.2],
            ),
          ],
        });

        final clusterer = OnDeviceFaceClusterer(provider: fakeFaces);
        final clusters = await clusterer.clusterTripMedia([
          (mediaId: 'photo_1', mediaPath: 'photo_1'),
          (mediaId: 'photo_2', mediaPath: 'photo_2'),
          (mediaId: 'photo_3', mediaPath: 'photo_3'),
        ]);

        expect(clusters.length, 2);
        expect(clusters[0].mediaIds, ['photo_1', 'photo_2']);
        expect(clusters[1].mediaIds, ['photo_3']);
        expect(clusters[0].displayLabel(1), 'Face #1');

        final renamed = clusterer.assignMemberName(
          clusters: clusters,
          clusterId: clusters[0].clusterId,
          memberName: 'Rahul',
        );
        expect(renamed[0].assignedMemberName, 'Rahul');
        expect(renamed[0].displayLabel(1), 'Rahul');
      },
    );

    testWidgets(
      'TripV3Workspace shows SmartGalleryImportBanner, imports into Timeline & Diary, and filters by People strip',
      (tester) async {
        final now = DateTime.now();
        final mediaProvider = _FakeMediaAssetProvider(
          assets: [
            RawGalleryAsset(
              id: 'gal_1',
              localPath: 'gradient:0',
              capturedAt: now,
              lat: 15.4909,
              lng: 73.8278,
            ),
            RawGalleryAsset(
              id: 'gal_2',
              localPath: 'gradient:1',
              isVideo: true,
              capturedAt: now.add(const Duration(days: 1)),
            ),
          ],
        );
        final faceProvider = _FakeFaceDetectionProvider({
          'gradient:0': [
            const DetectedFaceDescriptor(
              mediaId: 'gradient:0',
              mediaPath: 'gradient:0',
              boundingBox: Rect.fromLTWH(10, 10, 100, 120),
              signatureVector: [0.83, 0.42, 0.25, 0.0, 0.0],
            ),
          ],
          'gradient:1': [
            const DetectedFaceDescriptor(
              mediaId: 'gradient:1',
              mediaPath: 'gradient:1',
              boundingBox: Rect.fromLTWH(40, 20, 90, 80),
              signatureVector: [1.18, 0.68, 0.48, 0.4, 0.2],
            ),
          ],
        });

        final controller = V3SocialController(
          localStore: V3SocialLocalStore(dbPathOverride: null),
          galleryScanner: SmartTripGalleryScanner(assetProvider: mediaProvider),
          faceClusterer: OnDeviceFaceClusterer(provider: faceProvider),
          seedDemoData: true,
        );
        final trip = controller.trips.first;

        await tester.pumpWidget(
          ChangeNotifierProvider<V3SocialController>.value(
            value: controller,
            child: MaterialApp(
              home: Scaffold(
                body: TripV3Workspace(tripId: trip.id),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // SmartGalleryImportBanner is visible
        expect(find.textContaining('Found 1 photo & 1 video'), findsOneWidget);

        // Open SmartGalleryReviewSheet
        await tester.tap(find.textContaining('Found 1 photo & 1 video'));
        await tester.pumpAndSettle();

        expect(find.text('Private Diary'), findsOneWidget);
        expect(find.text('Trip Friends'), findsOneWidget);

        // Switch to Trip Friends privacy and import
        await tester.tap(find.text('Trip Friends'));
        await tester.pumpAndSettle();
        await tester.tap(find.textContaining('Add to Trip Timeline (2)'));
        await tester.pumpAndSettle();

        // Imported diary entries appear in Timeline & Diary
        expect(
          controller.diaryForTrip(trip.id).any(
            (e) =>
                e.visibility == DiaryVisibility.tripMembers &&
                e.photoPaths.contains('gradient:0'),
          ),
          isTrue,
        );

        // People in this Trip strip appears with Face #1 and Face #2
        expect(find.text('People in this Trip'), findsOneWidget);
        expect(find.textContaining('Face #1 (1)'), findsOneWidget);
        expect(find.textContaining('Face #2 (1)'), findsOneWidget);

        // Assign Rahul to Face #1
        controller.assignFaceClusterMember(
          tripId: trip.id,
          clusterId: controller.faceClustersForTrip(trip.id).first.clusterId,
          memberName: 'Rahul',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Rahul (1)'), findsOneWidget);

        // Tap Rahul pill to filter timeline
        await tester.tap(find.textContaining('Rahul (1)'));
        await tester.pumpAndSettle();
        expect(controller.filteredDiaryForTrip(trip.id).length, 1);
      },
    );
  });
}
