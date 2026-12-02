import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'motor_control_theme.dart';

/// Reusable 0-100% motor channel control card with BLE write throttling.
class MotorChannelCard extends StatefulWidget {
  const MotorChannelCard({
    super.key,
    required this.label,
    required this.value,
    required this.onWriteBle,
    this.accentColor,
    this.enabled = true,
    this.presets = const [0, 25, 50, 75, 100],
    this.throttleDuration = const Duration(milliseconds: 60),
    this.trailing,
  });

  final String label;
  final double value; // 0.0 to 100.0
  final ValueChanged<int> onWriteBle; // Sends integer 0..100 to the toy
  final Color? accentColor; // Optional per-channel color override
  final bool enabled;
  final List<int> presets;
  final Duration throttleDuration;

  /// Optional widget at the end of the header, e.g. a reverse-rotation button.
  final Widget? trailing;

  @override
  State<MotorChannelCard> createState() => _MotorChannelCardState();
}

class _MotorChannelCardState extends State<MotorChannelCard> {
  late double _localValue;
  Timer? _throttleTimer;
  int? _pendingValue;

  bool get _dragging => _throttleTimer?.isActive ?? false;

  @override
  void initState() {
    super.initState();
    _localValue = widget.value.clamp(0.0, 100.0);
  }

  @override
  void didUpdateWidget(covariant MotorChannelCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Follow outside changes (patterns, touch pad) unless a write is in flight.
    if (oldWidget.value != widget.value && !_dragging) {
      _localValue = widget.value.clamp(0.0, 100.0);
    }
  }

  @override
  void dispose() {
    _throttleTimer?.cancel();
    super.dispose();
  }

  void _handleSliderChanged(double newValue) {
    setState(() => _localValue = newValue);
    final intValue = newValue.round();
    _pendingValue = intValue;

    if (!_dragging) {
      widget.onWriteBle(intValue);
      _pendingValue = null;
      _throttleTimer = Timer(widget.throttleDuration, () {
        _throttleTimer = null;
        if (_pendingValue != null) {
          widget.onWriteBle(_pendingValue!);
          _pendingValue = null;
        }
      });
    }
  }

  void _handleSliderEnd(double finalValue) {
    _throttleTimer?.cancel();
    _throttleTimer = null;
    _pendingValue = null;
    final intValue = finalValue.round();
    setState(() => _localValue = intValue.toDouble());
    widget.onWriteBle(intValue);
  }

  void _applyPreset(int preset) {
    HapticFeedback.selectionClick();
    _throttleTimer?.cancel();
    _throttleTimer = null;
    _pendingValue = null;
    setState(() => _localValue = preset.toDouble());
    widget.onWriteBle(preset);
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = Theme.of(context);
    final accent = widget.accentColor ?? baseTheme.colorScheme.primary;
    final statusColors = HardwareStatusTheme.of(context);

    // Scope channel accent color locally without rebuilding global theme
    final channelTheme = baseTheme.copyWith(
      colorScheme: baseTheme.colorScheme.copyWith(primary: accent),
      sliderTheme: baseTheme.sliderTheme.copyWith(
        activeTrackColor: accent,
        overlayColor: accent.withValues(alpha: 0.2),
        valueIndicatorColor: accent,
      ),
    );

    final percentInt = _localValue.round();

    return Theme(
      data: channelTheme,
      child: Card(
        margin: const EdgeInsets.symmetric(vertical: 8),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header: channel name + live percentage readout
              Row(
                children: [
                  Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: widget.enabled
                          ? (percentInt > 0 ? accent : statusColors.connected)
                          : statusColors.disconnected,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(child: Text(widget.label, style: channelTheme.textTheme.titleMedium)),
                  ?widget.trailing,
                  Text(
                    '$percentInt%',
                    style: channelTheme.textTheme.headlineMedium?.copyWith(
                      color: widget.enabled ? accent : statusColors.disconnected,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // 0-100% oversized tactile slider
              Slider(
                value: _localValue,
                min: 0,
                max: 100,
                divisions: 100,
                label: '$percentInt%',
                onChanged: widget.enabled ? _handleSliderChanged : null,
                onChangeEnd: widget.enabled ? _handleSliderEnd : null,
              ),
              const SizedBox(height: 12),

              // Quick preset buttons row
              Row(
                children: widget.presets.map((preset) {
                  final isSelected = percentInt == preset;
                  final isZero = preset == 0;

                  return Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: isSelected
                          ? FilledButton(
                              onPressed: widget.enabled ? () => _applyPreset(preset) : null,
                              style: FilledButton.styleFrom(
                                padding: EdgeInsets.zero,
                                backgroundColor: isZero ? statusColors.emergencyStop : accent,
                              ),
                              child: Text(isZero ? 'OFF' : '$preset%'),
                            )
                          : OutlinedButton(
                              onPressed: widget.enabled ? () => _applyPreset(preset) : null,
                              style: OutlinedButton.styleFrom(padding: EdgeInsets.zero),
                              child: Text(isZero ? 'OFF' : '$preset%'),
                            ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
