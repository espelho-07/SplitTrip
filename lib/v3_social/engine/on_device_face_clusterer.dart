import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

class DetectedFaceDescriptor {
  final String mediaId;
  final String mediaPath;
  final Rect boundingBox;
  final double? headEulerAngleY;
  final double? headEulerAngleZ;
  final List<double> signatureVector;

  const DetectedFaceDescriptor({
    required this.mediaId,
    required this.mediaPath,
    required this.boundingBox,
    this.headEulerAngleY,
    this.headEulerAngleZ,
    required this.signatureVector,
  });
}

class TripPersonCluster {
  final String clusterId;
  final String? assignedMemberName;
  final Rect coverCropRect;
  final String coverMediaPath;
  final List<String> mediaIds;
  final List<double> centroidVector;

  const TripPersonCluster({
    required this.clusterId,
    this.assignedMemberName,
    required this.coverCropRect,
    required this.coverMediaPath,
    required this.mediaIds,
    this.centroidVector = const [],
  });

  TripPersonCluster copyWith({
    String? assignedMemberName,
    List<String>? mediaIds,
  }) {
    return TripPersonCluster(
      clusterId: clusterId,
      assignedMemberName: assignedMemberName ?? this.assignedMemberName,
      coverCropRect: coverCropRect,
      coverMediaPath: coverMediaPath,
      mediaIds: mediaIds ?? this.mediaIds,
      centroidVector: centroidVector,
    );
  }

  String displayLabel(int oneBasedIndex) =>
      assignedMemberName != null && assignedMemberName!.trim().isNotEmpty
          ? assignedMemberName!.trim()
          : 'Face #$oneBasedIndex';
}

abstract class FaceDetectionProvider {
  Future<List<DetectedFaceDescriptor>> detectFaces({
    required String mediaId,
    required String mediaPath,
  });
  Future<void> close();
}

class MlKitFaceDetectionProvider implements FaceDetectionProvider {
  FaceDetector? _detector;

  FaceDetector _ensureDetector() {
    return _detector ??= FaceDetector(
      options: FaceDetectorOptions(
        enableLandmarks: true,
        performanceMode: FaceDetectorMode.fast,
      ),
    );
  }

  @override
  Future<List<DetectedFaceDescriptor>> detectFaces({
    required String mediaId,
    required String mediaPath,
  }) async {
    if (kIsWeb) return const [];
    if (!mediaPath.contains('/') && !mediaPath.contains('\\')) return const [];
    try {
      final file = File(mediaPath);
      if (!await file.exists()) return const [];

      final inputImage = InputImage.fromFilePath(mediaPath);
      final faces = await _ensureDetector().processImage(inputImage);
      final results = <DetectedFaceDescriptor>[];

      for (final face in faces) {
        final box = face.boundingBox;
        final w = math.max(box.width, 1.0);
        final h = math.max(box.height, 1.0);
        final aspect = (w / h).clamp(0.4, 2.0);
        final yaw = ((face.headEulerAngleY ?? 0.0) / 90.0).clamp(-1.0, 1.0);
        final roll = ((face.headEulerAngleZ ?? 0.0) / 90.0).clamp(-1.0, 1.0);

        final leftEye = face.landmarks[FaceLandmarkType.leftEye]?.position;
        final rightEye = face.landmarks[FaceLandmarkType.rightEye]?.position;
        final nose = face.landmarks[FaceLandmarkType.noseBase]?.position;
        final mouth = face.landmarks[FaceLandmarkType.bottomMouth]?.position;

        double eyeSpanRatio = 0.42;
        if (leftEye != null && rightEye != null) {
          final dx = (rightEye.x - leftEye.x).toDouble();
          final dy = (rightEye.y - leftEye.y).toDouble();
          eyeSpanRatio = (math.sqrt(dx * dx + dy * dy) / w).clamp(0.1, 0.9);
        }

        double noseMouthRatio = 0.25;
        if (nose != null && mouth != null) {
          noseMouthRatio = ((mouth.y - nose.y).abs() / h).clamp(0.05, 0.6);
        }

        results.add(
          DetectedFaceDescriptor(
            mediaId: mediaId,
            mediaPath: mediaPath,
            boundingBox: box,
            headEulerAngleY: face.headEulerAngleY,
            headEulerAngleZ: face.headEulerAngleZ,
            signatureVector: [aspect, eyeSpanRatio, noseMouthRatio, yaw, roll],
          ),
        );
      }
      return results;
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> close() async {
    await _detector?.close();
    _detector = null;
  }
}

class OnDeviceFaceClusterer {
  final FaceDetectionProvider _provider;
  final double distanceThreshold;

  OnDeviceFaceClusterer({
    FaceDetectionProvider? provider,
    this.distanceThreshold = 0.28,
  }) : _provider = provider ?? MlKitFaceDetectionProvider();

  static double _euclideanDistance(List<double> a, List<double> b) {
    final len = math.min(a.length, b.length);
    if (len == 0) return 999.0;
    double sum = 0.0;
    for (int i = 0; i < len; i++) {
      final d = a[i] - b[i];
      sum += d * d;
    }
    return math.sqrt(sum);
  }

  Future<List<TripPersonCluster>> clusterTripMedia(
    List<({String mediaId, String mediaPath})> mediaItems, {
    List<TripPersonCluster> existingClusters = const [],
  }) async {
    final clusters = [
      for (final c in existingClusters)
        TripPersonCluster(
          clusterId: c.clusterId,
          assignedMemberName: c.assignedMemberName,
          coverCropRect: c.coverCropRect,
          coverMediaPath: c.coverMediaPath,
          mediaIds: [...c.mediaIds],
          centroidVector: [...c.centroidVector],
        ),
    ];

    for (final item in mediaItems) {
      final faces = await _provider.detectFaces(
        mediaId: item.mediaId,
        mediaPath: item.mediaPath,
      );
      for (final face in faces) {
        int bestIdx = -1;
        double bestDist = distanceThreshold;
        for (int i = 0; i < clusters.length; i++) {
          final dist = _euclideanDistance(
            face.signatureVector,
            clusters[i].centroidVector,
          );
          if (dist < bestDist) {
            bestDist = dist;
            bestIdx = i;
          }
        }

        if (bestIdx != -1) {
          final current = clusters[bestIdx];
          if (!current.mediaIds.contains(face.mediaId)) {
            clusters[bestIdx] = current.copyWith(
              mediaIds: [...current.mediaIds, face.mediaId],
            );
          }
        } else {
          clusters.add(
            TripPersonCluster(
              clusterId: 'face_cluster_${clusters.length + 1}',
              coverCropRect: face.boundingBox,
              coverMediaPath: face.mediaPath,
              mediaIds: [face.mediaId],
              centroidVector: face.signatureVector,
            ),
          );
        }
      }
    }

    return clusters;
  }

  List<TripPersonCluster> assignMemberName({
    required List<TripPersonCluster> clusters,
    required String clusterId,
    required String memberName,
  }) {
    final cleanName = memberName.trim();
    return [
      for (final c in clusters)
        if (c.clusterId == clusterId)
          c.copyWith(assignedMemberName: cleanName)
        else
          c,
    ];
  }

  Future<void> dispose() => _provider.close();
}
