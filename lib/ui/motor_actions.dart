import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../ble/toy_connection.dart';
import '../protocol/lovense_protocol.dart';

/// Buttons beside a motor's slider: find (buzz just this motor) and rename on
/// toys with two or more motors, and reverse on rotating motors.
class MotorActions extends StatelessWidget {
  const MotorActions({super.key, required this.toy, required this.index});

  final ToyConnection toy;
  final int index;

  @override
  Widget build(BuildContext context) {
    final ready = toy.status == ToyStatus.ready;
    final reversible =
        toy.model.outputs[index].kind == OutputKind.rotate && toy.model.style == CommandStyle.rotateVibrate;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (toy.isMultiChannel) ...[
          IconButton(
            tooltip: 'Find this motor',
            isSelected: toy.findingMotor == index,
            icon: const Icon(Icons.vibration),
            onPressed: ready
                ? () {
                    HapticFeedback.selectionClick();
                    toy.findMotor(index);
                  }
                : null,
          ),
          IconButton(
            tooltip: 'Rename motor',
            icon: const Icon(Icons.edit_outlined),
            onPressed: () => renameMotorDialog(context, toy, index),
          ),
        ],
        if (reversible)
          IconButton(
            tooltip: 'Reverse direction',
            icon: const Icon(Icons.sync_alt),
            onPressed: ready ? toy.reverseRotation : null,
          ),
      ],
    );
  }
}

/// Short note on where a multi-motor toy's motors are, and how to tell them
/// apart. Empty for single-motor toys.
class MotorHint extends StatelessWidget {
  const MotorHint({super.key, required this.toy});

  final ToyConnection toy;

  @override
  Widget build(BuildContext context) {
    if (!toy.isMultiChannel) return const SizedBox.shrink();
    final hint = toy.model.motorHint;
    final numbered = Iterable.generate(toy.model.outputs.length, toy.model.motorLabel).any((l) => l.endsWith(' 1'));
    if (hint == null && !numbered) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 16, color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              [
                ?hint,
                'Tap the vibration icon on a motor to feel which one it is, then the pencil to name it.',
              ].join(' '),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks for a new name for [toy]'s motor [index]. Saved on the phone per toy.
Future<void> renameMotorDialog(BuildContext context, ToyConnection toy, int index) async {
  final result = await showDialog<String>(
    context: context,
    builder: (_) => _RenameMotorDialog(toy: toy, index: index),
  );
  if (result != null) await toy.renameMotor(index, result);
}

/// Owns its text controller so it is freed only after the closing animation.
class _RenameMotorDialog extends StatefulWidget {
  const _RenameMotorDialog({required this.toy, required this.index});
  final ToyConnection toy;
  final int index;

  @override
  State<_RenameMotorDialog> createState() => _RenameMotorDialogState();
}

class _RenameMotorDialogState extends State<_RenameMotorDialog> {
  late final _controller = TextEditingController(text: widget.toy.motorNames[widget.index] ?? '');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final defaultLabel = widget.toy.model.motorLabel(widget.index);
    return AlertDialog(
      title: Text('Name $defaultLabel'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 30,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(hintText: defaultLabel, labelText: 'Motor name'),
        onSubmitted: (v) => Navigator.pop(context, v),
      ),
      actions: [
        if (widget.toy.motorNames.containsKey(widget.index))
          TextButton(onPressed: () => Navigator.pop(context, ''), child: const Text('Reset')),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, _controller.text), child: const Text('Save')),
      ],
    );
  }
}
