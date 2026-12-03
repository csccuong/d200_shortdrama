import 'dart:async';

import 'package:dio/dio.dart';
import 'package:dxx_shortdrama/core/constants/app_constants.dart';
import 'package:dxx_shortdrama/core/di/injection.dart';
import 'package:dxx_shortdrama/core/utils/screen_utils.dart';
import 'package:dxx_shortdrama/core/utils/vip_package_helper.dart';
import 'package:dxx_shortdrama/models/iap_models.dart';
import 'package:dxx_shortdrama/providers/app_providers.dart';
import 'package:dxx_shortdrama/services/api/account_api_service.dart';
import 'package:dxx_shortdrama/services/iap_service.dart';
import 'package:dxx_shortdrama/widgets/iap_subscription_footer.dart';
import 'package:dxx_shortdrama/widgets/vip_package_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAccountApiService extends Fake implements AccountApiService {
  int fetchIapCatalogCalls = 0;
  IapCatalog? catalogToReturn;
  bool shouldThrowCatalogError = false;

  @override
  Future<IapCatalog> fetchIapCatalog({String lang = 'en'}) async {
    fetchIapCatalogCalls++;
    if (shouldThrowCatalogError) {
      throw Exception('Network error');
    }
    return catalogToReturn ??
        const IapCatalog(subscriptions: IapCatalog.defaultVipSubscriptions);
  }
}

class _FakeInAppPurchase extends Fake implements InAppPurchase {
  final StreamController<List<PurchaseDetails>> _streamCtrl =
      StreamController<List<PurchaseDetails>>.broadcast();

  bool available = true;
  List<ProductDetails> productsToReturn = [];
  List<String> notFoundToReturn = [];
  bool launchResult = true;

  int buyNonConsumableCalls = 0;
  int buyConsumableCalls = 0;
  int completePurchaseCalls = 0;
  int restorePurchasesCalls = 0;

  @override
  Stream<List<PurchaseDetails>> get purchaseStream => _streamCtrl.stream;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<ProductDetailsResponse> queryProductDetails(
    Set<String> identifiers,
  ) async {
    return ProductDetailsResponse(
      productDetails: productsToReturn
          .where((p) => identifiers.contains(p.id))
          .toList(),
      notFoundIDs: notFoundToReturn,
    );
  }

  @override
  Future<bool> buyNonConsumable({required PurchaseParam purchaseParam}) async {
    buyNonConsumableCalls++;
    return launchResult;
  }

  @override
  Future<bool> buyConsumable({
    required PurchaseParam purchaseParam,
    bool autoConsume = true,
  }) async {
    buyConsumableCalls++;
    return launchResult;
  }

  @override
  Future<void> completePurchase(PurchaseDetails purchase) async {
    completePurchaseCalls++;
  }

  @override
  Future<void> restorePurchases({String? applicationUserName}) async {
    restorePurchasesCalls++;
  }

  void emitPurchases(List<PurchaseDetails> updates) {
    _streamCtrl.add(updates);
  }

  Future<void> close() => _streamCtrl.close();
}

ProductDetails _makeProduct(
  String id,
  String price, {
  double rawPrice = 4.99,
}) =>
    ProductDetails(
      id: id,
      title: id,
      description: 'desc',
      price: price,
      rawPrice: rawPrice,
      currencyCode: 'USD',
    );

PurchaseDetails _makePurchase({
  required String productId,
  required PurchaseStatus status,
  String token = 'play_real_token_123',
  bool pendingComplete = true,
  IAPError? error,
}) {
  final pd = PurchaseDetails(
    purchaseID: 'gpa.1234',
    productID: productId,
    verificationData: PurchaseVerificationData(
      localVerificationData: token,
      serverVerificationData: token,
      source: 'google_play',
    ),
    transactionDate: '1794800000000',
    status: status,
  )
    ..pendingCompletePurchase = pendingComplete
    ..error = error;
  return pd;
}

