import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/v3_widget_deep_link_handler.dart';
import '../state/v3_social_controller.dart';
import '../theme/v3_palette.dart';
import '../widgets/v3_morphing_bottom_bar.dart';
import 'communities/communities_v3_view.dart';
import 'communities/community_detail_v3_view.dart';
import 'explore/explore_v3_view.dart';
import 'profile/profile_v3_view.dart';
import 'trip/trip_v3_workspace.dart';
import 'trip/trips_hub_v3_view.dart';

/// Kith v3 Isolated 4-Tab iOS Editorial Shell:
/// `Explore` | `Communities` | `Trips` | `Profile`
class HomeV3Shell extends StatefulWidget {
  const HomeV3Shell({super.key});

  @override
  State<HomeV3Shell> createState() => _HomeV3ShellState();
}

class _HomeV3ShellState extends State<HomeV3Shell> {
  int _tabIndex = 0;
  int _footprintFocusTrigger = 0;
  String? _pendingColdStartDeepLink;

  @override
  void initState() {
    super.initState();
    V3WidgetDeepLinkHandler.attachWarmListener(_handleIncomingDeepLink);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initColdStartDeepLink());
  }

  @override
  void dispose() {
    V3WidgetDeepLinkHandler.detachWarmListener();
    super.dispose();
  }

  Future<void> _initColdStartDeepLink() async {
    final initial = await V3WidgetDeepLinkHandler.consumeInitialDeepLink();
    if (!mounted || initial == null || initial.isEmpty) return;
    _handleIncomingDeepLink(initial);
  }

  void _handleIncomingDeepLink(String rawUri) {
    if (!mounted) return;
    final controller = context.read<V3SocialController>();
    if (controller.isLoading) {
      _pendingColdStartDeepLink = rawUri;
      controller.addListener(_onControllerReadyForDeepLink);
      return;
    }
    _dispatchDeepLink(rawUri);
  }

  void _onControllerReadyForDeepLink() {
    if (!mounted) return;
    final controller = context.read<V3SocialController>();
    if (!controller.isLoading && _pendingColdStartDeepLink != null) {
      final uri = _pendingColdStartDeepLink!;
      _pendingColdStartDeepLink = null;
      controller.removeListener(_onControllerReadyForDeepLink);
      _dispatchDeepLink(uri);
    }
  }

  void _dispatchDeepLink(String rawUri) {
    V3WidgetDeepLinkHandler.dispatchUri(
      context,
      rawUri,
      onSelectTripsTab: () {
        if (mounted) setState(() => _tabIndex = 2);
      },
      onSelectProfileFootprint: () {
        if (mounted) {
          setState(() {
            _tabIndex = 3;
            _footprintFocusTrigger++;
          });
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: V3Palette.canvas,
      body: SafeArea(
        child: IndexedStack(
          index: _tabIndex,
          children: [
            ExploreV3View(
              onOpenTrip: () {
                final controller = context.read<V3SocialController>();
                final tripId = controller.activeUpcomingTrip?.id;
                Navigator.push(
                  context,
                  CupertinoPageRoute<void>(
                    builder: (_) => ChangeNotifierProvider.value(
                      value: controller,
                      child: TripV3Workspace(tripId: tripId),
                    ),
                  ),
                );
              },
              onOpenCommunity: (commSlugOrId) {
                final controller = context.read<V3SocialController>();
                Navigator.push(
                  context,
                  CupertinoPageRoute<void>(
                    builder: (_) => ChangeNotifierProvider.value(
                      value: controller,
                      child: CommunityDetailV3View(communityId: commSlugOrId),
                    ),
                  ),
                );
              },
            ),
            const CommunitiesV3View(),
            const TripsHubV3View(),
            ProfileV3View(footprintFocusTrigger: _footprintFocusTrigger),
          ],
        ),
      ),
      bottomNavigationBar: V3MorphingBottomBar(
        selectedIndex: _tabIndex,
        onSelected: (idx) => setState(() => _tabIndex = idx),
        items: const [
          V3MorphingTabItem(
            icon: Icons.explore_outlined,
            activeIcon: Icons.explore_rounded,
            label: 'Explore',
          ),
          V3MorphingTabItem(
            icon: Icons.public_outlined,
            activeIcon: Icons.public_rounded,
            label: 'Communities',
          ),
          V3MorphingTabItem(
            icon: Icons.luggage_outlined,
            activeIcon: Icons.luggage_rounded,
            label: 'Trips',
          ),
          V3MorphingTabItem(
            icon: Icons.person_outline_rounded,
            activeIcon: Icons.person_rounded,
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}
