import 'package:flutter/foundation.dart';

/// Production uses the shared HTTPS API. Local mode remains an explicit option.
class DataMode {
  @visibleForTesting
  static bool? localOverride;

  @visibleForTesting
  static bool? cloudOverride;

  static bool get cloud => cloudOverride ?? (localOverride == null &&
      const String.fromEnvironment('DATA_MODE', defaultValue: 'cloud') == 'cloud');

  static bool get phoneLocal =>
      localOverride ??
      (!cloud && !kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          const String.fromEnvironment('DATA_MODE', defaultValue: 'local') !=
              'server');
}
