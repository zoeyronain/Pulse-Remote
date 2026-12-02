import 'package:flutter/foundation.dart';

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

  /// Text for the background notification while active, or null when idle.
  String? get backgroundStatus;

  /// True when it relies on the network (so the Wi-Fi lock matters).
  bool get usesNetwork => true;
}
