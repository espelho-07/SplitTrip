import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'v3_social/state/v3_social_controller.dart';
import 'v3_social/theme/v3_palette.dart';
import 'v3_social/views/home_v3_shell.dart';
import 'v3_social/views/intro/kith_v3_hero_intro.dart';

/// Isolated Kith v3 entrypoint (`flutter run -t lib/main_v3.dart`).
/// Leaves `main_prod.dart` and `main_beta.dart` completely untouched.
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSizeBytes = 64 << 20;

  final previousOnError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    if (kDebugMode) {
      debugPrint('[Roamore/v3] Unhandled FlutterError: ${details.exception}');
    }
    if (previousOnError != null) {
      previousOnError(details);
    } else {
      FlutterError.presentError(details);
    }
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    if (kDebugMode) {
      debugPrint('[Roamore/v3] Unhandled PlatformDispatcher error: $error');
    }
    return kReleaseMode;
  };

  runApp(const KithV3App());
}

class KithV3App extends StatelessWidget {
  final bool skipIntro;

  const KithV3App({super.key, this.skipIntro = false});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<V3SocialController>(
      create: (_) => V3SocialController(),
      child: MaterialApp(
        title: 'Roamore',
        debugShowCheckedModeBanner: false,
        theme: V3Palette.buildLightTheme(),
        home: KithV3HeroIntro(
          skipIntro: skipIntro,
          child: const HomeV3Shell(),
        ),
      ),
    );
  }
}
