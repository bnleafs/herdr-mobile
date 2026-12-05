import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../ui/core/kit.dart';
import '../../ui/features/composer/command_model.dart' show CommandPaletteModel, commandAt;
import '../telemetry/envelope.dart' show TelemetryStage;
import '../telemetry/telemetry.dart' show ForkTelemetry;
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

  @override
  State<ChatChrome> createState() => _ChatChromeState();
}

class _ChatChromeState extends State<ChatChrome> with WidgetsBindingObserver {
  /// The screen that put the system bars away, if any. Only it brings them
  /// back, so a screen leaving (pop, an agent swipe) never undoes the one
  /// that replaced it.
  static _ChatChromeState? _immersiveOwner;

  late _Inputs _in;
  bool _revealed = false;
  final _position = ChatChromePosition();
  bool _top = true;
  bool _inited = false;

  /// Logged only (see [ChatChromeRules.hidden] for why it keeps nothing).
  bool _accessible = false;

  /// The content under this chrome, to keep its text in place when the
  /// chrome comes or goes.
  _ChatChromeTranscriptState? _transcript;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.watch.addListener(_recompute);
    widget.input.addListener(_recompute);
    widget.commands.addListener(_recompute);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _top = ModalRoute.isCurrentOf(context) ?? true;
    _accessible = MediaQuery.accessibleNavigationOf(context);
    if (!_inited) {
      _inited = true;
      _in = _read();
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
    if (_immersiveOwner == this) {
      _immersiveOwner = null;
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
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
  /// changed. When the chrome comes or goes, the content keeps the text
  /// being read where it is on screen.
  void _change(VoidCallback change, {String? because}) {
    final was = (hidden: _hidden, landscape: _in.landscape, draft: _in.draft, away: _position.away);
    change();
    final rotated = _in.landscape != was.landscape;
    if (rotated) _revealed = false;
    final now = (hidden: _hidden, landscape: _in.landscape, draft: _in.draft, away: _position.away);
    if (now != was) {
      if (now.hidden != was.hidden && !rotated) _transcript?.keepPlace();
      setState(() {});
      if (now.hidden != was.hidden) widget.onHidden?.call(now.hidden);
    }
    _syncSystemUi();
    if (rotated || now.hidden != was.hidden || now.away != was.away) {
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
      draft: widget.input.text.trim().isNotEmpty,
    );
  }

  bool get _hidden => ChatChromeRules.hidden(
    landscape: _in.landscape,
    revealed: _revealed,
    away: _position.away,
    keyboard: _in.keyboard,
    palette: _in.palette,
    pending: _in.needs.request || _in.needs.terminal || _in.needs.login,
  );

  /// Full screen hides the system bars too, but only for the top route: a
  /// screen pushed over this one gets them back.
  void _syncSystemUi() {
    final immersive = _top && _in.landscape && _hidden;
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
          'top': f(_top),
          'hidden': f(_hidden),
        },
      ),
    );
  }

  /// The content came to rest [distance] px from its latest line. Shown,
  /// the chrome going would bring the latest line [below] px nearer (the
  /// text kept in place): it goes only if the view is still past its jump
  /// distance then, so it never hides where the jump button would not show.
  void _settled(double distance, double awayFrom, double below) =>
      _change(() => _position.settle(_hidden ? distance : distance - below, awayFrom), because: 'settle');

  /// The pill or the draft dot: the chrome comes back (in landscape until the
  /// next rotation, in portrait until a scroll settles away again).
  void _reveal() => _change(() {
    _revealed = true;
    _position.reset();
  }, because: 'reveal');

  @override
  Widget build(BuildContext context) {
    final hidden = _hidden;
    return Stack(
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
            child: Center(child: _DraftDot(onTap: _reveal)),
          ),
      ],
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

/// As near the latest line as the content still counts as there.
const _atEnd = 8.0;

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
  const ChatChromeTranscript({super.key, required this.awayFrom, this.depth = 0, required this.child});

  final double awayFrom;
  final int depth;
  final Widget child;

  @override
  State<ChatChromeTranscript> createState() => _ChatChromeTranscriptState();
}

