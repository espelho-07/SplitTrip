import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../theme/v3_palette.dart';

/// Returns true when [path] points to an existing local image file on disk.
bool isLocalPhotoFile(String path) {
  if (kIsWeb || path.trim().isEmpty) return false;
  if (!path.contains('/') && !path.contains('\\')) return false;
  try {
    return File(path).existsSync();
  } catch (_) {
    return false;
  }
}

/// Renders a local image file via [Image.file] when present on disk,
/// falling back gracefully to a curated editorial gradient tile for seeded labels.
class V3PhotoAttachmentTile extends StatelessWidget {
  final String path;
  final int index;
  final double? width;
  final double? height;
  final double borderRadius;
  final IconData fallbackIcon;

  const V3PhotoAttachmentTile({
    super.key,
    required this.path,
    this.index = 0,
    this.width,
    this.height,
    this.borderRadius = 14,
    this.fallbackIcon = Icons.photo_camera_outlined,
  });

  @override
  Widget build(BuildContext context) {
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Image.network(
          path,
          width: width,
          height: height,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _GradientPlaceholder(
            label: 'Trip Photo',
            index: index,
            width: width,
            height: height,
            borderRadius: borderRadius,
            icon: fallbackIcon,
          ),
        ),
      );
    }

    if (isLocalPhotoFile(path)) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Image.file(
          File(path),
          width: width,
          height: height,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _GradientPlaceholder(
            label: path.split(Platform.pathSeparator).last,
            index: index,
            width: width,
            height: height,
            borderRadius: borderRadius,
            icon: fallbackIcon,
          ),
        ),
      );
    }

    return _GradientPlaceholder(
      label: path,
      index: index,
      width: width,
      height: height,
      borderRadius: borderRadius,
      icon: fallbackIcon,
    );
  }
}

class _GradientPlaceholder extends StatelessWidget {
  final String label;
  final int index;
  final double? width;
  final double? height;
  final double borderRadius;
  final IconData icon;

  const _GradientPlaceholder({
    required this.label,
    required this.index,
    required this.width,
    required this.height,
    required this.borderRadius,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: index.isEven
              ? const [Color(0xFF000000), Color(0xFF111827)]
              : const [Color(0xFF3C6E71), Color(0xFF284B4D)],
        ),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Icon(icon, color: Colors.white70, size: 17),
          Text(
            label,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

/// Camera + Multi-Gallery photo picker strip with removable thumbnails.
class V3PhotoPickerStrip extends StatefulWidget {
  final List<String> photoPaths;
  final ValueChanged<List<String>> onChanged;

  const V3PhotoPickerStrip({
    super.key,
    required this.photoPaths,
    required this.onChanged,
  });

  @override
  State<V3PhotoPickerStrip> createState() => _V3PhotoPickerStripState();
}

class _V3PhotoPickerStripState extends State<V3PhotoPickerStrip> {
  final ImagePicker _picker = ImagePicker();
  bool _picking = false;

  Future<void> _pickFromGallery() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final files = await _picker.pickMultiImage(
        imageQuality: 85,
        maxWidth: 1600,
      );
      if (!mounted || files.isEmpty) return;
      final updated = [...widget.photoPaths];
      for (final file in files) {
        if (!updated.contains(file.path)) {
          updated.add(file.path);
        }
      }
      widget.onChanged(updated);
    } catch (_) {
      // Ignore platform/test picker unavailability cleanly
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _pickFromCamera() async {
    if (_picking) return;
    setState(() => _picking = true);
    try {
      final file = await _picker.pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
        maxWidth: 1600,
      );
      if (!mounted || file == null) return;
      final updated = [...widget.photoPaths];
      if (!updated.contains(file.path)) {
        updated.add(file.path);
      }
      widget.onChanged(updated);
    } catch (_) {
      // Ignore platform/test picker unavailability cleanly
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _removeAt(int index) {
    final updated = [...widget.photoPaths]..removeAt(index);
    widget.onChanged(updated);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: V3Palette.obsidian,
                  side: const BorderSide(color: V3Palette.border),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                onPressed: _picking ? null : _pickFromGallery,
                icon: const Icon(Icons.photo_library_outlined, size: 17),
                label: const Text(
                  'Gallery',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: V3Palette.obsidian,
                  side: const BorderSide(color: V3Palette.border),
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                onPressed: _picking ? null : _pickFromCamera,
                icon: const Icon(Icons.camera_alt_outlined, size: 17),
                label: const Text(
                  'Camera',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
            ),
          ],
        ),
        if (widget.photoPaths.isNotEmpty) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 82,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: widget.photoPaths.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                return Stack(
                  clipBehavior: Clip.none,
                  children: [
                    V3PhotoAttachmentTile(
                      path: widget.photoPaths[idx],
                      index: idx,
                      width: 82,
                      height: 82,
                      borderRadius: 12,
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: GestureDetector(
                        onTap: () => _removeAt(idx),
                        child: Container(
                          width: 22,
                          height: 22,
                          decoration: const BoxDecoration(
                            color: Color(0xCC0F172A),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            size: 14,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}
