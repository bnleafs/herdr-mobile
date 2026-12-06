import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../ui/core/kit.dart';
import '../../ui/features/composer/command_model.dart' show CommandPaletteModel, commandAt;
import '../telemetry/envelope.dart' show TelemetryStage;
import '../telemetry/telemetry.dart' show ForkTelemetry;
import '../quote_reply/quote_tray.dart' show QuoteComments;
import '../quote_reply/quote_tray_view.dart' show commentCountText;
import 'chat_chrome_rules.dart';

/// Why a view's chrome must stay: the agent needs the person.
typedef ChromeNeeds = ({bool request, bool terminal, bool login});

/// Which screen a [ChatChrome] serves, for the diagnostics only.
enum ChromeView { chat, terminal }

/// F22: decides whether a screen's chrome (its top bar and everything under
/// the content: palette, dock, keys, composer) is hidden, builds the screen
/// through [builder] with that answer, and owns the system UI mode while the
/// screen is the top route. Used by the chat view and the terminal view.
///
/// [builder] runs again only when the answer flips: the window's metrics
/// change every frame of the keyboard's animation, and nothing under the
/// screen may rebuild for that.
class ChatChrome extends StatefulWidget {
  const ChatChrome({
    super.key,
    required this.view,
    required this.watch,
    required this.needs,
    required this.input,
    required this.commands,
    required this.builder,
    this.onHidden,
    this.quotes,
  });

  final ChromeView view;

  /// Notifies when [needs] may have changed.
  final Listenable watch;
  final ChromeNeeds Function() needs;
  final TextEditingController input;
  final CommandPaletteModel commands;
  final Widget Function(BuildContext context, bool hidden) builder;

  /// Told the answer whenever it changes, for chrome built above this widget
  /// (the terminal view's top bar).
  final ValueChanged<bool>? onHidden;

  /// F25: comments waiting in the composer count as a draft (the dot); null
  /// where nothing is quoted (the terminal view).
  final QuoteComments? quotes;

  @override
  State<ChatChrome> createState() => _ChatChromeState();
}

