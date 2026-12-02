/// Lovense BLE text protocol.
///
/// Facts here come from the Buttplug project's Lovense device config and
/// protocol implementation (buttplugio/buttplug, BSD-3-Clause):
/// commands are ASCII strings terminated by `;`, written to a TX
/// characteristic; replies arrive as notifications on an RX characteristic.
library;

/// The kind of motor a feature drives.
enum OutputKind { vibrate, rotate, oscillate, air }

/// One controllable output on a toy, e.g. "External vibe".
class ToyOutput {
  const ToyOutput(this.kind, {this.label, int? max}) : max = max ?? (kind == OutputKind.air ? 3 : 20);

  final OutputKind kind;
  final String? label;

  /// Highest level the device accepts (levels start at 0).
  final int max;

  String get displayLabel =>
      label ??
      switch (kind) {
        OutputKind.vibrate => 'Vibration',
        OutputKind.rotate => 'Rotation',
        OutputKind.oscillate => 'Thrust',
        OutputKind.air => 'Air pump',
      };
}

/// How commands for a model are encoded. Mirrors Buttplug's handler choice.
enum CommandStyle {
  /// `Vibrate:N;` for the single output.
  single,

  /// `VibrateK:N;` per output (K starts at 1).
  dual,

  /// `Vibrate:N;` plus `Rotate:N;` / `RotateChange;`.
  rotateVibrate,

  /// `Vibrate:N;` plus `Air:Level:N;`.
  max,

  /// `Mply:a:b:c;` with every output's level at once.
  mply,

  /// Strokers: `Mply:speed:20;`.
  stroker,
}

class ToyModel {
  const ToyModel(this.name, this.outputs, this.style, {this.motorHint});

  final String name;
  final List<ToyOutput> outputs;
  final CommandStyle style;

  /// Where the motors physically are, for toys whose motors are otherwise
  /// only known as "first" and "second". Lovense doesn't document which
  /// number drives which part, so this names the parts, not the order.
  final String? motorHint;

  /// Label for motor [index]: its own label if the catalog has one, else its
  /// kind, numbered when the toy has more than one of that kind.
  String motorLabel(int index) {
    final out = outputs[index];
    if (out.label != null) return out.label!;
    final same = [
      for (var i = 0; i < outputs.length; i++)
        if (outputs[i].kind == out.kind && outputs[i].label == null) i,
    ];
    return same.length > 1 ? '${out.displayLabel} ${same.indexOf(index) + 1}' : out.displayLabel;
  }

  static const generic = ToyModel('Toy', [ToyOutput(OutputKind.vibrate)], CommandStyle.single);
}

const _v = ToyOutput(OutputKind.vibrate);
const _rot = ToyOutput(OutputKind.rotate);
const _osc = ToyOutput(OutputKind.oscillate);

ToyModel _single(String name) => ToyModel(name, const [_v], CommandStyle.single);

