import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
// material_ui, its replacement, needs Flutter 3.47; this package supports 3.38.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../flutter_anti_virtuals_platform_interface.dart';

/// Why a [PrivacyCover] is shown.
enum PrivacyCoverReason {
  /// The app is leaving the screen or is in the recent apps list. On iOS also
  /// while a system panel is open, because iOS does not tell them apart.
  recents,

  /// The app is still on the screen, under the notification or settings panel.
  /// Android only.
  systemPanel,
}

/// The cover as pixels, see [FlutterAntiVirtualsPlatform.setRecentsCover].
class PrivacyCoverPicture {
  const PrivacyCoverPicture({
    required this.pixels,
    required this.width,
    required this.height,
  });

  /// Premultiplied RGBA, [width] * [height] * 4 bytes.
  final Uint8List pixels;
  final int width;
  final int height;
}

/// Builds the view that hides the app. Nobody can tap it, so it needs no
/// buttons.
typedef PrivacyCoverBuilder =
    Widget Function(BuildContext context, PrivacyCoverReason reason);

/// Hides [child] behind a cover while the app is shown in the recent apps list
/// (task manager, app switcher), so that others do not read balances or
/// messages there. [child] stays mounted and keeps its state.
///
/// ```dart
/// MaterialApp(
///   builder: (context, child) => PrivacyCover(child: child!),
/// )
/// ```
///
/// The built-in cover shows the app's icon on Android and a lock on iOS. Use
/// [builder] for your own.
///
/// It works on Android and iOS and needs no permission; elsewhere it just shows
/// [child]. The app is also covered while another screen is on top of it, such
/// as a permission request, because it may go to the list from there. A cover
/// does not block screenshots; [ScreenProtectionOptions.secureWindow] does, and
/// then Android shows an empty card in the list instead of this cover.
///
/// [AntiVirtualGuard.coverInRecents] adds the same cover to the guard.
class PrivacyCover extends StatefulWidget {
  const PrivacyCover({
    super.key,
    required this.child,
    this.inRecents = true,
    this.underSystemPanel = false,
    this.builder,
    this.onError,
  });

  /// The part of the app to hide. Put the cover in `MaterialApp.builder` to
  /// hide dialogs and sheets too.
  final Widget child;

  /// Cover the app in the recent apps list and while it goes there.
  ///
  /// Android 7.0 and 7.1 photograph the app for the list before they tell it
  /// that it is leaving. There the window is marked as secure instead, like
  /// [ScreenProtectionOptions.secureWindow] does: the list shows an empty card,
  /// and screenshots are blocked.
  final bool inRecents;

  /// Also cover the app while the notification or settings panel is open.
  ///
  /// The system only tells that the app lost the focus, so on Android this
  /// also covers it behind other system windows, such as the fingerprint
  /// prompt. On iOS either flag covers the app in both cases.
  final bool underSystemPanel;

  /// Replaces the built-in cover. The result fills the screen; make it opaque,
  /// or the app shows through.
  ///
  /// On Android it is also built while it is not shown: the system photographs
  /// the app for the list faster than a frame can be drawn, so a picture of
  /// the cover is kept ready. Animations stand still in it, and it must not
  /// contain a [GlobalKey], because it can exist twice.
  final PrivacyCoverBuilder? builder;

  /// Called when watching fails. Without it the error is reported through
  /// `FlutterError.reportError`.
  final void Function(Object error, StackTrace stackTrace)? onError;

  @override
  State<PrivacyCover> createState() => _PrivacyCoverState();
}

class _PrivacyCoverState extends State<PrivacyCover> {
  StreamSubscription<PrivacyCoverReason?>? _subscription;
  PrivacyCoverReason? _reason;
  ImageProvider? _icon;
  bool _iconRequested = false;
  final _picture = GlobalKey();

  // Every cover has its own picture on the native side, so that removing one
  // does not take away another one's.
  static int _covers = 0;
  final int _id = ++_covers;
  bool _registered = false;
  bool _capturing = false;
  bool _captureAgain = false;
  // Where the native side has the picture, once it has one.
  Rect? _place;
  bool _placing = false;
  bool _following = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(PrivacyCover old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _dropPicture();
    unawaited(_subscription?.cancel());
    super.dispose();
  }

