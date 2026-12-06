import 'package:flutter/widgets.dart';

import 'quote_format.dart';

/// What [QuoteComments.begin] did with a selection.
enum QuoteAdd {
  /// The quote is the active one: its note is being written.
  added,

  /// Added, but longer than [maxQuoteChars]: what is sent was cut.
  cut,

  /// The same text is already a comment: that comment is open to edit.
  duplicate,

  /// Nothing but whitespace.
  blank,

  /// [maxQuotes] comments are already waiting.
  full,
}

/// The quote whose note is being written in the composer's input.
@immutable
class ActiveQuote {
  const ActiveQuote(this.quote, {this.messageKey, this.editing});

  final String quote;
  final String? messageKey;

  /// The comment being edited (its index), or null for a new one.
  final int? editing;
}

/// F25: the comments waiting to go out with the next message (each a quote
/// and a note), and the one being written now.
///
/// While a quote is active the composer's own input is its note field (so
/// dictation, the keyboard and the compact layout keep working): what was
/// typed before is put aside ([draftText]) and comes back on [add] or
/// [cancel]. Lives with the chat screen.
class QuoteComments extends ChangeNotifier {
  QuoteComments({required this.input, required this.focus});

  final TextEditingController input;
  final FocusNode focus;

  final _items = <QuoteComment>[];
  ActiveQuote? _active;
  TextEditingValue? _stash;

  List<QuoteComment> get items => List.unmodifiable(_items);
  bool get isEmpty => _items.isEmpty;
  bool get isNotEmpty => _items.isNotEmpty;
  int get length => _items.length;

  ActiveQuote? get active => _active;
  bool get quoting => _active != null;

  /// Something waits: comments, or a quote being noted.
  bool get hasPending => _items.isNotEmpty || _active != null;

  /// The person's draft: what was put aside while a note is written, else
  /// the input itself.
  String get draftText => _stash?.text ?? input.text;

  /// Comments taken from the message with [key].
  int countFor(String key) => _items.where((c) => c.messageKey == key).length;

  /// Makes [raw] the active quote: the input empties for its note and takes
  /// focus. A quote already noted opens that comment instead; a quote being
  /// noted is kept as it stands first.
  QuoteAdd begin(String raw, {String? messageKey}) {
    final cleaned = cleanQuote(raw);
    if (cleaned == null) return QuoteAdd.blank;
    final quote = normalizeQuote(raw)!;
    final existing = _items.indexWhere((c) => c.quote == quote);
    if (existing >= 0) {
      edit(existing);
      return QuoteAdd.duplicate;
    }
    if (_active case final a? when a.quote == quote) return QuoteAdd.duplicate;
    final wasNoting = _active != null;
    if (wasNoting) _commitActive();
    if (_items.length >= maxQuotes) {
      if (wasNoting) {
        _restoreStash();
        focus.unfocus();
        notifyListeners();
      }
      return QuoteAdd.full;
    }
    _open(ActiveQuote(quote, messageKey: messageKey), note: '');
    return cleaned.length > maxQuoteChars ? QuoteAdd.cut : QuoteAdd.added;
  }

  /// Opens comment [index] in the composer, its note in the input.
  void edit(int index) {
    if (index < 0 || index >= _items.length) return;
    if (_active?.editing == index) return focus.requestFocus();
    if (_active != null) _commitActive();
    final c = _items[index];
    _open(
      ActiveQuote(c.quote, messageKey: c.messageKey, editing: index),
      note: c.note,
    );
  }

  /// Keeps the active quote with what the input says as its note (empty: a
  /// plain quote); the draft comes back and the keyboard goes.
  void add() {
    if (_active == null) return;
    _commitActive();
    _restoreStash();
    focus.unfocus();
    notifyListeners();
  }

  /// Drops the active quote (an edited comment stays as it was); the draft
  /// comes back and the keyboard goes.
  void cancel() {
    if (_active == null) return;
    _active = null;
    _restoreStash();
    focus.unfocus();
    notifyListeners();
  }

  void removeAt(int index) {
    if (index < 0 || index >= _items.length) return;
    _items.removeAt(index);
    final a = _active;
    if (a?.editing case final editing?) {
      if (editing == index) {
        _active = null;
        _restoreStash();
      } else if (editing > index) {
        _active = ActiveQuote(a!.quote, messageKey: a.messageKey, editing: editing - 1);
      }
    }
    notifyListeners();
  }

  void clear() {
    if (_items.isEmpty) return;
    _items.clear();
    if (_active?.editing != null) {
      _active = null;
      _restoreStash();
    }
    notifyListeners();
  }

  /// The comments for a send; none wait afterwards.
  List<QuoteComment> take() {
    final taken = List<QuoteComment>.of(_items);
    if (taken.isEmpty) return taken;
    _items.clear();
    notifyListeners();
    return taken;
  }

  /// Puts back [taken] (the comments of a send that failed) ahead of what
  /// was added since, up to [maxQuotes].
  void restore(List<QuoteComment> taken) {
    if (taken.isEmpty) return;
    _items.insertAll(0, [
      for (final c in taken)
        if (!_items.contains(c)) c,
    ]);
    if (_items.length > maxQuotes) _items.removeRange(maxQuotes, _items.length);
    notifyListeners();
  }

  void _open(ActiveQuote quote, {required String note}) {
    _stash ??= input.value;
    _active = quote;
    input.value = TextEditingValue(
      text: note,
      selection: TextSelection.collapsed(offset: note.length),
    );
    notifyListeners();
    focus.requestFocus();
  }

  void _commitActive() {
    final a = _active!;
    final note = input.text.trim();
    if (a.editing case final i?) {
      _items[i] = _items[i].withNote(note);
    } else {
      _items.add(QuoteComment(a.quote, note: note, messageKey: a.messageKey));
    }
    _active = null;
  }

  void _restoreStash() {
    final back = _stash ?? TextEditingValue.empty;
    _stash = null;
    input.value = back;
  }
}

/// F25: hands the chat screen's [QuoteComments] to the transcript (its
/// toolbar and its marks). No scope (a subagent's transcript, no
/// composer): no Quote reply.
class QuoteScope extends InheritedWidget {
  const QuoteScope({super.key, required this.comments, required super.child});

  final QuoteComments comments;

  /// The comments above [context], without depending on them.
  static QuoteComments? find(BuildContext context) => context.getInheritedWidgetOfExactType<QuoteScope>()?.comments;

  @override
  bool updateShouldNotify(QuoteScope oldWidget) => comments != oldWidget.comments;
}
