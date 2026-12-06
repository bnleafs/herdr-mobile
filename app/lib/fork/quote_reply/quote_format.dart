/// F25: how a quoted bit of the transcript is cleaned and how quotes go out.
///
/// A quote is the text a selection yields (rendered text, not Markdown
/// source). It goes out ahead of the person's words as a Markdown blockquote,
/// the way chat apps and email put a quote above the reply.
library;

import '../../ui/render/markdown/md_parser.dart' show normalizeNewlines;

/// The most one quote sends; past it, it is cut at a word boundary.
const maxQuoteChars = 4000;

/// The most quotes one message carries (the same as attachments).
const maxQuotes = 5;

/// What a chip shows of a quote: its first line, this many characters.
const quoteGlimpseChars = 40;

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

/// The message sent: each quote as a blockquote (every line `> `, a blank
/// line `>`), a blank line between quotes, then [text]. No quotes: [text]
/// as it is; no text: the quotes alone.
String quotedMessage(List<String> quotes, String text) {
  if (quotes.isEmpty) return text;
  final blocks = [for (final q in quotes) q.split('\n').map((line) => line.isEmpty ? '>' : '> $line').join('\n')]
      .join('\n\n');
  return text.trim().isEmpty ? blocks : '$blocks\n\n$text';
}

/// What a chip shows of [quote]: its first line, cut to [quoteGlimpseChars].
String quoteGlimpse(String quote) {
  final first = quote.split('\n').first.trim();
  if (first.length <= quoteGlimpseChars) return quote.contains('\n') ? '$first …' : first;
  return '${first.substring(0, quoteGlimpseChars).trimRight()}…';
}