/// Model catalog keyed by the identifier the toy reports in `DeviceType;`.
final Map<String, ToyModel> toyCatalog = {
  'B': const ToyModel('Max', [ToyOutput(OutputKind.vibrate), ToyOutput(OutputKind.air)], CommandStyle.max),
  'P': const ToyModel(
    'Edge',
    [_v, _v],
    CommandStyle.dual,
    motorHint: 'One motor is in the insertable arm, the other in the perineum pad.',
  ),
  'A': const ToyModel('Nora', [_v, _rot], CommandStyle.rotateVibrate),
  'C': const ToyModel('Nora', [_v, _rot], CommandStyle.rotateVibrate),
  'CB': const ToyModel('Velvo', [_v, _rot], CommandStyle.rotateVibrate),
  'L': _single('Ambi'),
  'S': _single('Lush'),
  'AN': _single('Lush Anal'),
  'Z': _single('Hush'),
  'ZA': _single('Synth'),
  'W': _single('Domi'),
  'O': _single('Osci'),
  'V': _single('Mission'),
  'CA': _single('Mission 2'),
  'X': _single('Ferri'),
  'R': _single('Diamo'),
  'ToyS': _single('Dolp'),
  'QB': _single('Fizz'),
  'F': const ToyModel('Sex Machine', [_osc], CommandStyle.single),
  'FS': const ToyModel('Mini Sex Machine', [_osc], CommandStyle.single),
  'J': const ToyModel(
    'Dolce',
    [_v, _v],
    CommandStyle.dual,
    motorHint: 'One motor is in the internal end, the other in the external end.',
  ),
  'OC': const ToyModel('Osci 3', [_v, _v], CommandStyle.dual),
  'ED': _single('Gush'),
  'EZ': _single('Gush 2'),
  'EB': const ToyModel('Hyphy', [_v, _v], CommandStyle.dual),
  'T': _single('Calor'),
  'EI': _single('Flexer (update firmware)'),
  'EI-FW3': const ToyModel('Flexer', [
    ToyOutput(OutputKind.vibrate, label: 'Internal vibe'),
    ToyOutput(OutputKind.vibrate, label: 'External vibe'),
    ToyOutput(OutputKind.rotate, label: 'Finger motion'),
  ], CommandStyle.mply),
  'N': const ToyModel('Gemini', [_v, _v], CommandStyle.dual, motorHint: 'Each clamp has its own motor.'),
  'EA': const ToyModel('Gravity', [_v, _osc], CommandStyle.dual),
  'Q': _single('Tenera'),
  'EL': const ToyModel('Ridge', [_v, _rot], CommandStyle.rotateVibrate),
  'U': const ToyModel('Lapis', [
    ToyOutput(OutputKind.vibrate, label: 'Tip vibe'),
    ToyOutput(OutputKind.vibrate, label: 'Internal vibe'),
    ToyOutput(OutputKind.vibrate, label: 'External vibe'),
  ], CommandStyle.mply),
  'SD': _single('Vulse'),
  'H': const ToyModel('Solace', [_osc], CommandStyle.stroker),
  'BA': const ToyModel('Solace Pro', [_osc], CommandStyle.stroker),
  'WD': const ToyModel('Spinel', [
    ToyOutput(OutputKind.vibrate, label: 'Attachment'),
    ToyOutput(OutputKind.oscillate, label: 'Thrust'),
  ], CommandStyle.dual),
};

/// Parsed reply to `DeviceType;`, e.g. `C:11:0082059AD3BD;`.
class DeviceTypeInfo {
  const DeviceTypeInfo(this.identifier, this.firmware, this.address);

  final String identifier;
  final int firmware;
  final String? address;

  /// Catalog key; the Flexer needs firmware 3+ for separate motors.
  String get catalogKey => identifier == 'EI' && firmware >= 3 ? 'EI-FW3' : identifier;

  ToyModel get model => toyCatalog[catalogKey] ?? ToyModel.generic;

  static DeviceTypeInfo? parse(String reply) {
    final parts = reply.trim().replaceAll(';', '').split(':');
    if (parts.length < 2 || parts[0].isEmpty) return null;
    return DeviceTypeInfo(parts[0], int.tryParse(parts[1]) ?? 0, parts.length > 2 ? parts[2] : null);
  }

  /// Fallback when the toy does not answer: names look like `LVS-S123`.
  static DeviceTypeInfo? fromAdvertisedName(String name) {
    final m = RegExp(r'LVS-([A-Z]+)\d+').firstMatch(name);
    return m == null ? null : DeviceTypeInfo(m.group(1)!, 0, null);
  }
}

/// Parses a `Battery;` reply such as `85;` or `s85;`. Returns null if not one.
int? parseBattery(String reply) {
  final m = RegExp(r'^s?(\d{1,3});$').firstMatch(reply.trim());
  if (m == null) return null;
  final level = int.parse(m.group(1)!);
  return level <= 100 ? level : null;
}

/// Builds command strings for one toy model.
class CommandEncoder {
  const CommandEncoder(this.model);

  final ToyModel model;

  static const deviceType = 'DeviceType;';
  static const battery = 'Battery;';
  static const powerOff = 'PowerOff;';
  static const rotateChange = 'RotateChange;';

  int _clamp(int index, int level) => level.clamp(0, model.outputs[index].max);

