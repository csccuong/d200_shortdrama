import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:dxx_shortdrama/core/security/drama_crypto_engine.dart';

void main() {
  test('Verify Drama Crypto Engine matches Backend Flat RC_V2, SIGN_V2 & RESP_V2 Vectors 100%', () async {
    final engine = DramaCryptoEngine(
      appCode: 'default_app', // Khớp key rc_app_code trên Firebase Remote Config
      packageName: 'com.dramareels.shorttv',
      appNativeSecret: 'SD_NativeGuard_UnitTest_2026',
      enforceApkCert: false,
    );

    // 1. Giải mã 4 key phẳng từ Firebase Remote Config (0% JSON!)
    final priUrl = await engine.decryptRemoteConfigKey(
      rcKeyName: 'rc_api_url_primary',
      encryptedValue:
          'enc_v2:ERERERERERERERERMF5r0QznVcgvPEJr/Wt6wgHRHb6ynclhUbdI45XccbRmITYaoIJ9',
    );
    expect(priUrl, 'https://api.dramota.com');

    final fbUrl = await engine.decryptRemoteConfigKey(
      rcKeyName: 'rc_api_url_fallback',
      encryptedValue: '',
    );
    expect(fbUrl, '');

    final cdnUrl = await engine.decryptRemoteConfigKey(
      rcKeyName: 'rc_media_cdn',
      encryptedValue:
          'enc_v2:EhISEhISEhISEhISH8WJ3HChMVNc/ZmYK9n+UWwoSO+Mp45ouRtanO/bWZHa8djnikib',
    );
    expect(cdnUrl, 'https://cdn.dramota.com');

    final salt = await engine.decryptRemoteConfigKey(
      rcKeyName: 'rc_crypto_salt',
      encryptedValue:
          'enc_v2:ExMTExMTExMTExMT4YnaP+NUOjybNpMMbrd0J6DuXAz5gP/YgmuOV9xHUGTGkTp+WTf4',
    );
    expect(salt, 'drama_dynamic_salt_2026');
    engine.activeSalt = salt;

    // 2. Test ký Request X-Sign (HMAC-SHA256)
    final sig = engine.computeRequestSignature(
      method: 'POST',
      pathOnly: '/v1/app/init',
      timestamp: '1761720000',
      nonce: 'nc_a1b2c3d4e5f60718293a',
      deviceId: 'dev_test_001',
      bodyBytes: utf8.encode('{"device_id":"dev_test_001","app_language":"en"}'),
    );
    expect(sig, 'dacb8edf9fc4e3b3c963e6fd58c958db682b78d65320f339f10a4abf54e58308');

    // 3. Test giải mã Dynamic Response v2.<Base64>
    final dec = await engine.decryptV2Response(
      encryptedData:
          'v2.IiIiIiIiIiIiIiIiZSdisQzcHgvYHh4obFwa6EaKjkDiauZ4/2RpcjDDds8X8MPUchRdmtJXy+uDuntJxGhqqxE87is=',
      versionCode: '100',
      reqTimestamp: '1761720000',
      reqNonce: 'nc_a1b2c3d4e5f60718293a',
      usedSessionSeed: 'seed_9988776655443322',
    );
    expect(dec.json['hello'], 'Short Drama Studio');
    expect(dec.json['ok'], true);
  });
}
