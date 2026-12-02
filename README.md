# Pulse Remote

An independent Android app, written in Flutter, that controls Lovense-compatible toys over Bluetooth LE. It is **not** made by, affiliated with, or endorsed by Lovense. It talks to toys directly and needs no account or cloud service.

## Features

- **Toys**: scan, connect several toys at once, see model, firmware and battery, power off, reconnect.
- **Control**: a touch pad (finger height = intensity) that drives every selected toy, plus a slider for each motor (vibration, rotation with direction reverse, air pump, thrust).
- **Patterns**: seven built-in looping patterns; record your own from the touch pad (up to 60 s), saved on the device. Long-press a saved pattern to delete it.
- **Lovense library**: the shared patterns in `assets/patterns/lovense_shared.json` (a personal export) are bundled and shown read-only under "Lovense library". This build is for personal use; remove that file before sharing the APK. It is built from a Lovense export with `tool/merge_pattern_names.py --exclude "diamo,dolce,lush,mini xmachine,mission,nora,nora 2,osci,tenera,valor,xmachine,fizz,glint,gravity,max,solace pro,flexer,ferri,gush" patterns_named.json assets/patterns/lovense_shared.json patterns_complete.json`, which adds real names from the older export; patterns with no known name are named after their device ("Edge pattern 3").
- **Import Lovense patterns**: the download button on the Patterns tab reads a JSON export (a list of `{name, author, raw}` records) or individual `.pat` files. Imported patterns are stored on the phone. Multi-motor patterns (`v1,v2`, `v,r`, `v,p`, `pos`) drive the matching motors; a motor with no matching channel follows the strongest one.
- **Stop all**: a button that appears whenever anything is running.

## Protocol

The protocol layer (`lib/protocol/lovense_protocol.dart`) follows the [Buttplug](https://buttplug.io/docs/dev-guide/) project's Lovense device config and protocol implementation:

- Toys advertise as `LVS-*` / `LOVE-*` and expose one of the known GATT services (`…-4bd4-bbd5-a6920e4c5653`, `fff0`, or Nordic UART). TX is the service UUID + 1 and RX is the service UUID + 2.
- Commands are ASCII strings ending in `;`: `DeviceType;`, `Battery;`, `Vibrate:N;`, `VibrateK:N;`, `Rotate:N;`, `RotateChange;`, `Air:Level:N;`, `Mply:a:b:…;`, `PowerOff;`.
- `DeviceType;` returns `ID:firmware:address;`. The ID selects the model from the catalog, which sets the motor list and how commands are encoded.

Lovense pattern files have a header and a body separated by `#`, e.g. `V:1;T:Edge;F:v1,v2;S:100;#` then `0,0;6,0;20,1;…`. `F` names the channels and `S` is the step length in ms. Each `;` ends a frame of comma-separated levels (0–20; the pump `p` is 0–3). See `lib/patterns/lovense_pattern_format.dart`.

Motor writes are combined so at most one batch goes out every 60 ms, and only motors whose level changed are sent.

## Build

```sh
flutter pub get
flutter test
flutter build apk --release   # or: flutter run
```

Requires a Flutter SDK with Dart 3.14+ and Android compileSdk 37.

## Dependencies

BLE uses [flutter_reactive_ble](https://pub.dev/packages/flutter_reactive_ble) (BSD-3-Clause, by Signify/Philips Hue). The theme uses [flex_color_scheme](https://pub.dev/packages/flex_color_scheme) (BSD-3-Clause) with its deep purple scheme. The other dependencies are `permission_handler`, `shared_preferences`, `provider` and `file_picker`, all under permissive licenses.

## Remote play (over the internet)

Toys tab → **Remote play** drives a partner's toys through the Lovense Remote app, using Lovense's
[Standard Socket API](https://developer.lovense.com/docs/standard-solutions/socket-api.html).

1. Enter your Lovense developer token and the dashboard's Website Name (the token is kept in Android's
   secure storage and only sent to Lovense).
2. Tap **Connect**. Your partner scans the QR code in Lovense Remote (or you copy the link and send it).
3. Each of their toys gets its own sliders. With "Follow touch pad and patterns" on, the Control tab,
   patterns and Stop all drive them too.

Commands run for 4 seconds and are refreshed while a toy is on, so their toys stop within a few seconds
if this app closes or the internet drops. The Socket.IO 2.x client in `lib/remote/socket_io_v2.dart` is
a minimal one written for this API.

## Partner play (Pulse Remote to Pulse Remote)

Toys tab → **Partner play**. One phone taps **Share my toys** and gets a code like `ABCDE-FGHJK`; the
other enters it under **Control my partner** and gets sliders for those toys (the touch pad and patterns
can follow too). The sharing phone can pause or end at any time, and its toys stop if the link goes
quiet for 6 seconds or the partner disconnects. Both phones need the same relay address; the relay is
in `server/` (see `server/README.md` for the Proxmox setup).

## Two installs: prod and dev

The Android app has two flavors that install side by side, each with its own data and permissions:

| Flavor | App ID | Name | Build |
|---|---|---|---|
| `prod` (default) | `dev.pulseremote.pulse_remote` | Pulse Remote | `flutter build apk --release` → `app-prod-release.apk` |
| `dev` | `dev.pulseremote.pulse_remote.dev` | Pulse Remote Dev | `flutter build apk --release --flavor dev` → `app-dev-release.apk` |

`flutter run --flavor dev` runs the test install. The dev app shows an orange DEV banner. A Bluetooth toy
can only be connected to one of them at a time.
