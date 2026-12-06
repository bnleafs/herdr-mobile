// F25: quote reply. Select text in a chat, tap Quote reply, and the bit waits
// as a chip above the composer; Send puts every quote first as a Markdown
// blockquote, then what was typed. Each test name starts with its spec id.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:herdr_mobile/ui/features/composer/composer_frame.dart' show ComposerRoundButton;
import 'package:herdr_mobile/ui/features/agent_session/session_bar.dart';
import 'package:herdr_mobile/ui/features/agent_session/transcript_view.dart';
import 'package:provider/provider.dart';

import '../support/fake_agent_session.dart';
import '../support/memory_sent_phrases_store.dart';
import '../support/turn_fixtures.dart';

Finder rich(String text) => find.textContaining(text, findRichText: true);

String? clipboard;

void mockClipboard(WidgetTester tester) {
  clipboard = null;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') clipboard = (call.arguments as Map)['text'] as String?;
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
}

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
  final at = tester.getTopLeft(target ?? rich(text)) + const Offset(12, 10);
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

/// Long-presses [word] and quotes the word the press selected.
Future<void> quoteWord(WidgetTester tester, String word) async {
  await longPressOn(tester, word);
  await tapToolbar(tester, 'Quote reply');
  await tester.pump(const Duration(milliseconds: 300));
}

Finder get sendButton => find.byKey(const ValueKey('send'));