class _ChatChromeState extends State<ChatChrome> with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  /// The screen that put the system bars away, if any. Only it brings them
  /// back, so a screen leaving (pop, an agent swipe) never undoes the one
  /// that replaced it.
  static _ChatChromeState? _immersiveOwner;

  late _Inputs _in;
  bool _revealed = false;

  /// Where the last scroll came to rest, and where it was when the pill
  /// brought the chrome back: on its side, the chrome goes again once the
  /// reader settles a jump distance further into history than that.
  double _distance = 0;
  double _revealedAt = 0;
  final _position = ChatChromePosition();
  bool _top = true;
  bool _inited = false;

  /// Logged only (see [ChatChromeRules.hidden] for why it keeps nothing).
  bool _accessible = false;

  /// How shown the chrome is, for the chat's floating bar and its bottom
  /// region ([ChatChromeLayout]): 1 shown, 0 gone. A finger scrolling the
  /// chat moves it ([_scrub]); otherwise it runs to the answer ([_drive]).
  late final _motion = ChatChromeMotion._(AnimationController(vsync: this, duration: Motion.expand, value: 1));

  /// A finger is scrolling the content: the chrome follows it, and runs to
  /// the answer only once the scroll comes to rest.
  bool _scrubbing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.watch.addListener(_recompute);
    widget.input.addListener(_recompute);
    widget.commands.addListener(_recompute);
    widget.quotes?.addListener(_recompute);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _top = ModalRoute.isCurrentOf(context) ?? true;
    _accessible = MediaQuery.accessibleNavigationOf(context);
    if (!_inited) {
      _inited = true;
      _in = _read();
      _motion._controller.value = _hidden ? 0 : 1;
      _syncSystemUi();
      _report('open');
      final hidden = _hidden;
      if (hidden) WidgetsBinding.instance.addPostFrameCallback((_) => widget.onHidden?.call(hidden));
    } else {
      _change(() => _in = _read());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.watch.removeListener(_recompute);
    widget.input.removeListener(_recompute);
    widget.commands.removeListener(_recompute);
    widget.quotes?.removeListener(_recompute);
    if (_immersiveOwner == this) {
      _immersiveOwner = null;
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _motion._dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() => _recompute();

  /// Off the tree (leaving, or moving): the window can't be read, and a
  /// child's notifier telling as it goes (the answer dock) changes nothing.
  bool _active = true;

  @override
  void deactivate() {
    _active = false;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
    _recompute();
  }

  void _recompute() {
    if (mounted && _active) _change(() => _in = _read());
  }

  /// Applies [change] and rebuilds only when something the screen shows
  /// changed. The chrome slides ([ChromeSlide]); the content follows its
  /// edges frame by frame, so nothing jumps.
  void _change(VoidCallback change, {String? because}) {
    final was = (
      hidden: _hidden,
      landscape: _in.landscape,
      draft: _in.draft,
      away: _position.away,
      back: _position.back,
    );
    change();
    final rotated = _in.landscape != was.landscape;
    if (rotated) {
      _revealed = false;
      _position.forgetBack();
    }
    final now = (
      hidden: _hidden,
      landscape: _in.landscape,
      draft: _in.draft,
      away: _position.away,
      back: _position.back,
    );
    if (now != was) {
      setState(() {});
      if (now.hidden != was.hidden) widget.onHidden?.call(now.hidden);
    }
    _syncSystemUi();
    _drive();
    if (rotated || now.hidden != was.hidden || now.away != was.away || now.back != was.back) {
      _report(because ?? (rotated ? 'rotate' : 'change'));
    }
  }

  _Inputs _read() {
    final view = View.of(context);
    final size = view.physicalSize / view.devicePixelRatio;
    final token = commandAt(widget.input.value);
    final needs = widget.needs();
    return _Inputs(
      // A phone on its side; a tablet or an open foldable has room for both.
      landscape: size.width > size.height && size.height < _phoneShortSide,
      shortSide: size.shortestSide,
      keyboard: view.viewInsets.bottom > 0,
      needs: needs,
      palette: token != null && widget.commands.match(token.text).isNotEmpty,
      draft: widget.input.text.trim().isNotEmpty || (widget.quotes?.hasPending ?? false),
      noting: widget.quotes?.quoting ?? false,
    );
  }

  /// The chrome's answer is fixed by something other than scrolling: the
  /// phone on its side, or a reason to stay.
  bool get _pinned =>
      _in.landscape ||
      _in.keyboard ||
      _in.palette ||
      _in.noting ||
      _in.needs.request ||
      _in.needs.terminal ||
      _in.needs.login;

  /// Runs the chrome to the answer, unless a finger is moving it.
  void _drive() {
    final c = _motion._controller;
    final target = _hidden ? 0.0 : 1.0;
    if (_scrubbing && !_pinned) return;
    if (c.value == target && !c.isAnimating) return;
    if (Motion.reduced(context)) {
      c.value = target;
    } else if (target == 0) {
      // Backwards, so it ends dismissed (offstage), not completed at 0.
      c.animateBack(0, curve: Motion.easeOut);
    } else {
      c.animateTo(1, curve: Motion.easeOut);
    }
  }

  /// A finger starts scrolling the chat: the chrome stops where it is.
  void _scrubStart() {
    if (_pinned) return;
    _scrubbing = true;
    _position.start();
    _motion._controller.stop();
  }

  /// The finger moved the chat [away] px further from its latest line (less
  /// than 0: nearer), to [distance] px from it as the chat would be without
  /// the chrome. The chrome follows the finger one to one where
  /// [ChatChromePosition.scroll] says: going only past the jump distance,
  /// coming within it, or further up when the scroll back is fast
  /// ([chatShowSpeed]). On release it rests the way it last moved, so
  /// letting go never turns it round.
  ///
  /// Timed by the frame clock: the raw time of the frame under way or the
  /// last one (a test's pointer moves carry no time stamps, and
  /// `currentFrameTimeStamp` exists only inside a frame).
  void _scrub(double away, double distance, double awayFrom) {
    if (!_active || !_scrubbing || _pinned) return;
    final now = SchedulerBinding.instance.currentSystemFrameTimeStamp;
    final follow = _position.scroll(away, distance, awayFrom, now);
    final travel = _motion.travel;
    if (travel <= 0 || follow == 0) return;
    final c = _motion._controller;
    c.value = (c.value + follow / travel).clamp(0.0, 1.0);
  }

  bool get _hidden => ChatChromeRules.hidden(
    landscape: _in.landscape,
    revealed: _revealed,
    away: _position.away,
    back: _position.back,
    keyboard: _in.keyboard,
    palette: _in.palette,
    // F25: a note being written needs the composer on screen.
    pending: _in.needs.request || _in.needs.terminal || _in.needs.login || _in.noting,
  );

  /// A phone on its side keeps the system bars away for as long as it stays
  /// so (the pill brings back only the screen's own chrome: the system bars
  /// coming and going would shift the whole screen), but only for the top
  /// route: a screen pushed over this one gets them back.
  void _syncSystemUi() {
    final immersive = _top && _in.landscape;
    if (immersive && _immersiveOwner != this) {
      _immersiveOwner = this;
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else if (!immersive && _immersiveOwner == this) {
      _immersiveOwner = null;
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  /// One diagnostics row: every input of the rules as a fixed flag, so a
  /// screen that keeps its chrome says why (no content, no names).
  void _report(String event) {
    final n = _in.needs;
    String f(bool b) => b ? '1' : '0';
    ForkTelemetry.instance.recordStage(
      opId: ForkTelemetry.instance.generateOpId(),
      stage: TelemetryStage.chatChrome,
      event: event,
      chromeState: chromeStateLine(
        view: widget.view,
        shortSide: _in.shortSide,
        flags: {
          'land': f(_in.landscape),
          'kb': f(_in.keyboard),
          'pal': f(_in.palette),
          'req': f(n.request),
          'term': f(n.terminal),
          'login': f(n.login),
          'a11y': f(_accessible),
          'away': f(_position.away),
          'shown': f(_revealed),
          'back': f(_position.back),
          'top': f(_top),
          'hidden': f(_hidden),
        },
      ),
    );
  }

  /// The content came to rest [distance] px from its latest line. Shown,
  /// the chrome going would give the content [growth] px and bring the
  /// latest line that much nearer: it goes only if the view is still past
  /// its jump distance then, so it never hides where the jump button would
  /// not show.
  void _settled(double distance, double awayFrom, double growth) {
    _scrubbing = false;
    _settle(distance, awayFrom, growth);
  }

  void _settle(double distance, double awayFrom, double growth) => _change(() {
    _distance = distance;
    if (!_in.landscape) {
      _position.settle(_hidden ? distance : distance - growth, awayFrom);
      return;
    }
    // On its side the pill is always there to bring the chrome back, so no
    // allowance for what it gives the content: a scroll away is enough.
    _position.settle(distance, awayFrom);
    if (!_revealed) return;
    if (distance > _revealedAt + awayFrom) {
      _revealed = false;
    } else if (distance < _revealedAt) {
      _revealedAt = distance;
    }
  }, because: 'settle');

  /// The pill or the draft dot: the chrome comes back until a scroll settles
  /// away again (on its side: a jump distance past where it was) or the
  /// phone turns.
  void _reveal() => _change(() {
    _revealed = true;
    _revealedAt = _distance;
    _position.reset();
  }, because: 'reveal');

  @override
  Widget build(BuildContext context) {
    final hidden = _hidden;
    return _ChromeScope(
      motion: _motion,
      landscape: _in.landscape,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.builder(context, hidden),
          if (hidden && _in.landscape)
            Positioned(
              top: Gap.sm,
              right: Gap.sm,
              child: _ShowControls(onTap: _reveal),
            ),
          if (hidden && _in.draft)
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.paddingOf(context).bottom,
              child: Center(
                child: _DraftDot(onTap: _reveal, quotes: widget.quotes?.length ?? 0),
              ),
            ),
        ],
      ),
    );
  }
}

/// F22: how shown a chat's chrome is, and what its layout measured: shared by
/// [ChatChrome], [ChatChromeLayout] and the transcript's [ChromeTopInset].
class ChatChromeMotion {
  ChatChromeMotion._(this._controller);

  final AnimationController _controller;

  /// 1 shown, 0 gone.
  Animation<double> get shown => _controller;

  /// How far the floating bar (and the plan under it) travels to go: its
  /// height below the status bar. Kept while it is gone (offstage, it
  /// measures nothing).
  double travel = 0;
  double _top = 0;
  double _plan = 0;

  /// The plan's height cap, kept while the chrome moves: it depends on the
  /// bottom region, which shrinks as the chrome goes.
  double? _planCap;

  /// The room the transcript leaves above its oldest row for the bar. Set a
  /// frame after the bar is measured; a new screen starts from the last one.
  final ValueNotifier<double> _inset = ValueNotifier(_lastInset);
  static double _lastInset = 0;
  double? _pendingInset;

  void _setInset(double value) {
    if (value == (_pendingInset ?? _inset.value)) return;
    _pendingInset = value;
    _lastInset = value;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pending = _pendingInset;
      _pendingInset = null;
      if (pending != null && !_disposed) _inset.value = pending;
    });
  }

  bool _disposed = false;

  void _dispose() {
    _disposed = true;
    _controller.dispose();
    _inset.dispose();
  }
}

