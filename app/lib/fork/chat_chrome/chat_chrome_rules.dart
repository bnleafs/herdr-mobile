/// Pure rules for when the chat's chrome (session bar, link strip, plan,
/// bottom region) is hidden. No widgets, no Flutter bindings beyond
/// [foundation].
class ChatChromeRules {
  const ChatChromeRules._();

  /// Whether the chrome is hidden for the given state.
  ///
  /// Overrides ([keyboard], [palette], [pending], [accessible]) force the
  /// chrome to show in either orientation. In landscape the chrome is hidden
  /// unless [revealed]. In portrait it follows [away].
  static bool hidden({
    required bool landscape,
    required bool revealed,
    required bool away,
    required bool keyboard,
    required bool palette,
    required bool pending,
    required bool accessible,
  }) {
    if (keyboard || palette || pending || accessible) return false;
    if (landscape) return !revealed;
    return away;
  }
}

/// Small state holder carrying the portrait hysteresis: away turns on only
/// when [settle] sees `extentAfter > viewport`, and turns off only when it
/// sees `extentAfter <= 120`. Values in between keep the current state.
class ChatChromePosition {
  bool _away = false;

  bool get away => _away;

  void settle(double extentAfter, double viewport) {
    if (extentAfter > viewport) {
      _away = true;
    } else if (extentAfter <= 120) {
      _away = false;
    }
    // In between: keep the current value (hysteresis).
  }

  /// The person asked for the chrome back (the draft dot): not away until
  /// the next scroll settles far enough up.
  void reset() => _away = false;
}
