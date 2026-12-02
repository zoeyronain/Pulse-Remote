import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:saf_stream/saf_stream.dart';
import 'package:saf_util/saf_util.dart';
import 'package:sqlite3/sqlite3.dart';

import 'lovense_pattern_format.dart';
import 'pattern.dart';

/// One file or folder in a [LovenseDataFolder].
class DataEntry {
  const DataEntry({required this.id, required this.name, required this.isDir, this.length = 0, this.modified});

  /// How the folder finds it again (a path or a content:// URI).
  final String id;
  final String name;
  final bool isDir;
  final int length;
  final DateTime? modified;
}

/// Read-only access to a copy of (or a window into) the Lovense Remote app's
/// data folder.
abstract class LovenseDataFolder {
  DataEntry get root;
  Future<List<DataEntry>> list(DataEntry dir);

  /// The first [count] bytes, or the whole file.
  Future<Uint8List> read(DataEntry file, {int? count});
}

/// A folder on this device's file system (tests, desktop).
class LocalDataFolder implements LovenseDataFolder {
  LocalDataFolder(String path) : root = DataEntry(id: path, name: path.split(Platform.pathSeparator).last, isDir: true);

  @override
  final DataEntry root;

  @override
  Future<List<DataEntry>> list(DataEntry dir) async => [
    for (final e in Directory(dir.id).listSync(followLinks: false))
      if (e is File || e is Directory)
        DataEntry(
          id: e.path,
          name: e.uri.pathSegments.lastWhere((s) => s.isNotEmpty),
          isDir: e is Directory,
          length: e is File ? e.lengthSync() : 0,
          modified: e.statSync().modified,
        ),
  ];

  @override
  Future<Uint8List> read(DataEntry file, {int? count}) async {
    final f = File(file.id).openSync();
    try {
      return f.readSync(count ?? f.lengthSync());
    } finally {
      f.closeSync();
    }
  }
}

/// A folder picked with Android's folder picker (the Storage Access
/// Framework). With LSPatch's "Expose Private Data", the patched Lovense
/// Remote app appears there as a location.
class SafDataFolder implements LovenseDataFolder {
  SafDataFolder(String treeUri, {String name = 'Lovense Remote'})
    : root = DataEntry(id: treeUri, name: name, isDir: true);

  static final _util = SafUtil();
  static final _stream = SafStream();

  @override
  final DataEntry root;

  @override
  Future<List<DataEntry>> list(DataEntry dir) async => [
    for (final f in await _util.list(dir.id))
      DataEntry(
        id: f.uri,
        name: f.name,
        isDir: f.isDir,
        length: f.length,
        modified: f.lastModified > 0 ? DateTime.fromMillisecondsSinceEpoch(f.lastModified) : null,
      ),
  ];

  @override
  Future<Uint8List> read(DataEntry file, {int? count}) => _stream.readFileBytes(file.id, start: 0, count: count);

  /// Download, where copied pattern files (Download/lovense_files) go.
  static const downloadUri = 'content://com.android.externalstorage.documents/document/primary%3ADownload';

  /// Shows the folder picker, starting at [initialUri]; null when cancelled.
  static Future<SafDataFolder?> pick({String? initialUri}) async {
    final dir = await _util.pickDirectory(persistablePermission: true, initialUri: initialUri);
    return dir == null ? null : SafDataFolder(dir.uri, name: dir.name);
  }
}

/// Several folders read as one, e.g. the app's private data (for
/// `wear.db`) and `Android/data/com.lovense.wear/files` (pattern files).
class MergedDataFolder implements LovenseDataFolder {
  MergedDataFolder(this.parts);

  final List<LovenseDataFolder> parts;

  @override
  final DataEntry root = const DataEntry(id: '*', name: '', isDir: true);

  DataEntry _tag(int i, DataEntry e) =>
      DataEntry(id: '$i|${e.id}', name: e.name, isDir: e.isDir, length: e.length, modified: e.modified);

  (int, DataEntry) _untag(DataEntry e) {
    final bar = e.id.indexOf('|');
    final i = int.parse(e.id.substring(0, bar));
    return (i, DataEntry(id: e.id.substring(bar + 1), name: e.name, isDir: e.isDir, length: e.length));
  }

