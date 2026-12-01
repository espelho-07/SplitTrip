import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';
import '../../models/v3_models.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';
import 'trip_v3_workspace.dart';

/// Full-Screen Editorial "Create New Trip" Page for Kith v3.
class CreateTripV3Page extends StatefulWidget {
  final bool openWorkspaceOnCreate;

  const CreateTripV3Page({
    super.key,
    this.openWorkspaceOnCreate = true,
  });

  @override
  State<CreateTripV3Page> createState() => _CreateTripV3PageState();
}

class _CreateTripV3PageState extends State<CreateTripV3Page> {
  static const List<String> _featuredDestinations = [
    'Goa',
    'Manali',
    'Spiti Valley',
    'Jaipur',
    'Varkala',
  ];

  final _nameController = TextEditingController();
  final _destController = TextEditingController(text: 'Goa');
  final _mateController = TextEditingController();
  final MapController _mapController = MapController();

  DateTime _startDate = DateTime.now();
  DateTime _endDate = DateTime.now().add(const Duration(days: 2));
  final Set<String> _selectedMates = {};
  final List<String> _customMates = [];

  @override
  void dispose() {
    _nameController.dispose();
    _destController.dispose();
    _mateController.dispose();
    _mapController.dispose();
    super.dispose();
  }

  int get _dayCount =>
      (_endDate.difference(_startDate).inDays + 1).clamp(1, 30);

