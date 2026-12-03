import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dxx_shortdrama/core/constants/app_constants.dart';
import 'package:dxx_shortdrama/core/di/injection.dart';
import 'package:dxx_shortdrama/core/utils/screen_utils.dart';
import 'package:dxx_shortdrama/services/network_connectivity_service.dart';
import 'package:dxx_shortdrama/widgets/no_internet_dialog.dart';
import 'package:dxx_shortdrama/widgets/no_internet_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late StreamController<List<ConnectivityResult>> connectivityController;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConstants.selectedLanguageCode = 'en';
    await setupDependencies();
    await NetworkConnectivityService.instance.resetForTest();
    connectivityController =
        StreamController<List<ConnectivityResult>>.broadcast();
  });

  tearDown(() async {
    await connectivityController.close();
    await NetworkConnectivityService.instance.resetForTest();
  });

  Widget buildTestApp(GlobalKey<NavigatorState> navigatorKey) {
    return ProviderScope(
      child: ScreenUtilInit(
        designSize: AppScreenUtils.designSize,
        minTextAdapt: true,
        builder: (_, _) {
          return MaterialApp(
            navigatorKey: navigatorKey,
            theme: AppTheme.darkTheme,
            builder: (context, child) => NoInternetGate(
              navigatorKey: navigatorKey,
              child: child ?? const SizedBox.shrink(),
            ),
            home: const Scaffold(
              body: Center(child: Text('Online Content')),
            ),
          );
        },
      ),
    );
  }

  testWidgets(
    'NoInternetGate blocks app with non-dismissible dialog when offline and dismisses on recovery',
    (WidgetTester tester) async {
      var probeOnline = false;
      final navKey = GlobalKey<NavigatorState>();
      final service = NetworkConnectivityService.instance;
      service.debugProbeOverride = () async => probeOnline;
      service.debugConnectivityStreamOverride = connectivityController.stream;

      await tester.pumpWidget(buildTestApp(navKey));
      await tester.pumpAndSettle();

      // Dialog should be visible when offline
      expect(find.byType(NoInternetDialog), findsOneWidget);
      expect(find.text('No Internet Connection'), findsOneWidget);
      expect(find.byKey(const ValueKey('no_internet_retry_button')), findsOneWidget);

      // Tap outside the dialog -> must NOT dismiss
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(find.byType(NoInternetDialog), findsOneWidget);

      // System back / handlePopRoute -> must NOT dismiss (PopScope canPop: false)
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(NoInternetDialog), findsOneWidget);

      // maybePop is intercepted by PopScope(canPop: false) without popping the dialog
      final handled = await navKey.currentState!.maybePop();
      await tester.pumpAndSettle();
      expect(handled, isTrue);
      expect(find.byType(NoInternetDialog), findsOneWidget);

      // Tap Retry while still offline -> stays blocked
      await tester.tap(find.byKey(const ValueKey('no_internet_retry_button')));
      await tester.pumpAndSettle();
      expect(find.byType(NoInternetDialog), findsOneWidget);

      // Restore internet and tap Retry -> dialog closes automatically
      probeOnline = true;
      await tester.tap(find.byKey(const ValueKey('no_internet_retry_button')));
      await tester.pumpAndSettle();
      expect(find.byType(NoInternetDialog), findsNothing);
      expect(find.text('Online Content'), findsOneWidget);

      // Drop connectivity via stream -> dialog re-appears
      probeOnline = false;
      connectivityController.add([ConnectivityResult.none]);
      await tester.pumpAndSettle();
      expect(find.byType(NoInternetDialog), findsOneWidget);

      // Recover connectivity via stream -> dialog auto-closes
      probeOnline = true;
      connectivityController.add([ConnectivityResult.wifi]);
      await tester.pumpAndSettle();
      expect(find.byType(NoInternetDialog), findsNothing);
    },
  );
}
