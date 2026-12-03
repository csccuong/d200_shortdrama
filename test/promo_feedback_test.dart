import 'package:dio/dio.dart';
import 'package:dxx_shortdrama/core/constants/app_constants.dart';
import 'package:dxx_shortdrama/core/di/injection.dart';
import 'package:dxx_shortdrama/core/l10n/app_l10n.dart';
import 'package:dxx_shortdrama/core/network/api_endpoints.dart';
import 'package:dxx_shortdrama/core/utils/screen_utils.dart';
import 'package:dxx_shortdrama/models/init_response.dart';
import 'package:dxx_shortdrama/models/promo_feedback_models.dart';
import 'package:dxx_shortdrama/providers/app_providers.dart';
import 'package:dxx_shortdrama/screens/profile/profile_screen.dart';
import 'package:dxx_shortdrama/services/api/app_api_service.dart';
import 'package:dxx_shortdrama/services/api/home_api_service.dart';
import 'package:dxx_shortdrama/services/api/rewards_api_service.dart';
import 'package:dxx_shortdrama/models/home_response.dart';
import 'package:dxx_shortdrama/models/rewards_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubHomeApiService extends Fake implements HomeApiService {
  int fetchHomeCalls = 0;

  @override
  Future<HomeResponse> fetchHome({String lang = 'en'}) async {
    fetchHomeCalls++;
    return HomeResponse();
  }
}

class _StubRewardsApiService extends Fake implements RewardsApiService {
  int fetchOverviewCalls = 0;

  @override
  Future<RewardsOverview> fetchOverview({String lang = 'en'}) async {
    fetchOverviewCalls++;
    return RewardsOverview();
  }
}

class _StubSessionNotifier extends SessionNotifier {
  int refreshCalls = 0;

  @override
  Future<SessionState> build() async => const SessionState(isInitialized: true);

  @override
  Future<bool> ensureInitialized() async => true;

  @override
  Future<void> refreshSession() async {
    refreshCalls++;
  }
}

class _MockAppApiService extends AppApiService {
  _MockAppApiService() : super(Dio());

  final List<({String endpoint, Map<String, dynamic> body})> calls = [];
  bool nextPromoShouldSucceed = true;
  bool nextFeedbackActivatesVip = false;

  @override
  Future<PromoFeedbackResult> redeemPromoCode(String code) async {
    final trimmed = code.trim();
    calls.add((endpoint: ApiEndpoints.promoRedeem, body: {'code': trimmed}));
    if (!nextPromoShouldSucceed) {
      throw const PromoRedeemException('Invalid or expired promotion code.');
    }
    return const PromoFeedbackResult(
      submitted: true,
      redeemed: true,
      vipActivated: true,
      isVip: true,
      vipPlanCode: 'vip_unlimited',
      vipExpiresAt: '2026-11-19T01:46:04.255037',
      adsEnabled: false,
      paywallMode: 'free_all',
      message: 'Promotion code applied successfully!',
    );
  }

