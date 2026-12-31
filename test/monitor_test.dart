import 'dart:async';

// material_ui, its replacement, needs Flutter 3.47; this package supports 3.38.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:anti_fraud/anti_fraud.dart';
import 'package:anti_fraud/anti_fraud_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _Platform extends AntiFraudPlatform with MockPlatformInterfaceMixin {
  Set<AntiFraudSignal> detected = {};
  Object? error;
  int scans = 0;
  final changes = StreamController<void>.broadcast(sync: true);

  /// Holds a scan back until it completes; the report is what the device
  /// looked like when the scan started.
  Completer<void>? gate;

  @override
  Stream<void> get environmentChanges => changes.stream;

  @override
  Future<AntiFraudReport> scan(ScanOptions options) async {
    scans++;
    if (error != null) throw error!;
    final report = AntiFraudReport({
      for (final s in options.enabledSignals)
        s: SignalResult(detected: detected.contains(s)),
    });
    await gate?.future;
    return report;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Platform platform;
  late AntiFraudPlatform original;

  setUp(() {
    original = AntiFraudPlatform.instance;
    platform = _Platform();
    AntiFraudPlatform.instance = platform;
  });

  tearDown(() => AntiFraudPlatform.instance = original);

  group('AntiFraudMonitor', () {
    test('scans on start and allows a clean device', () async {
      final monitor = AntiFraudMonitor();
      addTearDown(monitor.dispose);
      expect(monitor.value, isA<GuardScanning>());
      monitor.start();
      await pumpEventQueue();
      expect(monitor.value, isA<GuardAllowed>());
      expect(monitor.value.report!.isClean, isTrue);
      expect(platform.scans, 1);
    });

    test('blocks on a blocking detection, in signal order', () async {
      platform.detected = {AntiFraudSignal.mockLocation, AntiFraudSignal.vpn};
      final monitor = AntiFraudMonitor()..start();
      addTearDown(monitor.dispose);
      await pumpEventQueue();
      final state = monitor.value as GuardBlocked;
      expect(state.matches, [
        AntiFraudSignal.vpn,
        AntiFraudSignal.mockLocation,
      ]);
      expect(state.unverified, isFalse);
    });

    test('a failed scan fails open unless failClosed', () async {
      platform.error = StateError('boom');
      final errors = <Object>[];
      final open = AntiFraudMonitor(onError: (e, _) => errors.add(e))..start();
      final closed = AntiFraudMonitor(
        failClosed: true,
        onError: (e, _) => errors.add(e),
      )..start();
      addTearDown(open.dispose);
      addTearDown(closed.dispose);
      await pumpEventQueue();
      expect(open.value, isA<GuardAllowed>());
      expect(open.value.error, isA<StateError>());
      expect((closed.value as GuardBlocked).unverified, isTrue);
      expect(errors, hasLength(2));
    });

    test('changing the policy re-decides without scanning', () async {
      platform.detected = {AntiFraudSignal.rooted};
      final monitor = AntiFraudMonitor()..start();
      addTearDown(monitor.dispose);
      await pumpEventQueue();
      expect(monitor.value, isA<GuardAllowed>());
      monitor.blockOn = {AntiFraudSignal.rooted};
      expect((monitor.value as GuardBlocked).matches, [AntiFraudSignal.rooted]);
      expect(platform.scans, 1);
    });

    test('reports every scan on the stream and onReport', () async {
      final seen = <AntiFraudReport>[];
      final monitor = AntiFraudMonitor(onReport: seen.add)..start();
      addTearDown(monitor.dispose);
      final streamed = monitor.reports.take(2).toList();
      await pumpEventQueue();
      platform.detected = {AntiFraudSignal.vpn};
      await monitor.rescan();
      expect(await streamed, hasLength(2));
      expect(seen.last.detected, {AntiFraudSignal.vpn});
      expect(monitor.value.isBlocked, isTrue);
    });

    test('a new ScanOptions value rescans, an equal one does not', () async {
      final monitor = AntiFraudMonitor()..start();
      addTearDown(monitor.dispose);
      await pumpEventQueue();
      monitor.options = ScanOptions();
      await pumpEventQueue();
      expect(platform.scans, 1);
      monitor.options = ScanOptions(checkVpn: false);
      await pumpEventQueue();
      expect(platform.scans, 2);
    });

    test('rescan() during a scan completes with the scan after it', () async {
      platform.gate = Completer<void>();
      final monitor = AntiFraudMonitor()..start();
      addTearDown(monitor.dispose);
      await pumpEventQueue();

      // The VPN comes up after the running scan has read the device.
      platform.detected = {AntiFraudSignal.vpn};
      var done = false;
      final rescan = monitor.rescan().then((_) => done = true);
      await pumpEventQueue();
      expect(done, isFalse);

      final first = platform.gate!;
      platform.gate = Completer<void>();
      first.complete();
      await pumpEventQueue();
      expect(monitor.value, isA<GuardAllowed>());
      expect(done, isFalse);

      platform.gate!.complete();
      await rescan;
      expect(monitor.value.isBlocked, isTrue);
      expect(platform.scans, 2);
    });

    test('dispose() completes a rescan() that was still waiting', () async {
      platform.gate = Completer<void>();
      final monitor = AntiFraudMonitor()..start();
      await pumpEventQueue();
      final rescan = monitor.rescan();
      monitor.dispose();
      await rescan;
    });

    testWidgets('a scan that hangs counts as failed after scanTimeout', (
      tester,
    ) async {
      platform.gate = Completer<void>();
      final errors = <Object>[];
      final open = AntiFraudMonitor(onError: (e, _) => errors.add(e))..start();
      final closed = AntiFraudMonitor(
        failClosed: true,
        scanTimeout: const Duration(seconds: 2),
        onError: (e, _) => errors.add(e),
      )..start();
      addTearDown(open.dispose);
      addTearDown(closed.dispose);

      await tester.pump(const Duration(seconds: 3));
      expect((closed.value as GuardBlocked).unverified, isTrue);
      expect(open.value, isA<GuardScanning>());

      await tester.pump(const Duration(seconds: 8));
      expect(open.value, isA<GuardAllowed>());
      expect(errors, everyElement(isA<TimeoutException>()));
      expect(errors, hasLength(2));
    });
  });

  group('retry', () {
    Widget app(AntiFraudGuard guard) => MaterialApp(home: guard);
    const appKey = Key('app');

    testWidgets('the built-in screen scans again and lets the app in', (
      tester,
    ) async {
      platform.detected = {AntiFraudSignal.vpn};
      await tester.pumpWidget(
        app(const AntiFraudGuard(child: Text('app', key: appKey))),
      );
      await tester.pump();
      expect(find.text('Try again'), findsOneWidget);
      platform.detected = {};
      await tester.tap(find.text('Try again'));
      await tester.pump();
      await tester.pump();
      expect(platform.scans, 2);
      expect(find.byKey(appKey), findsOneWidget);
    });

    testWidgets('showRetry: false hides the button', (tester) async {
      platform.detected = {AntiFraudSignal.vpn};
      await tester.pumpWidget(
        app(
          const AntiFraudGuard(
            showRetry: false,
            child: Text('app', key: appKey),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Try again'), findsNothing);
    });

    testWidgets('a custom screen can rescan through the guard', (tester) async {
      platform.detected = {AntiFraudSignal.vpn};
      await tester.pumpWidget(
        app(
          AntiFraudGuard(
            blockedBuilder: (context, matches) => TextButton(
              onPressed: () => AntiFraudGuard.rescan(context),
              child: const Text('check again'),
            ),
            child: const Text('app', key: appKey),
          ),
        ),
      );
      await tester.pump();
      platform.detected = {};
      await tester.tap(find.text('check again'));
      await tester.pump();
      await tester.pump();
      expect(find.byKey(appKey), findsOneWidget);
    });

    test('every shipped language has a retry label', () {
      expect(AntiFraudMessages.arabic.retry, isNot('Try again'));
      expect(AntiFraudMessages.french.retry, 'Réessayer');
      expect(AntiFraudMessages.spanish.retry, 'Reintentar');
      expect(
        AntiFraudMessages.english.copyWith(retry: 'Check again').retry,
        'Check again',
      );
    });
  });
}
