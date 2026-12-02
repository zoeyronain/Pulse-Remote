import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// CHANGELOG.md, bundled as an asset (see pubspec.yaml).
const changelogAsset = 'CHANGELOG.md';

/// The newest release in the changelog, e.g. "1.1.0", or null.
String? changelogVersion(String markdown) =>
    RegExp(r'^## \[([^\]]+)\]', multiLine: true).firstMatch(markdown)?.group(1);

Future<String> loadChangelog() => rootBundle.loadString(changelogAsset);

void openChangelog(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ChangelogPage()));

/// Shows the bundled changelog.
class ChangelogPage extends StatelessWidget {
  const ChangelogPage({super.key, this.markdown});

  /// Tests pass the text; otherwise it's loaded from the bundle.
  final String? markdown;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Changelog')),
    body: FutureBuilder<String>(
      future: markdown != null ? Future.value(markdown) : loadChangelog(),
      builder: (context, snap) {
        if (snap.hasError) return const Center(child: Text('The changelog could not be loaded.'));
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        final blocks = parseChangelog(snap.data!);
        return SelectionArea(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            itemCount: blocks.length,
            itemBuilder: (context, i) => _BlockView(blocks[i]),
          ),
        );
      },
    ),
  );
}

enum BlockKind { title, release, section, subsection, paragraph, bullet }

/// One line-level piece of the changelog.
class ChangelogBlock {
  const ChangelogBlock(this.kind, this.text, {this.indent = 0});
  final BlockKind kind;
  final String text;

  /// Nesting level for bullets (0 = top level).
  final int indent;
}

/// Splits the changelog's Markdown into headings, bullets and paragraphs.
/// Handles what CHANGELOG.md uses: #-headings, nested "- " bullets with
/// wrapped lines, and plain paragraphs.
List<ChangelogBlock> parseChangelog(String markdown) {
  final out = <ChangelogBlock>[];
  final heading = RegExp(r'^(#{1,4})\s+(.*)$');
  final bullet = RegExp(r'^(\s*)[-*]\s+(.*)$');
  // Whether the next plain line continues the last bullet or paragraph.
  var open = false;
  for (final raw in markdown.split('\n')) {
    final line = raw.trimRight();
    if (line.trim().isEmpty) {
      open = false; // a blank line ends a paragraph or bullet
      continue;
    }
    final h = heading.firstMatch(line);
    if (h != null) {
      final kind = switch (h.group(1)!.length) {
        1 => BlockKind.title,
        2 => BlockKind.release,
        3 => BlockKind.section,
        _ => BlockKind.subsection,
      };
      out.add(ChangelogBlock(kind, h.group(2)!.trim()));
      open = false;
      continue;
    }
    final b = bullet.firstMatch(line);
    if (b != null) {
      out.add(ChangelogBlock(BlockKind.bullet, b.group(2)!.trim(), indent: b.group(1)!.length ~/ 2));
      open = true;
      continue;
    }
    if (open) {
      final last = out.last;
      out[out.length - 1] = ChangelogBlock(last.kind, '${last.text} ${line.trim()}', indent: last.indent);
    } else {
      out.add(ChangelogBlock(BlockKind.paragraph, line.trim()));
      open = true;
    }
  }
  return [
    for (final b in out)
      if (b.text.isNotEmpty) b,
  ];
}

/// **bold**, `code` and [links](url) (shown as their text).
List<InlineSpan> inlineSpans(String text, TextStyle? code) {
  final token = RegExp(r'\*\*(.+?)\*\*|`([^`]+)`|\[([^\]]+)\]\([^)]*\)');
  final spans = <InlineSpan>[];
  var at = 0;
  for (final m in token.allMatches(text)) {
    if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
    if (m.group(1) != null) {
      spans.add(
        TextSpan(
          text: m.group(1),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      );
    } else if (m.group(2) != null) {
      spans.add(TextSpan(text: m.group(2), style: code));
    } else {
      spans.add(
        TextSpan(
          text: m.group(3),
          style: const TextStyle(decoration: TextDecoration.underline),
        ),
      );
    }
    at = m.end;
  }
  if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
  return spans;
}

class _BlockView extends StatelessWidget {
  const _BlockView(this.block);
  final ChangelogBlock block;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = theme.textTheme;
    final code = TextStyle(
      fontFamily: 'monospace',
      fontSize: (t.bodyMedium?.fontSize ?? 14) * 0.9,
      backgroundColor: theme.colorScheme.surfaceContainerHighest,
    );
    Widget rich(TextStyle? style) => Text.rich(TextSpan(style: style, children: inlineSpans(block.text, code)));
    return switch (block.kind) {
      BlockKind.title => Padding(padding: const EdgeInsets.only(bottom: 8), child: rich(t.headlineSmall)),
      BlockKind.release => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 4),
        child: rich(t.titleLarge?.copyWith(color: theme.colorScheme.primary)),
      ),
      BlockKind.section => Padding(padding: const EdgeInsets.only(top: 16, bottom: 4), child: rich(t.titleMedium)),
      BlockKind.subsection => Padding(padding: const EdgeInsets.only(top: 12, bottom: 4), child: rich(t.titleSmall)),
      BlockKind.paragraph => Padding(padding: const EdgeInsets.only(bottom: 8), child: rich(t.bodyMedium)),
      BlockKind.bullet => Padding(
        padding: EdgeInsets.only(left: 4 + 16.0 * block.indent, bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 16, child: Text(block.indent == 0 ? '•' : '◦', style: t.bodyMedium)),
            Expanded(child: rich(t.bodyMedium)),
          ],
        ),
      ),
    };
  }
}
