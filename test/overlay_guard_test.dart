import 'dart:async';
import 'dart:convert';

// material_ui, its replacement, needs Flutter 3.47; this package supports 3.38.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_anti_virtuals/flutter_anti_virtuals.dart';
import 'package:flutter_anti_virtuals/flutter_anti_virtuals_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePlatform extends FlutterAntiVirtualsPlatform
    with MockPlatformInterfaceMixin {
  final overlays = StreamController<bool>.broadcast(sync: true);
  Set<AntiVirtualSignal> detected = {};
  Uint8List? icon;
  int settingsOpened = 0;
  final backHeld = <bool>[];

  @override
  Stream<bool> get overlayChanges => overlays.stream;

  @override
  Future<bool> openOverlaySettings() async {
    settingsOpened++;
    return true;
  }

  @override
  Future<void> holdBackButton(bool hold) async => backHeld.add(hold);

  @override
  Future<Uint8List?> appIcon() async => icon;

  @override
  Future<AntiVirtualReport> scan(ScanOptions options) async =>
      AntiVirtualReport({
        for (final s in options.enabledSignals)
          s: SignalResult(detected: detected.contains(s)),
      });
}

// A 1x1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
  'WjR9awAAAABJRU5ErkJggg==',
);

/// Counts its taps, so a lost state shows as a reset counter.
class _Counter extends StatefulWidget {
  const _Counter();

  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int taps = 0;

  @override
  Widget build(BuildContext context) => Center(
    child: TextButton(
      onPressed: () => setState(() => taps++),
      child: Text('taps: $taps'),
    ),
  );
}

