import 'dart:convert';

import 'pattern.dart';

/// Reads patterns in Lovense's text format:
///
/// ```text
/// V:1;T:Edge;F:v1,v2;S:100;A:y;#
/// 0,0;6,0;20,1;20,4;…
/// ```
///
/// The header (before `#`) holds `;`-separated `key:value` fields: `F` lists
/// the channel functions and `S` is the step length in ms. The body has one
/// frame per `;`, with one comma-separated level per function.
class LovensePatternFormat {
  /// Parses one pattern, or returns null if [raw] holds no usable frames.
  static Pattern? parse(
    String raw, {
    required String name,
    String? author,
    PatternSource source = PatternSource.imported,
  }) {
    final hash = raw.indexOf('#');
    if (hash < 0) return null;

    final header = <String, String>{};
    for (final field in raw.substring(0, hash).split(';')) {
      final colon = field.indexOf(':');
      if (colon > 0) header[field.substring(0, colon).trim()] = field.substring(colon + 1).trim();
    }

    var functions = (header['F'] ?? 'v').split(',').map((f) => f.trim()).where((f) => f.isNotEmpty).toList();
    if (functions.isEmpty) functions = ['v'];
    final stepMs = int.tryParse(header['S'] ?? '') ?? 100;

    final frames = <List<int>>[];
    for (final token in raw.substring(hash + 1).split(';')) {
      final t = token.trim();
      if (t.isEmpty) continue;
      final values = [for (final v in t.split(',')) int.tryParse(v.trim()) ?? 0];
      frames.add(values);
    }
    if (frames.isEmpty) return null;

    return Pattern.channels(
      name: name,
      functions: functions,
      frames: frames,
      stepMs: stepMs.clamp(20, 5000),
      source: source,
      author: author,
      toy: toyDisplayName(header['T'] ?? ''),
    );
  }

  static const _toyNameOverrides = {'xmachine': 'XMachine', 'mini xmachine': 'Mini XMachine'};

  /// Normalises the header's `T:` value: `edge` → `Edge`, `nora 2` →
  /// `Nora 2`, `LVS-Domi` → `Domi`. Returns null when no device is named.
  static String? toyDisplayName(String raw) {
    final t = raw.trim().replaceFirst(RegExp(r'^(LVS|LOVE)-', caseSensitive: false), '').trim();
    if (t.isEmpty) return null;
    final lower = t.toLowerCase();
    return _toyNameOverrides[lower] ??
        lower.split(RegExp(r'\s+')).map((w) => w[0].toUpperCase() + w.substring(1)).join(' ');
  }

  /// Export labels that are just a file hash, e.g. `da0f…896f.ta`.
  static final _hashLabel = RegExp(r'^[0-9a-fA-F]{32}(\.\w+)?$');

  /// Turns `new_year_count_down` into `New year count down`.
  static String prettyName(String name) {
    final s = name.replaceAll('_', ' ').trim();
    return s.isEmpty ? 'Untitled' : s[0].toUpperCase() + s.substring(1);
  }

  /// Imports a file's text: either a JSON list of `{name, author, raw}`
  /// records, or a single raw pattern ([fallbackName] names it).
  static ImportResult importText(
    String text, {
    String fallbackName = 'Imported pattern',
    PatternSource source = PatternSource.imported,
  }) {
    final trimmed = text.trimLeft();
    if (!trimmed.startsWith('[') && !trimmed.startsWith('{')) {
      final p = parse(text, name: fallbackName, source: source);
      return ImportResult(p == null ? [] : [p], p == null ? 1 : 0);
    }

    final decoded = jsonDecode(trimmed);
    final records = decoded is List ? decoded : [decoded];
    final patterns = <Pattern>[];
    final seen = <String>{};
    var skipped = 0;
    for (final r in records) {
      if (r is! Map || r['raw'] is! String) {
        skipped++;
        continue;
      }
      final author = (r['author'] as String?)?.trim();
      // Exports name the pattern `name` or `label`; hash labels get a name below.
      final label = (r['name'] ?? r['label']) as String? ?? '';
      final p = parse(
        r['raw'] as String,
        name: label.trim().isEmpty || _hashLabel.hasMatch(label) ? '' : prettyName(label),
        author: author == null || author.isEmpty ? null : author,
        source: source,
      );
      // Skip empty records and exact duplicates (same name and data).
      if (p == null || !seen.add('${p.name}|${r['raw']}')) {
        skipped++;
        continue;
      }
      // When the header names no device, use the record's `toy` field.
      final recordToy = r['toy'] is String ? toyDisplayName(r['toy'] as String) : null;
      patterns.add(p.toy == null && recordToy != null ? p.withToy(recordToy) : p);
    }
    return ImportResult(_nameUnnamed(patterns), skipped);
  }

  /// Gives unnamed patterns a name from their device: `Edge pattern 3`.
  static List<Pattern> _nameUnnamed(List<Pattern> patterns) {
    final counts = <String, int>{};
    return [
      for (final p in patterns)
        if (p.name.isNotEmpty)
          p
        else
          () {
            final base = p.toy == null ? 'Pattern' : '${p.toy} pattern';
            final n = counts[base] = (counts[base] ?? 0) + 1;
            return Pattern.channels(
              name: '$base $n',
              functions: p.functions,
              frames: p.frames,
              stepMs: p.stepMs,
              source: p.source,
              author: p.author,
              toy: p.toy,
            );
          }(),
    ];
  }
}

class ImportResult {
  const ImportResult(this.patterns, this.skipped);
  final List<Pattern> patterns;
  final int skipped;
}
