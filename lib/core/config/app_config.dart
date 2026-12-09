/// Environment-driven configuration supplied via `--dart-define`.
abstract final class AppConfig {
  static const String omnifyBaseUrl = String.fromEnvironment(
    'OMNIFY_BASE_URL',
    defaultValue: 'https://anime.omnifylabs.sbs',
  );

  static const String omnifyAppId = String.fromEnvironment(
    'OMNIFY_APP_ID',
    defaultValue: 'app_c81517baa1f9',
  );

  /// Optional Web Client ID from Firebase Console (Google Sign-In provider)
  /// used on Android to obtain an ID token accepted by Firebase Auth & JWKS.
  static const String googleServerClientId = String.fromEnvironment(
    'GOOGLE_SERVER_CLIENT_ID',
    defaultValue: '',
  );

  static bool get isApiConfigured => omnifyAppId.trim().isNotEmpty;
}
