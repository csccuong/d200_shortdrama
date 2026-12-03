import 'dart:async';

import 'package:dxx_shortdrama/core/constants/app_constants.dart';
import 'package:dxx_shortdrama/core/di/injection.dart';
import 'package:dxx_shortdrama/core/utils/screen_utils.dart';
import 'package:dxx_shortdrama/models/drama_card.dart';
import 'package:dxx_shortdrama/models/feed_response.dart';
import 'package:dxx_shortdrama/models/home_response.dart';
import 'package:dxx_shortdrama/models/pagination.dart';
import 'package:dxx_shortdrama/providers/app_providers.dart';
import 'package:dxx_shortdrama/screens/home/home_screen.dart';
import 'package:dxx_shortdrama/screens/shorts/shorts_feed_screen.dart';
import 'package:dxx_shortdrama/services/api/feed_api_service.dart';
import 'package:dxx_shortdrama/services/api/home_api_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHomeApiService extends HomeApiService {
  _FakeHomeApiService() : super(Dio());

  Completer<HomeResponse>? pendingViCompleter;
  final List<String> fetchedHomeLangs = [];

  @override
  Future<HomeResponse> fetchHome({String lang = 'en'}) async {
    fetchedHomeLangs.add(lang);
    if (lang == 'vi' && pendingViCompleter != null) {
      return pendingViCompleter!.future;
    }
    return HomeResponse(
      trending: [
        DramaCard(
          dramaId: 'd1',
          title: lang == 'de' ? 'Deutsches Drama' : 'Phim Tiếng Việt',
          totalEpisodes: 20,
        ),
      ],
      recommended: [
        DramaCard(
          dramaId: 'd2',
          title: lang == 'de' ? 'Empfohlenes Drama' : 'Phim Đề Xuất',
          totalEpisodes: 30,
        ),
      ],
      recommendedPagination: Pagination(
        page: 1,
        pageSize: 20,
        total: 1,
        hasMore: false,
      ),
    );
  }
}

class _FakeFeedApiService extends FeedApiService {
  _FakeFeedApiService() : super(Dio());

  Completer<FeedResponse>? pendingViCompleter;
  final List<String> fetchedFeedLangs = [];

  @override
  Future<FeedResponse> fetchForYouFeed({
    String cursor = '0',
    int count = 20,
    bool refresh = false,
    String lang = 'en',
  }) async {
    fetchedFeedLangs.add(lang);
    if (lang == 'vi' && pendingViCompleter != null) {
      return pendingViCompleter!.future;
    }
    return FeedResponse(
      items: [
        ForYouItem(
          dramaId: 'f1',
          title: lang == 'de' ? 'Für Dich Drama' : 'Phim Dành Cho Bạn',
          totalEpisodes: 10,
        ),
      ],
      nextCursor: '1',
      hasMore: false,
    );
  }
}

class _ReadySessionNotifier extends SessionNotifier {
  final String initialLang;
  int refreshCalls = 0;

  _ReadySessionNotifier({required this.initialLang});

  @override
  Future<SessionState> build() async => SessionState(
        isInitialized: true,
        loadedLang: initialLang,
      );

  @override
  Future<void> refreshSession() async {
    refreshCalls++;
    state = AsyncValue.data(
      SessionState(
        isInitialized: true,
        loadedLang: AppConstants.selectedLanguageCode,
      ),
    );
  }
}