  String get _invitePreview {
    final cleanDest = _destController.text.trim().isEmpty
        ? 'GOA'
        : _destController.text.trim();
    final prefix = cleanDest
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z]'), '')
        .padRight(3, 'X')
        .substring(0, 3);
    return '${prefix}402';
  }

  void _selectDestination(String dest) {
    setState(() {
      _destController.text = dest;
      if (_nameController.text.trim().isEmpty) {
        _nameController.text = '$dest Trip';
      }
    });
    final resolved = DestinationGeoLookup.resolve(dest);
    try {
      _mapController.move(LatLng(resolved.lat, resolved.lng), 9.5);
    } catch (_) {}
  }

  Future<void> _pickDateRange() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2024),
      lastDate: DateTime(2030),
      initialDateRange: DateTimeRange(start: _startDate, end: _endDate),
    );
    if (picked != null && mounted) {
      setState(() {
        _startDate = picked.start;
        _endDate = picked.end;
      });
    }
  }

  void _submitTrip(V3SocialController controller) {
    final dest = _destController.text.trim().isEmpty
        ? 'Goa'
        : _destController.text.trim();
    final name = _nameController.text.trim().isEmpty
        ? '$dest Escape'
        : _nameController.text.trim();

    final trip = controller.createTrip(
      name: name,
      destinationTag: dest,
      startDate: _startDate,
      endDate: _endDate,
      friendInputs: [..._selectedMates, ..._customMates],
    );

    if (!mounted) return;
    if (widget.openWorkspaceOnCreate) {
      Navigator.of(context).pushReplacement(
        CupertinoPageRoute<void>(
          builder: (_) => ChangeNotifierProvider.value(
            value: controller,
            child: TripV3Workspace(tripId: trip.id),
          ),
        ),
      );
    } else {
      Navigator.of(context).pop(trip);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<V3SocialController>();
    final resolvedGeo = DestinationGeoLookup.resolve(_destController.text);
    final center = LatLng(resolvedGeo.lat, resolvedGeo.lng);
    final fmt = DateFormat('d MMM');

    return Scaffold(
      backgroundColor: V3Palette.canvas,
      appBar: AppBar(
        title: const Text('Create New Trip'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 110),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
          // 1. Destination & Interactive OpenStreetMap Mini-Preview
          RepaintBoundary(
            child: Container(
              height: 156,
              decoration: BoxDecoration(
                color: V3Palette.porcelain,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: V3Palette.borderStrong),
              ),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: center,
                      initialZoom: 9.5,
                      interactionOptions: const InteractionOptions(
                        flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag,
                      ),
                    ),
                    children: [
                      TileLayer(
                        urlTemplate:
                            'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}@2x.png',
                        userAgentPackageName: 'com.nirniq.kith',
                        errorTileCallback: (_, _, _) {},
                      ),
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: center,
                            width: 36,
                            height: 36,
                            child: Container(
                              decoration: BoxDecoration(
                                color: V3Palette.stormyTeal,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: V3Palette.porcelain,
                                  width: 2.5,
                                ),
                              ),
                              child: const Icon(
                                Icons.location_on_rounded,
                                color: V3Palette.porcelain,
                                size: 18,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  Positioned(
                    left: 12,
                    bottom: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: V3Palette.porcelain,
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(color: V3Palette.borderStrong),
                      ),
                      child: Text(
                        '📍 ${resolvedGeo.label}',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: V3Palette.black,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),

          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final dest in _featuredDestinations)
                ChoiceChip(
                  label: Text(dest),
                  selected: _destController.text.trim().toLowerCase() ==
                      dest.toLowerCase(),
                  selectedColor: V3Palette.stormyTeal,
                  labelStyle: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: _destController.text.trim().toLowerCase() ==
                            dest.toLowerCase()
                        ? V3Palette.porcelain
                        : V3Palette.black,
                  ),
                  backgroundColor: V3Palette.porcelain,
                  side: const BorderSide(color: V3Palette.borderStrong),
                  onSelected: (_) => _selectDestination(dest),
                ),
            ],
          ),
          const SizedBox(height: 14),

          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: V3Palette.card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: V3Palette.borderStrong),
            ),
            child: Column(
              children: [
                TextField(
                  controller: _destController,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: 'Destination',
                    hintText: 'Goa, Manali, Varkala, or custom city',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Trip Name',
                    hintText: 'e.g. Goa Coastal Escape',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 2. Interactive Date Range & Revolut-Style Animated Day Preview
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: V3Palette.card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: V3Palette.borderStrong),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: GestureDetector(
                        onTap: _pickDateRange,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Trip Dates',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: V3Palette.mutedInk,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${fmt.format(_startDate)} → ${fmt.format(_endDate)} • $_dayCount ${_dayCount == 1 ? 'Day' : 'Days'}',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: V3Palette.black,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('create_trip_remove_day'),
                      onPressed: _dayCount > 1
                          ? () => setState(
                                () => _endDate =
                                    _endDate.subtract(const Duration(days: 1)),
                              )
                          : null,
                      icon: const Icon(Icons.remove_circle_outline_rounded),
                    ),
                    IconButton(
                      key: const ValueKey('create_trip_add_day'),
                      onPressed: () => setState(
                        () => _endDate = _endDate.add(const Duration(days: 1)),
                      ),
                      icon: const Icon(
                        Icons.add_circle_outline_rounded,
                        color: V3Palette.stormyTeal,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                AnimatedSize(
                  duration: const Duration(milliseconds: 260),
                  curve: Curves.easeOutQuart,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (int d = 1; d <= _dayCount.clamp(1, 10); d++)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: V3Palette.oceanTealSoft,
                            borderRadius: BorderRadius.circular(100),
                          ),
                          child: Text(
                            'Day $d',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: V3Palette.stormyTeal,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 3. Trip Squad & Auto-Generated 6-Char Invite Code Preview
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: V3Palette.card,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: V3Palette.borderStrong),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Text(
                      'Trip Squad',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                        color: V3Palette.black,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: V3Palette.porcelain,
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(color: V3Palette.borderStrong),
                      ),
                      child: Text(
                        'Code: $_invitePreview',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          color: V3Palette.stormyTeal,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final f in controller.friends)
                      FilterChip(
                        label: Text(f.displayName.split(' ').first),
                        selected: _selectedMates.contains(f.kithId),
                        selectedColor: V3Palette.stormyTeal,
                        labelStyle: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: _selectedMates.contains(f.kithId)
                              ? V3Palette.porcelain
                              : V3Palette.black,
                        ),
                        onSelected: (sel) {
                          setState(() {
                            if (sel) {
                              _selectedMates.add(f.kithId);
                            } else {
                              _selectedMates.remove(f.kithId);
                            }
                          });
                        },
                      ),
                    for (final custom in _customMates)
                      Chip(
                        label: Text(custom),
                        onDeleted: () => setState(() => _customMates.remove(custom)),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _mateController,
                        decoration: const InputDecoration(
                          hintText: 'Add Friend (Kith ID or Name)',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: V3Palette.stormyTeal,
                        foregroundColor: V3Palette.porcelain,
                      ),
                      onPressed: () {
                        final txt = _mateController.text.trim();
                        if (txt.isEmpty) return;
                        setState(() {
                          _customMates.add(txt);
                          _mateController.clear();
                        });
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: V3Palette.black,
              foregroundColor: V3Palette.porcelain,
              padding: const EdgeInsets.symmetric(vertical: 16),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
            ),
            onPressed: () => _submitTrip(controller),
            child: const Text(
              'Create Trip',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ),
    );
  }
}