class _ChromeScope extends InheritedWidget {
  const _ChromeScope({required this.motion, required this.landscape, required super.child});

  final ChatChromeMotion motion;
  final bool landscape;

  static _ChromeScope? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_ChromeScope>();

  @override
  bool updateShouldNotify(_ChromeScope old) => old.motion != motion || old.landscape != landscape;
}

/// F22: the chat screen's layout. The top bar (with the link strip) and the
/// plan float over the transcript as one unit and leave by sliding up behind
/// the status bar, the bottom region (palette, request, composer) shrinks
/// towards the bottom edge: the transcript never moves or resizes at its top,
/// so its rows stay under the finger, also while a finger drags the chrome
/// away ([ChatChrome]'s scrub). Its oldest row starts below the bar
/// ([ChromeTopInset]).
///
/// The bottom region takes what it needs up to [bottomShare] of the screen;
/// the plan takes what it needs of the room left under the bar, leaving the
/// transcript a quarter of it at least, or is not shown when less than
/// [planHeader] would fit. Nothing here is built again when the screen's
/// height changes (the keyboard's animation) or as the chrome moves.
class ChatChromeLayout extends StatelessWidget {
  const ChatChromeLayout({
    super.key,
    required this.hidden,
    required this.bottomShare,
    required this.planHeader,
    required this.top,
    required this.plan,
    required this.transcript,
    required this.bottom,
  });

