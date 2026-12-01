import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';
import '../../domain/models/trip.dart';
import '../models/v3_models.dart';

enum GalleryMatchReason {
  gpsAndDate,
  dateOnly,
}

class RawGalleryAsset {
  final String id;
  final String localPath;
  final bool isVideo;
  final DateTime capturedAt;
  final double? lat;
  final double? lng;

  const RawGalleryAsset({
    required this.id,
    required this.localPath,
    this.isVideo = false,
    required this.capturedAt,
    this.lat,
    this.lng,
  });
}

class DiscoveredTripMedia {
  final String id;
  final String localPath;
  final bool isVideo;
  final DateTime capturedAt;
  final double? lat;
  final double? lng;
  final int tripDay;
  final GalleryMatchReason matchReason;
  final double? distanceKm;

  const DiscoveredTripMedia({
    required this.id,
    required this.localPath,
    required this.isVideo,
    required this.capturedAt,
    this.lat,
    this.lng,
    required this.tripDay,
    required this.matchReason,
    this.distanceKm,
  });

  String matchBadge(String destinationName) {
    if (matchReason == GalleryMatchReason.gpsAndDate) {
      return '📍 Matched in $destinationName';
    }
    return 'Matched by Date';
  }
}

class SmartGalleryScanResult {
  final bool permissionGranted;
  final List<DiscoveredTripMedia> items;
  final Map<int, List<DiscoveredTripMedia>> groupedByDay;

  const SmartGalleryScanResult({
    required this.permissionGranted,
    this.items = const [],
    this.groupedByDay = const {},
  });

  int get photoCount => items.where((i) => !i.isVideo).length;
  int get videoCount => items.where((i) => i.isVideo).length;
}

abstract class MediaAssetProvider {
  Future<bool> requestPermission();
  Future<List<RawGalleryAsset>> queryAssetsInRange({
    required DateTime start,
    required DateTime end,
  });
}

class PhotoManagerAssetProvider implements MediaAssetProvider {
  @override
  Future<bool> requestPermission() async {
    if (kIsWeb) return false;
    try {
      final state = await PhotoManager.requestPermissionExtend();
      return state.isAuth || state.hasAccess;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<RawGalleryAsset>> queryAssetsInRange({
    required DateTime start,
    required DateTime end,
  }) async {
    if (kIsWeb) return const [];
    try {
      final filter = FilterOptionGroup(
        createTimeCond: DateTimeCond(min: start, max: end),
        orders: [
          const OrderOption(type: OrderOptionType.createDate, asc: true),
        ],
      );
      final albums = await PhotoManager.getAssetPathList(
        type: RequestType.common,
        hasAll: true,
        onlyAll: true,
        filterOption: filter,
      );
      if (albums.isEmpty) return const [];

      final assets = await albums.first.getAssetListRange(start: 0, end: 150);
      final results = <RawGalleryAsset>[];
      for (final asset in assets) {
        final file = await asset.file;
        if (file == null) continue;
        final latLng = await asset.latlngAsync();
        final lat = (latLng != null && latLng.latitude != 0) ? latLng.latitude : null;
        final lng = (latLng != null && latLng.longitude != 0) ? latLng.longitude : null;
        results.add(
          RawGalleryAsset(
            id: asset.id,
            localPath: file.path,
            isVideo: asset.type == AssetType.video,
            capturedAt: asset.createDateTime,
            lat: lat,
            lng: lng,
          ),
        );
      }
      return results;
    } catch (_) {
      return const [];
    }
  }
}

class SmartTripGalleryScanner {
  final MediaAssetProvider _assetProvider;
  final double radiusKm;

  SmartTripGalleryScanner({
    MediaAssetProvider? assetProvider,
    this.radiusKm = 50.0,
  }) : _assetProvider = assetProvider ?? PhotoManagerAssetProvider();

  static double haversineKm(double lat1, double lng1, double lat2, double lng2) {
    const earthRadiusKm = 6371.0;
    final dLat = _degToRad(lat2 - lat1);
    final dLng = _degToRad(lng2 - lng1);
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_degToRad(lat1)) *
            math.cos(_degToRad(lat2)) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadiusKm * c;
  }

  static double _degToRad(double deg) => deg * (math.pi / 180.0);

  Future<SmartGalleryScanResult> scanForTrip({
    required Trip trip,
    TripGeoPin? destinationPin,
  }) async {
    final granted = await _assetProvider.requestPermission();
    if (!granted) {
      return const SmartGalleryScanResult(permissionGranted: false);
    }

    final startDay = DateTime(
      trip.startedAt.year,
      trip.startedAt.month,
      trip.startedAt.day,
    );
    final rawEnd = trip.completedAt ?? trip.startedAt.add(const Duration(days: 7));
    final endDay = DateTime(rawEnd.year, rawEnd.month, rawEnd.day, 23, 59, 59);

    final rawAssets = await _assetProvider.queryAssetsInRange(
      start: startDay,
      end: endDay,
    );

    final discovered = <DiscoveredTripMedia>[];
    for (final asset in rawAssets) {
      if (asset.capturedAt.isBefore(startDay) || asset.capturedAt.isAfter(endDay)) {
        continue;
      }

      final hasValidGps = asset.lat != null &&
          asset.lng != null &&
          (asset.lat != 0.0 || asset.lng != 0.0);

      GalleryMatchReason reason = GalleryMatchReason.dateOnly;
      double? distanceKm;

      if (destinationPin != null && hasValidGps) {
        distanceKm = haversineKm(
          asset.lat!,
          asset.lng!,
          destinationPin.lat,
          destinationPin.lng,
        );
        if (distanceKm > radiusKm) {
          continue; // Out-of-range city
        }
        reason = GalleryMatchReason.gpsAndDate;
      }

      final dayNum = (asset.capturedAt.difference(startDay).inDays + 1).clamp(1, 365);
      discovered.add(
        DiscoveredTripMedia(
          id: asset.id,
          localPath: asset.localPath,
          isVideo: asset.isVideo,
          capturedAt: asset.capturedAt,
          lat: asset.lat,
          lng: asset.lng,
          tripDay: dayNum,
          matchReason: reason,
          distanceKm: distanceKm,
        ),
      );
    }

    discovered.sort((a, b) => a.capturedAt.compareTo(b.capturedAt));
    final grouped = <int, List<DiscoveredTripMedia>>{};
    for (final item in discovered) {
      grouped.putIfAbsent(item.tripDay, () => []).add(item);
    }

    return SmartGalleryScanResult(
      permissionGranted: true,
      items: discovered,
      groupedByDay: grouped,
    );
  }
}
