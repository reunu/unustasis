import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// A screen showing the engine's web view.
abstract interface class Scooter3DHost {
  /// What this screen wants to see, see `update()` in viewer.js.
  Map<String, Object?> get scene;

  /// The web view passed to another screen, came back, or started or stopped
  /// having the scooter in it.
  void engineChanged();

  void engineFailed();
}

/// The web view running the three.js viewer (`tool/scooter_viewer/viewer.js`)
/// with the model loaded into it.
///
/// Loading takes a few seconds, so there is one for the whole app: it starts
/// loading as the app does and is handed from screen to screen. The screen that
/// asked last shows it.
///
/// Everything it needs is read from the app's assets and handed to the page, so
/// the page makes no network requests; its content policy forbids them.
///
/// The system may take the page's process or its graphics context away at any
/// time, above all in the background. The page is then loaded anew, and given up
/// on only if it keeps getting lost.
class Scooter3DEngine with WidgetsBindingObserver {
  Scooter3DEngine._() {
    _age.start();
    WidgetsBinding.instance.addObserver(this);
    _open();
  }

  /// Makes a web view and loads the page into it.
  Future<void> _open() async {
    try {
      final controller = this.controller = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(Colors.transparent)
        ..addJavaScriptChannel('ScooterHost', onMessageReceived: (message) => _onMessage(message.message))
        ..setNavigationDelegate(NavigationDelegate(
          onNavigationRequest: (request) => request.url == _origin || request.url == 'about:blank'
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onWebResourceError: (error) {
            if (error.errorType == WebResourceErrorType.webContentProcessTerminated) _lost('web process ended');
          },
        ));
      if (controller.platform case final AndroidWebViewController android) await _guard(android);
      await _loadPage();
    } catch (e, stack) {
      _fail('No web view available', e, stack);
    }
  }

  static final _log = Logger('Scooter3DEngine');
  static const _origin = 'https://scooter.invalid/';
  static const _native = MethodChannel('de.freal.unustasis/scooter_3d');
  static const _patience = Duration(seconds: 15);

  /// How often in a row the page may get lost, and how long it has to last for
  /// the next time to count as the first again.
  static const _maxLosses = 3;
  static const _lasting = Duration(minutes: 1);
  static Scooter3DEngine? _shared;

  WebViewController? controller;
  final List<Scooter3DHost> _hosts = [];
  final Stopwatch _age = Stopwatch();
  final Stopwatch _lasted = Stopwatch();
  Timer? _loadTimeout;
  int _losses = 0;
  bool _reopen = false;
  bool _inFront = _isInFront(WidgetsBinding.instance.lifecycleState);
  String _sent = '';
  bool _ready = false;
  bool failed = false;

  /// Whether the scooter is on screen in the web view. Until then the screen
  /// showing it has to stand something else in.
  bool drawn = false;

  /// Set while the web view is between two screens, see [_handOver].
  bool _moving = false;
  int _move = 0;

  /// Whether the model has loaded and takes scenes.
  bool get ready => _ready;

  /// Starts loading ahead of the first screen.
  static void warmUp() => _shared ??= Scooter3DEngine._();

  /// Gives [host] the web view until a later one asks for it, or it [detach]es.
  /// One that failed before anyone could see it gets a second chance.
  static Scooter3DEngine attach(Scooter3DHost host) {
    var engine = _shared;
    if (engine == null || (engine.failed && engine._hosts.isEmpty)) engine = _shared = Scooter3DEngine._();
    engine._moveTo(() => engine!._hosts.add(host));
    return engine;
  }

  void detach(Scooter3DHost host) => _moveTo(() => _hosts.remove(host));

  Scooter3DHost? get _host => _hosts.isEmpty ? null : _hosts.last;

  bool isShownBy(Scooter3DHost host) => !_moving && identical(_host, host);

  void _moveTo(VoidCallback change) {
    final before = _host;
    change();
    final after = _host;
    if (identical(before, after)) return;
    if (before != null) _run('reset()');
    _sent = '';
    drawn = false;
    final handOver = before != null && defaultTargetPlatform == TargetPlatform.android;
    if (handOver) _moving = true;
    // Both may be in the middle of being built or torn down.
    scheduleMicrotask(() {
      before?.engineChanged();
      after?.engineChanged();
      if (handOver) _handOver();
    });
    send();
  }

