// F24: message text uses the full width on a phone (short side under 600 dp);
// a tablet keeps the reading column. Each test name starts with its spec id.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:herdr_mobile/ui/core/kit.dart';
import 'package:herdr_mobile/ui/features/agent_session/agent_session_screen.dart';
import 'package:herdr_mobile/ui/features/agent_session/transcript_view.dart';
import 'package:herdr_mobile/ui/render/markdown/markdown.dart';
import 'package:herdr_mobile/ui/render/markdown/md_code_block.dart';

import '../support/fake_agent_session.dart';

const _long = 'A long paragraph of words. ';

void _screen(WidgetTester tester, Size size) {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

/// A paragraph, a list and a code block in a 16 px padded page.
Future<void> _pumpBlocks(WidgetTester tester, Size size) async {
  _screen(tester, size);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MdBlockView(block: parseMd(_long * 40).blocks.single),
              MdBlockView(block: parseMd('- a list item that also is long. ' * 30).blocks.single),
              MdBlockView(block: parseMd('```\ncode\n```').blocks.single),
            ],
          ),
        ),
      ),
    ),
  );
}

Finder _paragraph() =>
    find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith('A long paragraph'));

void main() {
  testWidgets('W01: a phone on its side shows a long paragraph across the full width', (tester) async {
    await _pumpBlocks(tester, const Size(892, 412));
    final width = 892 - 32.0;
    expect(tester.getSize(_paragraph()).width, greaterThan(width - 24));
    expect(tester.getSize(_paragraph()).width, greaterThan(560));
    expect(tester.getSize(find.byType(MdCodeBlock)).width, width);
  });

  testWidgets('W02: a tablet keeps text at the reading width', (tester) async {
    await _pumpBlocks(tester, const Size(1280, 800));
    expect(tester.getSize(_paragraph()).width, lessThanOrEqualTo(560));
    expect(tester.getSize(_paragraph()).width, greaterThan(500));
    expect(tester.getSize(find.byType(MdCodeBlock)).width, 1280 - 32.0);
  });

  testWidgets('W03: a phone in portrait is unchanged (text fills the narrow width)', (tester) async {
    await _pumpBlocks(tester, const Size(412, 892));
    final width = 412 - 32.0;
    expect(tester.getSize(_paragraph()).width, greaterThan(width - 24));
    expect(tester.getSize(_paragraph()).width, lessThanOrEqualTo(width));
  });

  testWidgets('W04: in the chat screen on a phone on its side, agent text and the user bubble span the transcript', (
    tester,
  ) async {
    _screen(tester, const Size(892, 412));
    final session = FakeAgentSession(
      state: stateWith(items: [agentMsg('a0', _long * 40), userMsg('u0', 'A long question of words. ' * 12)]),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: AgentSessionScreen(key: ObjectKey(session), session: session),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    final transcript = tester.getSize(find.byType(TranscriptView)).width;
    expect(transcript, greaterThan(800));
    expect(tester.getSize(_paragraph()).width, greaterThan(transcript - 64));
    // The user's bubble had no cap before F24 and still spans the transcript.
    final question = find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().startsWith('A long question'));
    expect(tester.getSize(question).width, greaterThan(transcript - 96));
  });
}
