// F22: the chat screen's chrome (session bar, link strip, plan, bottom
// region) hides in landscape (full screen) and while reading history in
// portrait. Each test name starts with its spec id (E01: …).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:herdr_mobile/data/acp/acp_models.dart';
import 'package:herdr_mobile/data/acp/session_state.dart';
import 'package:herdr_mobile/ui/core/kit.dart';
import 'package:herdr_mobile/ui/features/agent_session/agent_session_screen.dart';
import 'package:herdr_mobile/ui/features/agent_session/session_bar.dart';
import 'package:herdr_mobile/ui/features/agent_session/transcript_view.dart';

import '../support/fake_agent_session.dart';

import 'package:herdr_mobile/fork/chat_chrome/chat_chrome_rules.dart';

/// Copied harness pattern from test/ui/agent_session_screen_test.dart (not
/// imported from it): pumps the real screen at [size].
Future<void> pumpScreen(WidgetTester tester, FakeAgentSession session, {Size size = const Size(412, 892)}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  addTearDown(tester.view.resetViewInsets);
  final screen = AgentSessionScreen(key: ObjectKey(session), session: session);
  await tester.pumpWidget(MaterialApp(theme: AppTheme.light(), home: screen));
  await tester.pump(const Duration(milliseconds: 100));
}

ScrollPosition transcriptPosition(WidgetTester tester) => tester
    .state<ScrollableState>(find.descendant(of: find.byType(TranscriptView), matching: find.byType(Scrollable)).first)
    .position;

/// Records SystemChrome.setEnabledSystemUIMode calls as their argument string.
List<String> recordSystemUi(WidgetTester tester) {
  final modes = <String>[];
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
      modes.add('${call.arguments}');
    }
    return null;
  });
  addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return modes;
}

List<TranscriptItem> longItems(int pairs) => [
  for (var i = 0; i < pairs; i++) ...[userMsg('u$i', 'question $i'), agentMsg('a$i', 'message number $i')],
];