  final bool hidden;
  final double bottomShare;
  final double planHeader;
  final Widget top;
  final Widget plan;
  final Widget transcript;
  final Widget bottom;

  @override
  Widget build(BuildContext context) {
    final motion = _ChromeScope.of(context)!.motion;
    final padding = MediaQuery.paddingOf(context);
    final bg = context.ds.bg;
    Widget piece(Widget child) => _Piece(
      shown: motion.shown,
      hidden: hidden,
      child: ColoredBox(color: bg, child: child),
    );
    return CustomMultiChildLayout(
      delegate: _ChatChromeDelegate(
        motion,
        statusBar: padding.top,
        bottomPad: padding.bottom,
        bottomShare: bottomShare,
        planHeader: planHeader,
      ),
      children: [
        LayoutId(id: _Slot.transcript, child: transcript),
        LayoutId(id: _Slot.plan, child: piece(plan)),
        LayoutId(id: _Slot.top, child: piece(top)),
        // The status bar's room: the bar slides away behind it.
        LayoutId(
          id: _Slot.band,
          child: ColoredBox(color: bg),
        ),
        LayoutId(
          id: _Slot.bottom,
          child: _Piece(
            shown: motion.shown,
            hidden: hidden,
            child: SizeTransition(sizeFactor: motion.shown, alignment: Alignment.topCenter, child: bottom),
          ),
        ),
      ],
    );
  }
}

enum _Slot { transcript, plan, top, band, bottom }

class _ChatChromeDelegate extends MultiChildLayoutDelegate {
  _ChatChromeDelegate(
    this.motion, {
    required this.statusBar,
    required this.bottomPad,
    required this.bottomShare,
    required this.planHeader,
  }) : super(relayout: motion.shown);

  final ChatChromeMotion motion;
  final double statusBar;
  final double bottomPad;
  final double bottomShare;
  final double planHeader;