Future<void> typeAndSend(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump();
  await tester.tap(sendButton);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

String sentText(FakeAgentSession session) {
  final blocks = session.sentBlocks.last;
  expect(blocks, hasLength(1), reason: 'quotes and text go as one text block');
  return (blocks.single as TextBlock).text;
}

void main() {
  group('format', () {
    test('Q01: one quote then text sends "> a\\n\\nhello"', () {
      expect(quotedMessage(['a'], 'hello'), '> a\n\nhello');
      expect(quotedMessage(const [], 'hello'), 'hello', reason: 'no quotes: the text as it is');
    });

    test('Q02: a multi-line quote prefixes every line, blank lines become ">", CRLF becomes LF, ends trimmed', () {
      final q = normalizeQuote('\r\n\r\nfirst  \r\nsecond\r\n\r\n\r\n\r\nthird\r\n\r\n')!;
      expect(q, 'first\nsecond\n\nthird', reason: 'blank runs fold to one, ends and line ends trimmed');
      expect(quotedMessage([q], 'ok'), '> first\n> second\n>\n> third\n\nok');
    });

    test('Q03: two quotes are joined by a blank line in the order quoted; no text sends the quotes alone', () {
      expect(quotedMessage(['b', 'a'], 'hello'), '> b\n\n> a\n\nhello');
      expect(quotedMessage(['b', 'a'], ''), '> b\n\n> a', reason: 'no trailing blank line');
      expect(quotedMessage(['b'], '   '), '> b');
    });

    test(
      'Q04: a quote over 4000 chars is cut at a word boundary with "…"; one under the cap keeps its indentation',
      () {
        final long = List.filled(1000, 'word').join(' '); // 4999 chars
        final cut = normalizeQuote(long)!;
        expect(cut.length, lessThanOrEqualTo(maxQuoteChars + 2));
        expect(cut, endsWith('word …'), reason: 'cut between words, never inside one');
        const code = '    if (x) {\n        y();\n    }';
        expect(normalizeQuote(code), code, reason: 'indentation is kept byte for byte');
        expect(quotedMessage([code], ''), '>     if (x) {\n>         y();\n>     }');
      },
    );
  });

  group('tray', () {
    test('Q05: a duplicate is refused, whitespace is refused, the sixth is refused at the cap of 5', () {
      final tray = QuoteTray();
      expect(tray.add('  \n\t '), QuoteAdd.blank);
      expect(tray.add('one'), QuoteAdd.added);
      expect(tray.add('one  \r\n'), QuoteAdd.duplicate, reason: 'the same after cleaning');
      for (final q in ['two', 'three', 'four', 'five']) {
        expect(tray.add(q), QuoteAdd.added);
      }
      expect(tray.add('six'), QuoteAdd.full);
      expect(tray.items, ['one', 'two', 'three', 'four', 'five']);
      expect(QuoteTray().add(List.filled(1000, 'word').join(' ')), QuoteAdd.cut);
      final taken = tray.take();
      expect(tray.isEmpty, isTrue);
      tray
        ..add('newer')
        ..restore(taken);
      expect(tray.items, ['one', 'two', 'three', 'four', 'five'], reason: 'restored ahead, capped at 5');
    });

    test('Q19: a terminal agent gets the quoted message as one line with newlines inside and nothing pasted', () {
      final prompt = terminalPrompt(composePrompt(quotedMessage(['a\nb'], 'hi')))!;
      expect(prompt.pastes, isEmpty);
      expect(prompt.line, '> a\n> b\n\nhi');
    });
  });

  group('screen', () {
    testWidgets('Q21: the first three toolbar items are exactly Quote reply, Copy, Copy message', (tester) async {
      final session = FakeAgentSession(
        state: stateWith(items: [userMsg('u', 'Question'), agentMsg('a', 'Some answer text')]),
      );
      await pumpScreen(tester, session);
      await longPressOn(tester, 'Some');
      expect(toolbarLabels(tester).take(3), ['Quote reply', 'copy', 'Copy message']);
      await tester.tapAt(tester.getTopLeft(rich('Question')) + const Offset(12, 10));
      await tester.pump(const Duration(milliseconds: 400));
      await longPressOn(tester, 'Question');
      expect(toolbarLabels(tester).take(3), ['Quote reply', 'copy', 'Copy message'], reason: 'on your own message too');
    });

    testWidgets(
      'Q06: a long-press in an answer shows Quote reply; tapping it adds a chip, clears the selection, toasts',
      (tester) async {
        final session = FakeAgentSession(state: stateWith(items: [agentMsg('a', 'Some answer text')]));
        await pumpScreen(tester, session);
        await longPressOn(tester, 'Some');
        expect(find.text('Quote reply'), findsOneWidget);
        await tapToolbar(tester, 'Quote reply');
        expect(find.byKey(const Key('quoteChip0')), findsOneWidget);
        expect(find.descendant(of: find.byKey(const Key('quoteChip0')), matching: find.text('Some')), findsOneWidget);
        expect(find.byType(AdaptiveTextSelectionToolbar), findsNothing, reason: 'the toolbar went with the selection');
        expect(find.text('Quoted · 1 waiting'), findsOneWidget);
        await tester.pump(const Duration(seconds: 4));
      },
    );

    testWidgets('Q07: a selection across two messages becomes one quote equal to what Copy gives', (tester) async {
      mockClipboard(tester);
      final session = FakeAgentSession(
        state: stateWith(items: [userMsg('u1', 'First reply'), agentMsg('a2', 'Second reply')]),
      );
      await pumpScreen(tester, session);
      await longPressOn(tester, 'First');
      await tapToolbar(tester, 'Select all');
      await tester.pump(const Duration(milliseconds: 300));
      await tapToolbar(tester, 'Copy');
      final copied = clipboard!;
      expect(copied, contains('First reply'));
      expect(copied, contains('Second reply'));
      await longPressOn(tester, 'First');
      await tapToolbar(tester, 'Select all');
      await tester.pump(const Duration(milliseconds: 300));
      await tapToolbar(tester, 'Quote reply');
      await tester.pump(const Duration(milliseconds: 300));
      await typeAndSend(tester, 'see');
      expect(sentText(session), quotedMessage([normalizeQuote(copied)!], 'see'));
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('Q08: no Quote reply without a composer or on an ended session; one on a tool panel selection', (
      tester,
    ) async {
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
      expect(toolbarLabels(tester), isNot(contains('Quote reply')), reason: 'a transcript with no composer');

      final ended = FakeAgentSession(
        state: stateWith(items: [agentMsg('a', 'Some answer text')]),
        link: AgentLink.ended,
      );
      await pumpScreen(tester, ended);
      await longPressOn(tester, 'Some');
      expect(toolbarLabels(tester), isNot(contains('Quote reply')), reason: 'read only');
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
      expect(toolbarLabels(tester), isNot(contains('Copy message')));
    });

    testWidgets('Q09: Send with two quotes and text sends one text block, quotes first; the tray empties', (
      tester,
    ) async {
      final store = MemorySentPhrasesStore();
      final phrases = SentPhrases(store);
      await phrases.load();
      final session = FakeAgentSession(
        state: stateWith(items: [userMsg('u1', 'Alpha one'), agentMsg('a2', 'Beta two')]),
      );
      await pumpScreen(tester, session, phrases: phrases);
      await quoteWord(tester, 'Beta');
      await quoteWord(tester, 'Alpha');
      await typeAndSend(tester, 'hello there');
      expect(sentText(session), '> Beta\n\n> Alpha\n\nhello there');
      expect(find.byKey(const Key('quoteChip0')), findsNothing);
      expect(find.text('hello there'), findsNothing, reason: 'the field emptied');
      await tester.pump(const Duration(milliseconds: 50));
      expect(store.saved.entries.map((e) => e.text), ['hello there'], reason: 'only what was typed is learned');
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('Q10: with quotes and an empty field, Send is ready and sends the quotes alone', (tester) async {
      final session = FakeAgentSession(state: stateWith(items: [agentMsg('a', 'Some answer text')]));
      await pumpScreen(tester, session);
      expect(tester.widget<ComposerRoundButton>(sendButton).ready, isFalse);
      await quoteWord(tester, 'Some');
      expect(tester.widget<ComposerRoundButton>(sendButton).ready, isTrue);
      await tester.tap(sendButton);
      await tester.pump();
      expect(sentText(session), '> Some');
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('Q11: a failed send puts the text back in the field and both chips back in order', (tester) async {
      final session = FakeAgentSession(
        state: stateWith(items: [userMsg('u1', 'Alpha one'), agentMsg('a2', 'Beta two')]),
      );
      await pumpScreen(tester, session);
      await quoteWord(tester, 'Alpha');
      await quoteWord(tester, 'Beta');
      session.refuseSends = 'Not connected';
      await typeAndSend(tester, 'hello');
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('hello'), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('quoteChip0')), matching: find.text('Alpha')), findsOneWidget);
      expect(find.descendant(of: find.byKey(const Key('quoteChip1')), matching: find.text('Beta')), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('Q12: a line starting with "/" goes alone; the quotes stay and a toast says so', (tester) async {
      const commands = [AcpCommand(name: 'clear', description: 'Start over')];
      final session = FakeAgentSession(
        state: stateWith(items: [agentMsg('a', 'Some answer text')], commands: commands),
      );
      await pumpScreen(tester, session);
      await quoteWord(tester, 'Some');
      await typeAndSend(tester, '/clear');
      expect(sentText(session), '/clear');
      expect(find.byKey(const Key('quoteChip0')), findsOneWidget);
      expect(find.text('Sent without your quotes; they’re still waiting'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      // The turn that started is over: the next message goes now.
      session.push(stateWith(items: [agentMsg('a', 'Some answer text')], commands: commands));
      await tester.pump();
      await typeAndSend(tester, '/Users/x is wrong');
      expect(sentText(session), '/Users/x is wrong');
      expect(find.byKey(const Key('quoteChip0')), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('Q13: × removes only its own chip and says which', (tester) async {
      final handle = tester.ensureSemantics();
      final session = FakeAgentSession(
        state: stateWith(items: [userMsg('u1', 'Alpha one'), agentMsg('a2', 'Beta two')]),
      );
      await pumpScreen(tester, session);
      await quoteWord(tester, 'Alpha');
      await quoteWord(tester, 'Beta');
      expect(find.bySemanticsLabel('Remove quote 1'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('^Quote 2 of 2: Beta')), findsOneWidget);
      await tester.tap(find.byKey(const Key('quoteRemove0')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quoteChip1')), findsNothing);
      expect(find.descendant(of: find.byKey(const Key('quoteChip0')), matching: find.text('Beta')), findsOneWidget);
      handle.dispose();
    });

    testWidgets(
      'Q14: hidden chrome with quotes shows the draft dot; quoting while hidden neither reveals nor focuses',
      (tester) async {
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
        expect(find.byType(SessionBar), findsNothing, reason: 'away from the latest message: hidden');
        expect(find.byKey(const Key('chatDraftDot')), findsNothing);
        final word = find.textContaining('message number', findRichText: true).hitTestable().first;
        await longPressOn(tester, '', target: word);
        await tapToolbar(tester, 'Quote reply');
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(SessionBar), findsNothing, reason: 'quoting keeps the reader where they are');
        expect(FocusManager.instance.primaryFocus?.context?.widget, isNot(isA<EditableText>()));
        expect(find.byKey(const Key('chatDraftDot')), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('1 quote')), findsOneWidget);
        // The toast sits over the dot until it goes (its clock starts once it is in).
        for (var i = 0; i < 40 && find.byKey(toastKey).evaluate().isNotEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 250));
        }
        await tester.tap(find.byKey(const Key('chatDraftDot')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('quoteChip0')), findsOneWidget);
      },
    );

    testWidgets('Q15: the compact layout swaps the chips for "1 quote"; dropping the keyboard brings them back', (
      tester,
    ) async {
      final session = FakeAgentSession(state: stateWith(items: [agentMsg('a', 'Some answer text')]));
      await pumpScreen(tester, session, size: const Size(892, 412));
      // Full screen on its side: quote, then bring the controls back.
      await quoteWord(tester, 'Some');
      await tester.pump(const Duration(seconds: 4));
      await tester.tap(find.byKey(const Key('chatChromePill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('quoteChip0')), findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('quoteChip0')), findsNothing, reason: 'no room for chips');
      expect(find.text('1 quote'), findsOneWidget, reason: 'but what goes along is never hidden');
      tester.view.resetViewInsets();
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const Key('quoteChip0')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('Q20: the toolbar on the latest answer offers Retry response', (tester) async {
      final session = FakeAgentSession(
        state: stateWith(items: [userMsg('u', 'Question'), agentMsg('a', 'Some answer text')]),
      );
      await pumpScreen(tester, session);
      await longPressOn(tester, 'Some');
      expect(toolbarLabels(tester), contains('Retry response'));
    });
  });
}