  @override
  Future<PromoFeedbackResult> submitFeedback({
    required String content,
    String category = 'general',
    String contact = '',
  }) async {
    final trimmed = content.trim();
    calls.add((
      endpoint: ApiEndpoints.feedback,
      body: {
        'content': trimmed,
        'category': category,
        'contact': contact.trim(),
      },
    ));
    if (nextFeedbackActivatesVip) {
      return const PromoFeedbackResult(
        submitted: true,
        redeemed: true,
        vipActivated: true,
        isVip: true,
        vipPlanCode: 'vip_unlimited',
        adsEnabled: false,
        paywallMode: 'free_all',
        message: 'Reviewer VIP unlocked!',
      );
    }
    return const PromoFeedbackResult(
      submitted: true,
      redeemed: false,
      vipActivated: false,
      isVip: false,
      message: 'Thank you for your feedback!',
    );
  }
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConstants.selectedLanguageCode = 'en';
    AppConstants.isPremiumUser.value = false;
    AppConstants.serverAdsEnabled.value = true;
    await getIt.reset();
    await setupDependencies();
  });

  tearDown(() async {
    await getIt.reset();
  });

  test('InitResponse parses ads.ads_enabled, paywall.mode, and user_state.is_vip',
      () {
    final init = InitResponse.fromJson({
      'server_time': 1700000000,
      'app_config': {
        'ads': {'ads_enabled': false, 'enable_splash_ad': false},
        'paywall': {'mode': 'free_all'},
      },
      'user_state': {'is_vip': true},
    });

    expect(init.appConfig.ads.adsEnabled, isFalse);
    expect(init.appConfig.paywallMode, 'free_all');
    expect(init.user.isVip, isTrue);
  });

  test('AppApiService.redeemPromoCode parses 200 and throws PromoRedeemException on 400',
      () async {
    final dio = Dio();
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          final code = (options.data as Map)['code'];
          if (code == 'GOOD_CODE') {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'data': {
                    'submitted': true,
                    'redeemed': true,
                    'vip_activated': true,
                    'is_vip': true,
                    'vip_plan_code': 'vip_unlimited',
                    'ads_enabled': false,
                    'paywall_mode': 'free_all',
                    'message': 'Activated!',
                  },
                },
              ),
            );
          } else {
            handler.reject(
              DioException(
                requestOptions: options,
                response: Response(
                  requestOptions: options,
                  statusCode: 400,
                  data: {
                    'code': 400,
                    'message': 'Invalid or expired promotion code.',
                    'data': {'redeemed': false, 'vip_activated': false},
                  },
                ),
              ),
            );
          }
        },
      ),
    );

    final api = AppApiService(dio);
    final ok = await api.redeemPromoCode('  GOOD_CODE  ');
    expect(ok.vipActivated, isTrue);
    expect(ok.adsEnabled, isFalse);
    expect(ok.paywallMode, 'free_all');
    expect(ok.message, 'Activated!');

    await expectLater(
      api.redeemPromoCode('BAD'),
      throwsA(
        isA<PromoRedeemException>().having(
          (e) => e.message,
          'message',
          'Invalid or expired promotion code.',
        ),
      ),
    );
  });

  testWidgets(
      'ProfileScreen Promotion Code & Feedback buttons handle invalid code, VIP activation, and normal feedback',
      (WidgetTester tester) async {
    final mockApi = _MockAppApiService();
    final stubHome = _StubHomeApiService();
    final stubRewards = _StubRewardsApiService();
    final stubSession = _StubSessionNotifier();

    getIt.unregister<AppApiService>();
    getIt.registerSingleton<AppApiService>(mockApi);
    getIt.unregister<HomeApiService>();
    getIt.registerSingleton<HomeApiService>(stubHome);
    getIt.unregister<RewardsApiService>();
    getIt.registerSingleton<RewardsApiService>(stubRewards);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(() => stubSession),
        ],
        child: ScreenUtilInit(
          designSize: AppScreenUtils.designSize,
          builder: (_, _) => const MaterialApp(
            home: Scaffold(body: ProfileScreen()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('profile_promotion_code_tile')),
      findsOneWidget,
    );

    // 1. Feedback flow (normal feedback -> vipActivated = false)
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('profile_feedback_tile')),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('profile_feedback_tile')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('profile_feedback_tile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('feedback_sheet')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('feedback_input')),
      '  Great dramas!  ',
    );
    await tester.tap(find.byKey(const ValueKey('feedback_submit_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('feedback_sheet')), findsNothing);
    expect(mockApi.calls.last.endpoint, ApiEndpoints.feedback);
    expect(mockApi.calls.last.body['content'], 'Great dramas!');
    expect(mockApi.calls.last.body['category'], 'general');
    expect(AppConstants.isPremiumUser.value, isFalse);

    // 2. Promotion Code invalid -> keeps sheet open & shows server error
    mockApi.nextPromoShouldSucceed = false;
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('profile_promotion_code_tile')),
      -150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('profile_promotion_code_tile')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('promo_code_sheet')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('promo_code_input')),
      'wrong_code',
    );
    await tester.tap(find.byKey(const ValueKey('promo_code_submit_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('promo_code_sheet')), findsOneWidget);
    expect(find.text('Invalid or expired promotion code.'), findsOneWidget);
    expect(AppConstants.isPremiumUser.value, isFalse);

    // 3. Promotion Code valid -> activates VIP, disables ads, reloads session/home, closes sheet
    mockApi.nextPromoShouldSucceed = true;
    await tester.enterText(
      find.byKey(const ValueKey('promo_code_input')),
      '  TEST_CODE  ',
    );
    await tester.tap(find.byKey(const ValueKey('promo_code_submit_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('promo_code_sheet')), findsNothing);
    expect(mockApi.calls.last.endpoint, ApiEndpoints.promoRedeem);
    expect(mockApi.calls.last.body['code'], 'TEST_CODE');
    expect(AppConstants.isPremiumUser.value, isTrue);
    expect(AppConstants.serverAdsEnabled.value, isFalse);
    expect(stubSession.refreshCalls, 1);
    expect(stubHome.fetchHomeCalls, 1);
    expect(stubRewards.fetchOverviewCalls, 1);
    expect(find.text(AppStrings.tr('en', 'vip_activated_title')), findsOneWidget);
  });

  testWidgets(
      'Feedback endpoint also activates VIP when server returns vip_activated=true',
      (WidgetTester tester) async {
    final mockApi = _MockAppApiService()..nextFeedbackActivatesVip = true;
    final stubHome = _StubHomeApiService();
    final stubRewards = _StubRewardsApiService();
    final stubSession = _StubSessionNotifier();

    getIt.unregister<AppApiService>();
    getIt.registerSingleton<AppApiService>(mockApi);
    getIt.unregister<HomeApiService>();
    getIt.registerSingleton<HomeApiService>(stubHome);
    getIt.unregister<RewardsApiService>();
    getIt.registerSingleton<RewardsApiService>(stubRewards);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(() => stubSession),
        ],
        child: ScreenUtilInit(
          designSize: AppScreenUtils.designSize,
          builder: (_, _) => const MaterialApp(
            home: Scaffold(body: ProfileScreen()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('profile_feedback_tile')),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('profile_feedback_tile')));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('feedback_input')),
      'REVIEW_CODE',
    );
    await tester.tap(find.byKey(const ValueKey('feedback_submit_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('feedback_sheet')), findsNothing);
    expect(AppConstants.isPremiumUser.value, isTrue);
    expect(AppConstants.serverAdsEnabled.value, isFalse);
    expect(stubSession.refreshCalls, 1);
    expect(stubHome.fetchHomeCalls, 1);
    expect(find.text(AppStrings.tr('en', 'vip_activated_title')), findsOneWidget);
  });
}