  @override
  void performLayout(Size size) {
    final v = motion.shown.value.clamp(0.0, 1.0);
    final width = size.width;
    final bottomSize = layoutChild(
      _Slot.bottom,
      BoxConstraints(minWidth: width, maxWidth: width, maxHeight: size.height * bottomShare),
    );
    // Hidden, the transcript keeps clear of the system's bottom bar itself.
    final bottomRoom = bottomPad * (1 - v);
    final topSize = layoutChild(_Slot.top, BoxConstraints.tightFor(width: width));
    if (v > 0) motion._top = topSize.height;
    final cap = motion._planCap;
    if (v == 1 || cap == null) {
      final room = (size.height - motion._top) * 0.75 - bottomSize.height;
      motion._planCap = room < planHeader ? 0 : room;
    }
    final planSize = layoutChild(
      _Slot.plan,
      BoxConstraints(minWidth: width, maxWidth: width, maxHeight: math.max(0, motion._planCap!)),
    );
    if (v > 0) motion._plan = planSize.height;
    final travel = math.max(0.0, motion._top + motion._plan - statusBar);
    motion.travel = travel;
    motion._setInset(travel);
    final shift = (1 - v) * travel;
    positionChild(_Slot.top, Offset(0, -shift));
    positionChild(_Slot.plan, Offset(0, motion._top - shift));
    layoutChild(_Slot.band, BoxConstraints.tight(Size(width, statusBar)));
    positionChild(_Slot.band, Offset.zero);
    final transcript = math.max(0.0, size.height - statusBar - bottomSize.height - bottomRoom);
    layoutChild(_Slot.transcript, BoxConstraints.tight(Size(width, transcript)));
    positionChild(_Slot.transcript, Offset(0, statusBar));
    positionChild(_Slot.bottom, Offset(0, size.height - bottomRoom - bottomSize.height));
  }

  @override
  bool shouldRelayout(_ChatChromeDelegate old) =>
      old.motion != motion ||
      old.statusBar != statusBar ||
      old.bottomPad != bottomPad ||
      old.bottomShare != bottomShare ||
      old.planHeader != planHeader;
}

/// A piece of the chat's chrome: out of the way of touch and the screen
/// reader once hidden, offstage (keeping its state) once fully gone.
class _Piece extends StatefulWidget {
  const _Piece({required this.shown, required this.hidden, required this.child});

  final Animation<double> shown;
  final bool hidden;
  final Widget child;

  @override
  State<_Piece> createState() => _PieceState();
}

class _PieceState extends State<_Piece> {
  // Onstage as soon as it starts coming back, not a frame later.
  late bool _gone = widget.shown.isDismissed;

  void _status(AnimationStatus _) {
    if (widget.shown.isDismissed != _gone) setState(() => _gone = widget.shown.isDismissed);
  }

  @override
  void initState() {
    super.initState();
    widget.shown.addStatusListener(_status);
  }

  @override
  void didUpdateWidget(_Piece old) {
    super.didUpdateWidget(old);
    if (old.shown != widget.shown) {
      old.shown.removeStatusListener(_status);
      widget.shown.addStatusListener(_status);
      _gone = widget.shown.isDismissed;
    }
  }

  @override
  void dispose() {
    widget.shown.removeStatusListener(_status);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: _gone,
    child: IgnorePointer(
      ignoring: widget.hidden,
      child: ExcludeSemantics(excluding: widget.hidden, child: widget.child),
    ),
  );
}

/// F22: the room above a chat transcript's oldest row for the chrome that
/// floats over it ([ChatChromeLayout]). On its side the chrome is mostly
/// away, so the room goes with it; upright it stays, so nothing moves as a
/// finger drags the chrome. Nothing outside a [ChatChrome].
class ChromeTopInset extends StatelessWidget {
  const ChromeTopInset({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = _ChromeScope.of(context);
    if (scope == null) return const SizedBox.shrink();
    final motion = scope.motion;
    final landscape = scope.landscape;
    return ListenableBuilder(
      listenable: landscape ? Listenable.merge([motion._inset, motion.shown]) : motion._inset,
      builder: (context, _) => SizedBox(height: motion._inset.value * (landscape ? motion.shown.value : 1)),
    );
  }
}

/// The diagnostics line: `view=chat sd=412 land=1 kb=0 …`.
@visibleForTesting
String chromeStateLine({required ChromeView view, required double shortSide, required Map<String, String> flags}) =>
    ['view=${view.name}', 'sd=${shortSide.round()}', for (final e in flags.entries) '${e.key}=${e.value}'].join(' ');

/// How far from the latest line each view shows its "Jump to latest" button:
/// `_awayFrom` in transcript_view.dart and `_followSlop` in terminal_view.dart.
const chatJumpFrom = 120.0;
const terminalJumpFrom = 24.0;

/// Material's phone breakpoint: below it, the short side is a phone's.
const _phoneShortSide = 600.0;

/// Wraps a view's scrolling content so the chrome hears where it comes to
/// rest, and how far from the latest line: the same distance at which the
/// view shows its "Jump to latest" button ([awayFrom]).
///
/// Only the content's own vertical list counts, at [depth] scrollables below
/// this widget (the terminal's list sits inside a sideways one): a code block
/// or a table scrolling sideways, or the swipe between agents, does not.
class ChatChromeTranscript extends StatefulWidget {
  const ChatChromeTranscript({
    super.key,
    required this.awayFrom,
    this.depth = 0,
    this.scrub = false,
    required this.child,
  });

