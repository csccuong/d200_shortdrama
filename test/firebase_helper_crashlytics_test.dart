import 'package:dxx_shortdrama/core/helper/firebase_helper.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('FirebaseHelper Crashlytics helpers are safe no-ops in test/uninitialized env', () async {
    expect(FirebaseHelper.isReady, isFalse);
    expect(FirebaseHelper.isCrashlyticsSupported, isFalse);
    expect(FirebaseHelper.crashlyticsOrNull, isNull);

    await FirebaseHelper.initCrashlytics();
    await FirebaseHelper.recordError(
      StateError('test error'),
      StackTrace.current,
      fatal: true,
    );
    await FirebaseHelper.logCrash('breadcrumb');
    await FirebaseHelper.setCrashUserId('guest_1234');

    FlutterErrorDetails? presented;
    final previousOnPresent = FlutterError.presentError;
    FlutterError.presentError = (details) {
      presented = details;
    };
    addTearDown(() => FlutterError.presentError = previousOnPresent);

    final details = FlutterErrorDetails(
      exception: StateError('flutter framework test error'),
      stack: StackTrace.current,
    );
    await FirebaseHelper.recordFlutterError(details);
    expect(presented, same(details));
  });
}
