import 'package:flutter/foundation.dart';
import 'package:anti_fraud/anti_fraud.dart';
import 'package:anti_fraud/anti_fraud_platform_interface.dart';
import 'package:anti_fraud/src/platform/unsupported_platform.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AntiFraudPlatform original;

  setUp(() {
    original = AntiFraudPlatform.instance;
    AntiFraudUnsupported.registerWith();
  });

  tearDown(() {
    AntiFraudPlatform.instance = original;
    debugDefaultTargetPlatformOverride = null;
  });

  test('registerWith installs the fallback', () {
    expect(AntiFraudPlatform.instance, isA<AntiFraudUnsupported>());
  });

  test(
    'every requested signal is unsupported and the report is clean',
    () async {
      final options = ScanOptions(checkVpn: false);
      final report = await AntiFraud.instance.scan(options);
      expect(report.results.keys.toSet(), options.enabledSignals);
      expect(report.results.values.every((r) => !r.supported), isTrue);
      expect(report.isClean, isTrue);
      expect(report.failed, isEmpty);
    },
  );

  test('screen protection reports nothing applied', () async {
    expect(await AntiFraud.instance.protectScreen(), isFalse);
    expect(await AntiFraud.instance.unprotectScreen(), isFalse);
  });

  test('signing and attestation throw UnsupportedError', () {
    final platform = AntiFraudPlatform.instance;
    expect(() => platform.signPayload('n' * 16, '{}'), throwsUnsupportedError);
    expect(
      () => platform.requestAttestation('{}', const AttestationOptions()),
      throwsUnsupportedError,
    );
  });

  test('verify() still refuses desktop platforms', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    expect(
      () => AntiFraud.instance.verify(nonce: 'n' * 16),
      throwsUnsupportedError,
    );
  });

  test('the environment never reports changes', () async {
    expect(await AntiFraudPlatform.instance.environmentChanges.isEmpty, isTrue);
  });
}