void main() {
  group('rules', () {
    test('E01: landscape hides with no override and shows once revealed', () {
      expect(
        ChatChromeRules.hidden(
          landscape: true,
          revealed: false,
          away: false,
          back: false,
          keyboard: false,
          palette: false,
          pending: false,
        ),
        isTrue,
      );
      expect(
        ChatChromeRules.hidden(
          landscape: true,
          revealed: true,
          away: false,
          back: false,
          keyboard: false,
          palette: false,
          pending: false,
        ),
        isFalse,
      );
    });

    test('E02: portrait chrome follows away when no override holds', () {
      expect(
        ChatChromeRules.hidden(
          landscape: false,
          revealed: false,
          away: true,
          back: false,
          keyboard: false,
          palette: false,
          pending: false,
        ),
        isTrue,
      );
      expect(
        ChatChromeRules.hidden(
          landscape: false,
          revealed: false,
          away: false,
          back: false,
          keyboard: false,
          palette: false,
          pending: false,
        ),
        isFalse,
      );
    });

    test('E03: any override shows the chrome in either orientation', () {
      for (final landscape in [true, false]) {
        for (final override in ['keyboard', 'palette', 'pending']) {
          expect(
            ChatChromeRules.hidden(
              landscape: landscape,
              revealed: false,
              away: true,
              back: false,
              keyboard: override == 'keyboard',
              palette: override == 'palette',
              pending: override == 'pending',
            ),
            isFalse,
            reason: '$override in ${landscape ? 'landscape' : 'portrait'}',
          );
        }
      }
    });

    test('E04: position is away exactly when the jump button shows', () {
      final position = ChatChromePosition();
      expect(position.away, isFalse);
      // Within the chat's jump distance (120): not away.
      position.settle(120, 120);
      expect(position.away, isFalse);
      // Past it: away, however short the way up.
      position.settle(121, 120);
      expect(position.away, isTrue);
      // Back within it: not away (no hysteresis, like the button).
      position.settle(100, 120);
      expect(position.away, isFalse);
      // The terminal's jump distance (24).
      position.settle(25, 24);
      expect(position.away, isTrue);
      position.reset();
      expect(position.away, isFalse);
    });
    test('E44: portrait stays shown while away once scrolled back; landscape ignores back', () {
      bool hidden({required bool landscape, required bool away, required bool back}) => ChatChromeRules.hidden(
        landscape: landscape,
        revealed: false,
        away: away,
        back: back,
        keyboard: false,
        palette: false,
        pending: false,
      );
      expect(hidden(landscape: false, away: true, back: true), isFalse);
      expect(hidden(landscape: false, away: false, back: true), isFalse);
      expect(hidden(landscape: false, away: true, back: false), isTrue);
      expect(hidden(landscape: true, away: true, back: true), isTrue, reason: 'landscape: only the pill');
    });

    test('E45: the chrome comes back only after an unbroken run of the dead zone, and rests that way', () {
      final position = ChatChromePosition();
      position.settle(2000, 120);
      expect(position.away, isTrue);
      expect(position.back, isFalse);
      // Far up: back towards the latest line, the dead zone first.
      position.start();
      expect(position.scroll(-40, 1960, 120), 0);
      expect(position.scroll(-20, 1940, 120), 0);
      // Crossing it: only the part past it.
      expect(position.scroll(-10, 1930, 120), 6);
      expect(position.scroll(-4, 1926, 120), 4);
      // Nothing settled yet: the rules still see the last rest.
      expect(position.back, isFalse);
      position.settle(1926, 120);
      expect(position.back, isTrue, reason: 'rests the way it came: in, though far up');
      expect(position.away, isTrue);
      // A later nudge that never moves the chrome keeps it.
      position.start();
      expect(position.scroll(-10, 1916, 120), 0);
      position.settle(1916, 120);
      expect(position.back, isTrue);
      // Away again past the jump distance: it goes one to one, and stays gone.
      position.start();
      expect(position.scroll(5, 1921, 120), -5);
      position.settle(1921, 120);
      expect(position.back, isFalse);
    });

    test('E46: any move away starts the dead zone again, so a wobble never brings the chrome', () {
      final position = ChatChromePosition();
      position.settle(2000, 120);
      position.start();
      var d = 2000.0;
      for (var round = 0; round < 10; round++) {
        d -= 50;
        expect(position.scroll(-50, d, 120), 0, reason: 'round $round back');
        d += 2;
        expect(position.scroll(2, d, 120), -2, reason: 'round $round away');
      }
      position.settle(d, 120);
      expect(position.back, isFalse);
    });

    test('E47: within the jump distance coming back follows at once; resting there clears back', () {
      final position = ChatChromePosition();
      position.settle(150, 120);
      position.start();
      expect(position.scroll(-20, 130, 120), 0, reason: 'past the line, inside the dead zone');
      expect(position.scroll(-20, 110, 120), 20, reason: 'within the line: one to one');
      position.settle(110, 120);
      expect(position.away, isFalse);
      expect(position.back, isFalse);
      // A fling's one big step past the dead zone, far up.
      position.settle(3000, 120);
      position.start();
      expect(position.scroll(-200, 2800, 120), 200 - chatShowAfter);
      position.settle(2500, 120);
      expect(position.back, isTrue);
      // The draft dot and a turn of the phone forget it.
      position.forgetBack();
      expect(position.back, isFalse);
    });
  });

  group('turn slop', () {
    test('E49: bringing the chrome in, a slip back under the slop keeps it coming; past it, it turns', () {
      final p = ChatChromePosition();
      p.settle(2000, 120);
      p.start();
      expect(p.scroll(-100, 1900, 120), closeTo(36, 0.01), reason: 'past the 64 px dead zone');
      expect(p.scroll(3, 1903, 120), 0, reason: 'a finger lifting slips back');
      expect(p.scroll(4, 1907, 120), 0, reason: 'still within 8 px');
      p.settle(1907, 120);
      expect(p.back, isTrue, reason: 'it rests the way it was going');
      p.start();
      expect(p.scroll(-100, 1807, 120), closeTo(36, 0.01));
      expect(p.scroll(6, 1813, 120), 0);
      expect(p.scroll(6, 1819, 120), closeTo(-4, 0.01), reason: 'only the part past the slop');
      p.settle(1819, 120);
      expect(p.back, isFalse, reason: 'turned: it goes');
    });
  });

  group('screen', () {
    testWidgets('E12: opening in landscape hides chrome, records immersiveSticky, shows pill', (tester) async {
      final modes = recordSystemUi(tester);
      await pumpScreen(tester, FakeAgentSession(), size: const Size(892, 412));
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing, reason: 'session bar hidden in landscape');
      expect(find.byType(TextField), findsNothing, reason: 'composer hidden in landscape');
      expect(find.byKey(const Key('chatChromePill')), findsOneWidget);
      expect(modes.any((m) => m.contains('immersiveSticky')), isTrue, reason: 'got $modes');
    });

    testWidgets(
      'E13: the pill shows the chrome; a scroll into history hides it again, one towards the latest does not',
      (tester) async {
        final modes = recordSystemUi(tester);
        final session = FakeAgentSession(state: stateWith(items: longItems(150)));
        await pumpScreen(tester, session, size: const Size(892, 412));
        await tester.pumpAndSettle();
        Future<void> drag(double dy) async {
          await tester.drag(find.byType(TranscriptView), Offset(0, dy));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
        }

        await tester.tap(find.byKey(const Key('chatChromePill')));
        await tester.pumpAndSettle();
        expect(find.byType(SessionBar), findsOneWidget);
        expect(find.byType(TextField), findsOneWidget);
        // On its side the system bars stay away: their coming would shift the screen.
        expect(modes.where((m) => m.contains('edgeToEdge')), isEmpty, reason: 'got $modes');

        // A nudge within the jump distance keeps it.
        await drag(60);
        expect(find.byType(SessionBar), findsOneWidget, reason: 'a nudge is not leaving');
        // Into history: full screen again, the pill back.
        await drag(500);
        expect(transcriptPosition(tester).extentAfter, greaterThan(300));
        expect(find.byType(SessionBar), findsNothing, reason: 'a scroll away re-enters full screen');
        expect(find.byKey(const Key('chatChromePill')), findsOneWidget);

        // Shown again far up, a scroll towards the latest keeps it.
        await tester.tap(find.byKey(const Key('chatChromePill')));
        await tester.pumpAndSettle();
        await drag(-200);
        expect(find.byType(SessionBar), findsOneWidget, reason: 'towards the latest is not leaving');
        // From there, a jump distance back up hides it.
        await drag(400);
        expect(find.byType(SessionBar), findsNothing);
      },
    );

    testWidgets('E14: rotating to portrait and back re-hides after the pill was tapped', (tester) async {
      const landscape = Size(892, 412);
      const portrait = Size(412, 892);
      final session = FakeAgentSession(state: stateWith(items: longItems(20)));
      await pumpScreen(tester, session, size: landscape);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chatChromePill')));
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsOneWidget);
      tester.view.physicalSize = portrait * 2;
      await tester.pump();
      await tester.pumpAndSettle();
      tester.view.physicalSize = landscape * 2;
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing, reason: 'pill reveal resets on rotation');
      expect(find.byKey(const Key('chatChromePill')), findsOneWidget);
    });

    testWidgets('E16: keyboard up shows chrome in landscape; closing it hides again with focus kept', (tester) async {
      await pumpScreen(tester, FakeAgentSession(), size: const Size(892, 412));
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsOneWidget, reason: 'keyboard is an override');
      await tester.tap(find.byType(TextField));
      await tester.pump();
      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pump();
      await tester.pumpAndSettle();
      // The composer field keeps focus (Android keeps it after the keyboard
      // closes) but focus alone must not pin the chrome open.
      final field = tester.widget<TextField>(find.byType(TextField, skipOffstage: false));
      expect(field.focusNode?.hasFocus, isTrue);
      expect(find.byType(SessionBar), findsNothing, reason: 'rules apply again after the keyboard closes');
    });

    testWidgets('E17: a pending permission request shows chrome and dock; resolving re-hides', (tester) async {
      final session = FakeAgentSession(
        state: stateWith(items: longItems(150), pending: [PendingPermission('p1', permissionRequest())]),
      );
      await pumpScreen(tester, session, size: const Size(412, 892));
      // Portrait while away would hide, but the pending request overrides.
      await tester.drag(find.byType(TranscriptView), const Offset(0, 1500));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsOneWidget, reason: 'pending shows the chrome');
      expect(find.textContaining('Allow once', findRichText: true), findsWidgets, reason: 'the permission dock');
      session.push(stateWith(items: longItems(150)));
      await tester.pump();
      await tester.pumpAndSettle();
      // Still away: no scroll settled since (the dock closing grows the list's
      // window downwards, which is not the reader moving).
      expect(find.byType(SessionBar), findsNothing, reason: 'hidden again once resolved while away');
    });

    testWidgets('E18: accessible navigation alone (any screen-reading service) keeps no chrome in landscape', (
      tester,
    ) async {
      await pumpScreen(tester, FakeAgentSession(), size: const Size(892, 412));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: MediaQuery(
            data: MediaQueryData(accessibleNavigation: true, size: const Size(892, 412)),
            child: AgentSessionScreen(key: ObjectKey(FakeAgentSession()), session: FakeAgentSession()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing, reason: 'Android sets it for any screen-reading service');
      expect(find.byKey(const Key('chatChromePill')), findsOneWidget);
    });

    testWidgets('E23: popping a hidden landscape chat records edgeToEdge last', (tester) async {
      final modes = recordSystemUi(tester);
      final session = FakeAgentSession();
      tester.view.physicalSize = const Size(892, 412) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  Navigator.of(context).push(MaterialPageRoute(builder: (_) => AgentSessionScreen(session: session)));
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing);
      expect(modes.any((m) => m.contains('immersiveSticky')), isTrue);
      Navigator.of(tester.element(find.byType(AgentSessionScreen))).pop();
      await tester.pumpAndSettle();
      expect(modes.last, contains('edgeToEdge'), reason: 'got $modes');
    });

    testWidgets('E24: a route on top restores edgeToEdge; back on top re-hides with immersiveSticky', (tester) async {
      final modes = recordSystemUi(tester);
      final session = FakeAgentSession();
      tester.view.physicalSize = const Size(892, 412) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: AgentSessionScreen(session: session),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing);
      Navigator.of(tester.element(find.byType(AgentSessionScreen)))
          .push(MaterialPageRoute(builder: (_) => const Scaffold(body: Text('photo'))));
      await tester.pumpAndSettle();
      expect(modes.last, contains('edgeToEdge'), reason: 'got $modes');
      Navigator.of(tester.element(find.text('photo'))).pop();
      await tester.pumpAndSettle();
      expect(modes.last, contains('immersiveSticky'), reason: 'got $modes');
      expect(find.byType(SessionBar), findsNothing, reason: 'hidden again when the chat is the top route');
    });

    testWidgets('E25: replacing the chat (agent swipe) leaves immersiveSticky last', (tester) async {
      final modes = recordSystemUi(tester);
      final first = FakeAgentSession();
      final second = FakeAgentSession();
      tester.view.physicalSize = const Size(892, 412) * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: AgentSessionScreen(session: first),
        ),
      );
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(AgentSessionScreen)))
          .pushReplacement(MaterialPageRoute(builder: (_) => AgentSessionScreen(session: second)));
      await tester.pumpAndSettle();
      expect(modes.last, contains('immersiveSticky'), reason: 'got $modes');
    });

    testWidgets('E26: typing slash with palette matches shows chrome; clearing re-hides', (tester) async {
      const commands = [
        AcpCommand(name: 'compact', description: 'Summarise the conversation', inputHint: 'what to keep'),
        AcpCommand(name: 'review', description: 'Review the diff'),
      ];
      final session = FakeAgentSession(state: stateWith(commands: commands));
      await pumpScreen(tester, session, size: const Size(892, 412));
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing);
      expect(tester.view.viewInsets.bottom, 0, reason: 'no keyboard in this test');
      await tester.enterText(find.byType(TextField, skipOffstage: false), '/');
      await tester.pump();
      expect(find.textContaining('/compact', findRichText: true), findsOneWidget, reason: 'palette has matches');
      expect(find.byType(SessionBar), findsOneWidget, reason: 'palette is an override');
      await tester.enterText(find.byType(TextField, skipOffstage: false), '');
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing, reason: 'hidden again once the palette clears');
    });
  });

  group('portrait', () {
    const portrait = Size(412, 892);
    const landscape = Size(892, 412);

    bool shown(WidgetTester tester) =>
        find.byType(SessionBar).evaluate().isNotEmpty && find.byType(TextField).evaluate().isNotEmpty;

    Future<FakeAgentSession> openLong(WidgetTester tester, {int pairs = 150, Size size = portrait}) async {
      final session = FakeAgentSession(state: stateWith(items: longItems(pairs)));
      await pumpScreen(tester, session, size: size);
      await tester.pumpAndSettle();
      return session;
    }

    /// Drags the transcript by [dy] and lets the scroll come to rest.
    Future<void> scrollBy(WidgetTester tester, double dy) async {
      await tester.drag(find.byType(TranscriptView), Offset(0, dy));
      await tester.pumpAndSettle();
    }

    double screenful(WidgetTester tester) => transcriptPosition(tester).viewportDimension;

    testWidgets('E05: settling far up hides the bar and composer and grows the transcript', (tester) async {
      await openLong(tester);
      expect(shown(tester), isTrue);
      final before = screenful(tester);
      await scrollBy(tester, before * 2);
      expect(transcriptPosition(tester).extentAfter, greaterThan(before));
      expect(find.byType(SessionBar), findsNothing);
      expect(find.byType(TextField), findsNothing);
      expect(screenful(tester), greaterThan(before));
    });

    testWidgets('E06: scrolling back to within 120 px of the end shows the chrome again', (tester) async {
      await openLong(tester);
      await scrollBy(tester, screenful(tester) * 2);
      expect(shown(tester), isFalse);
      await scrollBy(tester, -screenful(tester) * 6);
      expect(transcriptPosition(tester).extentAfter, lessThanOrEqualTo(120));
      expect(shown(tester), isTrue);
    });

    testWidgets('E07: Jump to latest shows the chrome again', (tester) async {
      await openLong(tester);
      await scrollBy(tester, screenful(tester) * 2);
      expect(shown(tester), isFalse);
      await tester.tap(find.byTooltip('Jump to latest'));
      await tester.pumpAndSettle();
      expect(shown(tester), isTrue);
    });

    testWidgets('E08: the chrome hides exactly where the jump button shows', (tester) async {
      await openLong(tester);
      // A nudge within the jump distance: no button, the chrome stays.
      await scrollBy(tester, 60);
      expect(transcriptPosition(tester).extentAfter, lessThanOrEqualTo(120));
      expect(shown(tester), isTrue);
      // Half a screen up: past the jump distance, the chrome goes.
      await scrollBy(tester, screenful(tester) * 0.5);
      final position = transcriptPosition(tester);
      expect(position.extentAfter, greaterThan(120));
      expect(position.extentAfter, lessThan(position.viewportDimension));
      expect(shown(tester), isFalse);
    });

    testWidgets('E33: past the jump distance the chrome hides, and never at the latest message', (tester) async {
      await openLong(tester);
      for (final dy in [130.0, 160.0, 200.0, 260.0]) {
        await scrollBy(tester, -100000);
        expect(shown(tester), isTrue);
        await scrollBy(tester, dy);
        final after = transcriptPosition(tester).extentAfter;
        // Never hidden where the jump button would not show, also once the
        // transcript has grown into the bars' room.
        if (!shown(tester)) expect(after, greaterThan(120), reason: '$dy px drag, $after px from the end');
      }
      await scrollBy(tester, -100000);
      await scrollBy(tester, 400);
      expect(shown(tester), isFalse, reason: 'well past the jump distance');
    });

    testWidgets('E09: following the end while the agent writes two screens more keeps the chrome', (tester) async {
      final session = await openLong(tester, pairs: 20);
      session.push(stateWith(items: longItems(80)));
      await tester.pumpAndSettle();
      expect(transcriptPosition(tester).extentAfter, lessThanOrEqualTo(120));
      expect(shown(tester), isTrue);
    });

    testWidgets('E10: new rows arriving while away keep the chrome hidden', (tester) async {
      final session = await openLong(tester);
      await scrollBy(tester, screenful(tester) * 2);
      expect(shown(tester), isFalse);
      session.push(stateWith(items: longItems(170)));
      await tester.pumpAndSettle();
      expect(shown(tester), isFalse);
    });

    testWidgets('E11: a transcript shorter than a screen never hides the chrome', (tester) async {
      await openLong(tester, pairs: 2);
      // The first message starts below the bar, which floats over the rows.
      expect(
        tester.getRect(find.textContaining('question 0', findRichText: true).first).top,
        greaterThanOrEqualTo(tester.getRect(find.byType(SessionBar)).bottom),
      );
      await scrollBy(tester, 600);
      expect(shown(tester), isTrue);
    });

    testWidgets('E15: rotating while away keeps hidden; scrolling to the end in landscape shows in portrait', (
      tester,
    ) async {
      await openLong(tester);
      await scrollBy(tester, screenful(tester) * 2);
      expect(shown(tester), isFalse);
      tester.view.physicalSize = landscape * 2;
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing);
      expect(find.byKey(const Key('chatChromePill')), findsOneWidget);
      tester.view.physicalSize = portrait * 2;
      await tester.pumpAndSettle();
      expect(shown(tester), isFalse, reason: 'still away');
      tester.view.physicalSize = landscape * 2;
      await tester.pumpAndSettle();
      await scrollBy(tester, -20000);
      tester.view.physicalSize = portrait * 2;
      await tester.pumpAndSettle();
      expect(shown(tester), isTrue, reason: 'near latest after the landscape scroll');
    });

    testWidgets('E19: a sideways drag inside a wide code block never changes the chrome', (tester) async {
      final session = FakeAgentSession(state: stateWith(items: [agentMsg('a0', 'Code:\n\n```\n${'x' * 400}\n```')]));
      await pumpScreen(tester, session);
      await tester.pumpAndSettle();
      expect(shown(tester), isTrue);
      await tester.drag(find.textContaining('xxxxxxxx', findRichText: true).first, const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(shown(tester), isTrue);
    });

    testWidgets('E20: hidden with a draft shows a dot that brings the chrome back; no draft, no dot', (tester) async {
      await openLong(tester);
      await scrollBy(tester, screenful(tester) * 2);
      expect(find.byKey(const Key('chatDraftDot')), findsNothing, reason: 'empty draft');
      await tester.enterText(find.byType(TextField, skipOffstage: false), 'half a thought');
      await tester.pump();
      expect(find.byKey(const Key('chatDraftDot')), findsOneWidget);
      await tester.tap(find.byKey(const Key('chatDraftDot')));
      await tester.pumpAndSettle();
      expect(shown(tester), isTrue);
      expect(find.text('half a thought'), findsOneWidget);
    });

    testWidgets('E21: a toast shown while hidden sits inside the window', (tester) async {
      await openLong(tester);
      await scrollBy(tester, screenful(tester) * 2);
      expect(shown(tester), isFalse);
      Toaster.of(tester.element(find.byType(TranscriptView))).show('Copied');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final rect = tester.getRect(find.text('Copied'));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.bottom, lessThanOrEqualTo(portrait.height));
      // At the bottom edge, not lifted above the hidden composer.
      expect(rect.bottom, greaterThan(portrait.height - 40), reason: '$rect');
    });

    /// The text of the transcript row nearest the transcript's middle.
    String rowNearMiddle(WidgetTester tester) {
      final center = tester.getCenter(find.byType(TranscriptView));
      final row = find
          .textContaining('message number', findRichText: true)
          .evaluate()
          .map((e) => (e, tester.getRect(find.byWidget(e.widget))))
          .reduce((a, b) => (a.$2.center.dy - center.dy).abs() < (b.$2.center.dy - center.dy).abs() ? a : b);
      return (row.$1.widget as RichText).text.toPlainText();
    }

    double? rowTop(WidgetTester tester, String text) {
      final found = find.textContaining(text, findRichText: true);
      return found.evaluate().isEmpty ? null : tester.getRect(found.first).top;
    }

    /// The bar's top edge: 0 shown, below 0 as it slides away, null gone.
    double? barTop(WidgetTester tester) {
      final bar = find.byType(SessionBar);
      return bar.evaluate().isEmpty ? null : tester.getTopLeft(bar).dy;
    }

    Rect viewport(WidgetTester tester) =>
        tester.getRect(find.descendant(of: find.byType(TranscriptView), matching: find.byType(Scrollable)).first);

    testWidgets('E22: hiding never moves the text: rows follow the finger and stand still on release', (tester) async {
      await openLong(tester);
      final vp = screenful(tester);
      final gesture = await tester.startGesture(tester.getCenter(find.byType(TranscriptView)));
      // Past the touch slop first.
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
      final text = rowNearMiddle(tester);
      var last = rowTop(tester, text)!;
      for (var i = 0; i < 20; i++) {
        await gesture.moveBy(Offset(0, vp * 0.05));
        await tester.pump(const Duration(milliseconds: 16));
        final now = rowTop(tester, text);
        if (now == null) break;
        expect(
          now - last,
          moreOrLessEquals(vp * 0.05, epsilon: 0.5),
          reason: 'step $i: the row stays under the finger',
        );
        last = now;
      }
      // Hold still so the release carries no fling.
      await tester.pump(const Duration(seconds: 1));
      final still = rowNearMiddle(tester);
      final held = rowTop(tester, still)!;
      await gesture.up();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(rowTop(tester, still), moreOrLessEquals(held, epsilon: 0.5), reason: 'frame $i');
      }
      await tester.pumpAndSettle();
      expect(shown(tester), isFalse);
    });

    testWidgets('E34: a fling into history never resizes the transcript at its top; the bar goes', (tester) async {
      await openLong(tester);
      final top = viewport(tester).top;
      final position = transcriptPosition(tester);
      final text = rowNearMiddle(tester);
      var pixels = position.pixels;
      var row = rowTop(tester, text);
      await tester.fling(find.byType(TranscriptView), const Offset(0, 300), 2000);
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(viewport(tester).top, moreOrLessEquals(top, epsilon: 0.01), reason: 'frame $i');
        final nowRow = rowTop(tester, text);
        if (row != null && nowRow != null) {
          expect(nowRow - row, moreOrLessEquals(pixels - position.pixels, epsilon: 0.5), reason: 'frame $i');
        }
        pixels = position.pixels;
        row = nowRow;
      }
      await tester.pumpAndSettle();
      expect(position.extentAfter, greaterThan(120));
      expect(shown(tester), isFalse);
    });

    testWidgets('E35: a slow drag moves the bar with the finger, starting at the jump distance', (tester) async {
      await openLong(tester);
      final position = transcriptPosition(tester);
      final gesture = await tester.startGesture(tester.getCenter(find.byType(TranscriptView)));
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
      double? last = barTop(tester);
      var moving = 0;
      for (var i = 0; i < 80 && barTop(tester) != null; i++) {
        await gesture.moveBy(const Offset(0, 4));
        await tester.pump(const Duration(milliseconds: 16));
        final now = barTop(tester);
        if (now == null) break;
        if (now < last! - 0.01) {
          if (moving == 0) {
            expect(position.extentAfter, greaterThan(120), reason: 'starts only past the jump distance');
          } else {
            expect(last - now, moreOrLessEquals(4, epsilon: 0.5), reason: 'step $i: one to one with the finger');
          }
          moving++;
        } else {
          expect(moving, 0, reason: 'step $i: once moving it keeps up with the finger');
        }
        last = now;
      }
      expect(moving, greaterThan(5));
      expect(barTop(tester), isNull, reason: 'gone before the finger lifts');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(shown(tester), isFalse);
    });

    testWidgets('E36: turning back before the line, the bar never comes back on release', (tester) async {
      await openLong(tester);
      final gesture = await tester.startGesture(tester.getCenter(find.byType(TranscriptView)));
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
      // Away until the bar is part gone.
      for (var i = 0; i < 80; i++) {
        await gesture.moveBy(const Offset(0, 4));
        await tester.pump(const Duration(milliseconds: 16));
        final now = barTop(tester);
        if (now != null && now < -20) break;
      }
      final part = barTop(tester)!;
      // A little back towards the latest line, still past it.
      for (var i = 0; i < 3; i++) {
        await gesture.moveBy(const Offset(0, -4));
        await tester.pump(const Duration(milliseconds: 16));
        expect(barTop(tester), moreOrLessEquals(part, epsilon: 0.01), reason: 'back step $i');
      }
      expect(transcriptPosition(tester).extentAfter, greaterThan(120));
      await tester.pump(const Duration(seconds: 1));
      await gesture.up();
      var last = part;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final now = barTop(tester);
        if (now == null) break;
        expect(now, lessThanOrEqualTo(last + 0.01), reason: 'frame $i: it only goes');
        last = now;
      }
      await tester.pumpAndSettle();
      expect(shown(tester), isFalse);
    });

    testWidgets('E37: just past the line, scrolling slowly back brings the bar in with the finger at the line', (
      tester,
    ) async {
      await openLong(tester);
      await scrollBy(tester, 200);
      expect(shown(tester), isFalse);
      final position = transcriptPosition(tester);
      // The line comes before the dead zone runs out.
      expect(position.extentAfter - 120, lessThan(chatShowAfter));
      final gesture = await tester.startGesture(tester.getCenter(find.byType(TranscriptView)));
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 16));
      double? last;
      var moving = 0;
      for (var i = 0; i < 200; i++) {
        await gesture.moveBy(const Offset(0, -4));
        await tester.pump(const Duration(milliseconds: 16));
        final now = barTop(tester);
        if (now != null && (last == null || now > last + 0.01)) {
          if (moving == 0) expect(position.extentAfter, lessThanOrEqualTo(120 + 4), reason: 'starts at the line');
          if (last != null && now < 0) expect(now - last, moreOrLessEquals(4, epsilon: 0.5), reason: 'step $i');
          moving++;
        }
        last = now;
        if (now != null && now >= 0) break;
      }
      expect(moving, greaterThan(5));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(shown(tester), isTrue);
    });

    testWidgets('E38: rows arriving while hidden, then a nudge, never snap the bar back', (tester) async {
      final session = await openLong(tester);
      await scrollBy(tester, 500);
      expect(shown(tester), isFalse);
      session.push(stateWith(items: longItems(170)));
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(tester.getCenter(find.byType(TranscriptView)));
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(const Offset(0, -3));
        await tester.pump(const Duration(milliseconds: 16));
        expect(barTop(tester), isNull, reason: 'step $i');
      }
      await tester.pump(const Duration(seconds: 1));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(shown(tester), isFalse);
    });

    /// Far up in history with the chrome hidden: [screens] screens from the end.
    Future<FakeAgentSession> farUp(WidgetTester tester, {double screens = 4}) async {
      final session = await openLong(tester);
      await scrollBy(tester, screenful(tester) * screens);
      expect(shown(tester), isFalse);
      expect(transcriptPosition(tester).extentAfter, greaterThan(screenful(tester) * 2));
      return session;
    }

    /// Drags slowly towards the latest line, [steps] steps of [step] px after
    /// the touch slop, and returns the gesture still held.
    Future<TestGesture> dragBack(WidgetTester tester, {int steps = 0, double step = 4}) async {
      final gesture = await tester.startGesture(tester.getCenter(find.byType(TranscriptView)));
      await gesture.moveBy(const Offset(0, -30));
      await tester.pump(const Duration(milliseconds: 16));
      for (var i = 0; i < steps; i++) {
        await gesture.moveBy(Offset(0, -step));
        await tester.pump(const Duration(milliseconds: 16));
      }
      return gesture;
    }

    /// Lets go without a fling and lets everything come to rest.
    Future<void> release(WidgetTester tester, TestGesture gesture) async {
      await tester.pump(const Duration(seconds: 1));
      await gesture.up();
      await tester.pumpAndSettle();
    }

    testWidgets('E39: far up, a drag back shorter than the dead zone keeps the chrome hidden', (tester) async {
      await farUp(tester);
      final position = transcriptPosition(tester);
      final from = position.pixels;
      final gesture = await dragBack(tester);
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, -4));
        await tester.pump(const Duration(milliseconds: 16));
        expect(barTop(tester), isNull, reason: 'step $i');
      }
      expect(position.pixels - from, lessThan(chatShowAfter));
      await release(tester, gesture);
      expect(shown(tester), isFalse);
    });

    testWidgets('E40: far up, a drag back past the dead zone brings the chrome in one to one, and it stays', (
      tester,
    ) async {
      await farUp(tester);
      final position = transcriptPosition(tester);
      final from = position.pixels;
      final gesture = await dragBack(tester);
      double? last = barTop(tester);
      var moving = 0;
      for (var i = 0; i < 120; i++) {
        await gesture.moveBy(const Offset(0, -4));
        await tester.pump(const Duration(milliseconds: 16));
        final now = barTop(tester);
        final travelled = position.pixels - from;
        if (now == null) {
          expect(travelled, lessThanOrEqualTo(chatShowAfter + 0.01), reason: 'step $i: hidden inside the dead zone');
        } else if (last == null) {
          expect(travelled, greaterThan(chatShowAfter), reason: 'starts only past the dead zone');
          expect(travelled, lessThanOrEqualTo(chatShowAfter + 4.01), reason: 'starts right after it');
          moving++;
        } else if (now > last + 0.01) {
          if (now < 0) expect(now - last, moreOrLessEquals(4, epsilon: 0.5), reason: 'step $i: one to one');
          moving++;
        }
        last = now;
        if (now != null && now >= 0) break;
      }
      expect(moving, greaterThan(5));
      expect(barTop(tester), moreOrLessEquals(0, epsilon: 0.01), reason: 'all the way in under the finger');
      await release(tester, gesture);
      expect(shown(tester), isTrue, reason: 'stays shown far from the latest line');
      expect(position.extentAfter, greaterThan(screenful(tester)));
      // Shown for real: the composer takes a tap.
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).focusNode?.hasFocus, isTrue);
    });

    testWidgets('E41: a wobble (down 30, up 10, …) never shows the chrome', (tester) async {
      await farUp(tester);
      final gesture = await dragBack(tester);
      for (var round = 0; round < 6; round++) {
        for (var i = 0; i < 3; i++) {
          await gesture.moveBy(const Offset(0, -10));
          await tester.pump(const Duration(milliseconds: 16));
          expect(barTop(tester), isNull, reason: 'round $round down $i');
        }
        await gesture.moveBy(const Offset(0, 10));
        await tester.pump(const Duration(milliseconds: 16));
        expect(barTop(tester), isNull, reason: 'round $round up');
      }
      await release(tester, gesture);
      expect(shown(tester), isFalse);
    });

    testWidgets('E42: brought back far up, scrolling away again hides it one to one', (tester) async {
      await farUp(tester);
      await release(tester, await dragBack(tester, steps: 40));
      expect(shown(tester), isTrue);
      final gesture = await tester.startGesture(tester.getCenter(find.byType(TranscriptView)));
      await gesture.moveBy(const Offset(0, 30));
      await tester.pump(const Duration(milliseconds: 16));
      double? last = barTop(tester);
      var moving = 0;
      for (var i = 0; i < 80; i++) {
        await gesture.moveBy(const Offset(0, 4));
        await tester.pump(const Duration(milliseconds: 16));
        final now = barTop(tester);
        if (now == null) break;
        expect(last! - now, moreOrLessEquals(4, epsilon: 0.5), reason: 'step $i: one to one');
        moving++;
        last = now;
      }
      expect(moving, greaterThan(5));
      expect(barTop(tester), isNull, reason: 'gone before the finger lifts');
      await release(tester, gesture);
      expect(shown(tester), isFalse);
    });

    testWidgets('E43: far up, a fling back towards the latest line shows the chrome', (tester) async {
      await farUp(tester, screens: 5);
      await tester.fling(find.byType(TranscriptView), const Offset(0, -120), 900);
      await tester.pumpAndSettle();
      expect(transcriptPosition(tester).extentAfter, greaterThan(screenful(tester)), reason: 'still far up');
      expect(shown(tester), isTrue);
    });

    testWidgets('E48: brought back far up, new rows arriving keep the chrome shown', (tester) async {
      final session = await farUp(tester);
      await release(tester, await dragBack(tester, steps: 40));
      expect(shown(tester), isTrue);
      session.push(stateWith(items: longItems(170)));
      await tester.pumpAndSettle();
      expect(transcriptPosition(tester).extentAfter, greaterThan(screenful(tester)));
      expect(shown(tester), isTrue);
    });

    testWidgets('E27: an agent swipe in portrait opens the next chat with its chrome shown', (tester) async {
      tester.view.physicalSize = portrait * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final first = FakeAgentSession(state: stateWith(items: longItems(150)));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: AgentSessionScreen(session: first),
        ),
      );
      await tester.pumpAndSettle();
      await scrollBy(tester, screenful(tester) * 2);
      expect(shown(tester), isFalse);
      Navigator.of(tester.element(find.byType(AgentSessionScreen)))
          .pushReplacement(MaterialPageRoute(builder: (_) => AgentSessionScreen(session: FakeAgentSession())));
      await tester.pumpAndSettle();
      expect(shown(tester), isTrue);
    });

    testWidgets('E28: a sideways drag across the transcript never hides the chrome', (tester) async {
      await openLong(tester);
      await tester.drag(find.byType(TranscriptView), const Offset(-300, 0));
      await tester.pumpAndSettle();
      expect(shown(tester), isTrue);
    });
    testWidgets('E29: an agent needing the terminal shows the hidden chrome and its strip', (tester) async {
      final session = await openLong(tester);
      await scrollBy(tester, screenful(tester) * 2);
      expect(shown(tester), isFalse);
      session.terminalNeeded = true;
      session.notifyListeners();
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsOneWidget);
    });

    testWidgets('E30: rotating at the latest message while the agent writes keeps following the end', (tester) async {
      final session = await openLong(tester, pairs: 40);
      expect(transcriptPosition(tester).extentAfter, lessThanOrEqualTo(8));
      tester.view.physicalSize = landscape * 2;
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing);
      session.push(stateWith(items: longItems(60)));
      await tester.pumpAndSettle();
      expect(transcriptPosition(tester).extentAfter, lessThanOrEqualTo(8));
      tester.view.physicalSize = portrait * 2;
      await tester.pumpAndSettle();
      session.push(stateWith(items: longItems(80)));
      await tester.pumpAndSettle();
      expect(transcriptPosition(tester).extentAfter, lessThanOrEqualTo(8));
      expect(shown(tester), isTrue);
    });

    testWidgets('E31: a request answered in landscape at the latest message keeps following the end', (tester) async {
      final session = FakeAgentSession(
        state: stateWith(items: longItems(40), pending: [PendingPermission('p1', permissionRequest())]),
      );
      await pumpScreen(tester, session, size: landscape);
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsOneWidget);
      session.push(stateWith(items: longItems(40)));
      await tester.pumpAndSettle();
      expect(find.byType(SessionBar), findsNothing);
      session.push(stateWith(items: longItems(60)));
      await tester.pumpAndSettle();
      expect(transcriptPosition(tester).extentAfter, lessThanOrEqualTo(8));
    });
    testWidgets('E32: with accessible navigation on, settling far up in portrait still hides the chrome', (
      tester,
    ) async {
      tester.view.physicalSize = portrait * 2;
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final session = FakeAgentSession(state: stateWith(items: longItems(150)));
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) =>
              MediaQuery(data: MediaQuery.of(context).copyWith(accessibleNavigation: true), child: child!),
          home: AgentSessionScreen(session: session),
        ),
      );
      await tester.pumpAndSettle();
      await scrollBy(tester, screenful(tester) * 2);
      expect(transcriptPosition(tester).extentAfter, greaterThan(120));
      expect(shown(tester), isFalse);
    });
  });
}
