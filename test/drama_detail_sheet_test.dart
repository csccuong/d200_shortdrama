import 'package:dxx_shortdrama/core/constants/app_constants.dart';
import 'package:dxx_shortdrama/core/utils/screen_utils.dart';
import 'package:dxx_shortdrama/models/drama_card.dart';
import 'package:dxx_shortdrama/models/episode_detail.dart';
import 'package:dxx_shortdrama/models/pagination.dart';
import 'package:dxx_shortdrama/providers/app_providers.dart';
import 'package:dxx_shortdrama/widgets/episode_selector_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppConstants.selectedLanguageCode = 'vi';
  });

  testWidgets(
      'EpisodeSelectorSheet shows Overview tab (no rating/screenshot warning), switches to Episodes, and opens related drama',
      (WidgetTester tester) async {
    final mainDrama = DramaCard(
      dramaId: 'd1',
      title: '(Lồng tiếng) Cô Dâu Thế Thân Của Ông Trùm',
      description:
          'Khi Victoria bỏ trốn khỏi đám cưới với ông trùm mafia Dominic Castellano, Lily bị ép thay chị gái bước vào lễ đường định mệnh đầy sóng gió.',
      viewCount: 998000,
      totalEpisodes: 10,
      tags: [
        DramaTag(slug: 'mafia', name: 'Twist Thrill'),
        DramaTag(slug: 'bride', name: 'Romance'),
      ],
    );
    final related = [
      DramaCard(
        dramaId: 'd2',
        title: 'Ôi Không, Sếp Là Chồng Tôi!',
        viewCount: 572000,
        audioMode: 'dubbed',
        tags: [DramaTag(slug: 'romance', name: 'Romance')],
      ),
      DramaCard(
        dramaId: 'd3',
        title: 'Lời thề ngầm: Cướp đi sự căm hờn của anh',
        viewCount: 8800000,
        trendingRank: 1,
        tags: [DramaTag(slug: 'revenge', name: 'Revenge')],
      ),
    ];
    final episodes = List.generate(
      10,
      (i) => EpisodeItem(
        episodeNumber: i + 1,
        title: 'Ep ${i + 1}',
        durationSec: 90,
        isFreeTier: i < 3,
        isUnlocked: i < 3,
      ),
    );

    DramaCard? tappedRelated;
    int? tappedEpisode;

    await tester.pumpWidget(
      ProviderScope(
        child: ScreenUtilInit(
          designSize: AppScreenUtils.designSize,
          builder: (_, _) => MaterialApp(
            home: Scaffold(
              body: EpisodeSelectorSheet(
                drama: mainDrama,
                currentEpisode: 1,
                episodes: episodes,
                relatedDramas: related,
                initialTab: 0,
                onSelectEpisode: (ep) => tappedEpisode = ep,
                onSelectRelatedDrama: (d) => tappedRelated = d,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('(Lồng tiếng) Cô Dâu Thế Thân Của Ông Trùm'), findsOneWidget);
    final titleWidget = tester.widget<Text>(
      find.text('(Lồng tiếng) Cô Dâu Thế Thân Của Ông Trùm'),
    );
    expect(titleWidget.maxLines, 2);
    expect(titleWidget.overflow, TextOverflow.ellipsis);
    expect(find.textContaining('... Thêm ⌄'), findsOneWidget);

    await tester.tap(find.textContaining('... Thêm ⌄'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Thu gọn'), findsOneWidget);
    expect(find.textContaining('... Thêm ⌄'), findsNothing);

    await tester.tap(find.textContaining('Thu gọn'));
    await tester.pumpAndSettle();
    expect(find.textContaining('... Thêm ⌄'), findsOneWidget);

    expect(find.textContaining('998K lượt xem'), findsOneWidget);
    expect(find.text('Giới thiệu'), findsOneWidget);
    expect(find.text('Chọn tập'), findsOneWidget);
    expect(find.text('Thêm nội dung tương tự'), findsOneWidget);
    expect(find.text('Ôi Không, Sếp Là Chồng Tôi!'), findsOneWidget);
    final relatedTitleFinder = find.text('Lời thề ngầm: Cướp đi sự căm hờn của anh');
    expect(relatedTitleFinder, findsOneWidget);
    final relatedTitleSize = tester.getSize(relatedTitleFinder);
    final relatedTitleStyle = tester.widget<Text>(relatedTitleFinder).style!;
    final expectedTwoLineHeight =
        (relatedTitleStyle.fontSize ?? 12) * (relatedTitleStyle.height ?? 1.25) * 2;
    expect(relatedTitleSize.height, greaterThanOrEqualTo(expectedTwoLineHeight - 0.5));
    expect(find.text('572K'), findsOneWidget);
    expect(find.text('8.8M'), findsOneWidget);
    expect(find.textContaining('Đánh giá phim'), findsNothing);

    // Tap a related drama -> triggers callback
    await tester.ensureVisible(find.text('Ôi Không, Sếp Là Chồng Tôi!'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ôi Không, Sếp Là Chồng Tôi!'));
    await tester.pumpAndSettle();
    expect(tappedRelated?.dramaId, 'd2');
    expect(tappedEpisode, isNull);
  });

  testWidgets('EpisodeSelectorSheet switches between Overview and Episodes tabs',
      (WidgetTester tester) async {
    final mainDrama = DramaCard(
      dramaId: 'd1',
      title: 'Drama Test',
      description: 'Short description.',
      totalEpisodes: 5,
    );
    final episodes = List.generate(
      5,
      (i) => EpisodeItem(
        episodeNumber: i + 1,
        title: 'Ep ${i + 1}',
        durationSec: 60,
        isFreeTier: true,
        isUnlocked: true,
      ),
    );
    int? selectedEp;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dramaDetailProvider('d1').overrideWith(
            (_) async => DramaDetailState(
              dramaDetail: mainDrama,
              relatedDramas: const [],
              episodes: EpisodesListResponse(
                dramaId: 'd1',
                items: episodes,
                pagination: Pagination(
                  page: 1,
                  pageSize: 100,
                  total: 5,
                  hasMore: false,
                ),
              ),
            ),
          ),
        ],
        child: ScreenUtilInit(
          designSize: AppScreenUtils.designSize,
          builder: (_, _) => MaterialApp(
            home: Scaffold(
              body: EpisodeSelectorSheet(
                drama: mainDrama,
                currentEpisode: 1,
                episodes: episodes,
                initialTab: 0,
                onSelectEpisode: (ep) => selectedEp = ep,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('drama_sheet_tab_episodes')));
    await tester.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);

    await tester.tap(find.text('3'));
    await tester.pumpAndSettle();
    expect(selectedEp, 3);
  });
}
