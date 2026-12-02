import 'package:flutter/foundation.dart';

import '../patterns/pattern.dart';

/// Something other than a local Bluetooth toy that the touch pad, patterns
/// and Stop all can drive: Lovense remote play, or a partner's Pulse Remote.
abstract class RemoteTarget implements Listenable {
  /// True when it has toys that can take commands right now.
  bool get canControl;

  /// When false, it ignores the touch pad and patterns (its own sliders still work).
  bool get followControls;

  void drive(double fraction);
  void applyFrame(Map<String, int> frame);
  void stopAll();

  /// Offered when a pattern starts (from frame [position], at [speed], looping
  /// or not). Return true to play it on its own, smoothly; it then gets no
  /// [applyFrame] calls for it, only [controlPattern] and [endPattern].
  /// Return false to be sent frames.
  bool startPattern(Pattern pattern, int position, {double speed = 1, bool loop = true});

  /// The pattern it took in [startPattern] was paused or resumed, changed
  /// speed or looping, or jumped to frame [position].
  void controlPattern({int? position, bool? paused, double? speed, bool? loop});

  /// The pattern it took in [startPattern] stopped.
  void endPattern();

  /// Text for the background notification while active, or null when idle.
  String? get backgroundStatus;

  /// True when it relies on the network (so the Wi-Fi lock matters).
  bool get usesNetwork => true;
}