  void _sync() {
    if (!_keepsPicture) _dropPicture();
    if (!widget.inRecents && !widget.underSystemPanel) {
      unawaited(_subscription?.cancel());
      _subscription = null;
      _reason = null;
      return;
    }
    if (widget.builder == null) unawaited(_loadIcon());
    _subscription ??= FlutterAntiVirtualsPlatform.instance.coverRequests.listen(
      (reason) => _setReason(_wants(reason) ? reason : null),
      onError: _reportError,
    );
    if (_keepsPicture && !_registered) {
      // Before there is a picture: Android 7 only needs to know that the app
      // wants a cover.
      _registered = true;
      unawaited(_send());
      _follow();
    }
  }

  bool _wants(PrivacyCoverReason? reason) => switch (reason) {
    PrivacyCoverReason.recents =>
      widget.inRecents || defaultTargetPlatform == TargetPlatform.iOS,
    PrivacyCoverReason.systemPanel => widget.underSystemPanel,
    null => false,
  };

  void _setReason(PrivacyCoverReason? reason) {
    if (mounted && reason != _reason) setState(() => _reason = reason);
  }

  /// Loaded and decoded ahead, because the cover has to appear at once.
  Future<void> _loadIcon() async {
    if (_iconRequested) return;
    _iconRequested = true;
    try {
      final png = await FlutterAntiVirtualsPlatform.instance.appIcon();
      if (png == null || !mounted) return;
      final image = MemoryImage(png);
      var failed = false;
      await precacheImage(image, context, onError: (_, _) => failed = true);
      if (mounted && !failed) setState(() => _icon = image);
    } on Exception {
      // The cover hides the app without the icon too.
    }
  }

  /// Whether a picture of the cover is needed ahead of time.
  bool get _keepsPicture =>
      widget.inRecents && defaultTargetPlatform == TargetPlatform.android;

  void _dropPicture() {
    if (!_registered) return;
    _registered = false;
    _place = null;
    unawaited(
      FlutterAntiVirtualsPlatform.instance
          .removeRecentsCover(_id)
          .then<void>((_) {}, onError: _reportError),
    );
  }

  Future<void> _send({PrivacyCoverPicture? picture, Rect? place}) async {
    try {
      await FlutterAntiVirtualsPlatform.instance.setRecentsCover(
        _id,
        picture: picture,
        place: place,
      );
    } on Exception catch (error, stackTrace) {
      _reportError(error, stackTrace);
    }
  }

  /// Where the cover is in the Flutter view, in physical pixels.
  Rect? _currentPlace() {
    final box = _picture.currentContext?.findRenderObject();
    if (!mounted || box is! RenderBox || !box.attached || !box.hasSize) {
      return null;
    }
    final ratio = View.of(context).devicePixelRatio;
    final place = MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
    return Rect.fromLTRB(
      place.left * ratio,
      place.top * ratio,
      place.right * ratio,
      place.bottom * ratio,
    );
  }

