import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
// material_ui, its replacement, needs Flutter 3.47; this package supports 3.38.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OpacityLayer;
import 'package:flutter/services.dart';
import 'package:flutter_anti_virtuals/flutter_anti_virtuals.dart';
import 'package:flutter_anti_virtuals/flutter_anti_virtuals_method_channel.dart';
import 'package:flutter_anti_virtuals/flutter_anti_virtuals_platform_interface.dart';
import 'package:flutter_anti_virtuals/src/guard/privacy_cover.dart'
    show PrivacyCoverPicture;
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

class _FakePlatform extends FlutterAntiVirtualsPlatform
    with MockPlatformInterfaceMixin {
  final requests = StreamController<PrivacyCoverReason?>.broadcast(sync: true);
  // What the native side has, by cover.
  final covers = <int, ({PrivacyCoverPicture? picture, Rect? place})>{};
  var captures = 0;
  Uint8List? icon;

  @override
  Stream<PrivacyCoverReason?> get coverRequests => requests.stream;

  @override
  Future<void> setRecentsCover(
    int id, {
    PrivacyCoverPicture? picture,
    Rect? place,
  }) async {
    if (picture != null) captures++;
    final old = covers[id];
    covers[id] = (picture: picture ?? old?.picture, place: place ?? old?.place);
  }

  @override
  Future<void> removeRecentsCover(int id) async => covers.remove(id);

  @override
  Future<Uint8List?> appIcon() async => icon;

  @override
  Future<AntiVirtualReport> scan(ScanOptions options) async =>
      AntiVirtualReport({
        for (final s in options.enabledSignals)
          s: const SignalResult(detected: false),
      });
}

class _SilentPlatform extends FlutterAntiVirtualsPlatform
    with MockPlatformInterfaceMixin {}

// A 1x1 PNG.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGA'
  'WjR9awAAAABJRU5ErkJggg==',
);

