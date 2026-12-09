import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

/// Firebase options generated from `android/app/google-services.json` for the
/// Omnime project.
///
/// These values are public by design. A Firebase client API key identifies the
/// project, it does not grant admin access. If you fork this app, run
/// `flutterfire configure` to generate your own copy before building. Never put a
/// service account key or any real secret in this file.
abstract final class DefaultFirebaseOptions {
  static const String webClientId =
      '644544810591-kdlitd02p0mrp4eoiv6vsn4njgjlp4o7.apps.googleusercontent.com';

  static FirebaseOptions get currentPlatform {
    if (kIsWeb) {
      throw UnsupportedError(
        'DefaultFirebaseOptions belum dikonfigurasi untuk Web.',
      );
    }
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      default:
        throw UnsupportedError(
          'DefaultFirebaseOptions hanya dikonfigurasi untuk Android.',
        );
    }
  }

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyCc-1l-dRtLQfqySawQjZ0PTqmvtD7Sbiw',
    appId: '1:644544810591:android:23910d56d4100639be95ea',
    messagingSenderId: '644544810591',
    projectId: 'omnime-7a477',
    storageBucket: 'omnime-7a477.firebasestorage.app',
  );
}
