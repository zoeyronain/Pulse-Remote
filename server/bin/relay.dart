import 'dart:io';

import 'package:pulse_relay/relay.dart';

/// Runs the relay. PORT (default 8080) sets the port; put a TLS reverse
/// proxy (e.g. Caddy) in front so phones connect with wss://.
Future<void> main() async {
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final server = await serveRelay(Relay(), port: port);
  stdout.writeln('Pulse relay listening on :${server.port}');
  ProcessSignal.sigterm.watch().listen((_) async {
    await server.close(force: true);
    exit(0);
  });
}
