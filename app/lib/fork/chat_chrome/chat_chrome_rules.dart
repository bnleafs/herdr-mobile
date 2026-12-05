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
  /// unless [revealed]. In portrait it follows [away].
  static bool hidden({
    required bool landscape,
    required bool revealed,
    required bool away,
    required bool keyboard,
    required bool palette,
    required bool pending,
  }) {
    if (keyboard || palette || pending) return false;
    if (landscape) return !revealed;
    return away;
  }
}

/// Whether the reader is away from the latest line, as of the last scroll
/// that came to rest.
class ChatChromePosition {
  bool _away = false;

  bool get away => _away;

  /// The view came to rest [distance] px from its latest line: away exactly
  /// when the view shows its "Jump to latest" button ([awayFrom]).
  void settle(double distance, double awayFrom) => _away = distance > awayFrom;

  /// The person asked for the chrome back (the draft dot): not away until
  /// the next scroll settles far enough up.
  void reset() => _away = false;
}
