import 'package:flutter_anti_virtuals/flutter_anti_virtuals.dart';
import 'package:flutter_test/flutter_test.dart';

// Servers read these names, and every app version in use sends them. Do not
// change the expected text: change the code back instead. The verifier's
// test/wire_format_test.dart accepts the same payload.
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
  test('the keys of the signals never change', () {
    expect(AntiVirtualSignal.values.map((signal) => signal.key), [
      'vpn',
      'proxy',
      'mockLocation',
      'virtualCamera',
      'emulator',
      'rooted',
      'hooked',
      'debugger',
      'screenCapture',
      'automation',
      'developerOptions',
      'adb',
      'clockTampering',
      'untrustedInstaller',
      'signatureMismatch',
      'accessibilityAbuse',
      'remoteControlApp',
      'clonedApp',
      'userCertificates',
      'sideloaded',
      'activeCall',
      'noScreenLock',
      'appDataMigrated',
    ]);
  });

  test('the signed text never changes', () {
    final report = AntiVirtualReport({
      for (final signal in AntiVirtualSignal.values)
        signal: const SignalResult(detected: false),
      AntiVirtualSignal.vpn: const SignalResult(detected: true),
      AntiVirtualSignal.mockLocation: const SignalResult(
        detected: true,
        details: ['com.lexa.fakegps'],
        installedApps: ['com.lexa.fakegps'],
      ),
      AntiVirtualSignal.hooked: const SignalResult.failed('check failed'),
      AntiVirtualSignal.sideloaded: const SignalResult.unsupported(),
    });
    expect(
      SignedReport.encodePayload(
        nonce: 'nonce-from-the-backend-0001',
        issuedAt: DateTime.utc(2026, 10, 14, 12),
        platform: 'android',
        report: report,
      ),
      _payload,
    );
  });

  test('the names around the signed text never change', () {
    SignedReport signed(PlatformAttestation attestation) => SignedReport(
      nonce: 'nonce-from-the-backend-0001',
      issuedAt: DateTime.utc(2026, 10, 14, 12),
      platform: 'android',
      payload: _payload,
      signature: const DeviceSignature(
        signature: 'c2ln',
        publicKey: 'a2V5',
        algorithm: 'SHA256withECDSA',
        protection: KeyProtection.strongBox,
        attested: true,
        certificateChain: ['Y2VydDE='],
      ),
      report: const AntiVirtualReport({}),
      attestation: attestation,
    );

    expect(
      signed(
        const PlatformAttestation(
          type: AttestationType.playIntegrity,
          token: 'token',
          isStandardRequest: true,
        ),
      ).toJson(),
      {
        'payload': _payload,
        'signature': 'c2ln',
        'algorithm': 'SHA256withECDSA',
        'publicKey': 'a2V5',
        'protection': 'strongBox',
        'attested': true,
        'certificateChain': ['Y2VydDE='],
        'attestation': {
          'type': 'playIntegrity',
          'token': 'token',
          'standard': true,
        },
      },
    );
    expect(
      signed(
        const PlatformAttestation(
          type: AttestationType.appAttest,
          token: 'token',
          keyId: 'key-1',
          isAssertion: true,
          deviceCheckToken: 'device',
        ),
      ).toJson()['attestation'],
      {
        'type': 'appAttest',
        'token': 'token',
        'keyId': 'key-1',
        'assertion': true,
        'deviceCheckToken': 'device',
      },
    );
  });
}
