import 'dart:convert';

import 'package:flutter/foundation.dart';
// material_ui, its replacement, needs Flutter 3.47; this package supports 3.38.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:anti_fraud/anti_fraud.dart';
import 'package:anti_fraud/anti_fraud_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _Platform extends AntiFraudPlatform with MockPlatformInterfaceMixin {
  Map<AntiFraudSignal, SignalResult> results = {};
  final protections = <ScreenProtectionOptions?>[];

  @override
  Future<AntiFraudReport> scan(ScanOptions options) async => AntiFraudReport({
    for (final s in options.enabledSignals)
      s: results[s] ?? const SignalResult(detected: false),
  });

  @override
  Future<bool> setScreenProtection(ScreenProtectionOptions? options) async {
    protections.add(options);
    return true;
  }

  @override
  Future<DeviceSignature> signPayload(String nonce, String payload) async =>
      const DeviceSignature(
        signature: 'c2ln',
        publicKey: 'a2V5',
        algorithm: 'SHA256withECDSA',
        protection: KeyProtection.hardware,
        attested: false,
      );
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

  group('failed checks are unknown, not clean', () {
    test('a failed native check is parsed as failed', () {
      final result = SignalResult.fromMap({
        'detected': false,
        'supported': false,
        'failed': true,
        'error': 'SecurityException',
      });
      expect(result.failed, isTrue);
      expect(result.error, 'SecurityException');
      expect(result.detected, isFalse);
    });

    test('a requested signal missing from the native map is failed', () {
      final report = AntiFraudReport.fromMap(
        {
          'vpn': {'detected': false},
        },
        requested: {AntiFraudSignal.vpn, AntiFraudSignal.proxy},
      );
      expect(report.failed, {AntiFraudSignal.proxy});
      expect(report.detected, isEmpty);
      expect(report.isClean, isFalse);
      expect(report.toJson()['proxy'], containsPair('failed', true));
    });

    test(
      'a null native reply throws instead of an empty clean report',
      () async {
        AntiFraudPlatform.instance = original;
        const channel = MethodChannel('anti_fraud');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(channel, (call) async => null);
        addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
        await expectLater(
          AntiFraud.instance.scan(),
          throwsA(
            isA<PlatformException>().having((e) => e.code, 'code', 'no_result'),
          ),
        );
      },
    );

    test('the signed payload marks a failed check', () async {
      platform.results = {
        AntiFraudSignal.vpn: const SignalResult.failed('boom'),
      };
      final signed = await AntiFraud.instance.verify(
        nonce: 'nonce-from-the-backend-0001',
        options: ScanOptions().onlyChecking(AntiFraudSignal.vpn),
      );
      final payload = jsonDecode(signed.payload) as Map<String, Object?>;
      expect(payload['signals'], {
        'vpn': {'detected': false, 'supported': true, 'failed': true},
      });
    });

    test('the signed payload marks an installed-only detection', () async {
      platform.results = {
        AntiFraudSignal.mockLocation: const SignalResult(
          detected: true,
          details: ['mock app com.lexa.fakegps'],
          installedApps: ['mock app com.lexa.fakegps'],
        ),
      };
      final signed = await AntiFraud.instance.verify(
        nonce: 'nonce-from-the-backend-0001',
        options: ScanOptions().onlyChecking(AntiFraudSignal.mockLocation),
      );
      final payload = jsonDecode(signed.payload) as Map<String, Object?>;
      expect(payload['signals'], {
        'mockLocation': {
          'detected': true,
          'supported': true,
          'installedOnly': true,
        },
      });
    });

    test('verify refuses platforms other than Android and iOS', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await expectLater(
        AntiFraud.instance.verify(nonce: 'nonce-from-the-backend-0001'),
        throwsUnsupportedError,
      );
    });

    test('results compare by value', () {
      expect(
        const SignalResult(detected: true, details: ['a']),
        const SignalResult(detected: true, details: ['a']),
      );
      expect(
        const SignalResult.failed('x'),
        isNot(const SignalResult(detected: false)),
      );
    });
  });

  group('guard', () {
    const appKey = Key('app');
    Widget app(AntiFraudGuard guard) => MaterialApp(home: guard);

    testWidgets('failClosed blocks on a failed blocking check', (tester) async {
      platform.results = {
        AntiFraudSignal.vpn: const SignalResult.failed('boom'),
      };
      await tester.pumpWidget(
        app(
          const AntiFraudGuard(
            failClosed: true,
            child: Text('app', key: appKey),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(appKey, skipOffstage: false), findsNothing);
      expect(find.text(AntiFraudMessages.english.scanFailed), findsOneWidget);
    });

    testWidgets('without failClosed a failed check does not block', (
      tester,
    ) async {
      platform.results = {
        AntiFraudSignal.vpn: const SignalResult.failed('boom'),
      };
      await tester.pumpWidget(
        app(const AntiFraudGuard(child: Text('app', key: appKey))),
      );
      await tester.pump();
      expect(find.byKey(appKey), findsOneWidget);
    });

    testWidgets('a failed non-blocking check does not block', (tester) async {
      platform.results = {
        AntiFraudSignal.adb: const SignalResult.failed('boom'),
      };
      await tester.pumpWidget(
        app(
          const AntiFraudGuard(
            failClosed: true,
            child: Text('app', key: appKey),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(appKey), findsOneWidget);
    });

    const installedOnly = SignalResult(
      detected: true,
      details: ['mock app com.lexa.fakegps'],
      installedApps: ['mock app com.lexa.fakegps'],
    );

    testWidgets('an installed tool alone does not block by default', (
      tester,
    ) async {
      platform.results = {AntiFraudSignal.mockLocation: installedOnly};
      AntiFraudReport? reported;
      await tester.pumpWidget(
        app(
          AntiFraudGuard(
            onReport: (r) => reported = r,
            child: const Text('app', key: appKey),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(appKey), findsOneWidget);
      expect(reported!.detected, contains(AntiFraudSignal.mockLocation));
    });

    testWidgets('blockOnInstalledApps blocks on an installed tool', (
      tester,
    ) async {
      platform.results = {AntiFraudSignal.mockLocation: installedOnly};
      await tester.pumpWidget(
        app(
          const AntiFraudGuard(
            blockOnInstalledApps: true,
            child: Text('app', key: appKey),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(appKey, skipOffstage: false), findsNothing);
    });

    testWidgets('an active mock fix blocks even with an installed tool', (
      tester,
    ) async {
      platform.results = {
        AntiFraudSignal.mockLocation: const SignalResult(
          detected: true,
          details: ['mock location from provider gps', 'mock app x'],
          installedApps: ['mock app x'],
        ),
      };
      await tester.pumpWidget(
        app(const AntiFraudGuard(child: Text('app', key: appKey))),
      );
      await tester.pump();
      expect(find.byKey(appKey, skipOffstage: false), findsNothing);
    });

    testWidgets('a guard leaving does not undo protectScreen()', (
      tester,
    ) async {
      await AntiFraud.instance.protectScreen(
        const ScreenProtectionOptions(hideOverlayWindows: false),
      );
      await tester.pumpWidget(
        app(
          const AntiFraudGuard(
            protectScreen: ScreenProtectionOptions(secureWindow: false),
            child: Text('app', key: appKey),
          ),
        ),
      );
      await tester.pump();
      expect(platform.protections.last, const ScreenProtectionOptions());
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(
        platform.protections.last,
        const ScreenProtectionOptions(hideOverlayWindows: false),
      );
      await AntiFraud.instance.unprotectScreen();
      expect(platform.protections.last, isNull);
    });
  });
}