void main() {
  late _FakePlatform platform;
  late FlutterAntiVirtualsPlatform original;

  setUp(() {
    original = FlutterAntiVirtualsPlatform.instance;
    platform = _FakePlatform();
    FlutterAntiVirtualsPlatform.instance = platform;
  });

  tearDown(() => FlutterAntiVirtualsPlatform.instance = original);

  const recents = PrivacyCoverReason.recents;
  const panel = PrivacyCoverReason.systemPanel;

  /// What is on top of the app. The cover also exists out of sight, for its
  /// picture.
  Finder shown(Finder matching) => find.descendant(
    of: find.byWidgetPredicate(
      (w) =>
          w is Listener &&
          w.behavior == HitTestBehavior.opaque &&
          w.child is AbsorbPointer,
    ),
    matching: matching,
  );
  final lock = shown(find.byIcon(Icons.lock_outline));

  Future<void> request(WidgetTester tester, PrivacyCoverReason? reason) async {
    platform.requests.add(reason);
    await tester.pump();
  }

  Future<void> pump(WidgetTester tester, Widget cover) =>
      tester.pumpWidget(MaterialApp(home: cover));

  /// Whether nothing of the app is left to see in the middle of the screen.
  bool covered(WidgetTester tester) {
    final screen = tester.getSize(find.byType(MaterialApp));
    return tester
        .widgetList<ColoredBox>(shown(find.byType(ColoredBox)))
        .any(
          (box) =>
              box.color == const Color(0xFF111111) &&
              tester.getSize(find.byWidget(box)) == screen,
        );
  }

  group('PrivacyCover', () {
    testWidgets('hides the app in the recents list and keeps its state', (
      tester,
    ) async {
      await pump(
        tester,
        const PrivacyCover(child: Material(child: TextField())),
      );
      await tester.enterText(find.byType(TextField), '1234');
      expect(covered(tester), isFalse);

      await request(tester, recents);
      expect(covered(tester), isTrue);
      expect(lock, findsOneWidget);

      await request(tester, null);
      expect(covered(tester), isFalse);
      expect(find.text('1234'), findsOneWidget);
    });

    testWidgets('the panel is covered only when asked for', (tester) async {
      await pump(tester, const PrivacyCover(child: SizedBox()));
      await request(tester, panel);
      expect(covered(tester), isFalse);

      await pump(
        tester,
        const PrivacyCover(underSystemPanel: true, child: SizedBox()),
      );
      await request(tester, panel);
      expect(covered(tester), isTrue);
    });

    testWidgets('the panel alone leaves the recents list uncovered', (
      tester,
    ) async {
      await pump(
        tester,
        const PrivacyCover(
          inRecents: false,
          underSystemPanel: true,
          child: SizedBox(),
        ),
      );
      await request(tester, recents);
      expect(covered(tester), isFalse);
      await request(tester, panel);
      expect(covered(tester), isTrue);
    });

    testWidgets('on iOS either flag covers, because the cases look the same', (
      tester,
    ) async {
      await pump(
        tester,
        const PrivacyCover(
          inRecents: false,
          underSystemPanel: true,
          child: SizedBox(),
        ),
      );
      await request(tester, recents);
      expect(covered(tester), isTrue);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a builder is told which case it covers', (tester) async {
      await pump(
        tester,
        PrivacyCover(
          underSystemPanel: true,
          builder: (_, reason) => Text('mine: ${reason.name}'),
          child: const SizedBox(),
        ),
      );
      await request(tester, panel);
      expect(shown(find.text('mine: systemPanel')), findsOneWidget);
      await request(tester, recents);
      expect(shown(find.text('mine: recents')), findsOneWidget);
      expect(lock, findsNothing);
    });

    testWidgets('the app icon is there in the first frame', (tester) async {
      platform.icon = _png;
      await tester.runAsync(() async {
        await pump(tester, const PrivacyCover(child: SizedBox()));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      await request(tester, recents);
      expect(lock, findsNothing);
      // An image that is still loading paints nothing.
      expect(
        tester.widget<RawImage>(shown(find.byType(RawImage))).image,
        isNotNull,
      );
    });

    testWidgets('a damaged icon falls back to the lock', (tester) async {
      platform.icon = Uint8List.fromList([1, 2, 3]);
      await tester.runAsync(() async {
        await pump(tester, const PrivacyCover(child: SizedBox()));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      await request(tester, recents);
      expect(tester.takeException(), isNull);
      expect(lock, findsOneWidget);
    });

    testWidgets('a cover that was left behind goes away with a touch', (
      tester,
    ) async {
      var taps = 0;
      await pump(
        tester,
        PrivacyCover(
          child: TextButton(onPressed: () => taps++, child: const Text('pay')),
        ),
      );
      await request(tester, recents);
      await tester.tap(find.text('pay'), warnIfMissed: false);
      await tester.pump();
      expect(covered(tester), isFalse);
      // The user could not see what they touched.
      expect(taps, 0);
    });

    testWidgets('it stops watching when it is switched off or removed', (
      tester,
    ) async {
      await pump(tester, const PrivacyCover(child: SizedBox()));
      await request(tester, recents);
      await pump(
        tester,
        const PrivacyCover(inRecents: false, child: SizedBox()),
      );
      expect(covered(tester), isFalse);
      expect(platform.requests.hasListener, isFalse);

      await pump(tester, const PrivacyCover(child: SizedBox()));
      expect(platform.requests.hasListener, isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(platform.requests.hasListener, isFalse);
    });

    testWidgets('a failing watcher is reported', (tester) async {
      final errors = <Object>[];
      await pump(
        tester,
        PrivacyCover(
          onError: (error, _) => errors.add(error),
          child: const SizedBox(),
        ),
      );
      platform.requests.addError('no window');
      expect(errors, ['no window']);

      await pump(tester, const PrivacyCover(child: SizedBox()));
      platform.requests.addError('still no window');
      expect(tester.takeException(), 'still no window');
    });
  });

  group('the picture for Android', () {
    const red = Color(0xFFFF0000);
    const blue = Color(0xFF0000FF);

    /// Lets the engine paint and read the picture, which takes real time.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 3; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
    }

    Widget cover(Color color, {bool inRecents = true, bool panel = false}) =>
        Directionality(
          textDirection: TextDirection.ltr,
          child: Padding(
            padding: const EdgeInsets.only(top: 20),
            child: PrivacyCover(
              inRecents: inRecents,
              underSystemPanel: panel,
              builder: (_, _) => ColoredBox(color: color),
              child: const SizedBox(),
            ),
          ),
        );

    testWidgets('is ready before the app leaves, and in its place', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(300, 600);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(cover(red));
      await settle(tester);

      final (:picture!, :place) = platform.covers.values.single;
      // 100 x 180 at the reduced resolution of 1.5.
      expect([picture.width, picture.height], [150, 270]);
      expect(picture.pixels, hasLength(150 * 270 * 4));
      expect(picture.pixels.take(4), [255, 0, 0, 255]);
      expect(place, const Rect.fromLTRB(0, 60, 300, 600));
    });

    testWidgets('a cover is known before its picture is ready', (tester) async {
      await tester.pumpWidget(cover(red));
      expect(platform.covers.values.single.picture, isNull);
    });

    testWidgets('removing one cover leaves the others', (tester) async {
      Widget page({required bool open}) => Directionality(
        textDirection: TextDirection.ltr,
        child: PrivacyCover(
          builder: (_, _) => const ColoredBox(color: red),
          child: open ? cover(blue) : const SizedBox(),
        ),
      );
      await tester.pumpWidget(page(open: false));
      await settle(tester);
      final app = platform.covers.keys.single;
      await tester.pumpWidget(page(open: true));
      await settle(tester);
      expect(platform.covers, hasLength(2));
      expect(platform.covers[app]!.picture!.pixels.take(4), [255, 0, 0, 255]);
      await tester.pumpWidget(page(open: false));
      expect(platform.covers.keys, [app]);
      expect(platform.covers[app]!.picture, isNotNull);
    });

    testWidgets('follows a page to where its transition ends', (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(navigatorKey: navigator, home: const SizedBox()),
      );
      unawaited(
        navigator.currentState!.push(
          PageRouteBuilder<void>(
            pageBuilder: (_, _, _) => cover(red),
            transitionsBuilder: (_, animation, _, child) => SlideTransition(
              position: animation.drive(
                Tween(begin: const Offset(1, 0), end: Offset.zero),
              ),
              child: child,
            ),
          ),
        ),
      );
      await tester.pump();
      await settle(tester);
      await tester.pumpAndSettle();
      final screen = tester.view.physicalSize;
      expect(
        platform.covers.values.single.place,
        Rect.fromLTRB(
          0,
          20 * tester.view.devicePixelRatio,
          screen.width,
          screen.height,
        ),
      );
      expect(platform.captures, 1);
    });

    testWidgets('a change during the capture is not lost while idle', (
      tester,
    ) async {
      final color = ValueNotifier(red);
      addTearDown(color.dispose);
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: PrivacyCover(
            builder: (_, _) => ValueListenableBuilder(
              valueListenable: color,
              builder: (_, value, _) => ColoredBox(color: value),
            ),
            child: const SizedBox(),
          ),
        ),
      );
      color.value = blue;
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);
      // Time for the capture to finish, but no frames.
      for (var i = 0; i < 4; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.idle();
      }
      expect(tester.binding.hasScheduledFrame, isTrue);
      await settle(tester);
      expect(platform.covers.values.single.picture!.pixels.take(4), [
        0,
        0,
        255,
        255,
      ]);
    });

    testWidgets('follows the cover when that changes', (tester) async {
      await tester.pumpWidget(cover(red));
      await settle(tester);
      await tester.pumpWidget(cover(blue));
      await settle(tester);
      final blues = platform.covers.values.single.picture!.pixels.take(4);
      expect(blues, [0, 0, 255, 255]);
      // Not once per frame.
      await tester.pump();
      await settle(tester);
      expect(platform.captures, 2);
    });

    testWidgets('goes away with the flag and with the widget', (tester) async {
      await tester.pumpWidget(cover(red));
      await settle(tester);
      expect(platform.covers, hasLength(1));
      await tester.pumpWidget(cover(red, inRecents: false, panel: true));
      expect(platform.covers, isEmpty);

      await tester.pumpWidget(cover(red));
      await settle(tester);
      expect(platform.covers.values.single.picture, isNotNull);
      await tester.pumpWidget(const SizedBox());
      expect(platform.covers, isEmpty);
    });

    testWidgets('cannot be seen, tapped or read out', (tester) async {
      final handle = tester.ensureSemantics();
      var taps = 0;
      await pump(
        tester,
        PrivacyCover(
          builder: (_, _) =>
              TextButton(onPressed: () => taps++, child: const Text('hidden')),
          child: const Text('my app'),
        ),
      );
      expect(find.semantics.byLabel('hidden'), findsNothing);
      expect(find.semantics.byLabel('my app'), findsOne);
      await tester.tapAt(tester.getCenter(find.text('hidden')));
      expect(taps, 0);
      final invisible = tester.layers.whereType<OpacityLayer>().where(
        (layer) => layer.alpha == 0,
      );
      expect(invisible, hasLength(1));
      handle.dispose();
    });

    testWidgets('is not made on iOS', (tester) async {
      await tester.pumpWidget(cover(red));
      await settle(tester);
      expect(platform.covers, isEmpty);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
  });

  group('AntiVirtualGuard', () {
    Future<void> guard(WidgetTester tester, AntiVirtualGuard guard) async {
      await pump(tester, guard);
      await tester.pump();
    }

    testWidgets('does not cover by default', (tester) async {
      await guard(tester, const AntiVirtualGuard(child: SizedBox()));
      expect(platform.requests.hasListener, isFalse);
    });

    testWidgets('coverInRecents covers the recents list only', (tester) async {
      await guard(
        tester,
        const AntiVirtualGuard(coverInRecents: true, child: SizedBox()),
      );
      await request(tester, panel);
      expect(covered(tester), isFalse);
      await request(tester, recents);
      expect(covered(tester), isTrue);
    });

    testWidgets('coverUnderSystemPanel uses the builder too', (tester) async {
      await guard(
        tester,
        AntiVirtualGuard(
          coverUnderSystemPanel: true,
          privacyCoverBuilder: (_, reason) => Text('mine: ${reason.name}'),
          child: const SizedBox(),
        ),
      );
      await request(tester, panel);
      expect(shown(find.text('mine: systemPanel')), findsOneWidget);
    });

    testWidgets('a failing watcher reaches onError', (tester) async {
      final errors = <Object>[];
      await guard(
        tester,
        AntiVirtualGuard(
          coverInRecents: true,
          onError: (error, _) => errors.add(error),
          child: const SizedBox(),
        ),
      );
      platform.requests.addError('no window');
      expect(errors, ['no window']);
    });
  });

  group('requests from the device', () {
    const events = EventChannel('flutter_anti_virtuals/leaving');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockStreamHandler(events, null);
    });

    test('Android tells the two cases apart', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      late MockStreamHandlerEventSink sink;
      messenger.setMockStreamHandler(
        events,
        MockStreamHandler.inline(
          onListen: (_, s) {
            sink = s;
          },
        ),
      );
      final seen = <PrivacyCoverReason?>[];
      final sub = MethodChannelFlutterAntiVirtuals().coverRequests.listen(
        seen.add,
      );
      await Future<void>.delayed(Duration.zero);
      ['panel', null, 'recents', null].forEach(sink.success);
      await Future<void>.delayed(Duration.zero);
      expect(seen, [panel, null, recents, null]);
      await sub.cancel();
    });

    testWidgets('iOS covers as soon as the app is inactive', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final seen = <PrivacyCoverReason?>[];
      final sub = MethodChannelFlutterAntiVirtuals().coverRequests.listen(
        seen.add,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      seen.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(seen, [recents]);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(seen, [recents, null]);
      unawaited(sub.cancel());
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(seen, hasLength(2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      debugDefaultTargetPlatformOverride = null;
    });

    test('the picture goes to Android only, and covers every edge', () async {
      const channel = MethodChannel('flutter_anti_virtuals');
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final picture = PrivacyCoverPicture(
        pixels: Uint8List(4),
        width: 1,
        height: 1,
      );
      const place = Rect.fromLTRB(0.6, 1.4, 1080.4, 2280.2);
      final device = MethodChannelFlutterAntiVirtuals();
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await device.setRecentsCover(3, picture: picture, place: place);
      await device.removeRecentsCover(3);
      expect(calls, isEmpty);
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await device.setRecentsCover(3);
      await device.setRecentsCover(3, picture: picture, place: place);
      await device.removeRecentsCover(3);
      expect(calls.map((c) => c.method), [
        'setRecentsCover',
        'setRecentsCover',
        'removeRecentsCover',
      ]);
      expect(calls[0].arguments, {'id': 3});
      expect(calls[1].arguments, {
        'id': 3,
        'pixels': picture.pixels,
        'width': 1,
        'height': 1,
        'left': 0,
        'top': 1,
        'viewWidth': 1081,
        'viewHeight': 2280,
      });
      expect(calls[2].arguments, 3);
      await _SilentPlatform().setRecentsCover(3, picture: picture);
      await _SilentPlatform().removeRecentsCover(3);
    });

    test('a missing native side is no error', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await MethodChannelFlutterAntiVirtuals().setRecentsCover(1);
      await MethodChannelFlutterAntiVirtuals().removeRecentsCover(1);
    });

    test('other platforms never ask for a cover', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      expect(
        await MethodChannelFlutterAntiVirtuals().coverRequests.isEmpty,
        isTrue,
      );
      expect(await _SilentPlatform().coverRequests.isEmpty, isTrue);
    });
  });
}
