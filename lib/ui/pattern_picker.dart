import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../patterns/pattern.dart';
import '../patterns/pattern_store.dart';
import 'pattern_preview.dart' show formatPatternDuration;

/// Lets you choose one of your patterns (recorded, imported, library, built-in),
/// filtered by My toys, with a search box.
Future<Pattern?> showPatternPicker(BuildContext context) => showModalBottomSheet<Pattern>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => const _PatternPicker(),
);

class _PatternPicker extends StatefulWidget {
  const _PatternPicker();

  @override
  State<_PatternPicker> createState() => _PatternPickerState();
}

class _PatternPickerState extends State<_PatternPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final store = context.watch<PatternStore>();
    final q = _query.trim().toLowerCase();
    bool match(Pattern p) =>
        q.isEmpty ||
        p.name.toLowerCase().contains(q) ||
        (p.toy?.toLowerCase().contains(q) ?? false) ||
        (p.author?.toLowerCase().contains(q) ?? false);
    final sections = <(String, List<Pattern>)>[
      ('My patterns', store.recorded.where(match).toList()),
      ('Imported', store.visibleImported.where(match).toList()),
      ('Lovense library', store.visibleLibrary.where(match).toList()),
      ('Built-in', store.builtIn.where(match).toList()),
    ];
    final theme = Theme.of(context);
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.8,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search patterns, toys or authors',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.only(bottom: 16 + MediaQuery.of(context).viewInsets.bottom),
              children: [
                for (final (title, list) in sections)
                  if (list.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text('$title (${list.length})', style: theme.textTheme.labelLarge),
                    ),
                    for (final p in list)
                      ListTile(
                        title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          [
                            if (p.author != null) 'by ${p.author}',
                            p.toy ?? 'Any toy',
                            formatPatternDuration(p.duration),
                          ].join(' · '),
                        ),
                        trailing: const Icon(Icons.play_arrow),
                        onTap: () => Navigator.pop(context, p),
                      ),
                  ],
                if (sections.every((s) => s.$2.isEmpty))
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: Text('No patterns match.')),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
