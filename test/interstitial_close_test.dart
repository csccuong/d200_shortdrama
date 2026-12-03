import 'package:easy_ads_flutter/easy_ads_flutter.dart';
import 'package:easy_ads_flutter/src/utils/easy_interstitial_ad_splash_with_2_id.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:google_mobile_ads/src/ad_instance_manager.dart';

void main() {
  const gmaChannelName = 'plugins.flutter.io/google_mobile_ads';
  final gmaCodec = StandardMethodCodec(AdMessageCodec());
  int? lastLoadedAdId;

  Future<void> emitGmaAdEvent(int adId, String eventName) async {
    final data = gmaCodec.encodeMethodCall(
      MethodCall('onAdEvent', <dynamic, dynamic>{
        'adId': adId,
        'eventName': eventName,
      }),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(gmaChannelName, data, (_) {});
  }

  setUp(() {
    lastLoadedAdId = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      MethodChannel(gmaChannelName, gmaCodec),
      (MethodCall call) async {
        if (call.method == 'loadInterstitialAd') {
          lastLoadedAdId = (call.arguments as Map)['adId'] as int?;
        }
        return null;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(gmaChannelName, gmaCodec), null);
    EasyAds.adEnabledChecker = null;
    EasyAds.adIdResolver = null;
    EasyAds.instance.setFullscreenAdShowing(false);
    EasyAds.instance.setPremiumUser(false);
    EasyAds.instance.clearInterstitialAdCache();
  });

  testWidgets(
      'EasyInterstitialAd removes only its own route on dismiss even when overlay is above it',
      (tester) async {
    EasyAds.adEnabledChecker = (_, _, _) => true;
    var dismissedCount = 0;
    late BuildContext homeContext;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            homeContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    EasyAds.instance.showInterstitialAd(
      homeContext,
      adId: 'ca-app-pub-3940256099942544/1033173712',
      adIdName: 'interAll',
      adDissmissed: () => dismissedCount++,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(EasyInterstitialAd), findsOneWidget);
    expect(EasyAds.instance.isFullscreenAdShowing, isTrue);

    // Simulate an unrelated overlay (e.g. NoInternetDialog) above the ad route
    Navigator.of(homeContext).push(
      RawDialogRoute<void>(
        pageBuilder: (_, _, _) => const Text('OverlayDialog'),
      ),
    );
    await tester.pump();
    expect(find.text('OverlayDialog'), findsOneWidget);

    final cachedInter = EasyAds.instance.getCachedInterstitialAd('interAll');
    expect(cachedInter, isNotNull);
    cachedInter!.onAdDismissed?.call(
      AdNetwork.admob,
      AdUnitType.interstitial,
      Object(),
    );

    await tester.pump();
    await tester.pumpAndSettle();

    expect(dismissedCount, 1);
    expect(EasyAds.instance.isFullscreenAdShowing, isFalse);
    expect(find.byType(EasyInterstitialAd), findsNothing);
    expect(find.text('OverlayDialog'), findsOneWidget);
  });

  testWidgets(
      'EasyInterstitialAdSplashWith2Id pops its route on adDismissed so pushReplacement disposes Splash cleanly',
      (tester) async {
    EasyAds.adEnabledChecker = (_, _, _) => true;
    late BuildContext splashContext;
    var splashDisposed = false;
    var dismissedCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: _SplashProbe(
          onReady: (ctx) => splashContext = ctx,
          onDispose: () => splashDisposed = true,
        ),
      ),
    );

    void finish() {
      dismissedCount++;
      if (!splashContext.mounted) return;
      Navigator.of(splashContext).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('NextScreen')),
        ),
      );
    }

    EasyAds.instance.showInterstitialAdSplashWith2Id(
      splashContext,
      interSplashHigh: 'ca-app-pub-3940256099942544/1033173712',
      interSplashAll: 'ca-app-pub-3940256099942544/1033173712',
      interSplashHighName: 'interSplashHigh',
      interSplashAllName: 'interSplash',
      adDissmissed: finish,
      onFailed: finish,
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(EasyInterstitialAdSplashWith2Id), findsOneWidget);
    expect(lastLoadedAdId, isNotNull);

    final loadedId = lastLoadedAdId!;
    await emitGmaAdEvent(loadedId, 'onAdLoaded');
    await tester.pump(const Duration(milliseconds: 100));
    await emitGmaAdEvent(loadedId, 'onAdShowedFullScreenContent');
    await tester.pump(const Duration(milliseconds: 50));
    await emitGmaAdEvent(loadedId, 'onAdDismissedFullScreenContent');
    await tester.pump();
    await tester.pumpAndSettle();

    expect(dismissedCount, 1);
    expect(find.byType(EasyInterstitialAdSplashWith2Id), findsNothing);
    expect(find.text('NextScreen'), findsOneWidget);
    expect(splashDisposed, isTrue);
    expect(EasyAds.instance.isFullscreenAdShowing, isFalse);
  });

  testWidgets(
      'EasyInterstitialAdSplashWith2Id pops its route when all ads time out',
      (tester) async {
    EasyAds.adEnabledChecker = (_, _, _) => true;
    late BuildContext splashContext;
    var splashDisposed = false;
    var failedCount = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: _SplashProbe(
          onReady: (ctx) => splashContext = ctx,
          onDispose: () => splashDisposed = true,
        ),
      ),
    );

    void finish() {
      failedCount++;
      if (!splashContext.mounted) return;
      Navigator.of(splashContext).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('NextScreen')),
        ),
      );
    }

    EasyAds.instance.showInterstitialAdSplashWith2Id(
      splashContext,
      interSplashHigh: 'ca-app-pub-3940256099942544/1033173712',
      interSplashAll: 'ca-app-pub-3940256099942544/1033173712',
      interSplashHighName: 'interSplashHigh',
      interSplashAllName: 'interSplash',
      adDissmissed: finish,
      onFailed: finish,
    );

    await tester.pump();
    await tester.pump(const Duration(seconds: 7));
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();

    expect(failedCount, 1);
    expect(find.byType(EasyInterstitialAdSplashWith2Id), findsNothing);
    expect(find.text('NextScreen'), findsOneWidget);
    expect(splashDisposed, isTrue);
    expect(EasyAds.instance.isFullscreenAdShowing, isFalse);
  });
}

class _SplashProbe extends StatefulWidget {
  final ValueChanged<BuildContext> onReady;
  final VoidCallback onDispose;

  const _SplashProbe({
    required this.onReady,
    required this.onDispose,
  });

  @override
  State<_SplashProbe> createState() => _SplashProbeState();
}

class _SplashProbeState extends State<_SplashProbe> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onReady(context);
    });
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Text('SplashProbe'));
  }
}