  @override
  Future<List<DataEntry>> list(DataEntry dir) async {
    if (dir.id == root.id) return [for (var i = 0; i < parts.length; i++) _tag(i, parts[i].root)];
    final (i, inner) = _untag(dir);
    return [for (final e in await parts[i].list(inner)) _tag(i, e)];
  }

  @override
  Future<Uint8List> read(DataEntry file, {int? count}) {
    final (i, inner) = _untag(file);
    return parts[i].read(inner, count: count);
  }
}

/// A pattern found in the Lovense app's data.
class FoundPattern {
  const FoundPattern({required this.pattern, required this.saved, this.playlists = const [], this.modified});

  final Pattern pattern;

  /// In the app's saved patterns ("My patterns"), with its real name. False
  /// for patterns only previewed or downloaded (cached, no name).
  final bool saved;
  final List<String> playlists;
  final DateTime? modified;
}

class LovenseScanResult {
  const LovenseScanResult({required this.patterns, required this.foundDatabase, required this.filesChecked});
  final List<FoundPattern> patterns;
  final bool foundDatabase;
  final int filesChecked;
}

/// Finds patterns in the Lovense Remote app's data: names, authors and toys
/// from `databases/wear.db`, pattern data from `files/wear/pattern/` and
/// `files/wear/cache/`. Mirrors tool/extract_lovense_patterns.py.
class LovenseAppReader {
  LovenseAppReader(this.folder);

  final LovenseDataFolder folder;

  /// Folders that never hold patterns (and can be large): skipped.
  static const _skip = {
    'code_cache',
    'app_webview',
    'app_flutter',
    'lib',
    'no_backup',
    'shared_prefs',
    'replace_source',
    'manager_backup',
    'app_textures',
    'app_mmkv',
    'image_cache',
  };
  static const _maxDepth = 7;
  static const _maxFiles = 8000;
  static const _maxPatternBytes = 20 * 1024 * 1024;
  static final _hash = RegExp('[0-9a-fA-F]{32}');
  static final _header = RegExp(r'^\s*V:\d');

  Future<LovenseScanResult> scan({void Function(int checked)? onProgress}) async {
    final files = <DataEntry>[];
    final dbs = <(DataEntry, String)>[];
    final wal = <String, DataEntry>{};
    var checked = 0;

    Future<void> walk(DataEntry dir, int depth) async {
      if (depth > _maxDepth || checked >= _maxFiles) return;
      final List<DataEntry> entries;
      try {
        entries = await folder.list(dir);
      } catch (_) {
        return; // unreadable folder: skip it
      }
      for (final e in entries) {
        if (checked >= _maxFiles) return;
        if (e.isDir) {
          if (!_skip.contains(e.name)) await walk(e, depth + 1);
        } else if (e.name == 'wear.db') {
          dbs.add((e, dir.id));
        } else if (e.name == 'wear.db-wal') {
          wal[dir.id] = e;
        } else if (e.length > 0 && e.length <= _maxPatternBytes) {
          checked++;
          if (checked % 25 == 0) onProgress?.call(checked);
          try {
            final head = await folder.read(e, count: 16);
            if (_header.hasMatch(latin1.decode(head, allowInvalid: true))) files.add(e);
          } catch (_) {}
        }
      }
    }

    await walk(folder.root, 0);
    onProgress?.call(checked);

    // Pattern text by every key the database might use to point at it.
    final byKey = <String, String>{};
    final rawFiles = <(String, DataEntry)>[];
    for (final f in files) {
      final String raw;
      try {
        raw = utf8.decode(await folder.read(f), allowMalformed: true).trim();
      } catch (_) {
        continue;
      }
      if (!raw.contains('#')) continue;
      rawFiles.add((raw, f));
      final decoded = decodeCacheName(f.name);
      final keys = {
        f.name,
        f.name.toLowerCase(),
        decoded.toLowerCase(),
        decoded.split('/').last.toLowerCase(),
        for (final h in _hash.allMatches(decoded)) h[0]!.toLowerCase(),
      };
      final m = RegExp('M:([0-9a-fA-F]{32})').firstMatch(raw);
      if (m != null) keys.add(m[1]!.toLowerCase());
      for (final k in keys) {
        byKey.putIfAbsent(k, () => raw);
      }
    }

    final records = <Map<String, Object?>>[];
    final meta = <String, (bool, List<String>, DateTime?)>{};
    for (final (db, parent) in dbs) {
      for (final r in await _savedRecords(db, byKey, wal[parent])) {
        records.add(r.$1);
        meta.putIfAbsent(r.$1['raw']! as String, () => (true, r.$2, null));
      }
    }
    for (final (raw, f) in rawFiles) {
      records.add({'name': '', 'author': '', 'toy': '', 'raw': raw});
      meta.putIfAbsent(raw, () => (false, const [], f.modified));
    }

    // Keep one copy of each pattern's data: the saved, named one if any.
    final seen = <String>{};
    final unique = [
      for (final r in records)
        if (seen.add(r['raw']! as String)) r,
    ];
    final imported = LovensePatternFormat.importText(jsonEncode(unique)).patterns;
    // importText keeps order and only drops unreadable records, so match by data.
    final rawOf = <Pattern, String>{};
    var i = 0;
    for (final p in imported) {
      while (i < unique.length && LovensePatternFormat.parse(unique[i]['raw']! as String, name: 'x') == null) {
        i++;
      }
      if (i < unique.length) rawOf[p] = unique[i++]['raw']! as String;
    }
    return LovenseScanResult(
      patterns: [
        for (final p in imported)
          () {
            final m = meta[rawOf[p]] ?? (false, const <String>[], null);
            return FoundPattern(pattern: p, saved: m.$1, playlists: m.$2, modified: m.$3);
          }(),
      ],
      foundDatabase: dbs.isNotEmpty,
      filesChecked: checked,
    );
  }

