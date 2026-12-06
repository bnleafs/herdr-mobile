/// How far a finger must scroll the chat back towards its latest line, in
/// one unbroken run, before the hidden chrome starts coming in with it.
const chatShowAfter = 64.0;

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
  ChatChromePosition({this.showAfter = chatShowAfter});

  /// The dead zone: how far one unbroken run back towards the latest line
  /// goes before the chrome comes in with it.
  final double showAfter;

  bool _away = false;
  bool _back = false;

  /// The scroll under way: how far its current run back towards the latest
  /// line has gone, and which way it last moved the chrome (true in, false
  /// out, null not at all).
  double _towards = 0;
  double _slip = 0;
  bool? _cameIn;

  bool get away => _away;

  /// Shown though [away]: the reader scrolled back towards the latest line
  /// past the dead zone. Until a scroll away past the jump distance.
  bool get back => _back;

  /// A finger starts a scroll.
  void start() {
    _towards = 0;
    _slip = 0;
    _cameIn = null;
  }

  /// The finger moved the view [away] px further from its latest line (less
  /// than 0: nearer), to [distance] px from it. Returns how many px of that
  /// the chrome follows: less than 0 it goes, more than 0 it comes, 0 it
  /// stays. Going only past the jump distance ([awayFrom]); coming within it,
  /// or anywhere once one unbroken run back has passed [showAfter]. Any move
  /// away starts that run again, so a wobble never brings the chrome.
  double scroll(double away, double distance, double awayFrom) {
    if (away > 0) {
      _towards = 0;
      if (distance <= awayFrom) return 0;
      if (_cameIn == true) {
        // Bringing it in: a slip back of a few px neither turns it nor
        // moves it; past that, only the part beyond the slop.
        final before = _slip;
        _slip += away;
        if (_slip <= chatTurnSlop) return 0;
        _cameIn = false;
        return -(_slip - (before > chatTurnSlop ? before : chatTurnSlop));
      }
      _cameIn = false;
      return -away;
    }
    if (away < 0) {
      _slip = 0;
      final before = _towards;
      _towards -= away;
      if (distance <= awayFrom) {
        _cameIn = true;
        return -away;
      }
      if (_towards <= showAfter) return 0;
      _cameIn = true;
      // Only the part past the dead zone: a fling's first step can cross it.
      return _towards - (before > showAfter ? before : showAfter);
    }
    return 0;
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
