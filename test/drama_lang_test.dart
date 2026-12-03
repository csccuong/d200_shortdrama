import 'package:dxx_shortdrama/core/di/injection.dart';
import 'package:dxx_shortdrama/models/drama_card.dart';
import 'package:dxx_shortdrama/models/episode_detail.dart';
import 'package:dxx_shortdrama/models/pagination.dart';
import 'package:dxx_shortdrama/models/play_response.dart';
import 'package:dxx_shortdrama/providers/app_providers.dart';
import 'package:dxx_shortdrama/services/api/drama_api_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDramaApiService extends Fake implements DramaApiService {
  String? lastDetailLang;
  String? lastEpisodesLang;
  String? lastPlayLang;

  @override
  Future<({DramaCard drama, List<DramaCard> relatedDramas})> fetchDramaDetail(
    String dramaId, {
    String lang = 'en',
  }) async {
    lastDetailLang = lang;
    return (
      drama: DramaCard(dramaId: dramaId, title: '日本語タイトル ($lang)'),
      relatedDramas: const <DramaCard>[],
    );
  }

  @override
  Future<EpisodesListResponse> fetchEpisodes(
    String dramaId, {
    int page = 1,
    int pageSize = 100,
    String lang = 'en',
  }) async {
    lastEpisodesLang = lang;
    return EpisodesListResponse(
      dramaId: dramaId,
      pagination: Pagination(page: 1, pageSize: 100, total: 0, hasMore: false),
    );
  }

  @override
  Future<PlayResponse> playEpisode(
    String dramaId,
    int epNum, {
    String lang = 'en',
  }) async {
    lastPlayLang = lang;
    return PlayResponse(
      dramaId: dramaId,
      episodeNumber: epNum,
      videoUrl: 'https://example.com/ep.mp4',
    );
  }
}

void main() {
  test('dramaDetailProvider and playEpisodeProvider pass selected appLanguage (ja) to DramaApiService',
      () async {
    SharedPreferences.setMockInitialValues({});
    await getIt.reset();
    final fakeApi = _FakeDramaApiService();
    getIt.registerSingleton<DramaApiService>(fakeApi);

    final container = ProviderContainer();
    addTearDown(() async {
      container.dispose();
      await getIt.reset();
    });

    container.read(localeProvider.notifier).setAppLanguage('ja');

    final detail = await container.read(dramaDetailProvider('drama_1').future);
    expect(fakeApi.lastDetailLang, 'ja');
    expect(fakeApi.lastEpisodesLang, 'ja');
    expect(detail.dramaDetail.title, '日本語タイトル (ja)');

    await container.read(
      playEpisodeProvider((dramaId: 'drama_1', episodeNumber: 1)).future,
    );
    expect(fakeApi.lastPlayLang, 'ja');
  });
}