  final double awayFrom;
  final int depth;

  /// A finger scrolling the content moves the chrome with it (the chat).
  final bool scrub;
  final Widget child;

  @override
  State<ChatChromeTranscript> createState() => _ChatChromeTranscriptState();
}

class _ChatChromeTranscriptState extends State<ChatChromeTranscript> {
  /// How far the list is from its latest line: the end of a list that grows
  /// downwards, the start of a reversed one (the terminal's).
  static double _toLatest(ScrollMetrics m) => m.axisDirection == AxisDirection.up ? m.extentBefore : m.extentAfter;

  /// How much taller the content would be without the chrome: the window's
  /// usable height less the content's own.
  double _growth() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return 0;
    final view = View.of(context);
    final ratio = view.devicePixelRatio;
    final height = view.physicalSize.height / ratio;
    final floor = (view.viewInsets.bottom > view.padding.bottom ? view.viewInsets.bottom : view.padding.bottom) / ratio;
    return (height - floor - view.padding.top / ratio - box.size.height).clamp(0, height);
  }

  bool _own(int depth, ScrollMetrics m) => depth == widget.depth && m.axis == Axis.vertical;

  /// The scroll under way began with a finger (a drag, and the fling after).
  bool _user = false;

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
    onNotification: (n) {
      if (!widget.scrub || !_own(n.depth, n.metrics)) {
        // Only the end matters below.
      } else if (n is ScrollStartNotification) {
        _user = n.dragDetails != null;
        if (_user) context.findAncestorStateOfType<_ChatChromeState>()?._scrubStart();
      } else if (n is ScrollUpdateNotification && _user) {
        final up = n.metrics.axisDirection == AxisDirection.up;
        final delta = n.scrollDelta ?? 0;
        context.findAncestorStateOfType<_ChatChromeState>()?._scrub(
          up ? delta : -delta,
          _toLatest(n.metrics) - (up ? 0 : _growth()),
          widget.awayFrom,
        );
      }
      if (n is ScrollEndNotification && _own(n.depth, n.metrics)) {
        _user = false;
        // The content grows into the chrome's room as it goes. A list that
        // grows downwards (the chat) hangs from its top: the growth brings
        // its end that much nearer. A reversed list (the terminal) stands on
        // its bottom edge and keeps its distance from the latest line.
        final metrics = n.metrics;
        void settle() {
          if (!mounted) return;
          final up = metrics.axisDirection == AxisDirection.up;
          context.findAncestorStateOfType<_ChatChromeState>()?._settled(
            _toLatest(metrics),
            widget.awayFrom,
            up ? 0 : _growth(),
          );
        }

        // A scroll can end in the middle of layout (the content changed size
        // under a fling): the sizes are read once the frame is laid out.
        if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
          WidgetsBinding.instance.addPostFrameCallback((_) => settle());
        } else {
          settle();
        }
      }
      return false;
    },
    child: widget.child,
  );
}

/// F22: a piece of chrome that slides away instead of vanishing. Going, it
/// shrinks towards its [edge] over [Motion.expand] (the screen's content
/// grows into the room frame by frame) and then goes offstage, keeping its
/// state; coming back, the other way. Under reduced motion it goes at once.
class ChromeSlide extends StatefulWidget {
  const ChromeSlide({super.key, required this.hidden, required this.edge, required this.child});

  final bool hidden;

  /// The screen edge it leaves by: [VerticalDirection.up] for a top bar.
  final VerticalDirection edge;
  final Widget child;

  @override
  State<ChromeSlide> createState() => _ChromeSlideState();
}

class _ChromeSlideState extends State<ChromeSlide> with SingleTickerProviderStateMixin {
  /// 1 shown, 0 gone.
  late final _shown = AnimationController(vsync: this, duration: Motion.expand, value: widget.hidden ? 0 : 1)
    ..addStatusListener((_) => setState(() {}));
  late final _curve = Motion.curved(_shown);

