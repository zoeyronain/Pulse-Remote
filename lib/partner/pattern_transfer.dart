import 'dart:convert';
import 'dart:io' show gzip;

import 'package:crypto/crypto.dart';

import '../patterns/pattern.dart';

/// Sends a whole pattern to a partner's phone in relay-sized pieces, so it
/// plays there locally (smoothly) instead of frame by frame over the network.
///
/// The pattern's JSON is gzipped and base64-encoded, then cut into chunks
/// small enough for the relay's 16 KiB message limit, envelope included.
class PatternTransfer {
  PatternTransfer._();

  /// Base64 characters per chunk; leaves room for the message envelope.
  static const chunkChars = 12000;

  /// Refuse anything bigger than this, in chunks (about 4.8 MB of base64).
  static const maxChunks = 400;

  /// Refuse patterns whose JSON unpacks bigger than this.
  static const maxJsonBytes = 16 * 1024 * 1024;

  /// Packs [p]: an id (the same pattern always gets the same id) and its chunks.
  static ({String id, List<String> chunks}) encode(Pattern p) {
    final json = utf8.encode(
      jsonEncode({
        'name': p.name,
        'functions': p.functions,
        'frames': p.frames,
        'stepMs': p.stepMs,
        if (p.author != null) 'author': p.author,
        if (p.toy != null) 'toy': p.toy,
      }),
    );
    final b64 = base64.encode(gzip.encode(json));
    final id = sha256.convert(json).toString().substring(0, 16);
    return (
      id: id,
      chunks: [
        for (var i = 0; i < b64.length; i += chunkChars) b64.substring(i, (i + chunkChars).clamp(0, b64.length)),
      ],
    );
  }

  /// Unpacks the joined chunks, or returns null if they aren't a valid pattern.
  static Pattern? decode(List<String> chunks) {
    try {
      final bytes = gzip.decode(base64.decode(chunks.join()));
      if (bytes.length > maxJsonBytes) return null;
      final j = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      final functions = (j['functions'] as List).cast<String>();
      final frames = [for (final f in j['frames'] as List) (f as List).cast<int>()];
      if (functions.isEmpty || frames.isEmpty) return null;
      final stepMs = (j['stepMs'] as num?)?.toInt() ?? 100;
      return Pattern.channels(
        name: '${j['name'] ?? 'Pattern'}',
        functions: functions,
        frames: frames,
        stepMs: stepMs.clamp(20, 10000),
        source: PatternSource.imported,
        author: j['author'] as String?,
        toy: j['toy'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Collects chunks as they arrive and keeps the last few finished patterns,
/// so replaying one doesn't send it again.
class PatternInbox {
  static const keep = 4;

  final Map<String, List<String?>> _partial = {};
  final Map<String, Pattern> _done = {};

  Pattern? operator [](String id) => _done[id];

  /// Takes one chunk. Returns the pattern when it is complete.
  Pattern? add(String id, int index, int count, String data) {
    if (id.isEmpty || count < 1 || count > PatternTransfer.maxChunks || index < 0 || index >= count) return null;
    if (data.length > PatternTransfer.chunkChars) return null;
    if (_done.containsKey(id)) return _done[id];
    var parts = _partial[id];
    if (parts == null || parts.length != count) {
      // Only one transfer at a time is expected; drop older half-finished ones.
      _partial.clear();
      parts = _partial[id] = List.filled(count, null);
    }
    parts[index] = data;
    if (parts.contains(null)) return null;
    _partial.remove(id);
    final p = PatternTransfer.decode(parts.cast<String>());
    if (p == null) return null;
    _done.remove(id);
    _done[id] = p;
    while (_done.length > keep) {
      _done.remove(_done.keys.first);
    }
    return p;
  }

  void clear() {
    _partial.clear();
    _done.clear();
  }
}
