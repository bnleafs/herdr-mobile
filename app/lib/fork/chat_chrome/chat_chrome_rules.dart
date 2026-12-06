/// How fast a scroll back towards the latest line must go, in px/s over
/// the last [chatSpeedWindow], at some point in one unbroken run, and how
/// far that run must go ([chatShowAfter]), before the hidden chrome comes in
/// with it.
const chatShowSpeed = 800.0;
const chatSpeedWindow = Duration(milliseconds: 100);
const chatShowAfter = 160.0;

/// How far a finger that is bringing the chrome in may slip back (a finger
/// lifting often moves a few px the other way) before the chrome turns and
/// goes with it.
const chatTurnSlop = 8.0;

/// Pure rules for when the chat's chrome (session bar, link strip, plan,
/// bottom region) is hidden. No widgets, no Flutter bindings beyond
/// [foundation].
class ChatChromeRules {
  const ChatChromeRules._();

  /// Whether the chrome is hidden for the given state.
  ///
  /// Overrides ([keyboard], [palette], [pending]) force the chrome to show in
  /// either orientation. Not Flutter's accessible navigation: Android turns
  /// it on for any service that reads the screen (a password manager, the
  /// phone maker's helpers), not only TalkBack, and it kept the chrome on
  /// Jaya's phone (0.1.73 diagnostics: `a11y=1` with TalkBack off). In landscape the chrome is hidden
  /// unless [revealed]. In portrait it follows [away], unless the reader
  /// scrolled it [back].
  static bool hidden({
    required bool landscape,
    required bool revealed,
    required bool away,
    required bool back,
    required bool keyboard,
    required bool palette,
    required bool pending,
  }) {
    if (keyboard || palette || pending) return false;
    if (landscape) return !revealed;
    return away && !back;
  }
}

/// Where the reader is, as of the last scroll that came to rest: away from
/// the latest line or not, and whether a finger scrolling back towards it
/// brought the chrome in ([back]). A scroll under way changes neither until
/// it comes to rest ([settle]); meanwhile [scroll] says how the chrome
/// follows the finger.
class ChatChromePosition {
  ChatChromePosition({this.showSpeed = chatShowSpeed, this.window = chatSpeedWindow, this.showAfter = chatShowAfter});

  /// How fast, in px/s over the last [window], a run back towards the latest
  /// line must go at some point, and how far it must go, before the chrome
  /// comes in with it.
  final double showSpeed;
  final Duration window;
  final double showAfter;

  bool _away = false;
  bool _back = false;

  /// The scroll under way: its recent moves towards the latest line (when,
  /// in microseconds, and how many px), how far its current run back has
  /// gone and whether it has been fast, how far it has slipped back while
  /// bringing the chrome in, and which way it last moved the chrome (true
  /// in, false out, null not at all).
  final _recent = <(int, double)>[];
  double _run = 0;
  bool _fast = false;
  double _slip = 0;
  bool? _cameIn;

  bool get away => _away;

  /// Shown though [away]: the reader scrolled back towards the latest line
  /// fast. Until a scroll away past the jump distance.
  bool get back => _back;

  /// A finger starts a scroll.
  void start() {
    _restartRun();
    _slip = 0;
    _cameIn = null;
  }

  /// The finger (or a fling it started) moved the view [away] px further
  /// from its latest line (less than 0: nearer), to [distance] px from it, in
  /// the frame at [now]. Returns how many px of that the chrome follows: less
  /// than 0 it goes, more than 0 it comes, 0 it stays.
  ///
  /// Going only past the jump distance ([awayFrom]). Coming within it at
  /// once; further up only once the current run back has both been fast
  /// ([showSpeed] over the last [window], at any point in the run) and gone
  /// [showAfter] px, and from then on one to one (only the part past
  /// [showAfter] on the step that gets there). Speed is the px moved back in
  /// the last [window] over the [window]. So a slow read up and down never
  /// brings the chrome however far it goes, nor does a short sharp flick.
  /// Any move away starts the run again.
  double scroll(double away, double distance, double awayFrom, Duration now) {
    if (away > 0) {
      if (distance <= awayFrom) {
        _restartRun();
        return 0;
      }
      if (_cameIn == true) {
        // Bringing it in: a slip back of a few px neither turns it nor
        // moves it; past that, only the part beyond the slop.
        final before = _slip;
        _slip += away;
        if (_slip <= chatTurnSlop) return 0;
        _restartRun();
        _cameIn = false;
        return -(_slip - (before > chatTurnSlop ? before : chatTurnSlop));
      }
      _restartRun();
      _cameIn = false;
      return -away;
    }
    if (away < 0) {
      _slip = 0;
      final at = now.inMicroseconds;
      _recent
        ..add((at, -away))
        ..removeWhere((m) => at - m.$1 >= window.inMicroseconds);
      final before = _run;
      _run -= away;
      _fast = _fast || _speed() >= showSpeed;
      if (distance <= awayFrom || _cameIn == true) {
        _cameIn = true;
        return -away;
      }
      if (!_fast || _run <= showAfter) return 0;
      _cameIn = true;
      return _run - (before > showAfter ? before : showAfter);
    }
    return 0;
  }

  void _restartRun() {
    _recent.clear();
    _run = 0;
    _fast = false;
  }

  /// px/s back towards the latest line over the last [window].
  double _speed() {
    var px = 0.0;
    for (final m in _recent) {
      px += m.$2;
    }
    return px * Duration.microsecondsPerSecond / window.inMicroseconds;
  }

  /// The view came to rest [distance] px from its latest line: away exactly
  /// when the view shows its "Jump to latest" button ([awayFrom]). The
  /// chrome rests the way the scroll last moved it; a scroll that never
  /// moved it (a nudge, or no finger at all) leaves [back] as it was.
  void settle(double distance, double awayFrom) {
    _away = distance > awayFrom;
    final cameIn = _cameIn;
    if (!_away) {
      _back = false;
    } else if (cameIn != null) {
      _back = cameIn;
    }
    start();
  }

  /// The person asked for the chrome back (the draft dot): not away until
  /// the next scroll settles far enough up.
  void reset() {
    _away = false;
    _back = false;
  }

  /// The phone turned: the chrome follows the rules from scratch.
  void forgetBack() => _back = false;
}