  /// Saved patterns from wear.db: (record for importText, playlists).
  Future<List<(Map<String, Object?>, List<String>)>> _savedRecords(
    DataEntry dbEntry,
    Map<String, String> byKey,
    DataEntry? walEntry,
  ) async {
    // SQLite needs a real file: copy the database (and its WAL) to temp.
    final tmp = await Directory.systemTemp.createTemp('lovense_db');
    try {
      final dbFile = File('${tmp.path}/wear.db')..writeAsBytesSync(await folder.read(dbEntry));
      if (walEntry != null) File('${tmp.path}/wear.db-wal').writeAsBytesSync(await folder.read(walEntry));
      final db = sqlite3.open(dbFile.path, mode: OpenMode.readOnly);
      try {
        final tables = {for (final r in db.select("SELECT name FROM sqlite_master WHERE type='table'")) r['name']};
        if (!tables.contains('tb_pattern')) return const [];
        final playlists = <String, List<String>>{};
        if (tables.contains('tb_playlist') && tables.contains('tb_playlist_items')) {
          final names = {
            for (final r in db.select('SELECT id, name FROM tb_playlist'))
              if ((r['name'] as String?)?.isNotEmpty ?? false) r['id']: r['name'] as String,
          };
          for (final r in db.select('SELECT patternId, playlistId FROM tb_playlist_items')) {
            final n = names[r['playlistId']];
            if (n != null) playlists.putIfAbsent('${r['patternId']}', () => []).add(n);
          }
        }
        final out = <(Map<String, Object?>, List<String>)>[];
        for (final row in db.select('SELECT * FROM tb_pattern')) {
          String col(String c) => row.containsKey(c) ? '${row[c] ?? ''}'.trim() : '';
          final id = col('id'), path = col('path'), text = col('text');
          var raw = _header.hasMatch(text) && text.contains('#') ? text : null;
          if (raw == null) {
            final keys = [
              id,
              id.toLowerCase(),
              path.toLowerCase(),
              path.split('/').last.toLowerCase(),
              for (final h in _hash.allMatches(path)) h[0]!.toLowerCase(),
            ];
            for (final k in keys) {
              if (k.isNotEmpty && byKey.containsKey(k)) {
                raw = byKey[k];
                break;
              }
            }
          }
          if (raw == null) continue;
          final author = col('author').isNotEmpty ? col('author') : col('creator');
          out.add(({'name': col('name'), 'author': author, 'toy': col('toyName'), 'raw': raw}, playlists[id] ?? []));
        }
        return out;
      } finally {
        db.close();
      }
    } finally {
      tmp.deleteSync(recursive: true);
    }
  }

  /// Cache files are named after the base64 of their download URL, plus `.ta`.
  static String decodeCacheName(String name) {
    final stem = name.endsWith('.ta') ? name.substring(0, name.length - 3) : name;
    try {
      return utf8.decode(base64.decode(base64.normalize(Uri.decodeComponent(stem))), allowMalformed: true);
    } catch (_) {
      return name;
    }
  }
}
