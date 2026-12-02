# Pulse Remote

An independent Android app, written in Flutter, that controls Lovense-compatible toys over Bluetooth LE. It is **not** made by, affiliated with, or endorsed by Lovense. It talks to toys directly and needs no account or cloud service.

## Features

- **Toys**: scan, connect several toys at once, see model, firmware and battery, power off, reconnect.
- **Control**: a touch pad (finger height = intensity) that drives every selected toy, plus a slider for each motor (vibration, rotation with direction reverse, air pump, thrust).
- **Patterns**: seven built-in looping patterns; record your own from the touch pad (up to 60 s), saved on the device. Long-press a saved pattern to delete it.
- **Lovense library**: Lovense's own default patterns (17, author "system") are bundled in `assets/patterns/lovense_shared.json` and shown read-only under "Lovense library". Shared patterns from other users are not bundled; import your own instead. It is built with `tool/merge_pattern_names.py`; see [docs/build-bundled-library.md](docs/build-bundled-library.md). Patterns for every toy are bundled; **My toys** (on the Patterns tab) picks which toys' patterns are shown.
- **Your own Lovense patterns**: see **[Importing patterns](docs/import-patterns.md)**. On the phone, **Patterns → Import → From Lovense app** reads the Lovense Remote app's patterns through iAdb or Shizuku (including Shizuku-Next), or a copy made with ADB, and lets you pick which to import; names are optional, through LSPatch. The [docs](docs/README.md) also cover doing it from a computer, with or without root.
- **Import from files**: **Patterns → Import → From files** reads a JSON export (a list of `{name, author, raw}` records) or individual `.pat` files. Imported patterns are stored on the phone. Multi-motor patterns (`v1,v2`, `v,r`, `v,p`, `pos`) drive the matching motors; a motor with no matching channel follows the strongest one.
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

The Lovense pattern import uses `saf_util` and `saf_stream` (BSD-3-Clause), `sqlite3` (MIT) and `crypto` (BSD-3-Clause). For reading `Android/data` without a computer it includes the source of [iAdb-api](https://github.com/FileContainer/iAdb-api) by FileContainer (MIT; see `android/app/src/main/java/com/iadb/`), which talks to the separate [iAdb](https://play.google.com/store/apps/details?id=com.iadb.helper) app.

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
in `server/` (see `server/README.md` to run your own).

## Two installs: prod and dev

The Android app has two flavors that install side by side, each with its own data and permissions:

| Flavor | App ID | Name | Build |
|---|---|---|---|
| `prod` (default) | `dev.pulseremote.pulse_remote` | Pulse Remote | `flutter build apk --release` → `app-prod-release.apk` |
| `dev` | `dev.pulseremote.pulse_remote.dev` | Pulse Remote Dev | `flutter build apk --release --flavor dev` → `app-dev-release.apk` |

To build under your own app ID, add `pulse.applicationId=com.example.yourapp` to `android/pulse.local.properties`
(gitignored; not `local.properties`, which Flutter rewrites), or set `PULSE_APPLICATION_ID`. The dev flavor adds `.dev` to it.

### Build-time defaults (kept out of git)

These values can be built into the APK without being in the source. Copy
[`dart_defines.example.json`](dart_defines.example.json) to `dart_defines.json` in the project folder (gitignored),
or make `dart_defines.json` a link to a copy kept outside the repo, and fill it in:

```json
{
  "PULSE_RELAY_URL": "wss://relay.example.com/ws",
  "LOVENSE_DEVELOPER_TOKEN": "YOUR_LOVENSE_DEVELOPER_TOKEN",
  "LOVENSE_WEBSITE_NAME": "Your Website Name",
  "FIREBASE_API_KEY": "YOUR_FIREBASE_WEB_API_KEY",
  "FIREBASE_APP_ID": "1:000000000000:android:0000000000000000000000",
  "FIREBASE_PROJECT_ID": "your-firebase-project",
  "FIREBASE_SENDER_ID": "000000000000"
}
```

Then build with **`tool/build_apk.sh`** (both flavors; or `tool/build_apk.sh prod`). It finds the file
(`--defines PATH`, then `$PULSE_DART_DEFINES`, then `dart_defines.json`) and checks it with
`tool/check_dart_defines.py` first:

- Each value is checked: the relay must be a `ws://` or `wss://` address; the token must have no spaces and be long
  enough. A value that's missing, still the example placeholder, or malformed is **left out with a warning**, and
  the app uses its built-in default for it. With no file at all, everything is built in.
- The token is never printed, only "set (N characters)".
- `--strict` stops the build instead of leaving values out.

Built-in defaults: no relay address (enter one in the app), and remote play asks for the token and Website Name in
its settings.

Plain `flutter build apk --dart-define-from-file=PATH` still works, but skips the checks; Flutter only reads the
file you name.

- `FIREBASE_*`: connects the app to Firebase, so the token, Website Name and relay address can come from
  **Remote Config** and change without a new build. See **[Defaults from Firebase](docs/firebase.md)**. The order is:
  entered in the app, then Firebase, then the values below.
- `PULSE_RELAY_URL`: the partner play relay address the app starts with.
- `LOVENSE_DEVELOPER_TOKEN` and `LOVENSE_WEBSITE_NAME`: remote play works without entering them in the app. A token
  and Website Name saved in the app take priority; **Use built-in** goes back to these.

Anything built in can be read back out of the APK by anyone who has it, so only share such builds with people you'd
give the token to.

`flutter run --flavor dev` runs the test install. The dev app shows an orange DEV banner. A Bluetooth toy
can only be connected to one of them at a time.
