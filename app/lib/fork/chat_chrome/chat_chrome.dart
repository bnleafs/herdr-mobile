import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../data/repositories/agent_session.dart' show AgentSessionView;
import '../../ui/core/kit.dart';
import '../../ui/features/composer/command_model.dart' show CommandPaletteModel, commandAt;
import 'chat_chrome_rules.dart';

/// F22: decides whether the chat screen's chrome (session bar, link strip,
/// plan, bottom region) is hidden, builds the screen through [builder] with
/// that answer, and owns the system UI mode while the chat is the top route.
///
/// [builder] runs again only when the answer flips: the window's metrics
/// change every frame of the keyboard's animation, and nothing under the
/// screen may rebuild for that (the transcript's rows least of all).
class ChatChrome extends StatefulWidget {
  const ChatChrome({
    super.key,
    required this.session,
    required this.input,
    required this.commands,
    required this.builder,
  });

  final AgentSessionView session;
  final TextEditingController input;
  final CommandPaletteModel commands;
  final Widget Function(BuildContext context, bool hidden) builder;

  @override
  State<ChatChrome> createState() => _ChatChromeState();
}

class _ChatChromeState extends State<ChatChrome> with WidgetsBindingObserver {
  /// The chat that put the system bars away, if any. Only it brings them
  /// back, so a chat leaving (pop, an agent swipe) never undoes the one that
  /// replaced it.
  static _ChatChromeState? _immersiveOwner;

  late _Inputs _in;
  bool _revealed = false;
  final _position = ChatChromePosition();
  bool _top = true;
  bool _inited = false;
  bool _accessible = false;

  /// The transcript under this chrome, to keep its text in place when the
  /// chrome comes or goes.
  _ChatChromeTranscriptState? _transcript;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.session.addListener(_recompute);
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
    } else {
      _change(() => _in = _read());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.session.removeListener(_recompute);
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

  void _recompute() {
    if (mounted) _change(() => _in = _read());
  }

  /// Applies [change] and rebuilds only when something the screen shows
  /// changed. When the chrome comes or goes, the transcript keeps the text
  /// being read where it is on screen.
  void _change(VoidCallback change) {
    final was = (hidden: _hidden, landscape: _in.landscape, draft: _in.draft);
    change();
    if (_in.landscape != was.landscape) _revealed = false;
    final now = (hidden: _hidden, landscape: _in.landscape, draft: _in.draft);
    if (now != was) {
      if (now.hidden != was.hidden && now.landscape == was.landscape) _transcript?.keepPlace();
      setState(() {});
    }
    _syncSystemUi();
  }

  _Inputs _read() {
    final view = View.of(context);
    final size = view.physicalSize / view.devicePixelRatio;
    final session = widget.session;
    final token = commandAt(widget.input.value);
    return _Inputs(
      // A phone on its side; a tablet or an open foldable has room for both.
      landscape: size.width > size.height && size.height < _phoneShortSide,
      keyboard: view.viewInsets.bottom > 0,
      // The agent needs the person: a request in the dock, or (an agent in a
      // terminal, a login) the link strip saying so.
      pending:
          session.cachedAsOf == null &&
          (session.state.pending.isNotEmpty || session.needsTerminal || session.authNeeded != null),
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
    pending: _in.pending,
    accessible: _accessible,
  );

  /// Full screen hides the system bars too, but only for the top route: a
  /// screen pushed over the chat gets them back.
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

  /// The transcript's own list came to rest (see [ChatChromeTranscript]).
  void _settled(ScrollMetrics metrics) =>
      _change(() => _position.settle(metrics.extentAfter, metrics.viewportDimension));

  /// The pill or the draft dot: the chrome comes back (in landscape until the
  /// next rotation, in portrait until a scroll settles far up again).
  void _reveal() => _change(() {
    _revealed = true;
    _position.reset();
  });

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

/// As near the end as the transcript's list still counts as at the end.
const _atEnd = 8.0;

/// Material's phone breakpoint: below it, the short side is a phone's.
const _phoneShortSide = 600.0;

/// Wraps the transcript so the chrome hears where its list comes to rest.
/// Only the list itself counts (depth 0, vertical): a code block or a table
/// scrolling sideways inside it, or the swipe between agents, does not.
class ChatChromeTranscript extends StatefulWidget {
  const ChatChromeTranscript({super.key, required this.child});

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

  /// The chrome is about to come or go (not with a rotation, which lays out
  /// everything anew), which moves the list's top edge:
  /// once laid out, scroll by the same amount so the text stays put.
  void keepPlace() {
    final before = _top();
    final list = _list;
    // At the end the list follows the end by itself; a shift would leave it
    // short of the end and stop it following.
    if (before == null || list == null || !list.hasContentDimensions || list.extentAfter <= _atEnd) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final after = _top();
      if (!mounted || after == null || !list.hasPixels || after == before) return;
      // Our own move, not the reader's: it must not count as a settle.
      _shifting = true;
      try {
        list.jumpTo((list.pixels + after - before).clamp(list.minScrollExtent, list.maxScrollExtent));
      } finally {
        _shifting = false;
      }
    });
  }

  double? _top() {
    final box = context.findRenderObject();
    return box is RenderBox && box.hasSize && box.attached ? box.localToGlobal(Offset.zero).dy : null;
  }

  bool _own(ScrollNotification n) => n.depth == 0 && n.metrics.axis == Axis.vertical;

  @override
  Widget build(BuildContext context) => NotificationListener<ScrollNotification>(
    onNotification: (n) {
      if (_own(n)) {
        final scrollable = n.context == null ? null : Scrollable.maybeOf(n.context!);
        if (scrollable != null) _list = scrollable.position;
        if (n is ScrollEndNotification && !_shifting) _chrome?._settled(n.metrics);
      }
      return false;
    },
    child: NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) {
        if (n.depth == 0 && n.metrics.axis == Axis.vertical) _list = Scrollable.maybeOf(n.context)?.position;
        return false;
      },
      child: widget.child,
    ),
  );
}

/// What the rules read from the window, the session and the composer.
class _Inputs {
  const _Inputs({
    required this.landscape,
    required this.keyboard,
    required this.pending,
    required this.palette,
    required this.draft,
  });

  final bool landscape;
  final bool keyboard;
  final bool pending;
  final bool palette;

  /// Unsent text in the composer: a hidden chrome shows a dot for it.
  final bool draft;
}

/// A dot at the bottom edge of a full-screen chat while the composer holds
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

/// The faded pill in a full-screen chat's corner: brings the chrome back.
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
