import 'package:flutter/widgets.dart';

import 'quote_format.dart';

/// What [QuoteTray.add] did with a selection.
enum QuoteAdd {
  added,

  /// Added, but longer than [maxQuoteChars]: what is sent was cut.
  cut,

  /// The same text is already waiting.
  duplicate,

  /// Nothing but whitespace.
  blank,

  /// [maxQuotes] are already waiting.
  full,
}

/// F25: the quotes waiting to go out ahead of the next message, in the order
/// they were quoted. Lives with the chat screen (like its attachments).
class QuoteTray extends ChangeNotifier {
  final _items = <String>[];

  /// The quotes as they will be sent (cleaned and capped).
  List<String> get items => List.unmodifiable(_items);
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;
  int get length => _items.length;

  QuoteAdd add(String raw) {
    final cleaned = cleanQuote(raw);
    if (cleaned == null) return QuoteAdd.blank;
    final quote = normalizeQuote(raw)!;
    if (_items.contains(quote)) return QuoteAdd.duplicate;
    if (_items.length >= maxQuotes) return QuoteAdd.full;
    _items.add(quote);
    notifyListeners();
    return cleaned.length > maxQuoteChars ? QuoteAdd.cut : QuoteAdd.added;
  }

  void removeAt(int index) {
    if (index < 0 || index >= _items.length) return;
    _items.removeAt(index);
    notifyListeners();
  }

  /// The quotes for a send; the tray is empty afterwards.
  List<String> take() {
    final taken = List<String>.of(_items);
    if (taken.isEmpty) return taken;
    _items.clear();
    notifyListeners();
    return taken;
  }

  /// Puts back [taken] (the quotes of a send that failed) ahead of what was
  /// quoted since; a quote already waiting is not doubled, and what no longer
  /// fits ([maxQuotes]) is let go.
  void restore(List<String> taken) {
    if (taken.isEmpty) return;
    final back = [
      for (final q in taken)
        if (!_items.contains(q)) q,
    ];
    _items.insertAll(0, back);
    if (_items.length > maxQuotes) _items.removeRange(maxQuotes, _items.length);
    notifyListeners();
  }
}

/// F25: hands the chat screen's [QuoteTray] to the transcript's selection
/// toolbar. No scope (a subagent's transcript, no composer): no Quote reply.
class QuoteScope extends InheritedWidget {
  const QuoteScope({super.key, required this.tray, required super.child});

  final QuoteTray tray;

  /// The tray above [context], without depending on it (the toolbar asks
  /// once, while it is built).
  static QuoteTray? find(BuildContext context) => context.getInheritedWidgetOfExactType<QuoteScope>()?.tray;

  @override
  bool updateShouldNotify(QuoteScope oldWidget) => tray != oldWidget.tray;
}