class _ChatChromeTranscriptState extends State<ChatChromeTranscript> {
  _ChatChromeState? _chrome;
  ScrollPosition? _list;
  bool _shifting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final chrome = context.findAncestorStateOfType<_ChatChromeState>();
    if (chrome == _chrome) return;
    if (_chrome?._transcript == this) _chrome!._transcript = null;
    _chrome = chrome?.._transcript = this;
  }

  @override
  void dispose() {
    if (_chrome?._transcript == this) _chrome!._transcript = null;
    super.dispose();
  }

  /// How far the list is from its latest line: the end of a list that grows
  /// downwards, the start of a reversed one (the terminal's).
  static double _toLatest(ScrollMetrics m) => m.axisDirection == AxisDirection.up ? m.extentBefore : m.extentAfter;

  /// The chrome is about to come or go (not with a rotation, which lays out
  /// everything anew), which moves the list's edges: once laid out, scroll by
  /// the same amount so the text stays put.
  void keepPlace() {
    final list = _list;
    final box = context.findRenderObject();
    // At the latest line the list follows it by itself; a shift would leave
    // it short of the end and stop it following.
    if (list == null || !list.hasContentDimensions || _toLatest(list) <= _atEnd) return;
    if (box is! RenderBox || !box.hasSize) return;
    // A list that grows downwards hangs from its top edge, a reversed one
    // stands on its bottom edge.
    final up = list.axisDirection == AxisDirection.up;
    double edge(RenderBox b) => b.localToGlobal(up ? Offset(0, b.size.height) : Offset.zero).dy;
    final before = edge(box);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !box.attached || !box.hasSize || !list.hasPixels) return;
      final moved = edge(box) - before;
      if (moved == 0) return;
      // Our own move, not the reader's: it must not count as a settle.
      _shifting = true;
      try {
        final target = up ? list.pixels - moved : list.pixels + moved;
        list.jumpTo(target.clamp(list.minScrollExtent, list.maxScrollExtent));
      } finally {
        _shifting = false;
      }
    });
  }

  /// How far below the content the window's usable area goes: the chrome
  /// under it (the composer, the keys), or nothing when it is away.
  double _below() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return 0;
    final view = View.of(context);
    final height = view.physicalSize.height / view.devicePixelRatio;
    final floor =
        (view.viewInsets.bottom > view.padding.bottom ? view.viewInsets.bottom : view.padding.bottom) /
        view.devicePixelRatio;
    final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
    return (height - floor - bottom).clamp(0, height);
  }

  bool _own(int depth, ScrollMetrics m) => depth == widget.depth && m.axis == Axis.vertical;

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
    onNotification: (n) {
      if (_own(n.depth, n.metrics)) {
        final scrollable = n.context == null ? null : Scrollable.maybeOf(n.context!);
        if (scrollable != null) _list = scrollable.position;
        if (n is ScrollEndNotification && !_shifting) {
          // A reversed list (the terminal) stands on its bottom edge: the
          // chrome under it going brings the latest line that much nearer.
          // A list that grows downwards (the chat) keeps its distance from
          // the end by itself.
          final up = n.metrics.axisDirection == AxisDirection.up;
          _chrome?._settled(_toLatest(n.metrics), widget.awayFrom, up ? _below() : 0);
        }
      }
      return false;
    },
    child: NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) {
        if (_own(n.depth, n.metrics)) _list = Scrollable.maybeOf(n.context)?.position;
        return false;
      },
      child: widget.child,
    ),
  );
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
  });

  final bool landscape;
  final double shortSide;
  final bool keyboard;
  final ChromeNeeds needs;
  final bool palette;

  /// Unsent text in the composer: a hidden chrome shows a dot for it.
  final bool draft;
}

/// A dot at the bottom edge of a full-screen view while the composer holds
/// unsent text; tapping it brings the chrome (and the draft) back.
class _DraftDot extends StatelessWidget {
  const _DraftDot({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    return PressBuilder(
      key: const Key('chatDraftDot'),
      onTap: onTap,
      semanticLabel: 'Unsent message: show the composer',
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
