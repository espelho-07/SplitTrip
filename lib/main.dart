import 'main_prod.dart' as prod;

export 'app_bootstrap.dart' show KithApp, bootstrapAndRunKithApp;

/// Default entrypoint delegating safely to production (`main_prod.dart`).
Future<void> main() => prod.main();
