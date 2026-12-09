import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:provider/provider.dart';

import '../../../scooter_service.dart';
import '../../../service/recap_service.dart';
import 'recap_format.dart';
import 'recap_pages.dart';
import 'recap_widgets.dart';

final _log = Logger('RecapScreen');

/// The story-style year in review: loads the stats, then plays the pages.
class RecapScreen extends StatefulWidget {
  const RecapScreen({this.load, super.key});

  /// Overridable for tests; defaults to [loadRecap] for the saved scooters.
  final Future<RecapData> Function(BuildContext context)? load;

  static Future<void> open(BuildContext context) {
    RecapAvailability.markSeen();
    return Navigator.of(context).push(MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => const RecapScreen(),
    ));
  }

  @override
  State<RecapScreen> createState() => _RecapScreenState();
}

class _RecapScreenState extends State<RecapScreen> {
  late final Future<RecapData> _data = (widget.load ?? _defaultLoad)(context);

  static Future<RecapData> _defaultLoad(BuildContext context) =>
      loadRecap(savedScooters: context.read<ScooterService>().savedScooters);

  @override
  Widget build(BuildContext context) => FutureBuilder<RecapData>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.hasData) return RecapStory(data: snapshot.data!);
          if (snapshot.hasError) _log.severe('Recap failed to load', snapshot.error, snapshot.stackTrace);
          final cs = Theme.of(context).colorScheme;
          return Scaffold(
            backgroundColor: cs.surface,
            // The route is a fullscreen dialog, which has no back swipe on iOS:
            // without this close button a failed or stuck load is a dead end.
            appBar: AppBar(backgroundColor: cs.surface, surfaceTintColor: Colors.transparent, elevation: 0),
            body: Center(
              child: snapshot.hasError
                  ? Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(rt(context, 'recap_error'), textAlign: TextAlign.center),
                    )
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      CircularProgressIndicator(color: cs.onSurface),
                      const SizedBox(height: 16),
                      Text(rt(context, 'recap_loading')),
                    ]),
            ),
          );
        },
      );
}

/// Plays [data] as a sequence of full-screen pages. Tap right to advance,
/// tap left to go back, hold to pause.
class RecapStory extends StatefulWidget {
  const RecapStory({required this.data, super.key});
  final RecapData data;

  @override
  State<RecapStory> createState() => _RecapStoryState();
}

class _RecapStoryState extends State<RecapStory> with SingleTickerProviderStateMixin {
  late final List<RecapPageSpec> _pages = buildRecapPages(widget.data);
  // The story clock, not a decoration: with reduced motion the default
  // behavior would run each page in 5 % of its time.
  late final AnimationController _progress =
      AnimationController(vsync: this, animationBehavior: AnimationBehavior.preserve)..addStatusListener(_onStatus);
  int _index = 0;
  bool _forward = true;

  /// Paused by a screen reader's long press, until the next one. Holding the
  /// screen only pauses while held.
  bool _userPaused = false;

  late final RecapControls _controls =
      RecapControls(pause: _pause, resume: _resume, restart: () => _go(0), progress: _progress);

  @override
  void initState() {
    super.initState();
    _start();
  }