  /// Commands that set every output to [levels] (one level per output).
  /// Only outputs whose level differs from [previous] are sent, unless the
  /// style needs all levels in one packet.
  List<String> encode(List<int> levels, {List<int>? previous}) {
    assert(levels.length == model.outputs.length);
    bool changed(int i) => previous == null || previous[i] != levels[i];
    final l = [for (var i = 0; i < levels.length; i++) _clamp(i, levels[i])];

    switch (model.style) {
      case CommandStyle.single:
        return changed(0) ? ['Vibrate:${l[0]};'] : [];
      case CommandStyle.dual:
        return [
          for (var i = 0; i < l.length; i++)
            if (changed(i)) 'Vibrate${i + 1}:${l[i]};',
        ];
      case CommandStyle.rotateVibrate:
        return [if (changed(0)) 'Vibrate:${l[0]};', if (changed(1)) 'Rotate:${l[1]};'];
      case CommandStyle.max:
        return [if (changed(0)) 'Vibrate:${l[0]};', if (changed(1)) 'Air:Level:${l[1]};'];
      case CommandStyle.mply:
        return List.generate(l.length, changed).any((c) => c) ? ['Mply:${l.join(':')};'] : [];
      case CommandStyle.stroker:
        return changed(0) ? ['Mply:${l[0]}:20;'] : [];
    }
  }

  /// Commands that stop every output.
  List<String> stopAll() => encode(List.filled(model.outputs.length, 0));
}

/// Identifies Lovense GATT services and their TX/RX characteristics.
class LovenseGatt {
  static const _suffix = '-4bd4-bbd5-a6920e4c5653';
  static const legacyService = '0000fff0-0000-1000-8000-00805f9b34fb';
  static const nordicService = '6e400001-b5a3-f393-e0a9-e50e24dcca9e';

  static bool isLovenseService(String uuid) {
    final u = uuid.toLowerCase();
    return u == legacyService || u == nordicService || (u.endsWith(_suffix) && u.length == 36);
  }

  /// Name prefixes Lovense toys advertise.
  static bool isLovenseName(String name) => name.startsWith('LVS-') || name.startsWith('LOVE-');

  /// Lovense's Bluetooth SIG company id, seen in manufacturer data.
  static const companyId = 620;

  /// Expected (tx, rx) UUIDs for a service, or null if unknown.
  static (String, String)? endpointsFor(String serviceUuid) {
    final u = serviceUuid.toLowerCase();
    if (u == legacyService) {
      return ('0000fff2-0000-1000-8000-00805f9b34fb', '0000fff1-0000-1000-8000-00805f9b34fb');
    }
    if (u == nordicService) {
      return ('6e400002-b5a3-f393-e0a9-e50e24dcca9e', '6e400003-b5a3-f393-e0a9-e50e24dcca9e');
    }
    if (!isLovenseService(u)) return null;
    // XXXXXXX1-... service has XXXXXXX2 (tx) and XXXXXXX3 (rx).
    final head = int.parse(u.substring(0, 8), radix: 16);
    String withHead(int h) => h.toRadixString(16).padLeft(8, '0') + u.substring(8);
    return (withHead(head + 1), withHead(head + 2));
  }
}

/// Maps one pattern frame (Lovense function code → level, levels 0..20
/// except the pump `p` at 0..3) onto a toy's outputs.
///
/// The k-th vibrator takes `vk`, then `v`; rotation takes `r`; the air pump
/// takes `p`; thrust/oscillation takes `t`, `o`, `pos`, `s` or `f`. An output
/// with no matching channel follows the frame's strongest channel, so a
/// vibration-only pattern still drives every motor.
List<int> mapPatternFrame(ToyModel model, Map<String, int> frame) {
  if (frame.isEmpty) return List.filled(model.outputs.length, 0);
  double fraction(String fn) => frame[fn]! / (fn == 'p' ? 3 : 20);
  final strongest = frame.keys.map(fraction).fold(0.0, (a, b) => a > b ? a : b);

  final multiVibe = model.outputs.where((o) => o.kind == OutputKind.vibrate).length > 1;
  var vibrators = 0;
  return [
    for (final o in model.outputs)
      () {
        final candidates = switch (o.kind) {
          OutputKind.vibrate => multiVibe ? ['v${++vibrators}', 'v'] : ['v'],
          OutputKind.rotate => ['r'],
          OutputKind.air => ['p'],
          OutputKind.oscillate => ['t', 'o', 'pos', 's', 'f'],
        };
        final fn = candidates.where(frame.containsKey).firstOrNull;
        final f = fn == null ? strongest : fraction(fn);
        return (f.clamp(0.0, 1.0) * o.max).round();
      }(),
  ];
}
