import 'package:flutter/material.dart';

import 'config/concealer_config.dart';
import 'document_style.dart';
import 'norg/ast.dart';
import 'norg/structure.dart';
import 'norg/targets.dart';

// The headings of each parsed note, collected once instead of on every build.
final _headings = Expando<List<Heading>>();

class HeadingOutline extends StatelessWidget {
  const HeadingOutline({
    super.key,
    required this.blocks,
    required this.onSelect,
    this.scrollable = false,
  });

  final List<Block> blocks;
  final ValueChanged<int> onSelect;
  // A scrollable outline builds only the visible headings.
  final bool scrollable;

  @override
  Widget build(BuildContext context) {
    final style = DocumentStyle.of(context);
    final headings = _headings[blocks] ??= headingsOf(blocks).toList();
    Widget entry(Heading heading) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onSelect(heading.line),
      child: Padding(
        padding: EdgeInsets.only(
          left: (heading.level - 1) * style.charWidth,
          bottom: 2,
        ),
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text:
                    '${iconForLevel(style.icons.headingIcons, heading.level)} ',
                style: style.group('@neorg.headings.${heading.level}.prefix'),
              ),
              TextSpan(
                text: plainText(heading.title),
                style: style.group(
                  '@neorg.links.location.heading.${heading.level}',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (scrollable) {
      return ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: headings.length,
        itemBuilder: (context, index) => entry(headings[index]),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [for (final heading in headings) entry(heading)],
    );
  }
}
