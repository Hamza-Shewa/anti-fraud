import 'dart:async';
import 'dart:typed_data';

// material_ui, its replacement, needs Flutter 3.47; this package supports 3.38.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../../flutter_anti_virtuals_platform_interface.dart';
import 'messages.dart';

/// Builds the dialog or screen shown while another app's window covers yours.
typedef OverlayPromptBuilder =
    Widget Function(BuildContext context, OverlayPrompt prompt);

/// What the user can do from an overlay prompt.
class OverlayPrompt {
  const OverlayPrompt({required this.openSettings, required this.retry});

  /// Opens the system settings that list the apps allowed to display over
  /// other apps. The prompt closes when the user comes back, and returns with
  /// the next touch if the overlay is still there. Completes with false when
  /// nothing could be opened.
  final Future<bool> Function() openSettings;

  /// Closes the prompt. It returns with the next touch if the overlay is still
  /// there.
  final VoidCallback retry;
}

/// Shows a prompt over [child] while another app's window is on top of the
/// app, and removes it when that window is gone. [child] stays mounted and
/// keeps its state; meanwhile it gets no touches and no Back button.
///
/// Give it a bounded size, such as a page or the `builder` of `MaterialApp`,
/// not a place inside a scroll view. It covers what is inside [child]: a dialog
/// or sheet opened from a guarded page belongs to the navigator above it and
/// stays usable, so put the guard in `MaterialApp.builder` to cover those too.
///
/// ```dart
/// OverlayGuard(
///   builder: (context, prompt) => AlertDialog(
///     title: const Text('Something is covering the app'),
///     actions: [
///       TextButton(
///         onPressed: prompt.openSettings,
///         child: const Text('Open settings'),
///       ),
///     ],
///   ),
///   child: const TransferPage(),
/// )
/// ```
///
/// Android only, and without any permission: elsewhere it just shows [child].
/// Detection depends on the user touching the app, see
/// [FlutterAntiVirtuals.overlayChanges]. It informs the user; to keep touches
/// that went through an overlay out of the app, use
/// [ScreenProtectionOptions.filterObscuredTouches].
///
/// [AntiVirtualGuard.detectOverlays] adds the same prompt to the guard.
class OverlayGuard extends StatefulWidget {
  const OverlayGuard({
    super.key,
    required this.child,
    this.enabled = true,
    this.builder,
    this.showSettings = true,
    this.messages,
    this.locale,
    this.onChanged,
    this.onError,
  });

  /// The part of the app to cover.
  final Widget child;

  /// Watch for overlays. Switching it off closes an open prompt.
  final bool enabled;

  /// Replaces the built-in screen. The result is laid out over the dimmed
  /// app, so it can be a dialog (`AlertDialog`) or a widget that fills the
  /// screen. Material dialogs need a `MaterialApp` above the guard.
  final OverlayPromptBuilder? builder;

  /// Show the button that opens the overlay settings on the built-in screen.
  final bool showSettings;

  /// Text of the built-in screen. Defaults to [locale]'s.
  final AntiVirtualMessages? messages;

  /// Language of the built-in screen. Defaults to the device language.
  final Locale? locale;

  /// Called with true when an overlay is detected and with false when the
  /// prompt closes, which does not prove that the overlay is gone.
  final ValueChanged<bool>? onChanged;

  /// Called when watching fails. Without it the error is reported through
  /// `FlutterError.reportError`.
  final void Function(Object error, StackTrace stackTrace)? onError;

  @override
  State<OverlayGuard> createState() => _OverlayGuardState();
}

