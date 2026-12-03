import 'package:dio/dio.dart';
import 'package:dxx_shortdrama/core/network/api_endpoints.dart';
import 'package:dxx_shortdrama/services/api/app_api_service.dart';
import 'package:dxx_shortdrama/services/attribution_helper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingAdapter implements HttpClientAdapter {
  RequestOptions? lastOptions;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    return ResponseBody.fromString('{"data":{"ok":true}}', 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AttributionHelper.onLatePaidAttribution = null;
  });

  test('getAndroidInstallReferrer caches per install in SharedPreferences and resets on clear',
      () async {
    int calls = 0;
    Future<String?> fakeReader() async {
      calls++;
      return '  utm_source=google-ads&gclid=abc123  ';
    }

    final first = await AttributionHelper.getAndroidInstallReferrer(
      isAndroidOverride: true,
      referrerReaderOverride: fakeReader,
    );
    final second = await AttributionHelper.getAndroidInstallReferrer(
      isAndroidOverride: true,
      referrerReaderOverride: fakeReader,
    );

    expect(first, 'utm_source=google-ads&gclid=abc123');
    expect(second, 'utm_source=google-ads&gclid=abc123');
    expect(calls, 1);

    // Simulate Clear Data / reinstall -> SharedPreferences wiped -> reads new install source
    SharedPreferences.setMockInitialValues({});
    final third = await AttributionHelper.getAndroidInstallReferrer(
      isAndroidOverride: true,
      referrerReaderOverride: () async {
        calls++;
        return 'utm_source=google-play&utm_medium=organic';
      },
    );
    expect(third, 'utm_source=google-play&utm_medium=organic');
    expect(calls, 2);
  });

  test('getAndroidInstallReferrer returns empty string on iOS / non-Android', () async {
    int calls = 0;
    final res = await AttributionHelper.getAndroidInstallReferrer(
      isAndroidOverride: false,
      referrerReaderOverride: () async {
        calls++;
        return 'gclid=should_not_read';
      },
    );
    expect(res, '');
    expect(calls, 0);
  });

  test('handleAdjustAttribution triggers late paid callback only for non-organic and not after synced',
      () async {
    int lateCallbacks = 0;
    AttributionHelper.onLatePaidAttribution = () async {
      lateCallbacks++;
      await AttributionHelper.markPaidAttributionSynced();
    };

    await AttributionHelper.handleAdjustAttribution(isOrganic: true);
    expect(await AttributionHelper.getCachedTrafficType(), 'organic');
    expect(lateCallbacks, 0);

    await AttributionHelper.handleAdjustAttribution(isOrganic: false);
    expect(await AttributionHelper.getCachedTrafficType(), 'paid');
    expect(await AttributionHelper.hasSyncedPaidAttribution(), isTrue);
    expect(lateCallbacks, 1);

    // Subsequent callbacks do not re-trigger once synced for this install
    await AttributionHelper.handleAdjustAttribution(isOrganic: false);
    expect(lateCallbacks, 1);
  });

  test('AppApiService.reportAttribution sends expected payload to /v1/app/attribution',
      () async {
    final dio = Dio();
    final adapter = _RecordingAdapter();
    dio.httpClientAdapter = adapter;

    final api = AppApiService(dio);
    await api.reportAttribution(
      deviceId: 'dev_123',
      trafficType: 'paid',
      installReferrer: 'utm_source=facebook&fbclid=xyz',
    );

    expect(adapter.lastOptions?.method, 'POST');
    expect(adapter.lastOptions?.path, ApiEndpoints.appAttribution);
    expect(adapter.lastOptions?.data, {
      'device_id': 'dev_123',
      'traffic_type': 'paid',
      'install_referrer': 'utm_source=facebook&fbclid=xyz',
    });
  });
}
