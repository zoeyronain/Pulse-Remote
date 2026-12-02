import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pulse_remote/ui/changelog_page.dart';

void main() {
  test('the changelog\'s newest release matches the app version in pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final appVersion = RegExp(r'^version:\s*([^+\s]+)', multiLine: true).firstMatch(pubspec)!.group(1);
    expect(changelogVersion(File('CHANGELOG.md').readAsStringSync()), appVersion);
  });

  test('parses headings, nested bullets with wrapped lines, and paragraphs', () {
    final blocks = parseChangelog('''
# Changelog

All notable changes,
on two lines.

## [1.1.0] - 2026-12-02

### Added

#### Toys
- First **bold** item
  wrapped here.
  - Nested `code` with a [link](https://x).
''');
    expect(
      [for (final b in blocks) b.kind],
      [
        BlockKind.title,
        BlockKind.paragraph,
        BlockKind.release,
        BlockKind.section,
        BlockKind.subsection,
        BlockKind.bullet,
        BlockKind.bullet,
      ],
    );
    expect(blocks[1].text, 'All notable changes, on two lines.');
    expect(blocks[5].text, 'First **bold** item wrapped here.');
    expect(blocks[6].indent, 1);
    final spans = inlineSpans(blocks[6].text, null);
    expect(spans.map((s) => (s as TextSpan).text).join(), 'Nested code with a link.');
  });

  test('a blank line ends a bullet, so a following paragraph stands alone', () {
    final blocks = parseChangelog('- item\n\nA paragraph\nwrapped.\n- next');
    expect(
      [for (final b in blocks) (b.kind, b.text)],
      [(BlockKind.bullet, 'item'), (BlockKind.paragraph, 'A paragraph wrapped.'), (BlockKind.bullet, 'next')],
    );
  });

  test('the real CHANGELOG.md parses into readable blocks', () {
    final blocks = parseChangelog(File('CHANGELOG.md').readAsStringSync());
    expect(blocks.first.kind, BlockKind.title);
    expect(blocks.where((b) => b.kind == BlockKind.release), isNotEmpty);
    expect(blocks.where((b) => b.kind == BlockKind.bullet).length, greaterThan(20));
    expect(blocks.any((b) => b.text.contains('\n')), isFalse);
  });

  testWidgets('the changelog page shows the release and items', (tester) async {
    await tester.pumpWidget(MaterialApp(home: ChangelogPage(markdown: File('CHANGELOG.md').readAsStringSync())));
    await tester.pumpAndSettle();
    expect(find.text('Changelog'), findsWidgets);
    expect(find.textContaining('1.1.0'), findsWidgets);
  });
}
