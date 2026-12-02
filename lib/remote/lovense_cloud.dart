import 'dart:convert';
import 'dart:io';

import '../protocol/lovense_protocol.dart';

/// Lovense Standard Socket API endpoints and helpers.
/// See https://developer.lovense.com/docs/standard-solutions/socket-api.html
class LovenseCloud {
  static final getTokenUrl = Uri.parse('https://api.lovense-api.com/api/basicApi/getToken');
  static final getSocketUrlUrl = Uri.parse('https://api.lovense-api.com/api/basicApi/getSocketUrl');

  static const qrEvent = 'basicapi_get_qrcode_ts';
  static const qrReply = 'basicapi_get_qrcode_tc';
  static const deviceInfo = 'basicapi_update_device_info_tc';
  static const appStatus = 'basicapi_update_app_status_tc';
  static const appOnline = 'basicapi_update_app_online_tc';
  static const command = 'basicapi_send_toy_command_ts';
}

/// Posts JSON and returns the decoded reply; swappable in tests.
typedef JsonPoster = Future<Map<String, dynamic>> Function(Uri url, Map<String, Object?> body);

Future<Map<String, dynamic>> postJson(Uri url, Map<String, Object?> body) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.postUrl(url);
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
    final res = await req.close().timeout(const Duration(seconds: 20));
    final text = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) throw LovenseCloudException('Lovense server answered ${res.statusCode}');
    return jsonDecode(text) as Map<String, dynamic>;
  } finally {
    client.close();
  }
}

class LovenseCloudException implements Exception {
  const LovenseCloudException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Lovense replies `{code: 0, data: …}` on success.
Map<String, dynamic> _data(Map<String, dynamic> reply, String what) {
  final data = reply['data'];
  if ((reply['code'] == 0 || reply['result'] == true) && data is Map<String, dynamic>) return data;
  final msg = reply['message'] ?? 'unknown error';
  throw LovenseCloudException('$what failed: $msg');
}

/// Exchanges the developer token for a per-user auth token.
Future<String> fetchAuthToken(
  JsonPoster post, {
  required String developerToken,
  required String uid,
  String? uname,
}) async {
  final data = _data(
    await post(LovenseCloud.getTokenUrl, {'token': developerToken, 'uid': uid, 'uname': ?uname}),
    'Getting a token',
  );
  final token = data['authToken'];
  if (token is! String || token.isEmpty) throw const LovenseCloudException('Getting a token failed: no token');
  return token;
}

/// Asks Lovense where to open the socket. [platform] is the Website Name
/// from the developer dashboard and must match it exactly.
Future<Uri> fetchSocketUri(JsonPoster post, {required String authToken, required String platform}) async {
  final data = _data(
    await post(LovenseCloud.getSocketUrlUrl, {'platform': platform, 'authToken': authToken}),
    'Getting the socket address (check the Website Name)',
  );
  return buildSocketUri(
    socketIoUrl: '${data['socketIoUrl'] ?? ''}',
    socketIoPath: '${data['socketIoPath'] ?? ''}',
    authToken: authToken,
  );
}

/// WebSocket address for the Socket.IO 2.x endpoint Lovense returned.
Uri buildSocketUri({required String socketIoUrl, required String socketIoPath, required String authToken}) {
  final base = Uri.parse(socketIoUrl.contains('://') ? socketIoUrl : 'wss://$socketIoUrl');
  if (base.host.isEmpty) throw const LovenseCloudException('Lovense returned no socket address');
  var path = socketIoPath.trim();
  if (!path.startsWith('/')) path = '/$path';
  if (!path.endsWith('/')) path = '$path/';
  return Uri(
    scheme: 'wss',
    host: base.host,
    port: base.hasPort ? base.port : null,
    path: path,
    queryParameters: {
      ...base.queryParameters,
      'ntoken': base.queryParameters['ntoken'] ?? authToken,
      'EIO': '3',
      'transport': 'websocket',
    },
  );
}

/// The model for a toy reported by the Lovense app, matched on its type or
/// name (e.g. `edge`, `Lush 3`, `solace pro`). Unknown toys get one vibrator.
ToyModel modelForRemoteToy({String? toyType, String? name}) {
  for (final key in [toyType, name]) {
    if (key == null || key.isEmpty) continue;
    final k = key.toLowerCase().replaceAll(RegExp(r'[\s_-]+'), ' ').trim();
    ToyModel? best;
    for (final m in toyCatalog.values) {
      final n = m.name.toLowerCase();
      if (n.contains('(')) continue; // e.g. "Flexer (update firmware)"
      if ((k == n || k.startsWith('$n ')) && (best == null || n.length > best.name.length)) best = m;
    }
    if (best != null) return best;
  }
  return ToyModel.generic;
}

/// Standard API action name for each of [model]'s motors, e.g.
/// `[Vibrate1, Vibrate2]` for Edge or `[Vibrate, Pump]` for Max.
List<String> remoteActionNames(ToyModel model) {
  final vibes = model.outputs.where((o) => o.kind == OutputKind.vibrate).length;
  var v = 0;
  return [
    for (final o in model.outputs)
      switch (o.kind) {
        OutputKind.vibrate => vibes > 1 ? 'Vibrate${++v}' : 'Vibrate',
        OutputKind.air => 'Pump',
        OutputKind.rotate => (o.label ?? '').toLowerCase().contains('finger') ? 'Fingering' : 'Rotate',
        OutputKind.oscillate =>
          model.style == CommandStyle.stroker || (o.label ?? '').toLowerCase().contains('thrust')
              ? 'Thrusting'
              : 'Oscillate',
      },
  ];
}

/// The Function command for one toy at [levels] (device steps per motor).
/// It runs for [runFor] and is refreshed while non-zero, so the toy stops
/// on its own soon after this app goes away.
Map<String, Object?> remoteFunctionCommand(
  String toyId,
  ToyModel model,
  List<int> levels, {
  Duration runFor = const Duration(seconds: 4),
}) {
  final names = remoteActionNames(model);
  final parts = [
    for (var i = 0; i < levels.length && i < names.length; i++)
      if (levels[i] > 0) '${names[i]}:${levels[i]}',
  ];
  return {
    'command': 'Function',
    'action': parts.isEmpty ? 'Stop' : parts.join(','),
    'timeSec': parts.isEmpty ? 0 : runFor.inMilliseconds / 1000,
    'toy': toyId,
    'apiVer': 1,
  };
}