  bool _precached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_precached) return;
    _precached = true;
    // Decorations that fade in at a page's start shouldn't pop in late.
    for (var i = 0; i < 3; i++) {
      precacheImage(AssetImage('images/decoration/cloud_$i.webp'), context);
    }
  }

  void _start() {
    final duration = _pages[_index].duration;
    _progress.value = 0;
    if (duration != null) {
      _progress.duration = duration;
      if (!_userPaused) _progress.forward();
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _index < _pages.length - 1) _go(_index + 1);
  }

  void _go(int index) {
    if (index < 0 || index >= _pages.length) return;
    setState(() {
      _forward = index >= _index;
      _index = index;
    });
    _start();
  }

  void _pause() => _progress.stop();

  void _resume() {
    if (!_userPaused && _pages[_index].duration != null && !_progress.isCompleted) _progress.forward();
  }

  void _togglePause() {
    setState(() => _userPaused = !_userPaused);
    _userPaused ? _pause() : _resume();
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = _pages[_index];
    final base = Theme.of(context).brightness;
    final theme = page.tone.theme(base);
    final width = MediaQuery.sizeOf(context).width;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: theme.brightness == Brightness.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: AnimatedContainer(
          duration: const Duration(milliseconds: 450),
          color: theme.colorScheme.surface,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // A semantic tap has no position and a semantic long press would
            // pause and resume at once; screen readers use the zones below.
            excludeFromSemantics: true,
            onTapUp: (details) => details.globalPosition.dx < width * 0.3 ? _go(_index - 1) : _go(_index + 1),
            onLongPressStart: (_) => _pause(),
            onLongPressEnd: (_) => _resume(),
            child: SafeArea(
              child: Stack(children: [
                // The tap zones as labeled buttons for screen readers, beneath
                // the page so its own text and buttons stay reachable.
                Positioned.fill(
                  child: Row(children: [
                    Expanded(
                      flex: 3,
                      child: Semantics(
                        button: true,
                        label: rt(context, 'recap_previous'),
                        onTap: _index > 0 ? () => _go(_index - 1) : null,
                        child: const SizedBox.expand(),
                      ),
                    ),
                    Expanded(
                      flex: 7,
                      child: Semantics(
                        button: true,
                        label: rt(context, 'recap_next'),
                        onTap: _index < _pages.length - 1 ? () => _go(_index + 1) : null,
                        onLongPress: _togglePause,
                        onLongPressHint: rt(context, _userPaused ? 'recap_resume' : 'recap_pause'),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ]),
                ),
                Positioned.fill(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 450),
                    transitionBuilder: (child, animation) => _transition(child, animation, page),
                    // Each page carries its own theme, so the outgoing page
                    // keeps its colors while it fades.
                    child: KeyedSubtree(
                      key: ValueKey(page.id),
                      child: Theme(
                        data: page.tone.theme(base),
                        child: Material(
                          type: MaterialType.transparency,
                          // Every page gets the whole screen, whatever its content sizes to.
                          child:
                              SizedBox.expand(child: Builder(builder: (context) => page.builder(context, _controls))),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 16,
                  right: 4,
                  top: 4,
                  child: AnimatedTheme(
                    data: theme,
                    duration: const Duration(milliseconds: 450),
                    child: Row(children: [
                      Expanded(child: _ProgressBars(_pages.length, _index, _progress, untimed: _pages[_index].duration == null)),
                      const SizedBox(width: 4),
                      Builder(
                        builder: (context) => IconButton(
                          tooltip: rt(context, 'recap_close'),
                          color: theme.colorScheme.onSurface,
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                      ),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }

  /// Zoom-out pages shrink in from larger than the screen while the old page
  /// shrinks away; other pages crossfade with a slight scale.
  Widget _transition(Widget child, Animation<double> animation, RecapPageSpec current) {
    final incoming = child.key == ValueKey(current.id);
    final zoom = current.zoomOut && _forward;
    final scale = incoming ? Tween(begin: zoom ? 1.35 : 0.97, end: 1.0) : Tween(begin: zoom ? 0.75 : 1.02, end: 1.0);
    return FadeTransition(
      opacity: animation,
      child: ScaleTransition(
          scale: scale.animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)), child: child),
    );
  }
}

class _ProgressBars extends StatelessWidget {
  const _ProgressBars(this.count, this.index, this.progress, {required this.untimed});
  final int count;
  final int index;
  final Animation<double> progress;

  /// The current page waits for the rider (summary, outro), so its segment
  /// shows as reached rather than as an empty timer.
  final bool untimed;

  @override
  Widget build(BuildContext context) {
    final color = recapFg(context);
    return AnimatedBuilder(
      animation: progress,
      builder: (context, _) => Row(children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(width: 4),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: i < index || (i == index && untimed) ? 1 : (i == index ? progress.value : 0),
                minHeight: 3,
                color: color,
                backgroundColor: color.withValues(alpha: 0.2),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}
