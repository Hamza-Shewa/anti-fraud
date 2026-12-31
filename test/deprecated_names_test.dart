// Written the way an app that used flutter_anti_virtuals is: only the import
// is new.
import 'package:anti_fraud/anti_fraud.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _Platform extends FlutterAntiVirtualsPlatform {
  @override
  Future<AntiVirtualReport> scan(ScanOptions options) async =>
      const AntiVirtualReport({
        AntiVirtualSignal.vpn: SignalResult(detected: true),
        AntiVirtualSignal.rooted: SignalResult.unsupported(),
      });
}

String _advice(AntiVirtualSignal signal) => switch (signal) {
  AntiVirtualSignal.vpn => 'Turn off the VPN',
  AntiVirtualSignal.clonedApp => 'Use the original app',
  _ => signal.key,
};

void main() {
  final original = FlutterAntiVirtualsPlatform.instance;
  setUp(() => FlutterAntiVirtualsPlatform.instance = _Platform());
  tearDown(() => FlutterAntiVirtualsPlatform.instance = original);

  test('each old name is the new class', () {
    expect(FlutterAntiVirtuals, AntiFraud);
    expect(AntiVirtualGuard, AntiFraudGuard);
    expect(AntiVirtualBlockedBuilder, AntiFraudBlockedBuilder);
    expect(AntiVirtualMessages, AntiFraudMessages);
    expect(AntiVirtualMonitor, AntiFraudMonitor);
    expect(AntiVirtualReport, AntiFraudReport);
    expect(AntiVirtualSignal, AntiFraudSignal);
    expect(original, isA<MethodChannelFlutterAntiVirtuals>());
    expect(_Platform(), isNot(isA<MethodChannelFlutterAntiVirtuals>()));
  });

  test('scans, and reads the report by signal', () async {
    final AntiVirtualReport report = await FlutterAntiVirtuals.instance.scan();
    expect(report.isDetected(AntiVirtualSignal.vpn), isTrue);
    expect(report[AntiVirtualSignal.rooted]!.supported, isFalse);
    expect(identical(FlutterAntiVirtuals.instance, AntiFraud.instance), isTrue);
  });

  test('enum values, static members and switch', () {
    expect(AntiVirtualSignal.values, AntiFraudSignal.values);
    expect(AntiVirtualSignal.fromKey('clonedApp'), AntiFraudSignal.clonedApp);
    expect(_advice(AntiFraudSignal.vpn), 'Turn off the VPN');
    expect(_advice(AntiVirtualSignal.clonedApp), 'Use the original app');
    expect(_advice(AntiVirtualSignal.adb), 'adb');
    expect(
      AntiVirtualGuard.defaultBlockingSignals,
      AntiFraudGuard.defaultBlockingSignals,
    );
    expect(AntiVirtualMessages.english, same(AntiFraudMessages.english));
    expect(AntiVirtualMessages.english.copyWith(title: 'Stop').title, 'Stop');
  });

  test('the monitor', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final monitor = AntiVirtualMonitor(
      blockOn: {AntiVirtualSignal.vpn},
      liveMonitoring: false,
    )..start();
    addTearDown(monitor.dispose);
    await pumpEventQueue();
    expect(
      monitor.value,
      isA<GuardBlocked>().having((s) => s.matches, 'matches', [
        AntiFraudSignal.vpn,
      ]),
    );
  });

  testWidgets('the guard, with a builder of the old type', (tester) async {
    Widget blocked(BuildContext context, List<AntiVirtualSignal> matches) =>
        Text(
          'blocked by ${matches.single.key}',
          textDirection: TextDirection.ltr,
        );
    final AntiVirtualBlockedBuilder builder = blocked;
    await tester.pumpWidget(
      AntiVirtualGuard(
        blockOn: const {AntiVirtualSignal.vpn},
        liveMonitoring: false,
        blockedBuilder: builder,
        child: const Text('app', textDirection: TextDirection.ltr),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('blocked by vpn'), findsOneWidget);
    expect(find.text('app'), findsNothing);
  });

  test('the method channel implementation', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('anti_fraud');
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => <String, Object?>{
        'vpn': <String, Object?>{'detected': true, 'supported': true},
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final report = await MethodChannelFlutterAntiVirtuals().scan(
      ScanOptions().onlyChecking(AntiVirtualSignal.vpn),
    );
    expect(report.isDetected(AntiVirtualSignal.vpn), isTrue);
  });
}
