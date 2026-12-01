import 'app_bootstrap.dart';
import 'core/config/app_config.dart';

/// Beta flavor (`AppFlavor.beta`, `com.nirniq.kith.beta`) entrypoint.
Future<void> main() async {
  AppConfig.setFlavor(AppFlavor.beta);
  await bootstrapAndRunKithApp(AppFlavor.beta);
}
