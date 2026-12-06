import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../ui/core/kit.dart';
import 'quote_format.dart';
import 'quote_tray.dart';

/// `1 comment`, `3 comments`.
String commentCountText(int n) => n == 1 ? '1 comment' : '$n comments';

/// F25: what sits just above the composer's input. While a quote is being
/// noted, its card (a glimpse of the quote and a × that drops it); else,
/// with comments waiting, one bar that opens them. [compact] (landscape with
/// the keyboard up): the card is one line and the bar a count.
class QuoteComposerStrip extends StatelessWidget {
  const QuoteComposerStrip({super.key, required this.comments, this.compact = false});

  final QuoteComments comments;
  final bool compact;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: comments,
    builder: (context, _) {
      final active = comments.active;
      final Widget? shown = active != null
          ? _ActiveCard(quote: active.quote, compact: compact, onCancel: comments.cancel)
          : comments.isNotEmpty
          ? _CommentsBar(count: comments.length, compact: compact, onTap: () => showCommentsSheet(context, comments))
          : null;
      return AnimatedSize(
        duration: Motion.of(context, Motion.expand),
        curve: Motion.easeOut,
        alignment: Alignment.bottomCenter,
        child: shown == null
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: EdgeInsets.only(bottom: compact ? Gap.xs : Gap.sm),
                child: shown,
              ),
      );
    },
  );
}

class _ActiveCard extends StatelessWidget {
  const _ActiveCard({required this.quote, required this.compact, required this.onCancel});

  final String quote;
  final bool compact;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Your note is on: ${spokenGlimpse(quote)}',
      child: DecoratedBox(
        key: const Key('quoteActiveCard'),
        decoration: BoxDecoration(
          color: ds.fill,
          borderRadius: BorderRadius.circular(Radii.sm),
          border: Border(left: BorderSide(color: ds.accentText, width: 3)),
        ),
        child: Row(
          crossAxisAlignment: compact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            const SizedBox(width: Gap.sm),
            Padding(
              padding: EdgeInsets.only(top: compact ? 0 : Gap.sm),
              child: Icon(LucideIcons.quote, size: IconSize.inline, color: ds.textMuted),
            ),
            const SizedBox(width: Gap.xs),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: compact ? Gap.xs : Gap.sm),
                child: ExcludeSemantics(
                  child: Text(
                    quote,
                    maxLines: compact ? 1 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: Type.caption.copyWith(color: ds.textMuted),
                  ),
                ),
              ),
            ),
            PressBuilder(
              key: const Key('quoteCancel'),
              onTap: onCancel,
              haptic: true,
              minTapSize: kMinTap,
              semanticLabel: 'Cancel this quote',
              builder: (context, pressed) => SizedBox(
                width: kMinTap,
                height: compact ? Gap.xl : kMinTap,
                child: Center(
                  child: Icon(LucideIcons.x, size: IconSize.row, color: pressed ? ds.text : ds.textSecondary),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CommentsBar extends StatelessWidget {
  const _CommentsBar({required this.count, required this.compact, required this.onTap});

  final int count;
  final bool compact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    final text = commentCountText(count);
    return Align(
      alignment: Alignment.centerLeft,
      child: PressBuilder(
        key: const Key('commentsBar'),
        onTap: onTap,
        haptic: true,
        minTapSize: compact ? Gap.xl : kMinTap,
        semanticLabel: '$text: show them',
        builder: (context, pressed) => DecoratedBox(
          decoration: BoxDecoration(color: ds.fill, borderRadius: BorderRadius.circular(Radii.pill)),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: Gap.md, vertical: compact ? Gap.hair : Gap.xs),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.messageSquareText, size: IconSize.inline, color: pressed ? ds.text : ds.textSecondary),
                const SizedBox(width: Gap.xs),
                Text(compact ? '$count' : text, style: Type.caption.copyWith(color: ds.textSecondary)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// F25: the comments waiting to be sent: each quote (a glimpse) and its
/// note. A tap on one opens it in the composer to edit; × removes it.
Future<void> showCommentsSheet(BuildContext context, QuoteComments comments) => showAppSheet<void>(
  context,
  builder: (ctx) => ListenableBuilder(
    listenable: comments,
    builder: (ctx, _) {
      final items = comments.items;
      return SheetScaffold(
        title: commentCountText(items.length),
        kind: SheetKind.list,
        actions: [
          if (items.length > 1)
            AppButton(
              label: 'Remove all',
              kind: AppButtonKind.secondary,
              expand: true,
              onPressed: () async {
                final sure = await showConfirmSheet(
                  ctx,
                  title: 'Remove all comments?',
                  message: 'The ${items.length} quotes and their notes are dropped.',
                  confirmLabel: 'Remove all',
                );
                if (!sure) return;
                comments.clear();
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
            ),
        ],
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(Gap.lg),
                child: Text('No comments', style: Type.compact.copyWith(color: ctx.ds.textMuted)),
              ),
            for (var i = 0; i < items.length; i++)
              _CommentRow(
                key: Key('commentRow$i'),
                index: i,
                comment: items[i],
                onEdit: () {
                  Navigator.of(ctx).pop();
                  comments.edit(i);
                },
                onRemove: () => comments.removeAt(i),
              ),
          ],
        ),
      );
    },
  ),
);

class _CommentRow extends StatelessWidget {
  const _CommentRow({
    super.key,
    required this.index,
    required this.comment,
    required this.onEdit,
    required this.onRemove,
  });

  final int index;
  final QuoteComment comment;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    final note = comment.note;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: PressBuilder(
            onTap: onEdit,
            haptic: true,
            minTapSize: kMinTap,
            semanticLabel:
                'Comment ${index + 1}: ${spokenGlimpse(comment.quote)}. '
                '${note.isEmpty ? 'No note' : 'Note: ${spokenGlimpse(note)}'}. Edit',
            builder: (context, pressed) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.md, vertical: Gap.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(LucideIcons.quote, size: IconSize.inline, color: ds.textMuted),
                      const SizedBox(width: Gap.xs),
                      Expanded(
                        child: Text(
                          comment.quote,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Type.caption.copyWith(color: ds.textMuted),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: Gap.xs),
                  Text(
                    note.isEmpty ? 'Quote only' : note,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Type.compact.copyWith(color: note.isEmpty ? ds.textMuted : ds.text),
                  ),
                ],
              ),
            ),
          ),
        ),
        PressBuilder(
          key: Key('commentRemove$index'),
          onTap: onRemove,
          haptic: true,
          minTapSize: kMinTap,
          semanticLabel: 'Remove comment ${index + 1}',
          builder: (context, pressed) => SizedBox.square(
            dimension: kMinTap,
            child: Center(
              child: Icon(LucideIcons.x, size: IconSize.row, color: pressed ? ds.text : ds.textSecondary),
            ),
          ),
        ),
      ],
    );
  }
}

