import 'package:dio/dio.dart';
import 'package:dxx_shortdrama/core/utils/episode_playback_helper.dart';
import 'package:dxx_shortdrama/models/feed_response.dart';
import 'package:dxx_shortdrama/models/play_response.dart';
import 'package:dxx_shortdrama/models/stream_bundle.dart';
import 'package:dxx_shortdrama/services/api/drama_api_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDramaApiService extends DramaApiService {
  int playCalls = 0;
  PlayResponse nextPlayResponse;

  _FakeDramaApiService(this.nextPlayResponse) : super(Dio());

  @override
  Future<PlayResponse> playEpisode(
    String dramaId,
    int epNum, {
    String lang = 'en',
  }) async {
    playCalls++;
    return nextPlayResponse;
  }
}

void main() {
  group('StreamBundle & TTL buffer', () {
    test('subtracts 120s safety buffer when ttl > 180s', () {
      final now = DateTime(2026, 11, 16, 10, 0, 0);
      final expireAt = StreamBundle.computeSafeExpireAt(7200, now: now);
      expect(expireAt.difference(now).inSeconds, 7080);
    });

    test('does not subtract buffer when ttl <= 180s', () {
      final now = DateTime(2026, 11, 16, 10, 0, 0);
      expect(
        StreamBundle.computeSafeExpireAt(150, now: now).difference(now).inSeconds,
        150,
      );
      expect(
        StreamBundle.computeSafeExpireAt(-5, now: now).difference(now).inSeconds,
        0,
      );
    });

    test('parses expires_in_sec, expires_at, and resolves relative/full URLs', () {
      String resolveUrl(String raw) =>
          raw.startsWith('http') ? raw : 'https://api.dramota.com$raw';

      final bundle = StreamBundle.fromJson(
        {
          'video_url': '/v1/stream/abc.mp4',
          'expires_in_sec': 7200,
          'expires_at': 1794804000,
          'subtitles': [
            {'lang': 'en', 'label': 'English', 'url': 'https://cdn.dramota.com/s/sub.vtt'},
          ],
        },
        resolveUrl: resolveUrl,
      );

      expect(bundle.videoUrl, 'https://api.dramota.com/v1/stream/abc.mp4');
      expect(bundle.expiresInSec, 7200);
      expect(bundle.expiresAt, 1794804000);
      expect(bundle.isExpired, isFalse);
      expect(bundle.subtitles.first.url, 'https://cdn.dramota.com/s/sub.vtt');
    });
  });

  group('Response models parse expires_in_sec & expires_at', () {
    test('PreviewInfo & ForYouItem expose TTL and expiration', () {
      final item = ForYouItem.fromJson({
        'drama_id': '123',
        'title': 'Test Drama',
        'preview': {
          'episode_number': 1,
          'has_stream': true,
          'video_url': 'https://cdn.dramota.com/s/tok.mp4',
          'expires_in_sec': 14400,
          'expires_at': 1794811200,
          'subtitles': [],
        },
      });

      expect(item.preview, isNotNull);
      expect(item.preview!.hasStream, isTrue);
      expect(item.preview!.expiresInSec, 14400);
      expect(item.preview!.expiresAt, 1794811200);
      expect(item.isStreamExpired, isFalse);
    });

    test('PlayResponse & UnlockResponse parse expires_in_sec and expires_at', () {
      final playResp = PlayResponse.fromJson({
        'drama_id': '2040371867346186242',
        'episode_number': 5,
        'video_url': '/v1/stream/play.mp4',
        'expires_in_sec': 7200,
        'expires_at': 1794804000,
        'subtitles': [],
      });
      expect(playResp.expiresInSec, 7200);
      expect(playResp.expiresAt, 1794804000);
      expect(playResp.isStreamExpired, isFalse);

      final unlockResp = UnlockResponse.fromJson({
        'coin_balance': 120,
        'bonus_coin_balance': 20,
        'video_url': '/v1/stream/unlock.mp4',
        'expires_in_sec': 7200,
        'expires_at': 1794804000,
        'subtitles': [],
      });
      expect(unlockResp.expiresInSec, 7200);
      expect(unlockResp.expiresAt, 1794804000);
      expect(unlockResp.toStreamBundle().videoUrl, '/v1/stream/unlock.mp4');
    });
  });

  group('EpisodePlaybackHelper', () {
    test('reuses valid cached bundle with 0 API calls', () async {
      final fakeApi = _FakeDramaApiService(
        PlayResponse(
          dramaId: 'd1',
          episodeNumber: 2,
          videoUrl: '/v1/stream/new.mp4',
        ),
      );
      final helper = EpisodePlaybackHelper(fakeApi);
      final cached = StreamBundle(
        videoUrl: '/v1/stream/cached.mp4',
        subtitles: const [],
        expiresInSec: 7200,
        expireAt: DateTime.now().add(const Duration(hours: 1)),
      );

      final result = await helper.ensureFreshEpisodeStream(
        dramaId: 'd1',
        episodeNumber: 2,
        cachedBundle: cached,
      );

      expect(result.videoUrl, '/v1/stream/cached.mp4');
      expect(fakeApi.playCalls, 0);
    });

    test('calls /play when cached bundle is expired', () async {
      final fakeApi = _FakeDramaApiService(
        PlayResponse(
          dramaId: 'd1',
          episodeNumber: 2,
          videoUrl: '/v1/stream/fresh.mp4',
          expiresInSec: 7200,
        ),
      );
      final helper = EpisodePlaybackHelper(fakeApi);
      final expired = StreamBundle(
        videoUrl: '/v1/stream/old.mp4',
        subtitles: const [],
        expiresInSec: 7200,
        expireAt: DateTime.now().subtract(const Duration(minutes: 1)),
      );

      final result = await helper.ensureFreshEpisodeStream(
        dramaId: 'd1',
        episodeNumber: 2,
        cachedBundle: expired,
      );

      expect(result.videoUrl, '/v1/stream/fresh.mp4');
      expect(fakeApi.playCalls, 1);
    });

    test('isHttp403Error accurately detects 403 and Forbidden errors', () {
      expect(
        EpisodePlaybackHelper.isHttp403Error(
          PlatformException(
            code: 'VideoError',
            message: 'Response code: 403',
          ),
        ),
        isTrue,
      );
      expect(
        EpisodePlaybackHelper.isHttp403Error('HTTP 403 Forbidden'),
        isTrue,
      );
      expect(
        EpisodePlaybackHelper.isHttp403Error('Connection timeout 404'),
        isFalse,
      );
    });
  });
}
