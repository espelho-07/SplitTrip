import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/v3_models.dart';
import '../theme/v3_palette.dart';
import '../views/widgets/v3_photo_widgets.dart';

enum FootprintMapScope { india, world }

/// Real interactive Open-Source OpenStreetMap (`flutter_map` + `latlong2`)
/// Travel Footprint Map with CartoDB Voyager tiles, dotted `#0D9488` route arcs,
/// tactile destination pins, `India` | `World` presets, and offline resilience.
class TravelFootprintMap extends StatefulWidget {
  final List<TripGeoPin> pins;
  final ValueChanged<TripGeoPin>? onPinSelected;
  final double height;
  final FootprintMapScope initialScope;
  final bool showZoomControls;

  const TravelFootprintMap({
    super.key,
    required this.pins,
    this.onPinSelected,
    this.height = 240,
    this.initialScope = FootprintMapScope.india,
    this.showZoomControls = true,
  });

  @override
  State<TravelFootprintMap> createState() => _TravelFootprintMapState();
}

class _TravelFootprintMapState extends State<TravelFootprintMap> {
  final MapController _mapController = MapController();
  late FootprintMapScope _scope;
  String? _selectedTripId;

  static const LatLng _indiaCenter = LatLng(22.5, 78.9);
  static const LatLng _worldCenter = LatLng(20.0, 20.0);

  @override
  void initState() {
    super.initState();
    _scope = widget.initialScope;
    if (widget.pins.isNotEmpty) {
      _selectedTripId = widget.pins.first.tripId;
    }
  }

  @override
  void dispose() {
    _mapController.dispose();
    super.dispose();
  }

  LatLng get _initialCenter {
    if (widget.pins.length == 1) {
      return LatLng(widget.pins.first.lat, widget.pins.first.lng);
    }
    return _scope == FootprintMapScope.india ? _indiaCenter : _worldCenter;
  }

  double get _initialZoom {
    if (widget.pins.length == 1) return 9.5;
    return _scope == FootprintMapScope.india ? 4.2 : 1.8;
  }

  void _setScope(FootprintMapScope next) {
    setState(() => _scope = next);
    if (next == FootprintMapScope.india) {
      _fitAllPinsOrFallback(_indiaCenter, 4.2);
    } else {
      _mapController.move(_worldCenter, 1.8);
    }
  }

  void _fitAllPinsOrFallback(LatLng fallbackCenter, double fallbackZoom) {
    if (widget.pins.isEmpty) {
      _mapController.move(fallbackCenter, fallbackZoom);
      return;
    }
    if (widget.pins.length == 1) {
      _mapController.move(
        LatLng(widget.pins.first.lat, widget.pins.first.lng),
        10.0,
      );
      return;
    }
    final bounds = LatLngBounds.fromPoints([
      for (final p in widget.pins) LatLng(p.lat, p.lng),
    ]);
    _mapController.fitCamera(
      CameraFit.bounds(bounds: bounds, padding: const EdgeInsets.all(42)),
    );
  }

  void _zoomBy(double delta) {
    final cam = _mapController.camera;
    final nextZoom = (cam.zoom + delta).clamp(1.5, 17.0);
    _mapController.move(cam.center, nextZoom);
  }

  void _handlePinTap(TripGeoPin pin) {
    setState(() => _selectedTripId = pin.tripId);
    _mapController.move(LatLng(pin.lat, pin.lng), 6.5);
    if (widget.onPinSelected != null) {
      widget.onPinSelected!(pin);
    } else {
      showFootprintPinPreviewSheet(context, pin);
    }
  }