  /// Looks after every frame whether the cover has moved, which it can without
  /// being painted again: in a page transition or a list. Asks for no frames.
  void _follow() {
    if (_following) return;
    _following = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _following = false;
      if (!mounted || !_registered) return;
      unawaited(_sendPlace());
      _follow();
    });
  }

  Future<void> _sendPlace() async {
    if (_placing) return;
    _placing = true;
    // Again when it moved in the meantime, as no other frame may follow.
    while (_registered && _place != null) {
      final place = _currentPlace();
      if (place == null || place.isEmpty || place == _place) break;
      _place = place;
      await _send(place: place);
    }
    _placing = false;
  }

  void _onCoverPainted() {
    // One picture at a time, and never one of an outdated cover.
    if (_capturing) {
      _captureAgain = true;
      return;
    }
    _capturing = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) => unawaited(_capture()))
      // This may run after the last frame.
      ..ensureVisualUpdate();
  }

  Future<void> _capture() async {
    try {
      final box = _picture.currentContext?.findRenderObject();
      if (!mounted || box is! RenderRepaintBoundary || box.size.isEmpty) return;
      final ratio = View.of(context).devicePixelRatio;
      // Sharp enough for a card in the list, and a quarter of the memory.
      final image = await box.toImage(pixelRatio: math.min(ratio, 1.5));
      final width = image.width, height = image.height;
      final ByteData? data;
      try {
        data = await image.toByteData();
      } finally {
        image.dispose();
      }
      final place = _currentPlace();
      if (data == null || place == null || !_registered) return;
      _place = place;
      await _send(
        picture: PrivacyCoverPicture(
          pixels: data.buffer.asUint8List(),
          width: width,
          height: height,
        ),
        place: place,
      );
    } on Exception catch (error, stackTrace) {
      _reportError(error, stackTrace);
    } finally {
      _capturing = false;
      if (_captureAgain && mounted) {
        _captureAgain = false;
        _onCoverPainted();
      }
    }
  }

  void _reportError(Object error, StackTrace stackTrace) {
    final onError = widget.onError;
    if (onError != null) return onError(error, stackTrace);
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'flutter_anti_virtuals',
        context: ErrorDescription('while watching for the recent apps list'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reason = _reason;
    Widget cover(PrivacyCoverReason reason) => Builder(
      builder: (context) =>
          widget.builder?.call(context, reason) ?? _DefaultCover(icon: _icon),
    );
    return Stack(
      textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
      children: <Widget>[
        // First, so that the layers above come and go without rebuilding it.
        Positioned.fill(child: widget.child),
        if (_keepsPicture)
          Positioned.fill(
            key: const ValueKey<_Layer>(_Layer.picture),
            child: _Unseen(
              child: _PictureSource(
                key: _picture,
                onPainted: _onCoverPainted,
                child: cover(PrivacyCoverReason.recents),
              ),
            ),
          ),
        if (reason != null)
          Positioned.fill(
            key: const ValueKey<_Layer>(_Layer.cover),
            child: Listener(
              behavior: HitTestBehavior.opaque,
              // A touch can only arrive when the app is in front again.
              onPointerDown: (_) => _setReason(null),
              child: AbsorbPointer(child: cover(reason)),
            ),
          ),
      ],
    );
  }
}

enum _Layer { picture, cover }

/// Keeps [child] built and painted, but off the screen and out of the way.
class _Unseen extends StatelessWidget {
  const _Unseen({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => TickerMode(
    enabled: false,
    child: ExcludeFocus(
      child: ExcludeSemantics(
        child: IgnorePointer(child: _Transparent(child: child)),
      ),
    ),
  );
}

/// `Opacity(opacity: 0)` does not paint its child at all. This does, so that a
/// picture can be taken, and leaves it to the engine to skip the result.
class _Transparent extends SingleChildRenderObjectWidget {
  const _Transparent({super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderTransparent();
}

class _RenderTransparent extends RenderProxyBox {
  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) => layer = context
      .pushOpacity(offset, 0, super.paint, oldLayer: layer as OpacityLayer?);
}

/// A repaint boundary that tells when it was painted.
class _PictureSource extends SingleChildRenderObjectWidget {
  const _PictureSource({
    super.key,
    required this.onPainted,
    required super.child,
  });

  final VoidCallback onPainted;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPictureSource(onPainted);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderPictureSource renderObject,
  ) => renderObject.onPainted = onPainted;
}

class _RenderPictureSource extends RenderRepaintBoundary {
  _RenderPictureSource(this.onPainted);

  VoidCallback onPainted;

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    onPainted();
  }
}

class _DefaultCover extends StatelessWidget {
  const _DefaultCover({required this.icon});

  final ImageProvider? icon;

  static const double _size = 96;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    return ColoredBox(
      // The color of the guard's other screens.
      color: const Color(0xFF111111),
      child: Center(
        child: ExcludeSemantics(
          child: icon == null
              ? const Icon(
                  Icons.lock_outline,
                  color: Color(0xFFFFFFFF),
                  size: _size,
                  textDirection: TextDirection.ltr,
                )
              : Image(image: icon, width: _size, height: _size),
        ),
      ),
    );
  }
}