/// F25: the mark on a transcript message that has comments: `💬 N`; a tap
/// opens the comments. Takes no room when it has none.
///
/// [part] is the text of the block it sits on, when a message is drawn as
/// several blocks: only the comments quoted from that block count there.
class QuoteMark extends StatelessWidget {
  const QuoteMark({super.key, required this.comments, required this.messageKey, this.part});

  final QuoteComments comments;
  final String messageKey;
  final String? part;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: comments,
    builder: (context, _) {
      final part = this.part;
      final n = part == null
          ? comments.countFor(messageKey)
          : comments.items.where((c) => c.messageKey == messageKey && quoteFromPart(c.quote, part)).length;
      if (n == 0) return const SizedBox.shrink();
      final ds = context.ds;
      return PressBuilder(
        key: Key('quoteMark:$messageKey'),
        onTap: () => unawaited(showCommentsSheet(context, comments)),
        minTapSize: kMinTap,
        semanticLabel: '${commentCountText(n)} on this message: show them',
        builder: (context, pressed) => DecoratedBox(
          decoration: BoxDecoration(
            color: ds.surface,
            border: Border.all(color: ds.border),
            borderRadius: BorderRadius.circular(Radii.pill),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.sm, vertical: Gap.hair),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.messageSquareText, size: IconSize.inline, color: ds.textSecondary),
                const SizedBox(width: Gap.xs),
                Text('$n', style: Type.caption.copyWith(color: ds.textSecondary)),
              ],
            ),
          ),
        ),
      );
    },
  );
}
