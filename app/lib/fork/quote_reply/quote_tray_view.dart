import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../ui/core/kit.dart';
import 'quote_format.dart';
import 'quote_tray.dart';

const _chipMaxWidth = 220.0;

/// F25: the quotes that go out ahead of the draft, above the field: one row
/// of chips (it scrolls sideways, so it never grows taller), each with a
/// glimpse of its first line and a ×. Takes no room when nothing is quoted.
class QuoteTrayView extends StatelessWidget {
  const QuoteTrayView({super.key, required this.tray});

  final QuoteTray tray;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: tray,
    builder: (context, _) {
      final items = tray.items;
      return AnimatedSize(
        duration: Motion.of(context, Motion.expand),
        curve: Motion.easeOut,
        alignment: Alignment.topCenter,
        child: items.isEmpty
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.only(bottom: Gap.sm),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (var i = 0; i < items.length; i++)
                        Padding(
                          key: ValueKey('quote:${items[i].hashCode}:$i'),
                          padding: const EdgeInsets.only(right: Gap.sm),
                          child: _QuoteChip(
                            index: i,
                            count: items.length,
                            quote: items[i],
                            onRemove: () => tray.removeAt(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
      );
    },
  );
}

class _QuoteChip extends StatelessWidget {
  const _QuoteChip({required this.index, required this.count, required this.quote, required this.onRemove});

  final int index;
  final int count;
  final String quote;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final ds = context.ds;
    final spoken = quote.length > 80 ? '${quote.substring(0, 80)}…' : quote;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: 'Quote ${index + 1} of $count: $spoken',
      child: DecoratedBox(
        key: Key('quoteChip$index'),
        decoration: BoxDecoration(color: ds.fill, borderRadius: BorderRadius.circular(Radii.sm)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kMinTap, maxWidth: _chipMaxWidth),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: Gap.sm),
              Icon(LucideIcons.quote, size: IconSize.inline, color: ds.textMuted),
              const SizedBox(width: Gap.xs),
              Flexible(
                child: ExcludeSemantics(
                  child: Text(
                    quoteGlimpse(quote),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Type.compact.copyWith(color: ds.text),
                  ),
                ),
              ),
              PressBuilder(
                key: Key('quoteRemove$index'),
                onTap: onRemove,
                haptic: true,
                minTapSize: kMinTap,
                semanticLabel: 'Remove quote ${index + 1}',
                builder: (context, pressed) => SizedBox.square(
                  dimension: kMinTap,
                  child: Center(
                    child: Icon(LucideIcons.x, size: IconSize.row, color: pressed ? ds.text : ds.textSecondary),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// F25: the compact layout's stand-in for the chips (landscape with the
/// keyboard up has no room for them): one quiet line, so what goes along is
/// never hidden. Takes no room when nothing is quoted.
class QuoteCount extends StatelessWidget {
  const QuoteCount({super.key, required this.tray});

  final QuoteTray tray;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: tray,
    builder: (context, _) {
      final n = tray.length;
      if (n == 0) return const SizedBox.shrink();
      final ds = context.ds;
      return Padding(
        padding: const EdgeInsets.only(bottom: Gap.xs),
        child: Row(
          children: [
            Icon(LucideIcons.quote, size: IconSize.inline, color: ds.textMuted),
            const SizedBox(width: Gap.xs),
            Text(quoteCountText(n), style: Type.caption.copyWith(color: ds.textMuted)),
          ],
        ),
      );
    },
  );
}

/// `1 quote`, `2 quotes`.
String quoteCountText(int n) => n == 1 ? '1 quote' : '$n quotes';
