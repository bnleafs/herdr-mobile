/// F25: how a quoted bit of the transcript is cleaned and how comments (a
/// quote and a note on it) go out.
///
/// A quote is the text a selection yields (rendered text, not Markdown
/// source). Each goes out as a Markdown blockquote with its note under it,
/// the way chat apps and email put a quote above the reply.
library;

import 'package:flutter/foundation.dart' show immutable;

import '../../ui/render/markdown/md_parser.dart' show normalizeNewlines;

/// The most one quote sends; past it, it is cut at a word boundary.
const maxQuoteChars = 4000;

/// The most comments one message carries.
const maxQuotes = 10;

/// [raw] cleaned for sending ([cleanQuote]) and cut to [maxQuoteChars] at a
/// word boundary with `…`. Null when nothing is left.
String? normalizeQuote(String raw) {
  final text = cleanQuote(raw);
  if (text == null) return null;
  return text.length <= maxQuoteChars ? text : _cut(text);
}

/// [raw] with newlines made plain, spaces at line ends gone, runs of blank
/// lines folded to one, blank lines at the ends dropped (a first line's
/// indentation is kept: it may be code); null when nothing is left. Not
/// cut: longer than [maxQuoteChars] means [normalizeQuote] will cut it.
String? cleanQuote(String raw) {
  final lines = normalizeNewlines(raw).split('\n').map((l) => l.trimRight()).toList();
  final kept = <String>[];
  for (final line in lines) {
    if (line.isEmpty && (kept.isEmpty || kept.last.isEmpty)) continue;
    kept.add(line);
  }
  while (kept.isNotEmpty && kept.last.isEmpty) {
    kept.removeLast();
  }
  return kept.isEmpty ? null : kept.join('\n');
}

String _cut(String text) {
  var end = maxQuoteChars;
  // A surrogate pair is never split.
  final unit = text.codeUnitAt(end - 1);
  if (unit >= 0xD800 && unit <= 0xDBFF) end--;
  final head = text.substring(0, end);
  final at = head.lastIndexOf(RegExp(r'\s'));
  final cut = at > maxQuoteChars ~/ 2 ? head.substring(0, at) : head;
  return '${cut.trimRight()} …';
}

/// One comment: a bit of the transcript ([quote], cleaned and capped) and
/// what the person says about it ([note], may be empty: a plain quote).
/// [messageKey] is the transcript message it came from, for its mark.
@immutable
class QuoteComment {
  const QuoteComment(this.quote, {this.note = '', this.messageKey});

  final String quote;
  final String note;
  final String? messageKey;

  QuoteComment withNote(String note) => QuoteComment(quote, note: note, messageKey: messageKey);

  @override
  bool operator ==(Object other) =>
      other is QuoteComment && other.quote == quote && other.note == note && other.messageKey == messageKey;

  @override
  int get hashCode => Object.hash(quote, note, messageKey);
}

/// [quote] as a Markdown blockquote: every line `> `, a blank line `>`.
String blockquote(String quote) => quote.split('\n').map((line) => line.isEmpty ? '>' : '> $line').join('\n');

/// The message sent: each comment as its blockquote, a blank line and its
/// note (a comment with no note is its blockquote alone), comments a blank
/// line apart, then the closing [text]. No comments: [text] as it is.
String commentsMessage(List<QuoteComment> comments, String text) {
  if (comments.isEmpty) return text;
  final parts = [
    for (final c in comments)
      c.note.trim().isEmpty ? blockquote(c.quote) : '${blockquote(c.quote)}\n\n${c.note.trim()}',
  ];
  if (text.trim().isNotEmpty) parts.add(text);
  return parts.join('\n\n');
}

/// [text] cut to [chars] for a screen reader, with `…` when cut.
String spokenGlimpse(String text, [int chars = 80]) => text.length <= chars ? text : '${text.substring(0, chars)}…';

/// Whether [quote] was taken from [part] (one block of a message's text):
/// its first words, spaces folded, appear in it. A selection across blocks
/// starts in the first of them.
bool quoteFromPart(String quote, String part) {
  String fold(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
  final head = fold(quote.split('\n').first);
  if (head.isEmpty) return false;
  return fold(part).contains(head.length > 24 ? head.substring(0, 24) : head);
}
