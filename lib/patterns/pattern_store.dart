import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import '../protocol/lovense_protocol.dart';
import 'lovense_pattern_format.dart';
import 'pattern.dart';

/// Built-in patterns plus the user's saved ones (kept on the device).
class PatternStore extends ChangeNotifier {
  static const _key = 'custom_patterns_v1';
  static const _myToysKey = 'my_toys_v1';
  static const _anyToyKey = 'my_toys_include_any';

  /// Toys whose library patterns you want to see (lower-case names, e.g.
  /// `edge`). Empty shows every toy.
  Set<String> myToys = {};

  /// With [myToys] set, also show library patterns made for no specific toy.
  bool includeAnyToy = true;

  /// How many library and imported patterns each toy has, keyed by display
  /// name (one entry per toy, whatever the case), most patterns first.
  Map<String, int> get toyCounts {
    final names = <String, String>{};
    final counts = <String, int>{};
    for (final p in [...library, ...imported]) {
      final toy = p.toy;
      if (toy == null) continue;
      final name = names.putIfAbsent(toy.toLowerCase(), () => toy);
      counts.update(name, (n) => n + 1, ifAbsent: () => 1);
    }
    final sorted = counts.keys.toList()..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    return {for (final t in sorted) t: counts[t]!};
  }

  /// Every Lovense toy Pulse Remote knows, by name (e.g. `Hush`, `Lush`).
  static final List<String> lovenseToys = {
    for (final m in toyCatalog.values)
      if (!m.name.contains('(')) m.name,
  }.toList()..sort();

  /// Every toy you can pick in My toys: the ones with library or imported
  /// patterns first (most patterns first), then every other Lovense toy, A–Z.
  List<String> get toys {
    final withPatterns = toyCounts.keys.toList();
    final have = {for (final t in withPatterns) t.toLowerCase()};
    return [
      ...withPatterns,
      for (final t in lovenseToys)
        if (!have.contains(t.toLowerCase())) t,
    ];
  }

  bool _shows(Pattern p) => myToys.isEmpty || (p.toy == null ? includeAnyToy : myToys.contains(p.toy!.toLowerCase()));

  /// The library filtered to [myToys].
  List<Pattern> get visibleLibrary => library.where(_shows).toList();

  /// Imported patterns filtered to [myToys].
  List<Pattern> get visibleImported => imported.where(_shows).toList();

  Future<void> setMyToys(Set<String> toys, {bool? includeAny}) async {
    myToys = {for (final t in toys) t.toLowerCase()};
    if (includeAny != null) includeAnyToy = includeAny;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_myToysKey, myToys.toList()..sort());
    await prefs.setBool(_anyToyKey, includeAnyToy);
  }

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

  /// Whether [p] (same name and data) is already saved or in the library.
  bool has(Pattern p) {
    final id = _identity(p);
    return library.any((q) => _identity(q) == id) || custom.any((q) => _identity(q) == id);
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
    myToys = {...?prefs.getStringList(_myToysKey)};
    includeAnyToy = prefs.getBool(_anyToyKey) ?? true;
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
