// F22 in the terminal view: the bar and everything under the terminal go in
// landscape and while reading history, exactly where the jump pill shows.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:herdr_mobile/data/models/machine_profile.dart';
import 'package:herdr_mobile/data/models/pane_preview.dart';
import 'package:herdr_mobile/fork/chat_chrome/chat_chrome.dart';
import 'package:herdr_mobile/fork/telemetry/envelope.dart';
import 'package:herdr_mobile/fork/telemetry/queue.dart';
import 'package:herdr_mobile/fork/telemetry/scrubber.dart';
import 'package:herdr_mobile/fork/telemetry/telemetry.dart';
import 'package:herdr_mobile/ui/core/kit.dart';
import 'package:herdr_mobile/data/repositories/agent_screens.dart';
import 'package:herdr_mobile/ui/features/pane/answer_dock.dart';
import 'package:herdr_mobile/ui/features/pane/pane_bar.dart';
import 'package:herdr_mobile/ui/features/pane/pane_screen.dart';
import 'package:herdr_mobile/ui/render/terminal/terminal_jump.dart';
import 'package:herdr_mobile/ui/render/terminal/terminal_view.dart';
import 'package:provider/provider.dart';

import '../support/shot.dart' show loadAppFonts;
import '../ui/board_support.dart';
import '../ui/ui_harness.dart';

const _machine = 'm1';
const _id = 'w1:p1';
final _agent = PaneAgent(_machine, _id);

Pane _pane(String status) => (id: _id, ws: 'w1', agent: 'claude', status: status);

Future<BoardHarness> _harness({String status = 'idle'}) async {
  final h = await BoardHarness.create([
    (
      profile: MachineProfile(id: _machine, label: 'box', host: 'h', username: 'u'),
      snapshot: snapshotWith([_pane(status)], title: (_) => 'task 1'),
    ),
  ]);
  h.transports[_machine]!.paneText = [for (var i = 0; i < 300; i++) 'line $i of the output'].join('\n');
  return h;
}

Future<void> _pump(WidgetTester tester, BoardHarness h, {Size size = const Size(412, 892)}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiProvider(
      providers: h.providers,
      child: MaterialApp(
        theme: AppTheme.dark(),
        home: PaneScreen(agent: _agent),
      ),
    ),
  );
  await settle(tester);
  await tester.pump(Dwell.tapGuard);
}

Future<void> _tearDown(WidgetTester tester, BoardHarness h) async {
  await tester.pumpWidget(const SizedBox());
  h.dispose();
}

/// The bar and the composer both on screen, or both away.
bool _shown(WidgetTester tester) {
  final bar = find.byType(PaneTopBar).evaluate().isNotEmpty;
  final composer = find.byType(TextField).evaluate().isNotEmpty;
  expect(bar, composer, reason: 'the bar and the composer go and come together');
  return bar;
}

/// Drags the terminal by [dy]: down reads older rows.
Future<void> _drag(WidgetTester tester, double dy) async {
  await tester.drag(find.byType(TerminalView), Offset(0, dy));
  await settle(tester);
}

