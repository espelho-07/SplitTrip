import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../models/v3_models.dart';
import '../../state/v3_social_controller.dart';
import '../../theme/v3_palette.dart';
import '../home_v3_shell.dart';
import '../intro/kith_v3_hero_intro.dart';
import 'widgets_gallery_v3_view.dart';

/// Full-Screen Editorial Settings Page for Kith v3.
class SettingsV3View extends StatefulWidget {
  const SettingsV3View({super.key});

  @override
  State<SettingsV3View> createState() => _SettingsV3ViewState();
}

class _SettingsV3ViewState extends State<SettingsV3View> {
  late final TextEditingController _nameController;
  late final TextEditingController _bioController;
  late final TextEditingController _cityController;
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    final profile = context.read<V3SocialController>().profile;
    _nameController = TextEditingController(text: profile.displayName);
    _bioController = TextEditingController(text: profile.bio);
    _cityController = TextEditingController(text: profile.homeCity);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _bioController.dispose();
    _cityController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<V3SocialController>();
    final profile = controller.profile;
    final pending = controller.pendingOutboxCount;
    final lastSync = controller.lastSyncAt;
    final lastSyncLabel = lastSync == null
        ? 'Not synced yet'
        : DateFormat('d MMM • h:mm a').format(lastSync);

    return Scaffold(
      backgroundColor: V3Palette.canvas,
      appBar: AppBar(
        title: const Text('Settings'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 40),
        children: [
          // 1. Profile & Kith ID Card
          _SettingsSectionCard(
            title: 'Profile & Kith ID',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                GestureDetector(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: profile.kithId));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Copied ${profile.kithId}')),
                    );
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: V3Palette.porcelain,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: V3Palette.borderStrong),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.badge_outlined,
                          size: 18,
                          color: V3Palette.stormyTeal,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            profile.kithId,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              color: V3Palette.black,
                            ),
                          ),
                        ),
                        const Text(
                          'Copy',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: V3Palette.stormyTeal,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(labelText: 'Display Name'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _cityController,
                  decoration: const InputDecoration(labelText: 'Home City'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _bioController,
                  maxLines: 2,
                  decoration: const InputDecoration(labelText: 'Travel Bio'),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: V3Palette.black,
                    foregroundColor: V3Palette.porcelain,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () {
                    controller.updateProfile(
                      displayName: _nameController.text,
                      bio: _bioController.text,
                      homeCity: _cityController.text,
                    );
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Profile updated')),
                    );
                  },
                  child: const Text('Save Profile'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 2. Default Privacy & Smart Media Controls
          _SettingsSectionCard(
            title: 'Privacy & Smart Media',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Default Diary Privacy',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: V3Palette.bodyInk,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _PrivacyPill(
                      label: 'Private Vault',
                      selected: controller.defaultDiaryVisibility ==
                          DiaryVisibility.privateOnly,
                      onTap: () => controller.setDefaultDiaryVisibility(
                        DiaryVisibility.privateOnly,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _PrivacyPill(
                      label: 'Trip Friends',
                      selected: controller.defaultDiaryVisibility ==
                          DiaryVisibility.tripMembers,
                      onTap: () => controller.setDefaultDiaryVisibility(
                        DiaryVisibility.tripMembers,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  activeTrackColor: V3Palette.stormyTeal,
                  title: const Text(
                    'Auto-Scan Gallery by Trip Dates & GPS',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  value: controller.autoScanGallery,
                  onChanged: controller.setAutoScanGallery,
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  activeTrackColor: V3Palette.stormyTeal,
                  title: const Text(
                    'On-Device Face Clustering',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  value: controller.faceClusteringEnabled,
                  onChanged: controller.setFaceClusteringEnabled,
                ),
                TextButton.icon(
                  onPressed: () {
                    controller.clearLocalFaceIndex();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Local face index cleared')),
                    );
                  },
                  icon: const Icon(
                    Icons.delete_sweep_outlined,
                    color: V3Palette.stormyTeal,
                    size: 18,
                  ),
                  label: const Text(
                    'Clear Local Face Index',
                    style: TextStyle(
                      color: V3Palette.stormyTeal,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 3. Sync, Backup & Storage Status
          _SettingsSectionCard(
            title: 'Sync, Backup & Storage',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: pending == 0
                            ? V3Palette.emeraldSoft
                            : V3Palette.amberSoft,
                        borderRadius: BorderRadius.circular(100),
                      ),
                      child: Text(
                        '$pending pending',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: pending == 0
                              ? V3Palette.hunterGreen
                              : V3Palette.amber,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Last sync: $lastSyncLabel',
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: V3Palette.mutedInk,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: V3Palette.stormyTeal,
                    foregroundColor: V3Palette.porcelain,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: _syncing
                      ? null
                      : () async {
                          setState(() => _syncing = true);
                          final count = await controller.syncPendingChanges();
                          if (!context.mounted) return;
                          setState(() => _syncing = false);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                count > 0
                                    ? 'Synced $count pending changes'
                                    : 'Everything is up to date',
                              ),
                            ),
                          );
                        },
                  icon: const Icon(Icons.sync_rounded, size: 18),
                  label: Text(_syncing ? 'Syncing...' : 'Force Sync Now'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: V3Palette.black,
                    side: const BorderSide(color: V3Palette.borderStrong),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () {
                    final csv = controller.exportTripArchiveCsv();
                    Clipboard.setData(ClipboardData(text: csv));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Trip archive CSV copied to clipboard'),
                      ),
                    );
                  },
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: const Text('Export Trip Archive (JSON / CSV)'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 4. Home Screen Widgets
          Material(
            color: V3Palette.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: const BorderSide(color: V3Palette.khakiBeige, width: 1),
            ),
            child: InkWell(
              key: const ValueKey('settings_home_screen_widgets_row'),
              borderRadius: BorderRadius.circular(20),
              onTap: () {
                final controller = context.read<V3SocialController>();
                Navigator.push(
                  context,
                  CupertinoPageRoute<void>(
                    builder: (_) => ChangeNotifierProvider.value(
                      value: controller,
                      child: const WidgetsGalleryV3View(),
                    ),
                  ),
                );
              },
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                child: Row(
                  children: [
                    Icon(
                      Icons.widgets_outlined,
                      size: 20,
                      color: V3Palette.stormyTeal,
                    ),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Home Screen Widgets',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: V3Palette.black,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            '3 travel widgets for trips, moments & passport',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: V3Palette.mutedInk,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: V3Palette.mutedInk,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 5. Currency & Preferences
          _SettingsSectionCard(
            title: 'Currency & Preferences',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Default Currency',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  trailing: Text(
                    '₹ INR',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: V3Palette.black,
                    ),
                  ),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  activeTrackColor: V3Palette.stormyTeal,
                  title: const Text(
                    'Haptic Feedback',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  value: controller.hapticsEnabled,
                  onChanged: controller.setHapticsEnabled,
                ),
                const SizedBox(height: 6),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: V3Palette.stormyTeal,
                    side: const BorderSide(color: V3Palette.borderStrong),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      CupertinoPageRoute<void>(
                        builder: (_) => const KithV3HeroIntro(
                          child: HomeV3Shell(),
                        ),
                      ),
                    );
                  },
                  icon: const Icon(Icons.play_circle_outline_rounded, size: 18),
                  label: const Text('Replay Intro Animation'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsSectionCard extends StatelessWidget {
  final String title;
  final Widget child;

  const _SettingsSectionCard({
    required this.title,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Material(
        color: V3Palette.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: V3Palette.borderStrong),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: V3Palette.black,
                ),
              ),
              const SizedBox(height: 12),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _PrivacyPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _PrivacyPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? V3Palette.stormyTeal : V3Palette.porcelain,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? V3Palette.stormyTeal : V3Palette.borderStrong,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: selected ? V3Palette.porcelain : V3Palette.black,
            ),
          ),
        ),
      ),
    );
  }
}
