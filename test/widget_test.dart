import 'package:dxx_shortdrama/core/constants/app_constants.dart';
import 'package:dxx_shortdrama/core/di/injection.dart';
import 'package:dxx_shortdrama/core/l10n/app_l10n.dart';
import 'package:dxx_shortdrama/core/router/app_route_observer.dart';
import 'package:dxx_shortdrama/fo/language/language_activity.dart';
import 'package:dxx_shortdrama/fo/language/language_controller.dart';
import 'package:dxx_shortdrama/fo/onboard/onboard_activity.dart';
import 'package:dxx_shortdrama/fo/splash/splash_activity.dart';
import 'package:dxx_shortdrama/main.dart';
import 'package:dxx_shortdrama/screens/main_shell/main_shell_screen.dart';
import 'package:dxx_shortdrama/widgets/floating_drama_native_ad.dart';
import 'package:dxx_shortdrama/widgets/home_collapsible_ad.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppConstants.selectedLanguageCode = 'vi';
    AppRouteObserver.resetLastLoggedScreen();
    await setupDependencies();
  });

  testWidgets(
    'SplashActivity navigates to LanguageActivity (FO has no Back button)',
    (WidgetTester tester) async {
      await tester.pumpWidget(const DramaApp());
      expect(find.byType(SplashActivity), findsOneWidget);
      expect(find.text('DXX ShortDrama'), findsOneWidget);
      expect(
        find.text('Phim ngắn kịch tính, cuốn hút từng phút'),
        findsOneWidget,
      );

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      expect(find.byType(LanguageActivity), findsOneWidget);
      expect(find.byKey(const ValueKey('language_back_button')), findsNothing);
      expect(LanguageController.supportedGroups.last.groupId, 'en');
      expect(LanguageController.supportedGroups.first.title, 'العربية');
      expect(LanguageController.supportedGroups.first.nativeName, 'Arabic');
      expect(find.text('العربية'), findsOneWidget);
      expect(find.text('Español'), findsOneWidget);
      expect(find.text('Tiếng Việt'), findsOneWidget);

      // Scroll down to English at the bottom of the language list
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('lang_group_en')),
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('english_tap_hand_hint')), findsOneWidget);
      expect(find.text('English (US)'), findsNothing);

      // Tap English dropdown group -> hides hand hint, expands & auto-scrolls variants into view
      await tester.tap(find.byKey(const ValueKey('lang_group_en')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('english_tap_hand_hint')), findsNothing);
      expect(find.text('English (US)'), findsOneWidget);
      expect(find.text('English (UK)'), findsOneWidget);
      expect(find.text('English (India)'), findsOneWidget);

      // Select English (UK) -> Done checkmark appears -> navigate to OnboardActivity
      await tester.tap(find.byKey(const ValueKey('lang_variant_en_GB')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('language_done_button')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('language_done_button')));
      await tester.pumpAndSettle();

      expect(find.byType(OnboardActivity), findsOneWidget);

      // Step 1
      expect(find.text('Big Drama, Short Episodes'), findsOneWidget);
      expect(find.text('Next'), findsOneWidget);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      // Step 2
      expect(find.text('Stories for Every Mood'), findsOneWidget);
      expect(find.text('Next'), findsOneWidget);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      // Step 3
      expect(find.text('Your Drama, Anywhere'), findsOneWidget);
      expect(find.text('Next'), findsOneWidget);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      // Step 4
      expect(find.text('One More Episode?'), findsOneWidget);
      expect(find.text('Next'), findsOneWidget);
    },
  );

  testWidgets(
    'LanguageActivity opened from Settings shows Back button & pops cleanly',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        const DramaApp(initialHome: MainShellScreen()),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Navigate to Profile tab -> tap Language menu item
      await tester.tap(find.text('Cá nhân'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('Ngôn ngữ'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      expect(find.byType(LanguageActivity), findsOneWidget);
      expect(find.byKey(const ValueKey('language_back_button')), findsOneWidget);

      // Tap Back button -> returns to ProfileScreen
      await tester.tap(find.byKey(const ValueKey('language_back_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));

      expect(find.byType(LanguageActivity), findsNothing);
    },
  );

  testWidgets(
    'FloatingDramaNativeAd can be dragged across screen and hidden via Close button',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        const DramaApp(
          initialHome: Scaffold(
            body: Stack(
              children: [
                FloatingDramaNativeAd(
                  dramaSlug: '01_a_billionaires_love',
                  debugForcePreview: true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cardFinder =
          find.byKey(const ValueKey('floating_drama_native_ad_card'));
      final closeFinder =
          find.byKey(const ValueKey('floating_drama_native_ad_close'));

      expect(cardFinder, findsOneWidget);
      expect(closeFinder, findsOneWidget);

      final initialPos = tester.getTopLeft(cardFinder);

      // Drag floating native ad across the screen
      await tester.drag(cardFinder, const Offset(110, 130));
      await tester.pumpAndSettle();

      final movedPos = tester.getTopLeft(cardFinder);
      expect(movedPos.dx, greaterThan(initialPos.dx + 80));
      expect(movedPos.dy, greaterThan(initialPos.dy + 100));

      // Drag far toward bottom-right -> stays clamped inside screen bounds
      await tester.drag(cardFinder, const Offset(2000, 2000));
      await tester.pumpAndSettle();

      final clampedRect = tester.getRect(cardFinder);
      expect(clampedRect.right, lessThanOrEqualTo(800.0));
      expect(clampedRect.bottom, lessThanOrEqualTo(600.0));

      // Tap Close (X) button -> hides floating native ad immediately
      await tester.tap(closeFinder);
      await tester.pumpAndSettle();

      expect(cardFinder, findsNothing);

      // Re-shows automatically after 20 seconds
      await tester.pump(const Duration(seconds: 20));
      await tester.pumpAndSettle();

      expect(cardFinder, findsOneWidget);
    },
  );

  testWidgets(
    'HomeCollapsibleAd overlays navigationBar when expanded and shows banner underneath when collapsed',
    (WidgetTester tester) async {
      const navKey = Key('test_bottom_nav');
      const bodyKey = Key('test_main_body');

      await tester.pumpWidget(
        const DramaApp(
          initialHome: Scaffold(
            body: HomeCollapsibleAd(
              debugForcePreview: true,
              body: SizedBox.expand(key: bodyKey),
              navigationBar: SizedBox(
                key: navKey,
                height: 58,
                width: double.infinity,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final nativeSlot = find.byKey(const Key('home_native_collap_slot'));
      final bannerSlot = find.byKey(const Key('home_banner_all_slot'));
      final navFinder = find.byKey(navKey);
      final collapseBtnFinder = find.byKey(
        const Key('home_native_collap_close_button'),
      );

      expect(nativeSlot, findsOneWidget);
      expect(collapseBtnFinder, findsOneWidget);
      expect(bannerSlot, findsNothing);

      // Verify native_collap overlays navigationBar at the bottom of the screen
      final nativeRect = tester.getRect(nativeSlot);
      final navRect = tester.getRect(navFinder);
      expect(nativeRect.bottom, equals(navRect.bottom));
      expect(nativeRect.top, lessThan(navRect.top));

      // Tap the Flutter collapse button directly
      await tester.tap(collapseBtnFinder);
      await tester.pumpAndSettle();

      // After collapse: native_collap is hidden, banner_all is shown underneath navigationBar
      expect(nativeSlot, findsNothing);
      expect(bannerSlot, findsOneWidget);

      final collapsedNavRect = tester.getRect(navFinder);
      final bannerRect = tester.getRect(bannerSlot);
      expect(bannerRect.top, equals(collapsedNavRect.bottom));
    },
  );

  test('Language screen and AppStrings include hi (India), id (Indonesia), it (Italia) with full translations', () {
    final groupIds =
        LanguageController.supportedGroups.map((g) => g.groupId).toList();
    expect(groupIds, containsAll(['hi', 'id', 'it']));

    final supportedCodes =
        AppStrings.supportedLanguages.map((l) => l.code).toList();
    expect(supportedCodes, containsAll(['hi', 'id', 'it']));

    final enUiKeys = enLanguagePack.ui.keys.toSet();
    final enTagKeys = enLanguagePack.tags.keys.toSet();
    for (final pack in [hiLanguagePack, idLanguagePack, itLanguagePack]) {
      expect(pack.ui.keys.toSet(), containsAll(enUiKeys));
      expect(pack.tags.keys.toSet(), containsAll(enTagKeys));
    }
    expect(AppStrings.tr('hi', 'select_language_title'), 'भाषा');
    expect(AppStrings.tr('id', 'select_language_title'), 'Bahasa');
    expect(AppStrings.tr('it', 'select_language_title'), 'Lingua');
  });

  testWidgets(
    'LanguageActivity renders hi (India), id (Indonesia), it (Italia) and translates preview header',
    (WidgetTester tester) async {
      await tester.pumpWidget(
        const DramaApp(initialHome: LanguageActivity(isFirstLaunch: false)),
      );
      await tester.pumpAndSettle();

      for (final id in ['hi', 'id', 'it']) {
        await tester.scrollUntilVisible(
          find.byKey(ValueKey('lang_single_$id')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('lang_single_$id')), findsOneWidget);
      }

      await tester.tap(find.byKey(const ValueKey('lang_single_it')));
      await tester.pumpAndSettle();
      expect(find.text('Lingua'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('lang_single_hi')));
      await tester.pumpAndSettle();
      expect(find.text('भाषा'), findsOneWidget);
    },
  );
}