  @override
  Widget build(BuildContext context) {
    final points = [
      for (final p in widget.pins) LatLng(p.lat, p.lng),
    ];

    return Container(
      height: widget.height,
      decoration: BoxDecoration(
        color: V3Palette.porcelain,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: V3Palette.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _initialCenter,
              initialZoom: _initialZoom,
              initialCameraFit: points.length >= 2
                  ? CameraFit.bounds(
                      bounds: LatLngBounds.fromPoints(points),
                      padding: const EdgeInsets.all(42),
                    )
                  : null,
              minZoom: 1.5,
              maxZoom: 17.0,
              backgroundColor: V3Palette.porcelain,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all,
              ),
            ),
            children: [
              TileLayer(
                urlTemplate:
                    'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}@2x.png',
                userAgentPackageName: 'com.kith.splittrip',
                evictErrorTileStrategy:
                    EvictErrorTileStrategy.notVisibleRespectMargin,
                errorTileCallback: (_, _, _) {
                  // Graceful offline & headless test resilience (no broken red tiles)
                },
              ),
              if (points.length >= 2)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: points,
                      color: V3Palette.oceanTeal.withValues(alpha: 0.78),
                      strokeWidth: 2.6,
                      pattern: StrokePattern.dashed(segments: const [6, 5]),
                    ),
                  ],
                ),
              MarkerLayer(
                markers: [
                  for (final pin in widget.pins)
                    Marker(
                      point: LatLng(pin.lat, pin.lng),
                      width: 118,
                      height: 48,
                      child: _FootprintPinMarker(
                        pin: pin,
                        isSelected: _selectedTripId == pin.tripId,
                        onTap: () => _handlePinTap(pin),
                      ),
                    ),
                ],
              ),
            ],
          ),

          // Top-Right Scope Switcher Pill (India | World)
          Positioned(
            top: 10,
            right: 10,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: V3Palette.card.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(100),
                border: Border.all(color: V3Palette.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ScopeChip(
                    label: 'India',
                    selected: _scope == FootprintMapScope.india,
                    onTap: () => _setScope(FootprintMapScope.india),
                  ),
                  _ScopeChip(
                    label: 'World',
                    selected: _scope == FootprintMapScope.world,
                    onTap: () => _setScope(FootprintMapScope.world),
                  ),
                ],
              ),
            ),
          ),

          // Bottom-Right Recenter & +/- Zoom Pills
          if (widget.showZoomControls)
            Positioned(
              right: 10,
              bottom: 10,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MapControlButton(
                    tooltip: 'Fit All Pins',
                    icon: Icons.center_focus_strong_rounded,
                    onTap: () => _fitAllPinsOrFallback(_indiaCenter, 4.2),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    decoration: BoxDecoration(
                      color: V3Palette.card.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: V3Palette.border),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          onTap: () => _zoomBy(1.0),
                          child: const Padding(
                            padding: EdgeInsets.all(7),
                            child: Icon(
                              Icons.add_rounded,
                              size: 16,
                              color: V3Palette.obsidian,
                            ),
                          ),
                        ),
                        const Divider(height: 1, color: V3Palette.border),
                        InkWell(
                          onTap: () => _zoomBy(-1.0),
                          child: const Padding(
                            padding: EdgeInsets.all(7),
                            child: Icon(
                              Icons.remove_rounded,
                              size: 16,
                              color: V3Palette.obsidian,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

          // Bottom-Left OpenStreetMap Attribution Pill
          Positioned(
            left: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: V3Palette.card.withValues(alpha: 0.88),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: V3Palette.border),
              ),
              child: const Text(
                '© OpenStreetMap',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  color: V3Palette.mutedInk,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MapControlButton extends StatelessWidget {
  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  const _MapControlButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: V3Palette.card.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: V3Palette.border),
          ),
          child: Icon(icon, size: 16, color: V3Palette.obsidian),
        ),
      ),
    );
  }
}

class _ScopeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ScopeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? V3Palette.obsidian : Colors.transparent,
          borderRadius: BorderRadius.circular(100),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : V3Palette.mutedInk,
          ),
        ),
      ),
    );
  }
}

class _FootprintPinMarker extends StatelessWidget {
  final TripGeoPin pin;
  final bool isSelected;
  final VoidCallback onTap;

