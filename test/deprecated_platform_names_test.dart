// Imports only the two libraries that these names came from in
// flutter_anti_virtuals, as a test fake or another implementation does.
import 'package:anti_fraud/anti_fraud_method_channel.dart';
import 'package:anti_fraud/anti_fraud_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';

class _Platform extends FlutterAntiVirtualsPlatform {}

void main() {
  test('the platform libraries still know their old names', () {
    final original = FlutterAntiVirtualsPlatform.instance;
    addTearDown(() => FlutterAntiVirtualsPlatform.instance = original);
    expect(original, isA<MethodChannelFlutterAntiVirtuals>());
    expect(MethodChannelFlutterAntiVirtuals, MethodChannelAntiFraud);

    final fake = _Platform();
    FlutterAntiVirtualsPlatform.instance = fake;
    expect(AntiFraudPlatform.instance, same(fake));
  });
}
