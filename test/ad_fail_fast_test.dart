import 'package:dxx_shortdrama/ads/const/ad_id_name.dart';
import 'package:dxx_shortdrama/ads/placement/show_placement_ad.dart';
import 'package:dxx_shortdrama/services/firebase_remote_config_service.dart';
import 'package:easy_ads_flutter/easy_ads_flutter.dart';
import 'package:easy_ads_flutter/src/utils/easy_event_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeLoadFailAd extends EasyAdBase {
  _FakeLoadFailAd(super.adUnitId);

  @override
  AdNetwork get adNetwork => AdNetwork.admob;

  @override
  AdUnitType get adUnitType => AdUnitType.interstitial;

  @override
  bool get isAdLoaded => false;

  @override
  bool get isAdLoadedFailed => true;

  @override
  bool get isAdLoading => false;

  @override
  void dispose() {}

  @override
  Future<void> load() async {
    onAdFailedToLoad?.call(adNetwork, adUnitType, Object(), 'Fake no fill');
  }

  @override
  dynamic show() {}
}

void main() {
  const gmaChannelName = 'plugins.flutter.io/google_mobile_ads';

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(gmaChannelName, null);
    EasyAds.adEnabledChecker = null;
    EasyAds.adIdResolver = null;
    EasyAds.instance.setFullscreenAdShowing(false);
    EasyAds.instance.setPremiumUser(false);
    EasyAds.instance.clearInterstitialAdCache();
    EasyAds.instance.clearRewardAdCache();
  });

  test('EasyEventController attaches adUnitId on adFailedToLoad and earnedReward',
      () async {
    final controller = EasyEventController();
    final ad = _FakeLoadFailAd('ca-app-pub-test/inter');
    controller.setupEvents(ad);

    final events = <AdEvent>[];
    final sub = controller.onEvent.listen(events.add);

    await ad.load();
    ad.onEarnedReward?.call(AdNetwork.admob, AdUnitType.rewarded, 'coin', 1);
    await Future<void>.delayed(Duration.zero);

    expect(events.length, 2);
    expect(events[0].type, AdEventType.adFailedToLoad);
    expect(events[0].adUnitId, 'ca-app-pub-test/inter');
    expect(events[1].type, AdEventType.earnedReward);
    expect(events[1].adUnitId, 'ca-app-pub-test/inter');

    await sub.cancel();
  });

  testWidgets('Disabled placement or invalid adId skips loading dialog in 0ms',
      (tester) async {
    EasyAds.adEnabledChecker = (type, adIdName, adId) => false;

    var dismissedCalled = false;
    var failedCalled = false;
    late BuildContext capturedContext;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    EasyAds.instance.showInterstitialAd(
      capturedContext,
      adId: 'ca-app-pub-3940256099942544/1033173712',
      adIdName: 'interAll',
      adDissmissed: () => dismissedCalled = true,
    );
    final rewardStarted = EasyAds.instance.showRewardAd(
      capturedContext,
      adId: 'ca-app-pub-3940256099942544/5224354917',
      adIdName: 'rewardedAd',
      onFailed: () => failedCalled = true,
    );

    await tester.pump();
    expect(dismissedCalled, isTrue);
    expect(rewardStarted, isFalse);
    expect(failedCalled, isTrue);
    expect(find.text('Loading Ads...'), findsNothing);
    expect(EasyAds.instance.isFullscreenAdShowing, isFalse);

    // Also test empty / 'null' adUnitId when checker allows
    EasyAds.adEnabledChecker = (_, _, _) => true;
    var invalidFailed = false;
    final emptyStarted = EasyAds.instance.showRewardAd(
      capturedContext,
      adId: 'null',
      onFailed: () => invalidFailed = true,
    );
    expect(emptyStarted, isFalse);
    expect(invalidFailed, isTrue);
    expect(find.text('Loading Ads...'), findsNothing);
  });

  testWidgets(
      'AdMob LoadAdError callback closes inter & reward Loading Ads immediately without waiting timeout',
      (tester) async {
    EasyAds.adEnabledChecker = (_, _, _) => true;
    // Let GMA channel accept load calls without error so we explicitly test onAdFailedToLoad event delivery
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
      gmaChannelName,
      (_) async => const StandardMethodCodec().encodeSuccessEnvelope(null),
    );

    var interFailed = false;
    var rewardFailed = false;
    late BuildContext capturedContext;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    EasyAds.instance.showInterstitialAd(
      capturedContext,
      adId: 'ca-app-pub-3940256099942544/1033173712',
      adIdName: 'interAll',
      onFailed: () => interFailed = true,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Loading Ads...'), findsOneWidget);

    // Trigger non-Ad LoadAdError payload as AdMob does on load failure
    final cachedInter = EasyAds.instance.getCachedInterstitialAd('interAll');
    expect(cachedInter, isNotNull);
    cachedInter!.onAdFailedToLoad?.call(
      AdNetwork.admob,
      AdUnitType.interstitial,
      LoadAdError(3, 'com.google.android.gms.ads', 'No fill.', null),
      'No fill',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(interFailed, isTrue);
    expect(find.text('Loading Ads...'), findsNothing);
    expect(EasyAds.instance.isFullscreenAdShowing, isFalse);

    final started = EasyAds.instance.showRewardAd(
      capturedContext,
      adId: 'ca-app-pub-3940256099942544/5224354917',
      adIdName: 'rewardedAd',
      onFailed: () => rewardFailed = true,
    );
    expect(started, isTrue);
    expect(EasyAds.instance.isFullscreenAdShowing, isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Loading Ads...'), findsOneWidget);

    final cachedReward = EasyAds.instance.getCachedRewardAd('rewardedAd');
    expect(cachedReward, isNotNull);
    cachedReward!.onAdFailedToLoad?.call(
      AdNetwork.admob,
      AdUnitType.rewarded,
      LoadAdError(3, 'com.google.android.gms.ads', 'No fill.', null),
      'No fill',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(rewardFailed, isTrue);
    expect(find.text('Loading Ads...'), findsNothing);
    expect(EasyAds.instance.isFullscreenAdShowing, isFalse);
  });

  testWidgets(
      'PlatformException during GMA load fails fast for inter and reward',
      (tester) async {
    EasyAds.adEnabledChecker = (_, _, _) => true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
      gmaChannelName,
      (_) async => const StandardMethodCodec().encodeErrorEnvelope(
        code: 'NO_FILL',
        message: 'Simulated failure',
      ),
    );

    var interFailed = false;
    var rewardFailed = false;
    late BuildContext capturedContext;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    EasyAds.instance.showInterstitialAd(
      capturedContext,
      adId: 'ca-app-pub-3940256099942544/1033173712',
      adIdName: 'interAll',
      onFailed: () => interFailed = true,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(interFailed, isTrue);
    expect(EasyAds.instance.isFullscreenAdShowing, isFalse);

    EasyAds.instance.showRewardAd(
      capturedContext,
      adId: 'ca-app-pub-3940256099942544/5224354917',
      adIdName: 'rewardedAd',
      onFailed: () => rewardFailed = true,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(rewardFailed, isTrue);
    expect(EasyAds.instance.isFullscreenAdShowing, isFalse);
  });

  test('Remote Config defaults include appopen_resume and map appOpenResume', () {
    expect(
      FirebaseRemoteConfigService.defaultValues[
          FirebaseRemoteConfigService.appopen_resume],
      isTrue,
    );
    expect(
      FirebaseRemoteConfigService.isAdPlacementEnabled(
        adUnitType: AdUnitType.appOpen,
        adIdName: MyAdIdName.appOpenResume,
      ),
      isTrue,
    );
  });

  testWidgets(
      'awaitRewardedUnlock completes true when reward earns before or right after dismiss',
      (tester) async {
    EasyAds.adEnabledChecker = (_, _, _) => true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMessageHandler(
      gmaChannelName,
      (_) async => const StandardMethodCodec().encodeSuccessEnvelope(null),
    );

    late BuildContext capturedContext;

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            capturedContext = context;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    final unlockFuture = awaitRewardedUnlock(
      capturedContext,
      adId: 'ca-app-pub-3940256099942544/5224354917',
      adIdName: MyAdIdName.rewardedAd,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final cachedReward =
        EasyAds.instance.getCachedRewardAd(MyAdIdName.rewardedAd);
    expect(cachedReward, isNotNull);

    // Case: dismiss arrives slightly before earnedReward callback
    cachedReward!.onAdDismissed?.call(
      AdNetwork.admob,
      AdUnitType.rewarded,
      Object(),
    );
    await tester.pump(const Duration(milliseconds: 100));
    cachedReward.onEarnedReward?.call(
      AdNetwork.admob,
      AdUnitType.rewarded,
      'coin',
      1,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(await unlockFuture, isTrue);
    expect(EasyAds.instance.isFullscreenAdShowing, isFalse);
  });
}
