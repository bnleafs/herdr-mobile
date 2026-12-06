import 'package:flutter/material.dart';

import '../../ui/core/kit.dart';
import 'quote_format.dart';
import 'quote_tray.dart';
import 'quote_tray_view.dart' show quoteCountText;

/// F25: the selection toolbar's `Quote reply`, or null where it has no place:
/// no composer above [context] (a subagent's transcript), nothing but
/// whitespace selected, or a session that cannot be answered ([canReply]).
///
/// [context] is the transcript's own, not the toolbar's (that one is built
/// in the root overlay, above the screen's scopes).
ContextMenuButtonItem? quoteMenuItem(
  BuildContext context, {
  required String? selected,
  required bool canReply,
  required SelectableRegionState region,
}) {
  final tray = QuoteScope.find(context);
  if (tray == null || !canReply || selected == null || selected.trim().isEmpty) return null;
  return ContextMenuButtonItem(
    label: 'Quote reply',
    onPressed: () {
      // Taken first: clearing the selection reports it gone.
      final text = selected;
      final outcome = tray.add(text);
      if (outcome == QuoteAdd.full) {
        region.hideToolbar();
        showToast(context, 'Up to $maxQuotes quotes. Send or remove one first.');
        return;
      }
      region
        ..hideToolbar()
        ..clearSelection();
      showToast(context, switch (outcome) {
        QuoteAdd.duplicate => 'Already quoted',
        QuoteAdd.blank => 'Nothing to quote',
        QuoteAdd.cut => 'Long quote shortened · ${quoteCountText(tray.length)} waiting',
        _ => 'Quoted · ${tray.length} waiting',
      });
    },
  );
}