  @override
  void didUpdateWidget(ChromeSlide old) {
    super.didUpdateWidget(old);
    if (widget.hidden == old.hidden) return;
    if (Motion.reduced(context)) {
      _shown.value = widget.hidden ? 0 : 1;
    } else if (widget.hidden) {
      _shown.reverse();
    } else {
      _shown.forward();
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Offstage(
    offstage: _shown.isDismissed,
    child: SizeTransition(
      sizeFactor: _curve,
      // A top bar keeps its lower edge in view as it goes (it slides up),
      // a bottom one its upper edge.
      alignment: widget.edge == VerticalDirection.up ? Alignment.bottomCenter : Alignment.topCenter,
      child: IgnorePointer(
        ignoring: widget.hidden,
        child: ExcludeSemantics(excluding: widget.hidden, child: widget.child),
      ),
    ),
  );
}

/// F22: the system bars' room around a screen's content, given while its
/// chrome is away and taken back as it comes, in step with [ChromeSlide].
class ChromeSafeArea extends StatefulWidget {
  const ChromeSafeArea({super.key, required this.hidden, this.top = true, this.bottom = true, required this.child});

  final bool hidden;
  final bool top;
  final bool bottom;
  final Widget child;

  @override
  State<ChromeSafeArea> createState() => _ChromeSafeAreaState();
}

class _ChromeSafeAreaState extends State<ChromeSafeArea> with SingleTickerProviderStateMixin {
  /// 1 chrome shown (no room given), 0 gone.
  late final _shown = AnimationController(vsync: this, duration: Motion.expand, value: widget.hidden ? 0 : 1);
  late final _curve = Motion.curved(_shown);

  @override
  void didUpdateWidget(ChromeSafeArea old) {
    super.didUpdateWidget(old);
    if (widget.hidden == old.hidden) return;
    if (Motion.reduced(context)) {
      _shown.value = widget.hidden ? 0 : 1;
    } else if (widget.hidden) {
      _shown.reverse();
    } else {
      _shown.forward();
    }
  }

  @override
  void dispose() {
    _shown.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    return AnimatedBuilder(
      animation: _curve,
      builder: (context, child) {
        final away = 1 - _curve.value;
        return Padding(
          padding: EdgeInsets.only(
            top: widget.top ? padding.top * away : 0,
            bottom: widget.bottom ? padding.bottom * away : 0,
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

/// What the rules read from the window, the screen and the composer.
class _Inputs {
  const _Inputs({
    required this.landscape,
    required this.shortSide,
    required this.keyboard,
    required this.needs,
    required this.palette,
    required this.draft,
    this.noting = false,
  });

  final bool landscape;
  final double shortSide;
  final bool keyboard;
  final ChromeNeeds needs;
  final bool palette;

  /// Unsent text in the composer: a hidden chrome shows a dot for it.
  final bool draft;

  /// F25: a quote's note is being written in the composer.
  final bool noting;
}

/// A dot at the bottom edge of a full-screen view while the composer holds
/// unsent text; tapping it brings the chrome (and the draft) back.
class _DraftDot extends StatelessWidget {
  const _DraftDot({required this.onTap, this.quotes = 0});

  final VoidCallback onTap;

  /// F25: comments waiting with the draft, said in the label.
  final int quotes;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    return PressBuilder(
      key: const Key('chatDraftDot'),
      onTap: onTap,
      semanticLabel: quotes == 0
          ? 'Unsent message: show the composer'
          : 'Unsent message with ${commentCountText(quotes)}: show the composer',
      minTapSize: kMinTap,
      builder: (context, pressed) => Container(
        width: Gap.sm,
        height: Gap.sm,
        decoration: BoxDecoration(color: pressed ? ds.accentText : ds.textMuted, shape: BoxShape.circle),
      ),
    );
  }
}

/// The faded pill in a full-screen view's corner: brings the chrome back.
class _ShowControls extends StatelessWidget {
  const _ShowControls({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    return Opacity(
      opacity: 0.6,
      child: PressBuilder(
        key: const Key('chatChromePill'),
        onTap: onTap,
        semanticLabel: 'Show controls',
        minTapSize: kMinTap,
        builder: (context, pressed) => DecoratedBox(
          decoration: BoxDecoration(
            color: ds.surface,
            border: Border.all(color: ds.border),
            borderRadius: BorderRadius.circular(Radii.sm),
          ),
          child: Padding(
            padding: const EdgeInsets.all(Gap.sm),
            child: Icon(LucideIcons.minimize2, size: IconSize.row, color: pressed ? ds.accentText : ds.textMuted),
          ),
        ),
      ),
    );
  }
}
