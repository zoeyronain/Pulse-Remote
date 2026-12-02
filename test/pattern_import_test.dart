import 'package:flutter_test/flutter_test.dart';
import 'package:pulse_remote/patterns/lovense_pattern_format.dart';
import 'package:pulse_remote/patterns/pattern.dart';
import 'package:pulse_remote/protocol/lovense_protocol.dart';

void main() {
  group('LovensePatternFormat.parse', () {
    test('single channel with newline after the header', () {
      final p = LovensePatternFormat.parse('V:1;T:;F:v;S:100;A:y;#\n5;8;12;', name: 'x')!;
      expect(p.functions, ['v']);
      expect(p.steps, [5, 8, 12]);
      expect(p.stepMs, 100);
      expect(p.source, PatternSource.imported);
    });

    test('two channels and a custom step length', () {
      final p = LovensePatternFormat.parse('V:1;T:Edge;F:v1,v2;S:500;#;0,0;6,0;20,14;', name: 'x')!;
      expect(p.functions, ['v1', 'v2']);
      expect(p.frames, [
        [0, 0],
        [6, 0],
        [20, 14],
      ]);
      expect(p.stepMs, 500);
    });

    test('pump channel clamps to 3 and counts as full in steps', () {
      final p = LovensePatternFormat.parse('V:1;F:v,p;S:100;#0,3;10,9;', name: 'x')!;
      expect(p.frames[1], [10, 3]);
      expect(p.steps, [20, 20]);
    });

    test('missing header or body gives null', () {
      expect(LovensePatternFormat.parse('', name: 'x'), isNull);
      expect(LovensePatternFormat.parse('V:1;F:v;#\n', name: 'x'), isNull);
    });
  });

  test('importText reads JSON records, skips empty and duplicate ones', () {
    const json = '''[
      {"name": "new_year_count_down", "author": "system", "raw": "V:1;F:v;S:100;#\\n1;0;2;"},
      {"name": "new_year_count_down", "author": "system", "raw": "V:1;F:v;S:100;#\\n1;0;2;"},
      {"name": "activity_pattern_4", "author": "", "raw": ""}
    ]''';
    final r = LovensePatternFormat.importText(json);
    expect(r.patterns.single.name, 'New year count down');
    expect(r.patterns.single.author, 'system');
    expect(r.skipped, 2);
  });

  test('device comes from the T: header and is normalised', () {
    expect(LovensePatternFormat.parse('V:1;T:edge;F:v1,v2;S:100;#1,2;', name: 'x')!.toy, 'Edge');
    expect(LovensePatternFormat.parse('V:1;T:nora 2;F:v;#1;', name: 'x')!.toy, 'Nora 2');
    expect(LovensePatternFormat.parse('V:1;T:LVS-Domi;F:v;#1;', name: 'x')!.toy, 'Domi');
    expect(LovensePatternFormat.parse('V:1;T:mini xmachine;F:t;#1;', name: 'x')!.toy, 'Mini XMachine');
    expect(LovensePatternFormat.parse('V:1;T:;F:v;#1;', name: 'x')!.toy, isNull);
  });

  test('importText reads the label/toy export and names hash labels by device', () {
    const json = '''[
      {"file": "a", "label": "da0f718cd98e4d2a82713a00cea9896f.ta", "toy": "edge", "raw": "V:1;T:edge;F:v1,v2;S:100;#1,2;"},
      {"file": "b", "label": "65e77d4424e14829b1a0149d74995325.ta", "toy": "edge", "raw": "V:1;T:edge;F:v1,v2;S:100;#3,4;"},
      {"file": "c", "label": "b8272be2633942acb5dd8c7451786cd9.ta", "toy": "", "raw": "V:1;T:;F:v;S:100;#5;"},
      {"file": "d", "label": "pattern_wave", "toy": "hush", "raw": "V:1;T:hush;F:v;S:100;#6;"}
    ]''';
    final r = LovensePatternFormat.importText(json);
    expect(
      [for (final p in r.patterns) '${p.name}|${p.toy}'],
      ['Edge pattern 1|Edge', 'Edge pattern 2|Edge', 'Pattern 1|null', 'Pattern wave|Hush'],
    );
  });

  test('the device survives saving', () {
    final p = LovensePatternFormat.parse('V:1;T:hush;F:v;#1;', name: 'x')!;
    expect(Pattern.decodeList(Pattern.encodeList([p])).single.toy, 'Hush');
  });

  test('importText reads a bare .pat file', () {
    final r = LovensePatternFormat.importText('V:1;F:v;S:100;#1;2;', fallbackName: 'mine');
    expect(r.patterns.single.name, 'mine');
  });

  test('saved patterns round-trip, including the old single-channel format', () {
    final p = LovensePatternFormat.parse('V:1;F:v,r;S:200;#1,2;3,4;', name: 'n', author: 'a')!;
    final back = Pattern.decodeList(Pattern.encodeList([p])).single;
    expect(back.functions, ['v', 'r']);
    expect(back.frames, p.frames);
    expect(back.stepMs, 200);
    expect(back.author, 'a');
    expect(back.source, PatternSource.imported);

    final old = Pattern.decodeList('[{"name":"o","steps":[1,2],"stepMs":100}]').single;
    expect(old.steps, [1, 2]);
  });

  group('mapPatternFrame', () {
    ToyModel m(String id) => toyCatalog[id]!;

    test('Edge takes v1 and v2', () {
      expect(mapPatternFrame(m('P'), {'v1': 4, 'v2': 9}), [4, 9]);
    });

    test('a v-only pattern drives both Edge motors', () {
      expect(mapPatternFrame(m('P'), {'v': 7}), [7, 7]);
    });

    test('Nora takes v and r', () {
      expect(mapPatternFrame(m('A'), {'v': 5, 'r': 12}), [5, 12]);
    });

    test('Max pump takes p directly, or follows vibration scaled to 0..3', () {
      expect(mapPatternFrame(m('B'), {'v': 10, 'p': 2}), [10, 2]);
      expect(mapPatternFrame(m('B'), {'v': 20}), [20, 3]);
    });

    test('a single-motor toy follows the strongest channel', () {
      expect(mapPatternFrame(m('S'), {'v1': 4, 'v2': 16}), [16]);
    });

    test('Solace takes pos', () {
      expect(mapPatternFrame(m('H'), {'pos': 15}), [15]);
    });

    test('empty frame stops everything', () {
      expect(mapPatternFrame(m('U'), {}), [0, 0, 0]);
    });
  });
}
