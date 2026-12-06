import 'package:flutter/material.dart';

import '../../ui/core/kit.dart';
import 'quote_format.dart';
import 'quote_tray.dart';

/// F25: the selection toolbar's `Quote reply`, or null where it has no place:
/// no composer above [context] (a subagent's transcript), nothing but
/// whitespace selected, or a session that cannot be answered ([canReply]).
///
/// A tap makes the selection the active quote: the composer's input becomes
/// its note (focused, keyboard up). [messageKey] is the message the press was
/// on, for its mark.
///
/// [context] is the transcript's own, not the toolbar's (that one is built
/// in the root overlay, above the screen's scopes).
ContextMenuButtonItem? quoteMenuItem(
  BuildContext context, {
  required String? selected,
  required bool canReply,
  required String? messageKey,
  required SelectableRegionState region,
}) {
  final comments = QuoteScope.find(context);
  if (comments == null || !canReply || selected == null || selected.trim().isEmpty) return null;
  return ContextMenuButtonItem(
    label: 'Quote reply',
    onPressed: () {
      // Taken first: clearing the selection reports it gone.
      final text = selected;
      region
        ..hideToolbar()
        ..clearSelection();
      switch (comments.begin(text, messageKey: messageKey)) {
        case QuoteAdd.full:
          showToast(context, 'Up to $maxQuotes comments. Send or remove one first.');
        case QuoteAdd.cut:
          showToast(context, 'Long quote shortened');
        case QuoteAdd.added || QuoteAdd.duplicate || QuoteAdd.blank:
          break;
      }
    },
  );
}