  /// Android refuses to put the web view into one screen while another still
  /// has it, so the new one gets it a frame after the old one let go.
  void _handOver() {
    final move = ++_move;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (move != _move) return;
        _moving = false;
        _host?.engineChanged();
        send();
      })
      ..scheduleFrame();
  }

  /// Brings the page up to date with the scene of whoever is showing it.
  void send() {
    final host = _host;
    if (!_ready || _moving || host == null) return;
    final scene = jsonEncode(host.scene);
    if (scene == _sent) return;
    _sent = scene;
    _run('set($scene)');
  }

  /// Turns the scooter and raises or lowers the view, in radians.
  void drag(double turn, double raise) => _run('drag(${turn.toStringAsFixed(4)}, ${raise.toStringAsFixed(4)})');

  /// Lets go. [turning] and [raising] are how fast the drag was still going, in
  /// radians a second; the scooter coasts on from there, and returns [after].
  void release(Duration after, [double turning = 0, double raising = 0]) =>
      _run('release(${after.inMilliseconds}, ${turning.toStringAsFixed(3)}, ${raising.toStringAsFixed(3)})');

  /// Android ends the whole app along with the web view's process, unless the
  /// view's client says otherwise. The plugin's own client does not, so the app
  /// puts in one that does and reports it here.
  Future<void> _guard(AndroidWebViewController android) async {
    final view = android.webViewIdentifier;
    _native.setMethodCallHandler((call) async {
      if (call.arguments != view) return;
      controller = null;
      _lost('web process ended');
    });
    await _native.invokeMethod<void>('guard', view);
  }

  static bool _isInFront(AppLifecycleState? state) =>
      state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inFront = _isInFront(state);
    if (!_inFront) {
      _loadTimeout?.cancel();
    } else if (_reopen) {
      _restart();
    } else if (!_ready && !failed) {
      _startTimeout();
    }
  }

  /// Only runs while the app is in front: in the background the page may be
  /// kept from loading.
  void _startTimeout() {
    _loadTimeout?.cancel();
    if (_inFront) _loadTimeout = Timer(_patience, () => _fail('Timed out loading the 3D scooter'));
  }

  void _lost(String reason) {
    if (failed) return;
    _log.info('Lost the 3D scooter: $reason');
    if (_lasted.elapsed > _lasting) _losses = 0;
    _hide();
    _loadTimeout?.cancel();
    if (++_losses > _maxLosses) return _fail('Lost the 3D scooter too often: $reason');
    _reopen = true;
    if (_inFront) _restart();
  }

  void _restart() {
    _reopen = false;
    if (controller == null) {
      // Lets the screen drop the dead view before there is a new one.
      WidgetsBinding.instance
        ..addPostFrameCallback((_) => _open().then((_) => _host?.engineChanged()))
        ..scheduleFrame();
    } else {
      _loadPage();
    }
  }

  /// Takes the scooter off the screen until the page has drawn it again.
  void _hide() {
    _ready = false;
    _sent = '';
    drawn = false;
    _lasted
      ..stop()
      ..reset();
    _host?.engineChanged();
  }

  Future<void> _loadPage() async {
    _startTimeout();
    try {
      final script = await rootBundle.loadString('assets/scooter_3d/viewer.js', cache: false);
      await controller?.loadHtmlString(_page(script), baseUrl: _origin);
    } catch (e, stack) {
      _fail('Could not load the viewer', e, stack);
    }
  }

  static String _page(String script) => '<!doctype html><meta charset="utf-8">'
      '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; '
      "script-src 'unsafe-inline'; style-src 'unsafe-inline'; img-src blob: data:; connect-src blob: data:\">"
      '<meta name="viewport" content="width=device-width,initial-scale=1,user-scalable=no">'
      '<style>html,body{margin:0;height:100%;overflow:hidden;background:transparent}canvas{display:block;'
      // Clear until the page is told to reveal it.
      'opacity:0;'
      // The floor shadow and the lamp glows reach further than the scooter does.
      // Fade the rim of the view so that they never end in a hard line.
      '-webkit-mask-image:linear-gradient(90deg,transparent,#000 3.5%,#000 96.5%,transparent),'
      'linear-gradient(transparent,#000 3.5%,#000 96.5%,transparent);'
      '-webkit-mask-composite:source-in;mask-composite:intersect}</style>'
      '<body><script>$script</script>';

  Future<String> _base64Asset(String path) async {
    final data = await rootBundle.load(path);
    return base64Encode(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
  }

  Future<void> _onMessage(String raw) async {
    final message = jsonDecode(raw) as Map<String, dynamic>;
    switch (message['type']) {
      case 'boot':
        try {
          final model = await _base64Asset('assets/scooter_3d/scooter.glb');
          final light = await _base64Asset('assets/scooter_3d/studio_light.hdr');
          await _evaluate('load("$model","$light")');
        } catch (e, stack) {
          _fail('Could not load the model', e, stack);
        }
      case 'ready':
        _loadTimeout?.cancel();
        _log.fine(
            '3D scooter ready ${_age.elapsedMilliseconds} ms after starting (${message['ms']} ms in the page: ${message['steps']})');
        _ready = true;
        _lasted.start();
        send();
      case 'drawn':
        if (_host == null) return;
        drawn = true;
        _run('reveal()');
        _host?.engineChanged();
      case 'lost':
        _lost('graphics context');
      case 'error':
        _fail('3D viewer error: ${message['message']}');
    }
  }

  /// Calls into the page once the model is in it, and not before.
  Future<void> _run(String call) async {
    if (_ready) await _evaluate(call);
  }

  Future<void> _evaluate(String call) async {
    try {
      await controller?.runJavaScript('window.scooter.$call');
    } catch (e, stack) {
      _log.warning('Viewer call failed', e, stack);
    }
  }

  void _fail(String reason, [Object? error, StackTrace? stack]) {
    if (failed) return;
    failed = true;
    _loadTimeout?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _log.warning(reason, error, stack);
    scheduleMicrotask(() {
      for (final host in [..._hosts]) {
        host.engineFailed();
      }
    });
  }
}