class _OverlayGuardState extends State<OverlayGuard>
    with WidgetsBindingObserver {
  StreamSubscription<bool>? _subscription;

  /// How many prompts are up. The Back button is held until the last one closes.
  static int _prompts = 0;

  bool _covered = false;
  FocusNode? _focusBefore;
  bool _wasInBackground = false;

  late final OverlayPrompt _prompt = OverlayPrompt(
    openSettings: () =>
        FlutterAntiVirtualsPlatform.instance.openOverlaySettings(),
    retry: () => _setCovered(false),
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.enabled) _watch();
  }

  @override
  void didUpdateWidget(OverlayGuard old) {
    super.didUpdateWidget(old);
    if (old.enabled == widget.enabled) return;
    if (widget.enabled) {
      _watch();
      return;
    }
    _stop();
    if (!_covered) return;
    _covered = false;
    _onPromptChanged();
    // The callback may call setState, which is not allowed during a build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onChanged?.call(false);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    if (_covered) _holdBack(false);
    super.dispose();
  }

  @override
  void didChangeLocales(List<Locale>? locales) => setState(() {});

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden) _wasInBackground = true;
    if (state != AppLifecycleState.resumed || !_wasInBackground) return;
    // Back from the settings, most likely. Only a touch can tell whether the
    // overlay is still there.
    _wasInBackground = false;
    _setCovered(false);
  }

  void _watch() {
    _subscription = FlutterAntiVirtualsPlatform.instance.overlayChanges.listen(
      _setCovered,
      onError: _reportError,
    );
  }

  void _stop() {
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  void _setCovered(bool covered) {
    if (!mounted || covered == _covered) return;
    setState(() => _covered = covered);
    _onPromptChanged();
    widget.onChanged?.call(covered);
  }

  void _onPromptChanged() {
    _holdBack(_covered);
    if (_covered) {
      _focusBefore = FocusManager.instance.primaryFocus;
      return;
    }
    final focus = _focusBefore;
    _focusBefore = null;
    // The app can take the focus again once it is rebuilt without the prompt.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (focus?.context?.mounted ?? false) focus!.requestFocus();
    });
  }

  void _holdBack(bool hold) {
    _prompts += hold ? 1 : -1;
    if (_prompts != (hold ? 1 : 0)) return;
    unawaited(
      FlutterAntiVirtualsPlatform.instance
          .holdBackButton(hold)
          .then<void>((_) {}, onError: _reportError),
    );
  }

  void _reportError(Object error, StackTrace stackTrace) {
    final onError = widget.onError;
    if (onError != null) return onError(error, stackTrace);
    FlutterError.reportError(
      FlutterErrorDetails(
        exception: error,
        stack: stackTrace,
        library: 'flutter_anti_virtuals',
        context: ErrorDescription('while watching for overlays'),
      ),
    );
  }

  AntiVirtualMessages _resolveMessages() =>
      widget.messages ??
      (widget.locale != null
          ? AntiVirtualMessages.forLocale(widget.locale)
          : AntiVirtualMessages.forDevice(
              WidgetsBinding.instance.platformDispatcher,
            ));

  @override
  Widget build(BuildContext context) => Stack(
    textDirection: Directionality.maybeOf(context) ?? TextDirection.ltr,
    children: <Widget>[
      Positioned.fill(
        child: ExcludeFocus(excluding: _covered, child: widget.child),
      ),
      if (_covered) ...<Widget>[
        // Takes the touches and hides the app from screen readers.
        const Positioned.fill(
          child: ModalBarrier(dismissible: false, color: Color(0x8A000000)),
        ),
        Positioned.fill(
          // Lets a hardware keyboard or a switch reach the buttons.
          child: FocusScope(
            autofocus: true,
            child: Builder(
              builder: (context) =>
                  widget.builder?.call(context, _prompt) ??
                  _DefaultOverlayScreen(
                    prompt: _prompt,
                    messages: _resolveMessages(),
                    showSettings: widget.showSettings,
                  ),
            ),
          ),
        ),
      ],
    ],
  );
}

class _DefaultOverlayScreen extends StatelessWidget {
  const _DefaultOverlayScreen({
    required this.prompt,
    required this.messages,
    required this.showSettings,
  });

  final OverlayPrompt prompt;
  final AntiVirtualMessages messages;
  final bool showSettings;

  // The colors of the guard's blocking screen.
  static const _background = Color(0xFF111111);
  static const _foreground = Color(0xFFFFFFFF);

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: messages.textDirection,
    child: Material(
      color: _background,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: DefaultTextStyle(
                style: const TextStyle(
                  color: _foreground,
                  fontSize: 16,
                  height: 1.4,
                ),
                textAlign: TextAlign.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const Center(child: _AppIcon()),
                    const SizedBox(height: 24),
                    Semantics(
                      liveRegion: true,
                      header: true,
                      child: Text(
                        messages.overlayTitle,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(messages.overlayMessage),
                    const SizedBox(height: 24),
                    if (showSettings) ...<Widget>[
                      FilledButton(
                        onPressed: prompt.openSettings,
                        style: FilledButton.styleFrom(
                          backgroundColor: _foreground,
                          foregroundColor: _background,
                          minimumSize: const Size.fromHeight(48),
                        ),
                        child: Text(messages.overlaySettings),
                      ),
                      const SizedBox(height: 8),
                    ],
                    OutlinedButton(
                      onPressed: prompt.retry,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _foreground,
                        side: const BorderSide(color: Color(0x99FFFFFF)),
                        minimumSize: const Size.fromHeight(48),
                      ),
                      child: Text(messages.retry),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The app's launcher icon, so the user sees which app is asking.
class _AppIcon extends StatefulWidget {
  const _AppIcon();

  @override
  State<_AppIcon> createState() => _AppIconState();
}

class _AppIconState extends State<_AppIcon> {
  static const double _size = 72;

  late final Future<Uint8List?> _icon = FlutterAntiVirtualsPlatform.instance
      .appIcon();

  static const Widget _fallback = Icon(
    Icons.layers_outlined,
    color: Color(0xFFFFFFFF),
    size: _size,
  );

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: _size,
      child: FutureBuilder<Uint8List?>(
        future: _icon,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const SizedBox.shrink();
          }
          final png = snapshot.data;
          if (png == null) return _fallback;
          return Image.memory(png, errorBuilder: (_, _, _) => _fallback);
        },
      ),
    ),
  );
}
