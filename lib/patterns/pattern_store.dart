import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'lovense_pattern_format.dart';
import 'pattern.dart';

/// Built-in patterns plus the user's saved ones (kept on the device).
class PatternStore extends ChangeNotifier {
  static const _key = 'custom_patterns_v1';

  final List<Pattern> builtIn = builtInPatterns();
  List<Pattern> custom = [];

  /// Lovense shared patterns bundled with the app (assets/patterns/).
  List<Pattern> library = [];

  static const libraryAsset = 'assets/patterns/lovense_shared.json';

  List<Pattern> get recorded => custom.where((p) => p.source != PatternSource.imported).toList();
  List<Pattern> get imported => custom.where((p) => p.source == PatternSource.imported).toList();

  static String _identity(Pattern p) => jsonEncode([p.name.trim(), p.functions, p.frames, p.stepMs]);

  /// [patterns] without exact repeats (same name and same steps), first kept.
  /// Different patterns that share a name, or the same steps under another
  /// name, are all kept.
  static List<Pattern> withoutDuplicates(Iterable<Pattern> patterns) {
    final seen = <String>{};
    return [
      for (final p in patterns)
        if (seen.add(_identity(p))) p,
    ];
  }

  /// Adds [patterns], skipping any already saved or already in the library.
  /// Returns how many were added.
  Future<int> importPatterns(List<Pattern> patterns) async {
    final have = {
      for (final p in [...library, ...custom]) _identity(p),
    };
    final fresh = [
      for (final p in patterns)
        if (have.add(_identity(p))) p,
    ];
    if (fresh.isEmpty) return 0;
    custom = [...custom, ...fresh];
    notifyListeners();
    await _save();
    return fresh.length;
  }

  Future<void> deleteImported() async {
    custom = recorded;
    notifyListeners();
    await _save();
  }

  Future<void> load() async {
    try {
      final text = await rootBundle.loadString(libraryAsset);
      library = withoutDuplicates(LovensePatternFormat.importText(text, source: PatternSource.library).patterns);
    } catch (e) {
      debugPrint('Pattern library not loaded: $e');
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw != null) {
      try {
        final saved = Pattern.decodeList(raw);
        custom = withoutDuplicates(saved);
        // Clean up repeats saved by older versions.
        if (custom.length != saved.length) await _save();
      } catch (e) {
        debugPrint('Ignoring unreadable saved patterns: $e');
      }
    }
    notifyListeners();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, Pattern.encodeList(custom));
  }

  Future<void> add(Pattern p) async {
    custom = [p, ...custom.where((c) => c.name != p.name || c.source != p.source)];
    notifyListeners();
    await _save();
  }

  Future<void> delete(Pattern p) async {
    custom = custom.where((c) => c != p).toList();
    notifyListeners();
    await _save();
  }
}