  const _FootprintPinMarker({
    required this.pin,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: isSelected ? 18 : 14,
            height: isSelected ? 18 : 14,
            decoration: BoxDecoration(
              color: V3Palette.oceanTeal,
              shape: BoxShape.circle,
              border: Border.all(
                color: isSelected ? V3Palette.obsidian : Colors.white,
                width: 2.5,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x553C6E71),
                  blurRadius: 10,
                  spreadRadius: 2,
                ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: isSelected
                  ? V3Palette.obsidian
                  : V3Palette.card.withValues(alpha: 0.95),
              borderRadius: BorderRadius.circular(100),
              border: Border.all(
                color: isSelected ? V3Palette.obsidian : V3Palette.border,
              ),
            ),
            child: Text(
              pin.memoryCount > 0
                  ? '${pin.destinationName} (${pin.memoryCount})'
                  : pin.destinationName,
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: isSelected ? Colors.white : V3Palette.obsidian,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact OpenStreetMap preview card for Trip `Plan & Places`,
/// centered on that trip's destination coordinates and pinned stays/spots.
class TripDestinationMiniMap extends StatelessWidget {
  final String destinationName;
  final List<String> pinnedLabels;
  final double height;

  const TripDestinationMiniMap({
    super.key,
    required this.destinationName,
    this.pinnedLabels = const [],
    this.height = 156,
  });

  @override
  Widget build(BuildContext context) {
    final resolved = DestinationGeoLookup.resolve(destinationName);
    final baseLat = resolved.lat;
    final baseLng = resolved.lng;

    return Container(
      height: height,
      decoration: BoxDecoration(
        color: V3Palette.porcelain,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: V3Palette.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          FlutterMap(
            options: MapOptions(
              initialCenter: LatLng(baseLat, baseLng),
              initialZoom: 10.5,
              backgroundColor: V3Palette.porcelain,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag,
              ),
            ),
            children: [
              TileLayer(
                urlTemplate:
                    'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}@2x.png',
                userAgentPackageName: 'com.kith.splittrip',
                evictErrorTileStrategy:
                    EvictErrorTileStrategy.notVisibleRespectMargin,
                errorTileCallback: (_, _, _) {},
              ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: LatLng(baseLat, baseLng),
                    width: 110,
                    height: 36,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: V3Palette.obsidian,
                        borderRadius: BorderRadius.circular(100),
                      ),
                      child: Center(
                        child: Text(
                          '📍 ${resolved.label}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  for (int i = 0; i < pinnedLabels.take(4).length; i++)
                    Marker(
                      point: LatLng(
                        baseLat + (i.isEven ? 0.035 : -0.03) * (i + 1),
                        baseLng + (i.isOdd ? 0.04 : -0.035) * (i + 1),
                      ),
                      width: 110,
                      height: 30,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: V3Palette.oceanTeal,
                          borderRadius: BorderRadius.circular(100),
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: Center(
                          child: Text(
                            pinnedLabels[i],
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          Positioned(
            left: 8,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(
                color: V3Palette.card.withValues(alpha: 0.9),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: V3Palette.border),
              ),
              child: const Text(
                '© OpenStreetMap',
                style: TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w600,
                  color: V3Palette.mutedInk,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact expandable Travel Footprint card embedded in [ProfileV3View].
class TravelFootprintMapCard extends StatelessWidget {
  final List<TripGeoPin> pins;
  final VoidCallback onExpandFullScreen;

  const TravelFootprintMapCard({
    super.key,
    required this.pins,
    required this.onExpandFullScreen,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: V3Palette.card,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: V3Palette.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A0F172A),
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.public_rounded, size: 18, color: V3Palette.oceanTeal),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Travel Footprint',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: V3Palette.obsidian,
                      ),
                    ),
                    Text(
                      '${pins.length} destinations pinned',
                      style: const TextStyle(
                        fontSize: 12,
                        color: V3Palette.mutedInk,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton.icon(
                onPressed: onExpandFullScreen,
                icon: const Icon(Icons.open_in_full_rounded, size: 15),
                label: const Text(
                  'Expand',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TravelFootprintMap(pins: pins, height: 210),
        ],
      ),
    );
  }
}

/// Full-screen interactive Travel Footprint view opened from Trips header or Profile.
class TravelFootprintFullScreenView extends StatelessWidget {
  final List<TripGeoPin> pins;

  const TravelFootprintFullScreenView({super.key, required this.pins});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: V3Palette.canvas,
      appBar: AppBar(
        backgroundColor: V3Palette.canvas,
        elevation: 0,
        title: const Text(
          'Travel Footprint',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: V3Palette.obsidian,
          ),
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: V3Palette.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: V3Palette.border),
              ),
              child: Row(
                children: [
                  const Icon(Icons.pin_drop_rounded, color: V3Palette.oceanTeal, size: 18),
                  const SizedBox(width: 8),
                  Text(
                    '${pins.length} destinations • Tap any pin to preview memories',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: V3Palette.obsidian,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) => TravelFootprintMap(
                  pins: pins,
                  height: constraints.maxHeight,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showFootprintPinPreviewSheet(
  BuildContext context,
  TripGeoPin pin,
) async {
  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Material(
      color: V3Palette.card,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: V3Palette.oceanTealSoft,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Icon(
                    Icons.place_rounded,
                    color: V3Palette.oceanTeal,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        pin.tripName,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: V3Palette.obsidian,
                        ),
                      ),
                      Text(
                        '${pin.destinationName} • ${pin.dateLabel} • ${pin.memoryCount} memories',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: V3Palette.mutedInk,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (pin.photoPaths.isNotEmpty) ...[
              const SizedBox(height: 14),
              SizedBox(
                height: 86,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: pin.photoPaths.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (_, idx) => V3PhotoAttachmentTile(
                    path: pin.photoPaths[idx],
                    index: idx,
                    width: 124,
                    height: 86,
                    borderRadius: 12,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: V3Palette.obsidian,
                  shape: const StadiumBorder(),
                ),
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
