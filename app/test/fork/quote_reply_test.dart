// F25: quote reply as comments. Select text in a chat and tap Quote reply:
// the composer's input becomes a note on that quote (a card above it shows
// the quote; Send becomes Add). Each {quote, note} waits behind one bar above
// the input; Send puts every comment first (its blockquote, then its note),
// then what was typed. Each test name starts with its spec id.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:herdr_mobile/data/acp/acp_models.dart';
import 'package:herdr_mobile/data/acp/prompt_content.dart' show composePrompt;
import 'package:herdr_mobile/data/repositories/agent_session.dart' show AgentLink;
import 'package:herdr_mobile/data/repositories/sent_phrases.dart';
import 'package:herdr_mobile/data/repositories/terminal_prompt.dart';
import 'package:herdr_mobile/fork/quote_reply/quote_format.dart';
import 'package:herdr_mobile/fork/quote_reply/quote_tray.dart';
import 'package:herdr_mobile/ui/core/kit.dart';
import 'package:herdr_mobile/ui/features/agent_session/agent_session_screen.dart';
import 'package:herdr_mobile/ui/render/markdown/md_block_view.dart' show MdBlockView;
import 'package:herdr_mobile/ui/features/agent_session/session_bar.dart';
import 'package:herdr_mobile/ui/features/agent_session/transcript_view.dart';
import 'package:herdr_mobile/ui/features/composer/composer_frame.dart' show ComposerRoundButton;
import 'package:provider/provider.dart';

import '../support/fake_agent_session.dart';
import '../support/memory_sent_phrases_store.dart';
import '../support/turn_fixtures.dart';

Finder rich(String text) => find.textContaining(text, findRichText: true);

Future<void> pumpScreen(
  WidgetTester tester,
  FakeAgentSession session, {
  Size size = const Size(412, 892),
  SentPhrases? phrases,
}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  addTearDown(tester.view.resetViewInsets);
  final screen = AgentSessionScreen(key: ObjectKey(session), session: session);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: phrases == null ? screen : ChangeNotifierProvider.value(value: phrases, child: screen),
    ),
  );
  await tester.pump(const Duration(milliseconds: 100));
}

Future<void> longPressOn(WidgetTester tester, String text, {Finder? target}) async {
  final at = tester.getTopLeft(target ?? rich(text).first) + const Offset(12, 10);
  await tester.longPressAt(at);
  await tester.pump(const Duration(milliseconds: 400));
}

/// The toolbar's items as labels, the built-in ones by their type (`copy`).
List<String> toolbarLabels(WidgetTester tester) {
  final bar = find.byType(AdaptiveTextSelectionToolbar);
  if (bar.evaluate().isEmpty) return const [];
  return [for (final i in tester.widget<AdaptiveTextSelectionToolbar>(bar).buttonItems!) i.label ?? i.type.name];
}

Future<void> tapToolbar(WidgetTester tester, String label) async {
  if (find.text(label).hitTestable().evaluate().isEmpty) {
    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.text(label));
  await tester.pump();
}

Finder get field => find.byType(TextField, skipOffstage: false);
FocusNode fieldFocus(WidgetTester tester) => tester.widget<TextField>(field).focusNode!;
String fieldText(WidgetTester tester) => tester.widget<TextField>(field).controller!.text;
Finder get sendButton => find.byKey(const ValueKey('send'));
Finder get addButton => find.byKey(const ValueKey('quoteAdd'));

/// Long-presses [word] and taps Quote reply: the word is the active quote.
Future<void> quoteWord(WidgetTester tester, String word, {Finder? target}) async {
  await longPressOn(tester, word, target: target);
  await tapToolbar(tester, 'Quote reply');
  await tester.pump(const Duration(milliseconds: 300));
}

