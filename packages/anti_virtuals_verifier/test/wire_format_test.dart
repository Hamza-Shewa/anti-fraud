import 'dart:convert';

import 'package:anti_virtuals_verifier/anti_virtuals_verifier.dart';
import 'package:test/test.dart';

import 'support/fake_device.dart';

// What the app signs, letter by letter. The plugin's
// test/wire_format_test.dart produces the same text. Apps in use keep sending
// it, so do not change it.
const _payload =
    '{"v":1,"nonce":"nonce-from-the-backend-0001",'
    '"issuedAt":1791979200000,"platform":"android","signals":{'
    '"vpn":{"detected":true,"supported":true},'
    '"proxy":{"detected":false,"supported":true},'
    '"mockLocation":{"detected":true,"supported":true,"installedOnly":true},'
    '"virtualCamera":{"detected":false,"supported":true},'
    '"emulator":{"detected":false,"supported":true},'
    '"rooted":{"detected":false,"supported":true},'
    '"hooked":{"detected":false,"supported":true,"failed":true},'
    '"debugger":{"detected":false,"supported":true},'
    '"screenCapture":{"detected":false,"supported":true},'
    '"automation":{"detected":false,"supported":true},'
    '"developerOptions":{"detected":false,"supported":true},'
    '"adb":{"detected":false,"supported":true},'
    '"clockTampering":{"detected":false,"supported":true},'
    '"untrustedInstaller":{"detected":false,"supported":true},'
    '"signatureMismatch":{"detected":false,"supported":true},'
    '"accessibilityAbuse":{"detected":false,"supported":true},'
    '"remoteControlApp":{"detected":false,"supported":true},'
    '"clonedApp":{"detected":false,"supported":true},'
    '"userCertificates":{"detected":false,"supported":true},'
    '"sideloaded":{"detected":false,"supported":false},'
    '"activeCall":{"detected":false,"supported":true},'
    '"noScreenLock":{"detected":false,"supported":true},'
    '"appDataMigrated":{"detected":false,"supported":true}'
    '}}';

void main() {
  test('accepts the payload that the app signs', () async {
    final issuedAt = DateTime.utc(2026, 10, 14, 12);
    final device = FakeDevice();
    final signed = device.androidReport(
      nonce: 'nonce-from-the-backend-0001',
      issuedAt: issuedAt,
      signals:
          (jsonDecode(_payload) as Map<String, Object?>)['signals']!
              as Map<String, Object?>,
    );
    expect(signed['payload'], _payload);

    final result = await SignedReportVerifier(
      nonces: _OneNonce('nonce-from-the-backend-0001'),
      policy: const VerificationPolicy(
        android: AndroidPolicy(
          packageNames: {packageName},
          signingCertificateDigests: {signingDigest},
        ),
        blockOn: {'rooted'},
      ),
      trustedRoots: device.roots,
      clock: () => issuedAt,
    ).verify(signed);

    expect(result, isA<Accepted>());
    final report = (result as Accepted).report;
    expect(report.signals, hasLength(23));
    expect(report.detected, {'vpn', 'mockLocation'});
    expect(report.failed, {'hooked'});
    expect(report.signals['mockLocation']!.installedOnly, isTrue);
    expect(report.signals['sideloaded']!.supported, isFalse);
  });
}

/// Issued one nonce, which is good once.
final class _OneNonce implements NonceStore {
  _OneNonce(this._nonce);

  String? _nonce;

  @override
  Future<bool> consume(String nonce) async {
    final known = nonce == _nonce;
    if (known) _nonce = null;
    return known;
  }
}
