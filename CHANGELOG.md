# Changelog

All notable changes to Pulse Remote. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-02

First version. An independent Android app (Flutter) for Lovense toys over
Bluetooth, built from the open-source Buttplug protocol documentation. It is
not made by or affiliated with Lovense.

### Added

#### Toys and Bluetooth
- Scan for and connect to Lovense toys over Bluetooth (`flutter_reactive_ble`).
- Identify toys and read their battery level.
- Catalogue of Lovense models and their motors: vibration, rotation, air pump, thrust and finger motion.
- Automatic reconnect for up to 2 minutes when a toy drops out of range, with "Connection lost, reconnecting…" shown in the app.
- Bluetooth log for each toy (commands sent and replies received), with **Check battery** and **Copy** buttons.

#### Controls
- Control tab: a touch pad, a choice of toys to drive, and sliders for each toy.
- Full-screen dashboard for each toy, opened by tapping a toy. It shows battery and connection badges, the drive mode, linked or separate motors, a card per motor and a STOP button.
- Drive modes: Manual, Pulse, Wave and Ramp. In each mode the sliders set each motor's maximum.
- **Link motors** switch and an **All motors** slider for toys with more than one motor.
- Separate controls for each motor on toys with two or more motors:
  - Duplicate motors are numbered, e.g. "Vibration 1" and "Vibration 2".
  - A note says where the motors are on Edge, Dolce and Gemini.
  - **Find** buzzes just one motor so you can tell which it is.
  - **Rename** gives a motor your own name, saved on the phone for that toy.
- Reverse-direction button for rotating motors.
- **Stop all** button on every screen.

#### Patterns
- Built-in patterns, plus recording your own from the touch pad.
- Import Lovense pattern files (JSON exports and `.pat` files).
- Bundled library of 116 Lovense shared patterns:
  - real names and authors where known;
  - labelled with the toy each was made for;
  - filter chips by toy, with your connected toys listed first.
- Pattern cards show:
  - a play/stop button;
  - tags for the toy, length (e.g. `23:49`) and step time;
  - a 36-bar preview;
  - while playing, a scrub bar to jump to any point.
- **Now playing** card with a live graph of the last 10 seconds of levels, one line per channel, plus the whole pattern with a playhead.

#### Remote play
- **Lovense remote play**: control a partner's toys over the internet through the Lovense Remote app, using Lovense's Standard Socket API.
  - Needs your own Lovense developer token, kept in Android's secure storage.
  - Your partner links by scanning a QR code, or you copy the link and send it.
  - Their toys stop on their own within about 4 seconds if this app or the internet drops.
- **Partner play** (Pulse Remote to Pulse Remote): one phone shares its toys and gets a pairing code; the other enters it to control them.
  - The sharing phone can pause or end control at any time.
  - Its toys stop if the partner disconnects or nothing is heard for 6 seconds.
  - Both sides reconnect after a dropped connection.
  - The relay address defaults to `wss://relay.zoeyrae.dev/ws` and can be changed in the app.
- Both kinds of remote play can follow the touch pad, patterns and Stop all.

#### Background running
- The app keeps running when you switch apps or the screen turns off, using a background service with a notification.
- The notification shows what's connected and playing, and has a **Stop all** button.
- The service runs only while toys are connected or remote play is active.
- On first use the app asks for notification permission and, once, to be exempt from battery optimisation.

#### Look and feel
- Purple theme (`flex_color_scheme`) and an optional dark "motor control" theme, chosen from the palette menu.
- Status colours for connected, scanning, disconnected and emergency stop.

#### Builds
- Two Android flavors that install side by side:
  - `prod`: "Pulse Remote", the default build.
  - `dev`: "Pulse Remote Dev", app ID suffix `.dev`, version suffix `-dev`, with an orange DEV banner.

#### Relay server (`server/`)
- A small Dart relay that pairs two phones by a 10-character code and passes messages between them. It stores nothing and doesn't log connections.
- Code guessing is limited to 20 tries a minute per address, and only one controller is allowed at a time.
- After a dropped connection, the sharing phone has 2 minutes to resume with the same code.
- Deployment files:
  - systemd service;
  - Proxmox container script (CT 800, tagged `mcp-managed`);
  - install script;
  - nginx and Caddy reverse-proxy examples.
- Deployed on Proxmox container 800 behind nginx at `relay.zoeyrae.dev`.

#### Tools
- `tool/merge_pattern_names.py` rebuilds the bundled library. It:
  - restores real pattern names and authors;
  - excludes chosen toys;
  - guesses the toy for unlabelled patterns;
  - drops duplicates.

### Changed
- Bluetooth library switched from `flutter_blue_plus` to `flutter_reactive_ble` (BSD-3 licence).
- The Control tab's motor controls now use the shared motor card, with presets, a live percentage and an off button.

### Fixed
- **Wrong battery level:** a stray reply such as `1;` could show 1% battery. Now only the reply to a battery check updates the level, and replies are matched to the request that expects them.
- **Rename crash:** the motor rename box threw an error when it closed.
- **No internet in release builds:** release builds were missing the internet permission needed for remote play and partner play.
- **Duplicate patterns:** 11 exact repeats were removed from the bundled library. Repeats are also dropped when patterns load, and imports skip patterns already in the library.

### Removed
- Patterns for toys you don't use, kept out of the bundled library: Diamo, Dolce, Lush, Mini XMachine, Mission, Nora, Nora 2, Osci, Tenera, Valor, XMachine, Fizz, Glint, Gravity, Max, Solace Pro, Flexer, Ferri and Gush.
  - One pattern now labelled Max remains, because its toy was only guessed from its air-pump channel.