ScrollPosition _rows(WidgetTester tester) {
  final state = tester.state<ScrollableState>(
    find.descendant(of: find.byType(TerminalView), matching: find.byType(Scrollable)).at(1),
  );
  expect(state.position.axis, Axis.vertical);
  return state.position;
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('T01: a phone on its side opens the terminal full screen; the pill brings the bar back', (tester) async {
    final h = await _harness();
    await _pump(tester, h, size: const Size(892, 412));
    expect(_shown(tester), isFalse);
    expect(find.byKey(const Key('chatChromePill')), findsOneWidget);

    await tester.tap(find.byKey(const Key('chatChromePill')));
    await settle(tester);
    expect(_shown(tester), isTrue);
    expect(find.byKey(const Key('chatChromePill')), findsNothing);
    await _tearDown(tester, h);
  });

  testWidgets('T02: in portrait, reading history hides the chrome with the jump pill; back at the end shows it', (
    tester,
  ) async {
    final h = await _harness();
    await _pump(tester, h);
    expect(_shown(tester), isTrue);
    final before = tester.getSize(find.byType(TerminalView)).height;

    await _drag(tester, 300);
    expect(_rows(tester).pixels, greaterThan(terminalJumpFrom));
    expect(_shown(tester), isFalse);
    expect(find.byType(TerminalJumpPill), findsOneWidget);
    expect(tester.getSize(find.byType(TerminalView)).height, greaterThan(before));

    await _drag(tester, -2000);
    expect(_rows(tester).pixels, lessThanOrEqualTo(terminalJumpFrom));
    expect(_shown(tester), isTrue);
    await _tearDown(tester, h);
  });

  testWidgets('T03: the jump pill brings the chrome back', (tester) async {
    final h = await _harness();
    await _pump(tester, h);
    await _drag(tester, 300);
    expect(_shown(tester), isFalse);

    await tester.tap(find.byType(TerminalJumpPill));
    await settle(tester);
    expect(_shown(tester), isTrue);
    await _tearDown(tester, h);
  });

  testWidgets('T04: the chrome slides back over several frames; the rows glide, never scroll', (tester) async {
    final h = await _harness();
    await _pump(tester, h);
    await tester.enterText(find.byType(TextField), 'half a thought');
    await _drag(tester, 300);
    expect(_shown(tester), isFalse);
    final pixels = _rows(tester).pixels;
    double bottom() => tester.getBottomLeft(find.byType(TerminalView)).dy;
    final bottoms = [bottom()];

    // The draft dot brings the composer back; the terminal's bottom edge
    // rises with it frame by frame, and the rows ride on it.
    await tester.tap(find.byKey(const Key('chatDraftDot')));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      bottoms.add(bottom());
    }
    await settle(tester);
    expect(_shown(tester), isTrue);
    final steps = [for (var i = 1; i < bottoms.length; i++) (bottoms[i] - bottoms[i - 1]).abs()];
    final total = (bottoms.last - bottoms.first).abs();
    expect(total, greaterThan(40), reason: '$bottoms');
    expect(steps.where((d) => d > 0.5).length, greaterThanOrEqualTo(4), reason: 'over several frames: $steps');
    expect(steps.reduce((a, b) => a > b ? a : b), lessThan(total / 2), reason: 'no frame jumps: $steps');
    expect(_rows(tester).pixels, pixels, reason: 'the list itself never jumps');
    await _tearDown(tester, h);
  });

  testWidgets('T05: a question in the dock keeps the chrome while reading history and on its side', (tester) async {
    final h = await _harness(status: 'blocked');
    h.previews.set(
      '$_machine/$_id',
      ['Do you want to run this command?'],
      prompt: PromptInfo(
        question: 'Do you want to run this command?',
        subject: '',
        replies: [
          QuickReply(label: '1. Yes', keys: ['1', 'enter']),
          QuickReply(label: '2. No', keys: ['2', 'enter']),
        ],
      ),
    );
    await _pump(tester, h);
    expect(find.byType(AnswerDock), findsOneWidget);
    await _drag(tester, 300);
    expect(_shown(tester), isTrue);

    tester.view.physicalSize = const Size(892, 412);
    await settle(tester);
    expect(_shown(tester), isTrue, reason: 'a blocked agent keeps the keys');
    await _tearDown(tester, h);
  });

  testWidgets('T08: short scrolls never hide the chrome where the jump pill would not show', (tester) async {
    final h = await _harness();
    await _pump(tester, h);
    for (final dy in [40.0, 60.0, 90.0, 120.0, 160.0, 220.0]) {
      await _drag(tester, -4000);
      expect(_shown(tester), isTrue);
      await _drag(tester, dy);
      if (!_shown(tester)) {
        expect(_rows(tester).pixels, greaterThan(terminalJumpFrom), reason: 'hidden after a $dy px drag');
        expect(find.byType(TerminalJumpPill), findsOneWidget);
      }
    }
    await _tearDown(tester, h);
  });

  testWidgets('T09: the machine going while the chrome is hidden brings the bar back', (tester) async {
    final h = await _harness();
    await _pump(tester, h);
    await _drag(tester, 300);
    expect(_shown(tester), isFalse);

    await tester.runAsync(() => h.machines.remove(_machine));
    await settle(tester);
    await tester.runAsync(h.fleet.settled);
    await settle(tester);
    expect(find.text('This machine is no longer saved'), findsOneWidget);
    expect(find.byType(PaneTopBar), findsOneWidget);
    expect(find.byTooltip('Back'), findsOneWidget);
    await _tearDown(tester, h);
  });

  group('diagnostics', () {
    late _Sink sink;

    setUp(() {
      sink = _Sink();
      ForkTelemetry.setTestInstance(
        ForkTelemetry.withSinks(sinks: [sink], queue: TelemetryQueue(), enabled: true, installId: 'test'),
      );
    });

    tearDown(ForkTelemetry.resetInstance);

    List<String> rows() => [
      for (final e in sink.milestones)
        if (e.stage == TelemetryStage.chatChrome) '${e.event} ${e.chromeState}',
    ];

    test('T06: the state line names every input as a flag', () {
      expect(
        chromeStateLine(view: ChromeView.chat, shortSide: 411.6, flags: {'land': '1', 'kb': '0'}),
        'view=chat sd=412 land=1 kb=0',
      );
    });

    test('T10: the state line passes the log scrubber untouched', () {
      final line = chromeStateLine(
        view: ChromeView.terminal,
        shortSide: 412,
        flags: {'land': '1', 'kb': '0', 'req': '0', 'term': '1', 'login': '1', 'a11y': '0', 'hidden': '1'},
      );
      expect(megawattScrubber.scrubText(line), line);
    });

    testWidgets('T07: opening, hiding and showing each log one row with every input', (tester) async {
      final h = await _harness();
      await _pump(tester, h);
      await _drag(tester, 300);
      await _drag(tester, -2000);
      await tester.pump();

      final logged = rows();
      expect(logged, hasLength(3), reason: '$logged');
      expect(logged[0], startsWith('open view=terminal sd=412 land=0 kb=0 pal=0 req=0 term=0 login=0 a11y=0 away=0'));
      expect(logged[0], endsWith('hidden=0'));
      expect(logged[1], allOf(startsWith('settle '), contains('away=1'), endsWith('hidden=1')));
      expect(logged[2], allOf(startsWith('settle '), contains('away=0'), endsWith('hidden=0')));
      await _tearDown(tester, h);
    });
  });
}

class _Sink implements TelemetrySink {
  final milestones = <TelemetryEnvelope>[];

  @override
  Future<void> init() async {}

  @override
  Future<void> sendMilestone(TelemetryEnvelope envelope) async => milestones.add(envelope);

  @override
  Future<void> sendError(TelemetryEnvelope envelope) async {}

  @override
  Future<void> reset() async {}

  @override
  Future<void> close() async {}
}
