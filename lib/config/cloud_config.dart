import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';

/// Default settings served from Firebase Remote Config: the Lovense developer
/// token and Website Name, and the partner play relay address.
///
/// Order of use, everywhere: settings entered in the app, then these, then the
/// values built into the APK (`dart_defines.json`). An empty value here means
/// "not set" and falls through to the build-time one.
@immutable
class CloudDefaults {
  const CloudDefaults({this.lovenseToken = '', this.lovenseWebsiteName = '', this.relayUrl = ''});

  final String lovenseToken;
  final String lovenseWebsiteName;
  final String relayUrl;

  static const empty = CloudDefaults();

  bool get isEmpty => lovenseToken.isEmpty && lovenseWebsiteName.isEmpty && relayUrl.isEmpty;
}

/// Remote Config parameter names. Create these in the Firebase console
/// (Remote Config), all of type String.
abstract final class CloudKeys {
  static const lovenseToken = 'lovense_developer_token';
  static const lovenseWebsiteName = 'lovense_website_name';
  static const relayUrl = 'relay_url';
}

/// Connects to Firebase with the project's IDs from the build-time settings
/// (no google-services.json, so nothing Firebase-specific is in git), then
/// reads Remote Config.
///
/// Calls [onChange] with the cached values at once (if any), then again after
/// a fresh fetch and on every real-time update. Never throws: with no Firebase
/// IDs, no network or a broken project, the app simply keeps its other values.
class CloudConfig {
  static const _apiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const _appId = String.fromEnvironment('FIREBASE_APP_ID');
  static const _projectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static const _senderId = String.fromEnvironment('FIREBASE_SENDER_ID');

  /// Whether this build has the Firebase IDs.
  static bool get configured =>
      _apiKey.isNotEmpty && _appId.isNotEmpty && _projectId.isNotEmpty && _senderId.isNotEmpty;

  static StreamSubscription<RemoteConfigUpdate>? _updates;

  static Future<void> start(void Function(CloudDefaults) onChange) async {
    if (!configured) {
      debugPrint('Firebase not configured in this build; using app and build-time settings');
      return;
    }
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: const FirebaseOptions(
            apiKey: _apiKey,
            appId: _appId,
            projectId: _projectId,
            messagingSenderId: _senderId,
          ),
        );
      }
      final rc = FirebaseRemoteConfig.instance;
      await rc.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: const Duration(seconds: 10),
          minimumFetchInterval: kDebugMode ? Duration.zero : const Duration(hours: 1),
        ),
      );
      CloudDefaults read() => CloudDefaults(
        lovenseToken: rc.getString(CloudKeys.lovenseToken).trim(),
        lovenseWebsiteName: rc.getString(CloudKeys.lovenseWebsiteName).trim(),
        relayUrl: rc.getString(CloudKeys.relayUrl).trim(),
      );

      // Last fetched values, available offline.
      await rc.activate();
      onChange(read());

      _updates ??= rc.onConfigUpdated.listen((_) async {
        await rc.activate();
        onChange(read());
      }, onError: (Object e) => debugPrint('Remote Config updates stopped: $e'));

      await rc.fetchAndActivate();
      onChange(read());
    } catch (e) {
      debugPrint('Remote Config not loaded: $e');
    }
  }
}