void main() {
  late _FakeInAppPurchase fakeIap;
  late IapService service;

  setUp(() {
    fakeIap = _FakeInAppPurchase();
    service = IapService(
      iap: fakeIap,
      storePlatformCheck: () => true,
    );
  });

  tearDown(() async {
    service.dispose();
    await fakeIap.close();
  });

  test('queries catalog products and purchases VIP subscription via Google Play',
      () async {
    fakeIap.productsToReturn = [
      _makeProduct('vip_monthly', '99.000 ₫'),
      _makeProduct('coins_100', '22.000 ₫'),
    ];

    IapVerifyRequest? capturedReq;
    await service.initialize(
      onVerifyPurchase: (req) async {
        capturedReq = req;
        return const IapVerifyResult(verified: true, isVip: true);
      },
    );

    final catalog = IapCatalog(
      subscriptions: [VipSubscription(productId: 'vip_monthly')],
    );
    final queried = await service.queryCatalogProducts(catalog);
    expect(queried['vip_monthly']?.price, '99.000 ₫');

    final buyFuture = service.buyProduct('vip_monthly', isConsumable: false);
    await Future<void>.delayed(Duration.zero);
    fakeIap.emitPurchases([
      _makePurchase(
        productId: 'vip_monthly',
        status: PurchaseStatus.purchased,
        token: 'real_play_token_abc',
      ),
    ]);

    final result = await buyFuture;
    expect(result.isSuccess, isTrue);
    expect(fakeIap.buyNonConsumableCalls, 1);
    expect(capturedReq?.productId, 'vip_monthly');
    expect(capturedReq?.purchaseToken, 'real_play_token_abc');
    expect(capturedReq?.orderId, 'gpa.1234');
    expect(capturedReq?.isRestore, isFalse);
    expect(fakeIap.completePurchaseCalls, 1);
  });

  test('purchases consumable coin pack and verifies before completing', () async {
    fakeIap.productsToReturn = [_makeProduct('coins_100', '22.000 ₫')];
    await service.initialize(
      onVerifyPurchase: (_) async => const IapVerifyResult(verified: true),
    );

    final buyFuture = service.buyProduct('coins_100', isConsumable: true);
    await Future<void>.delayed(Duration.zero);
    fakeIap.emitPurchases([
      _makePurchase(
        productId: 'coins_100',
        status: PurchaseStatus.purchased,
      ),
    ]);

    final result = await buyFuture;
    expect(result.isSuccess, isTrue);
    expect(fakeIap.buyConsumableCalls, 1);
    expect(fakeIap.completePurchaseCalls, 1);
  });

  test('does NOT completePurchase when backend verification fails and surfaces message',
      () async {
    fakeIap.productsToReturn = [_makeProduct('vip_monthly', '99.000 ₫')];
    await service.initialize(
      onVerifyPurchase: (_) async => const IapVerifyResult(
        verified: false,
        message: 'Receipt already refunded.',
      ),
    );

    final buyFuture = service.buyProduct('vip_monthly', isConsumable: false);
    await Future<void>.delayed(Duration.zero);
    fakeIap.emitPurchases([
      _makePurchase(
        productId: 'vip_monthly',
        status: PurchaseStatus.purchased,
      ),
    ]);

    final result = await buyFuture;
    expect(result.outcome, IapPurchaseOutcome.verificationFailed);
    expect(result.message, 'Receipt already refunded.');
    expect(fakeIap.completePurchaseCalls, 0);
  });

  test('returns canceled when user dismisses Play Billing sheet', () async {
    fakeIap.productsToReturn = [_makeProduct('vip_monthly', '99.000 ₫')];
    await service.initialize(
      onVerifyPurchase: (_) async => const IapVerifyResult(verified: true),
    );

    final buyFuture = service.buyProduct('vip_monthly', isConsumable: false);
    await Future<void>.delayed(Duration.zero);
    fakeIap.emitPurchases([
      _makePurchase(
        productId: 'vip_monthly',
        status: PurchaseStatus.canceled,
      ),
    ]);

    final result = await buyFuture;
    expect(result.outcome, IapPurchaseOutcome.canceled);
  });

  test('returns storeUnavailable and productNotFound cleanly', () async {
    fakeIap.available = false;
    final unavail = await service.buyProduct('vip_monthly', isConsumable: false);
    expect(unavail.outcome, IapPurchaseOutcome.storeUnavailable);

    fakeIap.available = true;
    final missing = await service.buyProduct('unknown_id', isConsumable: false);
    expect(missing.outcome, IapPurchaseOutcome.productNotFound);
  });

  test('queries default 3 VIP packages when server catalog subscriptions are empty',
      () async {
    fakeIap.productsToReturn = [
      _makeProduct(IapCatalog.weeklyProductId, '\$5.00'),
      _makeProduct(IapCatalog.monthlyProductId, '\$12.00'),
      _makeProduct(IapCatalog.yearlyProductId, '\$67.00'),
    ];

    final queried = await service.queryCatalogProducts(const IapCatalog());
    expect(queried.keys, containsAll([
      'com.reels.shortdrama.weekly',
      'com.reels.shortdrama.monthly',
      'com.reels.shortdrama.yearly',
    ]));
    expect(queried['com.reels.shortdrama.weekly']?.price, '\$5.00');
    expect(queried['com.reels.shortdrama.monthly']?.price, '\$12.00');
    expect(queried['com.reels.shortdrama.yearly']?.price, '\$67.00');
  });

  test(
      'AccountNotifier.fetchIapCatalog fetches dynamic catalog from API and falls back to defaults on error',
      () async {
    await getIt.reset();
    final fakeApi = _FakeAccountApiService()
      ..catalogToReturn = IapCatalog.fromJson({
        'subscriptions': [
          {
            'code': 'weekly_vip',
            'product_id': 'com.reels.shortdrama.weekly',
            'name_en': 'Weekly VIP',
            'price_display': '139,000',
            'currency': 'VND',
            'price_usd': 4.99,
            'duration_days': 7,
          },
          {
            'code': 'monthly_vip',
            'product_id': 'com.reels.shortdrama.monthly',
            'name_en': 'Monthly VIP',
            'price_display': '299,000',
            'currency': 'VND',
            'price_usd': 11.99,
            'duration_days': 30,
            'is_popular': true,
          },
          {
            'code': 'yearly_vip',
            'product_id': 'com.reels.shortdrama.yearly',
            'name_en': 'Yearly VIP',
            'price_display': '1,680,000',
            'currency': 'VND',
            'price_usd': 69.99,
            'duration_days': 365,
          },
        ],
      });
    getIt.registerSingleton<AccountApiService>(fakeApi);
    getIt.registerSingleton<IapService>(service);

    fakeIap.productsToReturn = [
      _makeProduct(IapCatalog.weeklyProductId, '139.000 ₫'),
      _makeProduct(IapCatalog.monthlyProductId, '299.000 ₫'),
      _makeProduct(IapCatalog.yearlyProductId, '1.680.000 ₫'),
    ];

    final container = ProviderContainer();
    addTearDown(() async {
      container.dispose();
      await getIt.reset();
    });

    final catalog =
        await container.read(accountProvider.notifier).fetchIapCatalog();
    final state = container.read(accountProvider);

    expect(fakeApi.fetchIapCatalogCalls, 1);
    expect(catalog?.subscriptions.first.code, 'weekly_vip');
    expect(catalog?.subscriptions[1].isPopular, isTrue);
    expect(
      catalog?.subscriptions.map((s) => s.productId).toList(),
      [
        IapCatalog.weeklyProductId,
        IapCatalog.monthlyProductId,
        IapCatalog.yearlyProductId,
      ],
    );
    expect(state.isLoadingCatalog, isFalse);
    expect(state.storeProducts[IapCatalog.weeklyProductId]?.price, '139.000 ₫');
    expect(
      state.storeProducts[IapCatalog.monthlyProductId]?.price,
      '299.000 ₫',
    );
    expect(
      state.storeProducts[IapCatalog.yearlyProductId]?.price,
      '1.680.000 ₫',
    );

    // Fallback when API errors
    fakeApi.shouldThrowCatalogError = true;
    final fallback = await container
        .read(accountProvider.notifier)
        .fetchIapCatalog(forceRefresh: true);
    expect(fallback?.subscriptions.length, 3);
  });

  test('AccountApiService.verifyIap builds Android/iOS payloads with is_restore and throws IapVerificationException on 400',
      () async {
    final capturedBodies = <Map<String, dynamic>>[];
    var returnRefundError = false;
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          capturedBodies.add(Map<String, dynamic>.from(options.data as Map));
          if (returnRefundError) {
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(
                  requestOptions: options,
                  statusCode: 400,
                  data: {
                    'code': 400,
                    'message': 'Subscription has been refunded.',
                  },
                ),
              ),
            );
            return;
          }
          handler.resolve(
            Response(
              requestOptions: options,
              statusCode: 200,
              data: {
                'data': {
                  'verified': true,
                  'is_vip': true,
                  'vip_plan_code': 'weekly_vip',
                  'ads_enabled': false,
                  'paywall_mode': 'free_all',
                },
              },
            ),
          );
        },
      ),
    );

    final api = AccountApiService(dio);
    await api.verifyIap(
      productId: IapCatalog.weeklyProductId,
      purchaseToken: 'play_tok',
      orderId: 'GPA.1111',
      isIosOverride: false,
    );
    expect(capturedBodies.last, {
      'platform': 'android',
      'product_id': IapCatalog.weeklyProductId,
      'purchase_token': 'play_tok',
      'order_id': 'GPA.1111',
    });

    await api.verifyIap(
      productId: IapCatalog.weeklyProductId,
      purchaseToken: 'apple_receipt',
      orderId: 'tx_999',
      isRestore: true,
      isIosOverride: true,
    );
    expect(capturedBodies.last, {
      'platform': 'ios',
      'product_id': IapCatalog.weeklyProductId,
      'transaction_id': 'tx_999',
      'receipt_data': 'apple_receipt',
      'is_restore': true,
    });

    returnRefundError = true;
    await expectLater(
      api.verifyIap(
        productId: IapCatalog.weeklyProductId,
        purchaseToken: 'refunded_tok',
        isRestore: true,
        isIosOverride: false,
      ),
      throwsA(
        isA<IapVerificationException>().having(
          (e) => e.message,
          'message',
          'Subscription has been refunded.',
        ),
      ),
    );
  });

  test('IapService.restorePurchasesWithOutcome reports restoredVip vs noActivePlan',
      () async {
    var shouldVerifyVip = true;
    await service.initialize(
      onVerifyPurchase: (req) async {
        expect(req.isRestore, isTrue);
        return IapVerifyResult(
          verified: shouldVerifyVip,
          isVip: shouldVerifyVip,
        );
      },
    );

    final okFuture = service.restorePurchasesWithOutcome();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    fakeIap.emitPurchases([
      _makePurchase(
        productId: IapCatalog.monthlyProductId,
        status: PurchaseStatus.restored,
      ),
    ]);
    expect(await okFuture, IapRestoreOutcome.restoredVip);

    shouldVerifyVip = false;
    final emptyFuture = service.restorePurchasesWithOutcome();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    fakeIap.emitPurchases([
      _makePurchase(
        productId: IapCatalog.monthlyProductId,
        status: PurchaseStatus.restored,
      ),
    ]);
    expect(await emptyFuture, IapRestoreOutcome.noActivePlan);
  });

  test('SessionNotifier.handleInAppRefundDetected revokes RAM VIP and re-enables ads',
      () async {
    SharedPreferences.setMockInitialValues({'IS_PREMIUM_USER': true});
    AppConstants.isPremiumUser.value = true;
    AppConstants.serverAdsEnabled.value = false;

    final stubSession = _StubSessionNotifierForRefundTest();
    final container = ProviderContainer(
      overrides: [sessionProvider.overrideWith(() => stubSession)],
    );
    addTearDown(container.dispose);

    await container.read(sessionProvider.future);
    container.read(walletProvider.notifier).applyPromoVipActivation();
    container.read(userWalletProvider.notifier).syncFromApi(isVip: true);

    container.read(sessionProvider.notifier).handleInAppRefundDetected();

    expect(AppConstants.isPremiumUser.value, isFalse);
    expect(AppConstants.serverAdsEnabled.value, isTrue);
    expect(container.read(walletProvider).isVip, isFalse);
    expect(container.read(userWalletProvider).isVip, isFalse);
    expect(stubSession.refreshCalls, 1);
  });

  testWidgets(
      'VipPackageHelper and VipPackageCard show billing periods, accurate savings, and hide misleading badges on flat prices',
      (WidgetTester tester) async {
    const locale = LocaleState(appLanguage: 'vi');
    final packages = VipPackageHelper.resolvePackages(
      catalog: const IapCatalog(
        subscriptions: IapCatalog.defaultVipSubscriptions,
      ),
      storeProducts: const {},
      isLoadingCatalog: false,
      locale: locale,
    );

    expect(packages.length, 3);
    expect(packages[0].periodLabel, locale.tr('vip_weekly_period'));
    expect(packages[1].periodLabel, locale.tr('vip_monthly_period'));
    expect(packages[2].periodLabel, locale.tr('vip_annual_period'));
    expect(packages[0].discountBadge, isNull);
    expect(
      packages[1].discountBadge,
      locale.tr('reward_save_pct').replaceAll('{pct}', '44'),
    );
    expect(packages[2].discountBadge, isNull);
    expect(
      VipPackageHelper.buildSubscribeButtonLabel(packages[1], locale),
      '${locale.tr('subscribe_btn')} • \$12 ${locale.tr('vip_monthly_period')}',
    );

    // When store prices are flat (e.g. all 9.99$), no misleading savings badge is shown.
    final flatPackages = VipPackageHelper.resolvePackages(
      catalog: const IapCatalog(
        subscriptions: IapCatalog.defaultVipSubscriptions,
      ),
      storeProducts: {
        IapCatalog.weeklyProductId:
            _makeProduct(IapCatalog.weeklyProductId, '9.99\$', rawPrice: 9.99),
        IapCatalog.monthlyProductId:
            _makeProduct(IapCatalog.monthlyProductId, '9.99\$', rawPrice: 9.99),
        IapCatalog.yearlyProductId:
            _makeProduct(IapCatalog.yearlyProductId, '9.99\$', rawPrice: 9.99),
      },
      isLoadingCatalog: false,
      locale: locale,
    );
    expect(flatPackages[0].discountBadge, isNull);
    expect(flatPackages[1].discountBadge, isNull);
    expect(flatPackages[2].discountBadge, isNull);

    await tester.pumpWidget(
      ScreenUtilInit(
        designSize: AppScreenUtils.designSize,
        builder: (_, _) => MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Row(
                  children: List.generate(
                    packages.length,
                    (idx) => Expanded(
                      child: VipPackageCard(
                        package: packages[idx],
                        isSelected: idx == 1,
                        onTap: () {},
                      ),
                    ),
                  ),
                ),
                IapSubscriptionFooter(
                  locale: locale,
                  isPurchasing: false,
                  selectedPackage: packages[1],
                  onRestore: () {},
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(find.text('unlock all'), findsNothing);
    expect(find.text(packages[1].discountBadge!), findsOneWidget);
    expect(find.text(locale.tr('reward_plan_weekly')), findsOneWidget);
    expect(find.text(locale.tr('reward_plan_monthly')), findsOneWidget);
    expect(find.text(locale.tr('reward_plan_yearly')), findsOneWidget);
    expect(find.text(locale.tr('vip_weekly_period')), findsOneWidget);
    expect(find.text(locale.tr('vip_monthly_period')), findsOneWidget);
    expect(find.text(locale.tr('vip_annual_period')), findsOneWidget);
    expect(find.textContaining('\$12'), findsAtLeastNWidgets(2));
  });
}

class _StubSessionNotifierForRefundTest extends SessionNotifier {
  int refreshCalls = 0;

  @override
  Future<SessionState> build() async => const SessionState(isInitialized: true);

  @override
  Future<void> refreshSession() async {
    refreshCalls++;
  }
}