void main() {
  late _FakePlatform platform;
  late FlutterAntiVirtualsPlatform original;

  setUp(() {
    original = FlutterAntiVirtualsPlatform.instance;
    platform = _FakePlatform();
    FlutterAntiVirtualsPlatform.instance = platform;
  });

  tearDown(() => FlutterAntiVirtualsPlatform.instance = original);

  final english = AntiVirtualMessages.english;

  Future<void> overlay(WidgetTester tester, bool covered) async {
    platform.overlays.add(covered);
    await tester.pump();
    await tester.pump();
  }

  void background(WidgetTester tester) {
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  void foreground(WidgetTester tester) {
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  }

  group('OverlayGuard', () {
    Future<void> pump(WidgetTester tester, OverlayGuard guard) =>
        tester.pumpWidget(MaterialApp(home: guard));

    testWidgets(
      'covers the app while an overlay is there and keeps its state',
      (tester) async {
        final changes = <bool>[];
        await pump(
          tester,
          OverlayGuard(onChanged: changes.add, child: const _Counter()),
        );
        await tester.tap(find.byType(TextButton));
        await tester.pump();
        expect(find.text('taps: 1'), findsOneWidget);
        expect(find.text(english.overlayTitle), findsNothing);

        await overlay(tester, true);
        expect(find.text(english.overlayTitle), findsOneWidget);
        expect(find.text(english.overlayMessage), findsOneWidget);
        // The app below gets no touches.
        await tester.tapAt(const Offset(5, 5));
        await tester.tap(find.text('taps: 1'), warnIfMissed: false);
        await tester.pump();
        expect(find.text('taps: 1'), findsOneWidget);

        await overlay(tester, false);
        expect(find.text(english.overlayTitle), findsNothing);
        await tester.tap(find.byType(TextButton));
        await tester.pump();
        expect(find.text('taps: 2'), findsOneWidget);
        expect(changes, [true, false]);
      },
    );

    testWidgets('repeated events for the same overlay are reported once', (
      tester,
    ) async {
      final changes = <bool>[];
      await pump(
        tester,
        OverlayGuard(onChanged: changes.add, child: const SizedBox()),
      );
      await overlay(tester, true);
      await overlay(tester, true);
      expect(changes, [true]);
    });

    testWidgets('the settings button opens the overlay settings', (
      tester,
    ) async {
      await pump(tester, const OverlayGuard(child: SizedBox()));
      await overlay(tester, true);
      await tester.tap(find.text(english.overlaySettings));
      expect(platform.settingsOpened, 1);
    });

    testWidgets('showSettings: false leaves only Try again', (tester) async {
      await pump(
        tester,
        const OverlayGuard(showSettings: false, child: SizedBox()),
      );
      await overlay(tester, true);
      expect(find.text(english.overlaySettings), findsNothing);

      await tester.tap(find.text(english.retry));
      await tester.pump();
      expect(find.text(english.overlayTitle), findsNothing);
      // The overlay was still there after all.
      await overlay(tester, true);
      expect(find.text(english.overlayTitle), findsOneWidget);
    });

    testWidgets('closes when the user returns from the settings', (
      tester,
    ) async {
      await pump(tester, const OverlayGuard(child: SizedBox()));
      await overlay(tester, true);
      background(tester);
      foreground(tester);
      await tester.pump();
      expect(find.text(english.overlayTitle), findsNothing);
    });

    testWidgets('stays when only the notification shade was opened', (
      tester,
    ) async {
      await pump(tester, const OverlayGuard(child: SizedBox()));
      await overlay(tester, true);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text(english.overlayTitle), findsOneWidget);
    });

    testWidgets('a builder can show a dialog with the same actions', (
      tester,
    ) async {
      await pump(
        tester,
        OverlayGuard(
          builder: (context, prompt) => AlertDialog(
            title: const Text('my dialog'),
            actions: [
              TextButton(
                onPressed: prompt.openSettings,
                child: const Text('fix it'),
              ),
              TextButton(onPressed: prompt.retry, child: const Text('later')),
            ],
          ),
          child: const Text('my app'),
        ),
      );
      await overlay(tester, true);
      expect(find.text('my dialog'), findsOneWidget);
      expect(find.text('my app'), findsOneWidget);
      expect(find.text(english.overlayTitle), findsNothing);

      await tester.tap(find.text('fix it'));
      expect(platform.settingsOpened, 1);
      await tester.tap(find.text('later'));
      await tester.pump();
      expect(find.text('my dialog'), findsNothing);
    });

    testWidgets('a tap beside the dialog does not leave the page', (
      tester,
    ) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: const Text('home')),
      );
      unawaited(
        navigator.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => OverlayGuard(
              builder: (_, _) => const AlertDialog(title: Text('my dialog')),
              child: const Text('transfer'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await overlay(tester, true);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.text('transfer'), findsOneWidget);
      expect(find.text('my dialog'), findsOneWidget);
    });

    testWidgets('shows the app icon, or a stand-in without one', (
      tester,
    ) async {
      await pump(tester, const OverlayGuard(child: SizedBox()));
      await overlay(tester, true);
      expect(find.byIcon(Icons.layers_outlined), findsOneWidget);

      await overlay(tester, false);
      platform.icon = _png;
      await overlay(tester, true);
      final image = tester.widget<Image>(find.byType(Image));
      expect((image.image as MemoryImage).bytes, _png);
      expect(find.byIcon(Icons.layers_outlined), findsNothing);
    });

    testWidgets('a screen reader gets the prompt and not the app below', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pump(tester, const OverlayGuard(child: Text('my app')));
      expect(find.semantics.byLabel('my app'), findsOne);

      await overlay(tester, true);
      expect(find.semantics.byLabel('my app'), findsNothing);
      expect(
        tester.getSemantics(find.text(english.overlayTitle)),
        isSemantics(
          label: english.overlayTitle,
          isHeader: true,
          isLiveRegion: true,
        ),
      );
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
      await expectLater(tester, meetsGuideline(textContrastGuideline));

      // What a screen reader does on a double tap.
      tester.semantics.tap(find.semantics.byLabel(english.overlaySettings));
      expect(platform.settingsOpened, 1);
      await overlay(tester, false);
      expect(find.semantics.byLabel('my app'), findsOne);
      handle.dispose();
    });

    testWidgets('Arabic is laid out right to left', (tester) async {
      await pump(
        tester,
        const OverlayGuard(locale: Locale('ar', 'LY'), child: SizedBox()),
      );
      await overlay(tester, true);
      final title = find.text(AntiVirtualMessages.arabic.overlayTitle);
      expect(title, findsOneWidget);
      expect(Directionality.of(tester.element(title)), TextDirection.rtl);
      expect(
        find.text(AntiVirtualMessages.arabic.overlaySettings),
        findsOneWidget,
      );
    });

    testWidgets('fits a small phone in landscape with large text', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(568, 320);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester, const OverlayGuard(child: SizedBox()));
      await overlay(tester, true);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text(english.retry));
      await tester.tap(find.text(english.retry));
      await tester.pump();
      expect(find.text(english.overlayTitle), findsNothing);
    });

    testWidgets('Back is held exactly as long as a prompt is up', (
      tester,
    ) async {
      Widget build({bool first = true, bool second = true}) => MaterialApp(
        home: Column(
          children: [
            Expanded(
              child: OverlayGuard(enabled: first, child: const SizedBox()),
            ),
            if (second) const Expanded(child: OverlayGuard(child: SizedBox())),
          ],
        ),
      );
      await tester.pumpWidget(build());
      expect(platform.backHeld, isEmpty);
      await overlay(tester, true);
      expect(platform.backHeld, [true]);
      // One of the two prompts goes away, then the other.
      await tester.pumpWidget(build(second: false));
      expect(platform.backHeld, [true]);
      await tester.pumpWidget(build(first: false, second: false));
      expect(platform.backHeld, [true, false]);
    });

    testWidgets('a text field gets its focus back when the prompt closes', (
      tester,
    ) async {
      final focus = FocusNode();
      addTearDown(focus.dispose);
      await pump(
        tester,
        OverlayGuard(
          child: Material(child: TextField(focusNode: focus)),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      await overlay(tester, true);
      expect(focus.hasFocus, isFalse);
      await overlay(tester, false);
      expect(focus.hasFocus, isTrue);
    });

    testWidgets('a keyboard reaches the prompt above the navigator', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => OverlayGuard(child: child!),
          home: const _Counter(),
        ),
      );
      await overlay(tester, true);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(platform.settingsOpened, 1);
    });

    testWidgets('follows a change of the device language', (tester) async {
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
      await pump(tester, const OverlayGuard(child: SizedBox()));
      await overlay(tester, true);
      tester.platformDispatcher.localesTestValue = const [Locale('ar')];
      await tester.pump();
      expect(
        find.text(AntiVirtualMessages.arabic.overlayTitle),
        findsOneWidget,
      );
    });

    testWidgets('switching it off closes the prompt and stops watching', (
      tester,
    ) async {
      final changes = <bool>[];
      Widget build(bool enabled) => MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => OverlayGuard(
            enabled: enabled,
            // Rebuilding from the callback must be allowed.
            onChanged: (covered) => setState(() => changes.add(covered)),
            child: const _Counter(),
          ),
        ),
      );
      await tester.pumpWidget(build(true));
      await overlay(tester, true);
      await tester.pumpWidget(build(false));
      await tester.pump();
      expect(find.text(english.overlayTitle), findsNothing);
      expect(platform.overlays.hasListener, isFalse);
      expect(changes, [true, false]);

      await tester.pumpWidget(build(true));
      expect(platform.overlays.hasListener, isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(platform.overlays.hasListener, isFalse);
    });

    testWidgets('a failing watcher is reported', (tester) async {
      final errors = <Object>[];
      await pump(
        tester,
        OverlayGuard(
          onError: (error, _) => errors.add(error),
          child: const SizedBox(),
        ),
      );
      platform.overlays.addError('no window');
      expect(errors, ['no window']);

      await pump(tester, const OverlayGuard(child: SizedBox()));
      platform.overlays.addError('still no window');
      expect(tester.takeException(), 'still no window');
    });
  });

  group('AntiVirtualGuard.detectOverlays', () {
    Future<void> pump(WidgetTester tester, AntiVirtualGuard guard) async {
      await tester.pumpWidget(MaterialApp(home: guard));
      await tester.pump();
    }

    testWidgets('is off by default', (tester) async {
      await pump(tester, const AntiVirtualGuard(child: _Counter()));
      expect(platform.overlays.hasListener, isFalse);
    });

    testWidgets('shows the built-in prompt and tells the app', (tester) async {
      final changes = <bool>[];
      await pump(
        tester,
        AntiVirtualGuard(
          detectOverlays: true,
          onOverlayChanged: changes.add,
          messages: english.copyWith(overlayTitle: 'covered!'),
          child: const _Counter(),
        ),
      );
      await overlay(tester, true);
      expect(find.text('covered!'), findsOneWidget);
      await tester.tap(find.text(english.overlaySettings));
      expect(platform.settingsOpened, 1);
      await overlay(tester, false);
      expect(find.text('covered!'), findsNothing);
      expect(find.text('taps: 0'), findsOneWidget);
      expect(changes, [true, false]);
    });

    testWidgets('showOverlaySettings: false hides the settings button', (
      tester,
    ) async {
      await pump(
        tester,
        const AntiVirtualGuard(
          detectOverlays: true,
          showOverlaySettings: false,
          child: _Counter(),
        ),
      );
      await overlay(tester, true);
      expect(find.text(english.overlayTitle), findsOneWidget);
      expect(find.text(english.overlaySettings), findsNothing);
    });

    testWidgets('a failing overlay watcher reaches onError', (tester) async {
      final errors = <Object>[];
      await pump(
        tester,
        AntiVirtualGuard(
          detectOverlays: true,
          onError: (error, _) => errors.add(error),
          child: const SizedBox(),
        ),
      );
      platform.overlays.addError('no window');
      expect(errors, ['no window']);
    });

    testWidgets('overlayBuilder replaces the prompt', (tester) async {
      await pump(
        tester,
        AntiVirtualGuard(
          detectOverlays: true,
          overlayBuilder: (context, prompt) => Center(
            child: TextButton(
              onPressed: prompt.openSettings,
              child: const Text('mine'),
            ),
          ),
          child: const SizedBox(),
        ),
      );
      await overlay(tester, true);
      expect(find.text(english.overlayTitle), findsNothing);
      await tester.tap(find.text('mine'));
      expect(platform.settingsOpened, 1);
    });

    testWidgets('waits while the guard blocks the app', (tester) async {
      platform.detected = {AntiVirtualSignal.vpn};
      await pump(
        tester,
        const AntiVirtualGuard(detectOverlays: true, child: _Counter()),
      );
      expect(find.text(english.title), findsOneWidget);
      expect(platform.overlays.hasListener, isFalse);

      platform.detected = {};
      await tester.tap(find.text(english.retry));
      await tester.pump();
      await tester.pump();
      expect(platform.overlays.hasListener, isTrue);
      await overlay(tester, true);
      expect(find.text(english.overlayTitle), findsOneWidget);
    });
  });

  test('every shipped language has its own overlay texts', () {
    final all = [
      for (final language in AntiVirtualMessages.supportedLanguages)
        AntiVirtualMessages.forLocale(Locale(language)),
    ];
    expect(all.map((m) => m.overlayTitle).toSet(), hasLength(all.length));
    expect(all.map((m) => m.overlayMessage).toSet(), hasLength(all.length));
    expect(all.map((m) => m.overlaySettings).toSet(), hasLength(all.length));
  });
}