void main() {
  late _FakeHomeApiService fakeHomeApi;
  late _FakeFeedApiService fakeFeedApi;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConstants.selectedLanguageCode = 'de';
    await getIt.reset();
    await setupDependencies();
    await getIt.unregister<HomeApiService>();
    await getIt.unregister<FeedApiService>();
    fakeHomeApi = _FakeHomeApiService();
    fakeFeedApi = _FakeFeedApiService();
    getIt.registerSingleton<HomeApiService>(fakeHomeApi);
    getIt.registerSingleton<FeedApiService>(fakeFeedApi);
  });

  tearDown(() async {
    await getIt.reset();
  });

  test('HomeNotifier discards stale vi response when de fetch finishes first',
      () async {
    final viCompleter = Completer<HomeResponse>();
    fakeHomeApi.pendingViCompleter = viCompleter;

    final container = ProviderContainer();
    addTearDown(container.dispose);

    final viFuture = container.read(homeProvider.notifier).fetchHome('vi');
    await container.read(homeProvider.notifier).fetchHome('de');

    // Complete stale vi request after de has already succeeded.
    viCompleter.complete(
      HomeResponse(
        trending: [DramaCard(dramaId: 'd1', title: 'Phim Tiếng Việt')],
      ),
    );
    await viFuture;

    final homeState = container.read(homeProvider).asData?.value;
    expect(homeState?.loadedLang, 'de');
    expect(homeState?.homeData?.trending.first.title, 'Deutsches Drama');
  });

  test('FeedNotifier clears stale vi items and discards late vi response',
      () async {
    final viCompleter = Completer<FeedResponse>();
    fakeFeedApi.pendingViCompleter = viCompleter;

    final container = ProviderContainer();
    addTearDown(container.dispose);

    final viFuture =
        container.read(feedProvider.notifier).fetchInitialFeed('vi');
    await container.read(feedProvider.notifier).fetchInitialFeed('de');

    viCompleter.complete(
      FeedResponse(
        items: [ForYouItem(dramaId: 'f1', title: 'Phim Dành Cho Bạn')],
      ),
    );
    await viFuture;

    final feedState = container.read(feedProvider);
    expect(feedState.loadedLang, 'de');
    expect(feedState.items.first.title, 'Für Dich Drama');
  });

  testWidgets(
      'HomeScreen auto-refetches in German when cached homeData has stale vi loadedLang',
      (WidgetTester tester) async {
    final sessionStub = _ReadySessionNotifier(initialLang: 'vi');

    final container = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(() => sessionStub),
      ],
    );
    addTearDown(container.dispose);

    await container.read(sessionProvider.future);
    container.read(localeProvider.notifier).setAppLanguage('de');
    // Simulate stale Vietnamese Home data prefetched before language switch.
    await container.read(homeProvider.notifier).fetchHome('vi');
    expect(
      container.read(homeProvider).asData?.value.loadedLang,
      'vi',
    );

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ScreenUtilInit(
          designSize: AppScreenUtils.designSize,
          builder: (_, _) => const MaterialApp(
            home: Scaffold(body: HomeScreen()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(fakeHomeApi.fetchedHomeLangs, contains('de'));
    expect(sessionStub.refreshCalls, 1);
    expect(
      container.read(homeProvider).asData?.value.loadedLang,
      'de',
    );
    expect(find.text('Deutsches Drama'), findsOneWidget);
    expect(find.text('Phim Tiếng Việt'), findsNothing);
  });

  testWidgets(
      'ShortsFeedScreen auto-refetches For You feed when cached feed has stale vi loadedLang',
      (WidgetTester tester) async {
    final sessionStub = _ReadySessionNotifier(initialLang: 'de');

    final container = ProviderContainer(
      overrides: [
        sessionProvider.overrideWith(() => sessionStub),
      ],
    );
    addTearDown(container.dispose);

    await container.read(sessionProvider.future);
    container.read(localeProvider.notifier).setAppLanguage('de');
    await container.read(feedProvider.notifier).fetchInitialFeed('vi');
    expect(container.read(feedProvider).loadedLang, 'vi');

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: ScreenUtilInit(
          designSize: AppScreenUtils.designSize,
          builder: (_, _) => const MaterialApp(
            home: Scaffold(body: ShortsFeedScreen(isTabActive: true)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(fakeFeedApi.fetchedFeedLangs, contains('de'));
    expect(container.read(feedProvider).loadedLang, 'de');
    expect(container.read(feedProvider).items.first.title, 'Für Dich Drama');
  });
}
