import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/patterns/lovense_pattern_format.dart';

/// Records as written by tool/extract_lovense_patterns.py.
const _extracted = '''
[
 {"name": "Rough hush training", "author": "Tzimisce", "toy": "Hush", "playlists": ["Fav"],
  "raw": "V:1;T:Hush;F:v;S:100;M:0123456789abcdef0123456789abcdef#1;5;9;20;"},
 {"name": "", "author": "", "toy": "", "playlists": [],
  "raw": "V:1;T:Edge;F:v1,v2;S:100;M:fedcba9876543210fedcba9876543210#1,2;3,4;"},
 {"name": "", "author": "", "toy": "Domi", "playlists": [],
  "raw": "V:1;T:;F:v;S:100#4;8;"}
]
''';

void main() {
  test('the extractor\'s JSON imports with names, authors and toys', () {
    final r = LovensePatternFormat.importText(_extracted);
    expect(r.skipped, 0);
    expect(r.patterns.map((p) => (p.name, p.author, p.toy)), [
      ('Rough hush training', 'Tzimisce', 'Hush'),
      ('Edge pattern 1', null, 'Edge'),
      ('Domi pattern 1', null, 'Domi'),
    ]);
  });

  final real = Platform.environment['EXTRACTED_JSON'];
  test('a real extractor output imports', () {
    final r = LovensePatternFormat.importText(File(real!).readAsStringSync());
    // ignore: avoid_print
    print('imported ${r.patterns.length}, skipped ${r.skipped}');
    expect(r.patterns, isNotEmpty);
  }, skip: real == null ? 'set EXTRACTED_JSON to check a real file' : false);
}
