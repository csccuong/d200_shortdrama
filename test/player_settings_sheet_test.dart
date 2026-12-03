import 'package:dxx_shortdrama/core/constants/app_constants.dart';
import 'package:dxx_shortdrama/core/utils/screen_utils.dart';
import 'package:dxx_shortdrama/providers/app_providers.dart';
import 'package:dxx_shortdrama/widgets/player_settings_sheet.dart';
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
      'PlayerSettingsSheet(speedOnly: true) shows speed picker, updates speed, and pops',
      (WidgetTester tester) async {
    late ProviderContainer container;

    await tester.pumpWidget(
      ProviderScope(
        child: ScreenUtilInit(
          designSize: AppScreenUtils.designSize,
          builder: (_, _) => MaterialApp(
            home: Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context, listen: false);
                final speed = ref.watch(
                  userWalletProvider.select((s) => s.playbackSpeed),
                );
                return Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => PlayerSettingsSheet.show(
                        context,
                        speedOnly: true,
                      ),
                      child: Text(PlayerSettingsSheet.formatSpeed(speed)),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1.0x'), findsOneWidget);

    await tester.tap(find.text('1.0x'));
    await tester.pumpAndSettle();

    expect(find.text('Tốc độ phát'), findsOneWidget);
    expect(find.text('Hiển thị phụ đề'), findsNothing);
    expect(find.text('Tự động phát tập tiếp'), findsNothing);
    for (final spd in PlayerSettingsSheet.speeds) {
      expect(find.byKey(ValueKey('speed_option_$spd')), findsOneWidget);
    }

    await tester.tap(find.byKey(ValueKey('speed_option_1.5')));
    await tester.pumpAndSettle();

    expect(container.read(userWalletProvider).playbackSpeed, 1.5);
    expect(find.text('Tốc độ phát'), findsNothing);
    expect(find.text('1.5x'), findsOneWidget);
  });
}
