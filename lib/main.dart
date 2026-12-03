import 'dart:async';
import 'dart:ui';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'app/app_initializer.dart';
import 'core/constants/app_constants.dart';
import 'core/di/injection.dart';
import 'core/helper/firebase_helper.dart';
import 'core/router/app_route_observer.dart';
import 'core/utils/screen_utils.dart';
import 'firebase_options.dart';
import 'fo/splash/splash_activity.dart';
import 'services/firebase_remote_config_service.dart';
import 'widgets/no_internet_gate.dart';

const String env = Environment.prod;

Future<void> main() async {
  await runZonedGuarded<Future<void>>(
    () async {
      WidgetsFlutterBinding.ensureInitialized();

      // Prevent uncaught framework/platform errors from crashing the app process.
      FlutterError.onError = (FlutterErrorDetails details) {
        debugPrint('FlutterError: ${details.exceptionAsString()}');
        unawaited(FirebaseHelper.recordFlutterError(details));
      };
      PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
        debugPrint('PlatformDispatcher error: $error');
        unawaited(FirebaseHelper.recordError(error, stack, fatal: true));
        return true;
      };

      // Bound decoded image memory to avoid Android OOM / LMKT kills on long feeds.
      PaintingBinding.instance.imageCache
        ..maximumSize = 120
        ..maximumSizeBytes = 80 << 20;

      try {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        ).timeout(const Duration(seconds: 5));
        await Future.wait([
          FirebaseRemoteConfigService.initFirebaseRemoteConfig(),
          FirebaseHelper.initCrashlytics(),
        ]);
      } catch (e) {
        debugPrint('Firebase initialization skipped/error: $e');
      }
      await setupDependencies();
      await AppInitializer.init(
        navigatorKey: inject<AppNavigationService>().navigatorKey,
      );
      await AppScreenUtils.configureSystemUI();
      runApp(const DramaApp());
    },
    (Object error, StackTrace stack) {
      debugPrint('Uncaught zone error: $error');
      unawaited(FirebaseHelper.recordError(error, stack, fatal: true));
    },
  );
}

class DramaApp extends StatelessWidget {
  final Widget? initialHome;

  const DramaApp({super.key, this.initialHome});

  @override
  Widget build(BuildContext context) {
    ensureDependenciesRegistered();
    final navService = inject<AppNavigationService>();

    return ProviderScope(
      key: const ValueKey('riverpod_root_scope'),
      child: ScreenUtilInit(
        designSize: AppScreenUtils.designSize,
        minTextAdapt: true,
        splitScreenMode: true,
        builder: (context, child) {
          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: AppScreenUtils.systemUiOverlayStyle,
            child: MaterialApp(
              key: const ValueKey('riverpod_material_app_5tabs') ,
              navigatorKey: navService.navigatorKey,
              navigatorObservers: [AppRouteObserver()],
              title: 'Dramota: Short & Dramas Reel',
              debugShowCheckedModeBanner: false,
              theme: AppTheme.darkTheme,
              builder: (context, navigatorChild) => NoInternetGate(
                navigatorKey: navService.navigatorKey,
                child: navigatorChild ?? const SizedBox.shrink(),
              ),
              home: child,
            ),
          );
        },
        child:
            initialHome ??
            const SplashActivity(key: ValueKey('splash_root_activity')),
      ),
    );
  }
}