/// Writes [note] for the active quote and taps Add.
Future<void> addNote(WidgetTester tester, String note) async {
  await tester.enterText(field, note);
  await tester.pump();
  await tester.tap(addButton);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> comment(WidgetTester tester, String word, String note) async {
  await quoteWord(tester, word);
  await addNote(tester, note);
}

Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(field, text);
  await tester.pump();
  await tester.tap(sendButton);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> waitToastsOut(WidgetTester tester) async {
  for (var i = 0; i < 40 && find.byKey(toastKey).evaluate().isNotEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

String sentText(FakeAgentSession session) {
  final blocks = session.sentBlocks.last;
  expect(blocks, hasLength(1), reason: 'comments and text go as one text block');
  return (blocks.single as TextBlock).text;
}

FakeAgentSession twoMessages() =>
    FakeAgentSession(state: stateWith(items: [userMsg('u1', 'Alpha one'), agentMsg('a2', 'Beta two')]));

void main() {
  group('format', () {
    test('Q01: two comments and closing text: blockquote, blank line, note; comments a blank line apart', () {
      final msg = commentsMessage(const [
        QuoteComment('first bit', note: 'why this?'),
        QuoteComment('line one\nline two', note: 'and this'),
      ], 'thanks');
      expect(msg, '> first bit\n\nwhy this?\n\n> line one\n> line two\n\nand this\n\nthanks');
      expect(commentsMessage(const [], 'hello'), 'hello', reason: 'no comments: the text as it is');
    });

    test('Q02: a comment with no note is its blockquote alone; no closing text, no trailing blank', () {
      final q = normalizeQuote('\r\n\r\nfirst  \r\nsecond\r\n\r\n\r\nthird\r\n')!;
      expect(q, 'first\nsecond\n\nthird', reason: 'CRLF to LF, blank runs fold, ends trimmed');
      expect(commentsMessage([QuoteComment(q)], ''), '> first\n> second\n>\n> third');
      expect(commentsMessage(const [QuoteComment('a'), QuoteComment('b', note: 'n')], ''), '> a\n\n> b\n\nn');
    });

    test('Q03: a quote over 4000 chars is cut at a word boundary with "…"; one under the cap keeps indentation', () {
      final cut = normalizeQuote(List.filled(1000, 'word').join(' '))!;
      expect(cut.length, lessThanOrEqualTo(maxQuoteChars + 2));
      expect(cut, endsWith('word …'));
      const code = '    if (x) {\n        y();\n    }';
      expect(normalizeQuote(code), code);
      expect(blockquote(code), '>     if (x) {\n>         y();\n>     }');
    });

    test('Q04: the model: blank refused, a duplicate opens that comment, 10 at most, draft put aside and back', () {
      final input = TextEditingController(text: 'my draft');
      final focus = FocusNode();
      final c = QuoteComments(input: input, focus: focus);
      expect(c.begin('  \n '), QuoteAdd.blank);
      expect(input.text, 'my draft', reason: 'a blank selection leaves the draft alone');
      expect(c.begin('one', messageKey: 'a'), QuoteAdd.added);
      expect(input.text, isEmpty, reason: 'the input is the note now');
      expect(c.draftText, 'my draft');
      input.text = 'n1';
      c.add();
      expect(input.text, 'my draft');
      expect(c.items, [const QuoteComment('one', note: 'n1', messageKey: 'a')]);
      expect(c.begin('one  '), QuoteAdd.duplicate);
      expect(input.text, 'n1', reason: 'the comment is open again with its note');
      c.cancel();
      for (var i = 2; i <= 10; i++) {
        c.begin('q$i');
        c.add();
      }
      expect(c.length, 10);
      expect(c.begin('eleven'), QuoteAdd.full);
      expect(input.text, 'my draft');
      final taken = c.take();
      expect(c.isEmpty, isTrue);
      c.restore(taken);
      expect(c.length, 10);
      expect(c.countFor('a'), 1);
      focus.dispose();
    });

    test('Q05: a terminal agent gets the comments as one line with newlines inside and nothing pasted', () {
      final prompt = terminalPrompt(composePrompt(commentsMessage(const [QuoteComment('a\nb', note: 'n')], 'hi')))!;
      expect(prompt.pastes, isEmpty);
      expect(prompt.line, '> a\n> b\n\nn\n\nhi');
    });
  });

  group('screen', () {
    testWidgets('Q06: the first three toolbar items are exactly Quote reply, Copy, Copy message', (tester) async {
      await pumpScreen(tester, twoMessages());
      await longPressOn(tester, 'Beta');
      expect(toolbarLabels(tester).take(3), ['Quote reply', 'copy', 'Copy message']);
      await tester.tapAt(tester.getTopLeft(rich('Alpha')) + const Offset(12, 10));
      await tester.pump(const Duration(milliseconds: 400));
      await longPressOn(tester, 'Alpha');
      expect(toolbarLabels(tester).take(3), ['Quote reply', 'copy', 'Copy message']);
    });

    testWidgets(
      'Q07: Quote reply opens the card and focuses the input; Add stores the pair, drops focus, nothing moves',
      (tester) async {
        await pumpScreen(tester, twoMessages());
        final before = tester.getTopLeft(rich('Alpha'));
        await quoteWord(tester, 'Beta');
        expect(find.byKey(const Key('quoteActiveCard')), findsOneWidget);
        expect(
          find.descendant(of: find.byKey(const Key('quoteActiveCard')), matching: find.text('Beta')),
          findsOneWidget,
        );
        expect(fieldFocus(tester).hasFocus, isTrue, reason: 'the note is typed in the composer');
        expect(find.text('Your note on this…'), findsOneWidget);
        expect(addButton, findsOneWidget, reason: 'Send is Add while a quote is active');
        expect(sendButton, findsNothing);
        await addNote(tester, 'why so?');
        expect(find.byKey(const Key('quoteActiveCard')), findsNothing);
        expect(find.text('1 comment'), findsOneWidget);
        expect(fieldFocus(tester).hasFocus, isFalse, reason: 'back to reading');
        expect(fieldText(tester), isEmpty);
        expect(tester.getTopLeft(rich('Alpha')), before, reason: 'the transcript did not move');
      },
    );

    testWidgets('Q08: a typed draft is put aside for the note and comes back on Add and on cancel', (tester) async {
      await pumpScreen(tester, twoMessages());
      await tester.enterText(field, 'half a thought');
      await tester.pump();
      await quoteWord(tester, 'Beta');
      expect(fieldText(tester), isEmpty);
      await addNote(tester, 'note one');
      expect(fieldText(tester), 'half a thought');
      await quoteWord(tester, 'Alpha');
      await tester.enterText(field, 'dropped note');
      await tester.tap(find.byKey(const Key('quoteCancel')));
      await tester.pump();
      expect(fieldText(tester), 'half a thought', reason: 'cancel brings the draft back');
      expect(find.text('1 comment'), findsOneWidget, reason: 'the cancelled quote was not kept');
    });

    testWidgets('Q09: the bar opens the comments; a tap edits one in the composer, × removes one', (tester) async {
      await pumpScreen(tester, twoMessages());
      await comment(tester, 'Beta', 'first note');
      await comment(tester, 'Alpha', '');
      await tester.tap(find.byKey(const Key('commentsBar')));
      await tester.pumpAndSettle();
      expect(find.text('2 comments'), findsWidgets);
      expect(find.text('first note'), findsOneWidget);
      expect(find.text('Quote only'), findsOneWidget);
      await tester.tap(find.text('first note'));
      await tester.pumpAndSettle();
      expect(fieldText(tester), 'first note', reason: 'its note is in the input again');
      expect(
        find.descendant(of: find.byKey(const Key('quoteActiveCard')), matching: find.text('Beta')),
        findsOneWidget,
      );
      await addNote(tester, 'better note');
      await tester.tap(find.byKey(const Key('commentsBar')));
      await tester.pumpAndSettle();
      expect(find.text('better note'), findsOneWidget);
      await tester.tap(find.byKey(const Key('commentRemove1')));
      await tester.pumpAndSettle();
      expect(find.text('Quote only'), findsNothing);
      expect(find.text('1 comment'), findsWidgets);
    });

    testWidgets('Q10: Send with two comments and closing text sends one block in order; only the text is learned', (
      tester,
    ) async {
      final store = MemorySentPhrasesStore();
      final phrases = SentPhrases(store);
      await phrases.load();
      final session = twoMessages();
      await pumpScreen(tester, session, phrases: phrases);
      await comment(tester, 'Beta', 'why?');
      await comment(tester, 'Alpha', '');
      await typeAndSend(tester, 'thanks a lot');
      expect(sentText(session), '> Beta\n\nwhy?\n\n> Alpha\n\nthanks a lot');
      expect(find.byKey(const Key('commentsBar')), findsNothing);
      expect(fieldText(tester), isEmpty);
      await tester.pump(const Duration(milliseconds: 50));
      expect(store.saved.entries.map((e) => e.text), ['thanks a lot']);
      await waitToastsOut(tester);
    });

    testWidgets('Q11: with comments and an empty input, Send is ready and sends the comments alone', (tester) async {
      final session = twoMessages();
      await pumpScreen(tester, session);
      expect(tester.widget<ComposerRoundButton>(sendButton).ready, isFalse);
      await comment(tester, 'Beta', '');
      expect(tester.widget<ComposerRoundButton>(sendButton).ready, isTrue);
      await tester.tap(sendButton);
      await tester.pump();
      expect(sentText(session), '> Beta');
    });

    testWidgets('Q12: the eleventh quote is refused with a toast; the draft stays', (tester) async {
      final words = [for (var i = 0; i < 11; i++) 'word$i'];
      final session = FakeAgentSession(
        state: stateWith(items: [userMsg('u', 'Question'), agentMsg('a', words.join(' '))]),
      );
      await pumpScreen(tester, session);
      await tester.enterText(field, 'my draft');
      final comments = QuoteScope.find(tester.element(find.byType(TranscriptView)))!;
      for (var i = 0; i < 10; i++) {
        comments
          ..begin('quote $i')
          ..add();
      }
      await tester.pump();
      expect(find.text('10 comments'), findsOneWidget);
      await longPressOn(tester, 'word0');
      await tapToolbar(tester, 'Quote reply');
      await tester.pump();
      expect(find.text('Up to 10 comments. Send or remove one first.'), findsOneWidget);
      expect(find.byKey(const Key('quoteActiveCard')), findsNothing);
      expect(fieldText(tester), 'my draft');
      await waitToastsOut(tester);
    });

    testWidgets('Q13: closing text starting with "/" goes alone; the comments wait and a toast says so', (
      tester,
    ) async {
      const commands = [AcpCommand(name: 'clear', description: 'Start over')];
      final items = [userMsg('u1', 'Alpha one'), agentMsg('a2', 'Beta two')];
      final session = FakeAgentSession(
        state: stateWith(items: items, commands: commands),
      );
      await pumpScreen(tester, session);
      await comment(tester, 'Beta', 'n');
      await typeAndSend(tester, '/clear');
      expect(sentText(session), '/clear');
      expect(find.text('1 comment'), findsOneWidget);
      expect(find.text('Sent without your comments; they’re still waiting'), findsOneWidget);
      await waitToastsOut(tester);
    });

    testWidgets('Q14: a failed send puts the text and the comments back', (tester) async {
      final session = twoMessages();
      await pumpScreen(tester, session);
      await comment(tester, 'Beta', 'n1');
      await comment(tester, 'Alpha', 'n2');
      session.refuseSends = 'Not connected';
      await typeAndSend(tester, 'hello');
      await tester.pump(const Duration(milliseconds: 50));
      expect(fieldText(tester), 'hello');
      expect(find.text('2 comments'), findsOneWidget);
      await tester.tap(find.byKey(const Key('commentsBar')));
      await tester.pumpAndSettle();
      expect(find.text('n1'), findsOneWidget);
      expect(find.text('n2'), findsOneWidget);
      await waitToastsOut(tester);
    });

    testWidgets('Q15: full screen: Quote reply focuses the input, the keyboard brings the chrome; Add hides it again', (
      tester,
    ) async {
      final session = FakeAgentSession(
        state: stateWith(
          items: [
            for (var i = 0; i < 150; i++) ...[userMsg('u$i', 'question $i'), agentMsg('a$i', 'message number $i')],
          ],
        ),
      );
      await pumpScreen(tester, session);
      await tester.pumpAndSettle();
      final screen = tester
          .state<ScrollableState>(
            find.descendant(of: find.byType(TranscriptView), matching: find.byType(Scrollable)).first,
          )
          .position
          .viewportDimension;
      await tester.drag(find.byType(TranscriptView), Offset(0, screen * 2));
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing, reason: 'reading history: hidden');
      final row = find.textContaining('message number', findRichText: true).hitTestable().at(2);
      final label = (tester.widget<RichText>(row).text.toPlainText());
      final target = find.text(label, findRichText: true);
      final before = tester.getTopLeft(target);
      await quoteWord(tester, '', target: target);
      expect(fieldFocus(tester).hasFocus, isTrue, reason: 'Quote reply focuses the input');
      tester.view.viewInsets = const FakeViewPadding(bottom: 600); // the keyboard comes up
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsOneWidget, reason: 'the keyboard brings the chrome');
      expect(find.byKey(const Key('quoteActiveCard')), findsOneWidget);
      await addNote(tester, 'why?');
      expect(fieldFocus(tester).hasFocus, isFalse);
      tester.view.resetViewInsets(); // the keyboard goes
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing, reason: 'still away: hidden again');
      expect(tester.getTopLeft(target), before, reason: 'the reader is where they were');
      expect(find.byKey(const Key('chatDraftDot')), findsOneWidget);
      expect(find.bySemanticsLabel('Unsent message with 1 comment: show the composer'), findsOneWidget);
    });

    testWidgets('Q16: the compact layout (landscape, keyboard up): the card is one line, the bar a count', (
      tester,
    ) async {
      await pumpScreen(tester, twoMessages(), size: const Size(892, 412));
      // Landscape starts hidden: Quote reply focuses the input, the keyboard
      // comes up and brings the chrome in the compact layout.
      await quoteWord(tester, 'Beta');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      final card = find.descendant(of: find.byKey(const Key('quoteActiveCard')), matching: find.byType(Text));
      expect(tester.widget<Text>(card.first).maxLines, 1);
      await addNote(tester, 'n');
      expect(find.text('1 comment'), findsNothing);
      expect(find.descendant(of: find.byKey(const Key('commentsBar')), matching: find.text('1')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await waitToastsOut(tester);
    });

    testWidgets('Q17: a message with comments shows its mark; a tap opens the comments', (tester) async {
      await pumpScreen(tester, twoMessages());
      expect(find.byKey(const Key('quoteMark:a2')), findsNothing);
      await comment(tester, 'Beta', 'n1');
      expect(find.byKey(const Key('quoteMark:a2')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('quoteMark:a2')), matching: find.text('1')), findsOneWidget);
      expect(find.byKey(const Key('quoteMark:u1')), findsNothing);
      await tester.tap(find.byKey(const Key('quoteMark:a2')));
      await tester.pumpAndSettle();
      expect(find.text('n1'), findsOneWidget);
    });

    testWidgets('Q18: no Quote reply without a composer or on an ended session; one on a tool panel', (tester) async {
      tester.view.physicalSize = const Size(412, 892) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final bare = FakeAgentSession(state: stateWith(items: [agentMsg('a', 'Some answer text')]));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: TranscriptView(session: bare)),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await longPressOn(tester, 'Some');
      expect(toolbarLabels(tester), isNot(contains('Quote reply')));

      final ended = FakeAgentSession(
        state: stateWith(items: [agentMsg('a', 'Some answer text')]),
        link: AgentLink.ended,
      );
      await pumpScreen(tester, ended);
      await longPressOn(tester, 'Some');
      expect(toolbarLabels(tester), isNot(contains('Quote reply')));
      expect(toolbarLabels(tester), contains('Copy message'));

      final tools = FakeAgentSession(
        state: stateWith(
          items: [
            userAt('u', 'Run it', 0),
            runAt('c', 'flutter test', 2, exitCode: 1, output: 'FAILED: something broke\n'),
            agentAt('a', 'ok', 3),
          ],
        ),
      );
      await pumpScreen(tester, tools);
      await tester.tap(find.text('flutter test'));
      await tester.pumpAndSettle();
      await longPressOn(tester, '', target: find.text('FAILED: something broke'));
      expect(toolbarLabels(tester), contains('Quote reply'));
    });

    testWidgets('Q19: the toolbar on the latest answer offers Retry response', (tester) async {
      await pumpScreen(tester, twoMessages());
      await longPressOn(tester, 'Beta');
      expect(toolbarLabels(tester), contains('Retry response'));
    });
    testWidgets('Q20: the mark layer keeps a block as wide as its row, a short line included', (tester) async {
      await pumpScreen(tester, twoMessages());
      final block = find.ancestor(of: rich('Beta two'), matching: find.byType(MdBlockView));
      expect(tester.getSize(block.first).width, greaterThan(300));
    });

    testWidgets('Q21: while a note is written on a running turn, Stop stays beside Add', (tester) async {
      final items = [userMsg('u1', 'Alpha one'), agentMsg('a2', 'Beta two')];
      final session = FakeAgentSession(state: stateWith(items: items, turnActive: true));
      await pumpScreen(tester, session);
      await quoteWord(tester, 'Beta');
      expect(addButton, findsOneWidget);
      expect(find.byKey(const ValueKey('stop')), findsOneWidget);
    });

    testWidgets('Q22: a send that fails while a note is written comes back apart from the note', (tester) async {
      final session = twoMessages();
      await pumpScreen(tester, session);
      final hold = Completer<void>();
      session
        ..holdSends = hold
        ..refuseSends = 'Not connected';
      await typeAndSend(tester, 'hello');
      await quoteWord(tester, 'Beta');
      await tester.enterText(field, 'my note');
      hold.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(fieldText(tester), 'hello', reason: 'the failed text is back in the field');
      expect(find.byKey(const Key('quoteActiveCard')), findsNothing);
      await tester.tap(find.byKey(const Key('commentsBar')));
      await tester.pumpAndSettle();
      expect(find.text('my note'), findsOneWidget, reason: 'the note was kept as its comment');
      await waitToastsOut(tester);
    });
  });

  testWidgets('Q23: Quote reply in full screen (landscape) shows the chrome for the note; Add puts it away again', (
    tester,
  ) async {
    final session = FakeAgentSession(
      state: stateWith(items: [userMsg('u1', 'Alpha one'), agentMsg('a2', 'Beta two and more words')]),
    );
    await pumpScreen(tester, session, size: const Size(892, 412));
    await tester.pumpAndSettle();
    expect(find.byType(SessionBar), findsNothing, reason: 'landscape opens full screen');
    await quoteWord(tester, 'Beta');
    await tester.pumpAndSettle();
    expect(find.byType(SessionBar), findsOneWidget, reason: 'a note being written keeps the chrome');
    expect(fieldFocus(tester).hasFocus, isTrue);
    await addNote(tester, 'why this');
    await tester.pumpAndSettle();
    expect(find.byType(SessionBar), findsNothing, reason: 'back to full screen');
  });
}
