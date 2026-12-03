import 'package:easy_ads_flutter/easy_ads_flutter.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:google_mobile_ads/src/ad_instance_manager.dart';

void main() {
  const gmaChannelName = 'plugins.flutter.io/google_mobile_ads';
  final gmaCodec = StandardMethodCodec(AdMessageCodec());

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(gmaChannelName, gmaCodec), null);
  });

  testWidgets(
      'EasyAdmobBannerAd catches PlatformException from BannerAd.load without crashing',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      MethodChannel(gmaChannelName, gmaCodec),
      (MethodCall call) async {
        if (call.method == 'loadBannerAd') {
          throw PlatformException(
            code: 'error',
            message:
                'MobileAds.initialize must be called before using the Google Mobile Ads SDK.',
          );
        }
        return null;
      },
    );

    var failedMessage = '';
    final banner = EasyAds.instance.createBanner(
      adNetwork: AdNetwork.admob,
      adSize: AdSize.banner,
      adId: 'ca-app-pub-3940256099942544/6300978111',
      adIdName: 'bannerSplash',
      isCollapsible: false,
    );
    expect(banner, isNotNull);
    banner!.onAdFailedToLoad = (_, _, _, msg) {
      failedMessage = msg;
    };

    await banner.load();

    expect(banner.isAdLoading, isFalse);
    expect(banner.isAdLoaded, isFalse);
    expect(banner.isAdLoadedFailed, isTrue);
    expect(failedMessage, contains('MobileAds.initialize'));
  });

  testWidgets(
      'EasyAdmobNativeAd catches PlatformException from NativeAd.load without crashing',
      (tester) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      MethodChannel(gmaChannelName, gmaCodec),
      (MethodCall call) async {
        if (call.method == 'loadNativeAd') {
          throw PlatformException(
            code: 'error',
            message:
                'MobileAds.initialize must be called before using the Google Mobile Ads SDK.',
          );
        }
        return null;
      },
    );

    var failedMessage = '';
    final nativeAd = EasyAds.instance.createNative(
      adNetwork: AdNetwork.admob,
      factoryId: 'listTile',
      adId: 'ca-app-pub-3940256099942544/2247696110',
      adIdName: 'nativeAll',
      height: 120,
    );
    expect(nativeAd, isNotNull);
    nativeAd!.onAdFailedToLoad = (_, _, _, msg) {
      failedMessage = msg;
    };

    await nativeAd.load();

    expect(nativeAd.isAdLoading, isFalse);
    expect(nativeAd.isAdLoaded, isFalse);
    expect(nativeAd.isAdLoadedFailed, isTrue);
    expect(failedMessage, contains('MobileAds.initialize'));
  });

  test('EasyAds initializedListenable matches isInitialized initially', () {
    expect(
      EasyAds.instance.initializedListenable.value,
      equals(EasyAds.instance.isInitialized),
    );
  });
}
