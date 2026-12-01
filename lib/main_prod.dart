import 'app_bootstrap.dart';
import 'core/config/app_config.dart';

/// Production flavor (`AppFlavor.main`, `com.nirniq.kith`) entrypoint.
Future<void> main() async {
  AppConfig.setFlavor(AppFlavor.main);
  await bootstrapAndRunKithApp(AppFlavor.main);
}
