# Changelog

All notable changes to Pulse Remote. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

## [1.1.0] - 2026-12-02

First version. An independent Android app (Flutter) for Lovense toys over
Bluetooth, built from the open-source Buttplug protocol documentation. It is
not made by or affiliated with Lovense.

### Added

#### Toys and Bluetooth
- Scan for and connect to Lovense toys over Bluetooth (`flutter_reactive_ble`).
- Identify toys and read their battery level.
- Battery badge on every connected toy (Toys tab and the toy's full-screen controls): green, amber below 40%, red at 20% and below. It shows "Checking…" while asking and "Battery ?" if the toy hasn't answered; tap it to check again. After connecting, the app asks up to 3 times, then every minute.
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
- Bundled library of Lovense's 17 default patterns (Pulse, Wave, Earthquake, Fireworks, the activity patterns and others), labelled with the toy each was made for, with filter chips by toy (connected toys first). No shared patterns from other users are included.
- **My toys** (button at the top of the Patterns tab) shows only the toys you pick, e.g. Domi, Hush and Edge:
  - lists every Lovense toy Pulse Remote supports (35), those with patterns first with their count;
  - filters both the library and imported patterns; your own recordings always show;
  - with or without "Any toy" patterns, and a summary of what's shown and how many are hidden;
  - saved on the phone; pick none to show everything.
- Pattern cards show:
  - a play/stop button;
  - tags for the toy, length (e.g. `23:49`) and step time;
  - a 36-bar preview;
  - while playing, a scrub bar to jump to any point.
- **Now playing** card with a live graph of the last 10 seconds of levels, one line per channel, the whole pattern with a playhead, and **Open player**.
- **Pattern player** (a Lovense-style "Pattern play" screen):
  - a live graph of the last 10 seconds, and the title, author and toy;
  - **Speed** from 0.5× to 2×;
  - a seek bar with elapsed and remaining time;
  - **loop** or **play once**, **back / forward 15 s**, and **play / pause** (pausing holds the position with the toys at 0);
  - a pattern list to switch patterns, and **Stop**.
  - It opens from the Now playing card, and from the **Patterns** card on the Partner and Remote play screens.

#### Remote play
- **Lovense remote play**: control a partner's toys over the internet through the Lovense Remote app, using Lovense's Standard Socket API.
  - Needs a Lovense developer token and Website Name: entered in the app (the token kept in Android's secure storage), or built into the APK with `LOVENSE_DEVELOPER_TOKEN` and `LOVENSE_WEBSITE_NAME` in a `--dart-define-from-file` JSON kept out of git. Ones entered in the app win; **Use built-in** goes back.
  - Your partner links by scanning a QR code, or you copy the link and send it.
  - Their toys stop on their own within about 4 seconds if this app or the internet drops.
  - **Patterns** card: plays any of your patterns on the remote toys only, with the pattern player. Commands go out at most every 200 ms, so fast patterns are smoothed. Moving a remote toy's slider or the touch pad takes over.
- **Partner play** (Pulse Remote to Pulse Remote): one phone shares its toys and gets a pairing code; the other enters it to control them.
  - The sharing phone can pause or end control at any time.
  - Its toys stop if the partner disconnects or nothing is heard for 6 seconds.
  - Both sides reconnect after a dropped connection.
  - Both phones set the same relay address in the app. A build can supply a default with `--dart-define=PULSE_RELAY_URL=…`.
  - **Patterns** card: **Play a pattern** picks any of your patterns (searchable, filtered by My toys) and plays it on the partner's toys only, with the pattern player. Pause, speed, loop and seeking are sent to their phone.
  - Patterns are sent whole and play on the partner's phone, so they stay smooth on a slow connection. They're gzipped and sent in pieces under the relay's 16 KiB limit, and a pattern their phone already has isn't sent again.
  - Their phone stops a pattern like the sliders: on pause, on a dropped link, or after 6 seconds of silence. It shows "Your partner is playing …", and goes back to its own speed and loop afterwards. After a reconnect the pattern picks up where it would be.
  - A partner on an older version still gets patterns step by step.
- Both kinds of remote play can follow the touch pad, patterns and Stop all. Pause, speed and loop from the Patterns tab follow through to a partner too.

#### Background running
- The app keeps running when you switch apps or the screen turns off, using a background service with a notification.
- The notification shows what's connected and playing, and has a **Stop all** button.
- The service runs only while toys are connected or remote play is active.
- On first use the app asks for notification permission and, once, to be exempt from battery optimisation.

#### Importing your Lovense patterns
- **Patterns → Import** offers **From Lovense app** and **From files**.
- **From Lovense app**: reads pattern files from `Android/data/com.lovense.wear/files`, through iAdb or Shizuku, or a copy in Download made with ADB. No computer needed.
  - Names are optional. They come from the app's `wear.db`: select "Lovense Remote" in the files picker, after patching it with LSPatch's "Expose Private Data". This matches names, authors and toys, and shows playlists in the list.
  - It lists saved and previewed patterns (**Saved** and **All** tabs) with tick boxes and previews, marks ones you already have, and remembers the folders you chose.
- **From files**: JSON exports (`{name, author, raw}` records) and single Lovense pattern files, one or several at once.
- **Read with iAdb**: reads `Android/data/com.lovense.wear/files` on Android 11 and newer without a computer, Termux or Shizuku. It goes through the [iAdb](https://play.google.com/store/apps/details?id=com.iadb.helper) app and the phone's own Wireless debugging. Pulse Remote's helper runs with ADB-shell rights but is read-only and limited to Lovense Remote's folder. Includes the MIT-licensed iAdb-api source.
- **Read with Shizuku**: reads the same folder through Shizuku, as well as iAdb. Works with [Shizuku-Next](https://github.com/rushiranpise/Shizuku-Next), the official Shizuku and other forks that keep its API. The same read-only helper runs with Shizuku's ADB or root rights. When iAdb and Shizuku are both installed and running, an **iAdb | Shizuku** switch picks which one to read with (remembered; switching reads again through the chosen one). If no Shizuku is installed, it offers to download Shizuku-Next from GitHub (checked against GitHub's SHA-256 and its package name). Uses the Apache-2.0 Shizuku API.
- **Names with Shizuku (root)**: when Shizuku runs with root, it reads `wear.db` straight from Lovense Remote's private `databases` folder, read-only, with no patching. With ADB-mode Shizuku the option explains why it can't (only root can open another app's private data). When LSPatch and Shizuku are both installed, an **LSPatch | Shizuku** switch picks the names source; the choice and the LSPatch folder are remembered. iAdb and Shizuku now read the whole `Android/data/com.lovense.wear` folder, not only `files/`.
- **Set up LSPatch** (optional, only for matching names; a button in Import from Lovense app): downloads LSPatch from its latest GitHub release, checks the file's SHA-256 against GitHub and its package name, then installs through Android's installer (you confirm). It shows how to patch Lovense Remote with **Expose Private Data** (no modules needed) and how to select **Lovense Remote** in the files picker.
- `docs/import-patterns.md`: the main guide to importing patterns (From Lovense app with iAdb, Shizuku or an ADB copy, optional names through LSPatch, From files, the computer route, what to do after importing, and troubleshooting).
- `docs/` guides for copying the Lovense Remote app's data to a computer with ADB, then converting it:
  - without root: pattern files pulled from `/sdcard/Android/data/com.lovense.wear/files`, and the database through LSPatch's "Expose Private Data";
  - with root, using adb or a root file manager.
- `tool/extract_lovense_patterns.py` turns the copied folder into one importable JSON file, with real names, authors and toys.
- Imported patterns with no name are named after their toy ("Edge pattern 3") instead of "Untitled".

#### Look and feel
- **About** (info button on the Toys tab) shows the app version and a **Changelog** button that opens this changelog, bundled with the app.
- **Appearance** screen (palette button on the Toys tab) to change the app's colours:
  - 12 accent colours (Purple, the default, plus Violet, Indigo, Blue, Cyan, Teal, Green, Amber, Orange, Red, Pink and Sakura), or any **custom** colour from hue, saturation and brightness sliders or a hex code;
  - **Dark**, **Light** or **System** brightness (dark by default);
  - **Pure black** background for OLED screens;
  - the fixed dark, cyan **Motor control** style;
  - a live preview and a **Reset** button. Choices are saved on the phone.
- Themes use `flex_color_scheme`, with status colours for connected, scanning, disconnected and emergency stop.

#### Builds
- Two Android flavors that install side by side:
  - `prod`: "Pulse Remote", the default build.
  - `dev`: "Pulse Remote Dev", app ID suffix `.dev`, version suffix `-dev`, with an orange DEV banner.
- **Defaults from Firebase Remote Config**: the Lovense developer token, Website Name and partner relay address (`lovense_developer_token`, `lovense_website_name`, `relay_url`) can be changed without a new build. Order: entered in the app, then Firebase (cached offline, refreshed hourly and live), then build-time values. The app connects with four IDs from `dart_defines.json` (`FIREBASE_*`), so no Firebase config file is in git; without them Firebase is skipped. The partner relay settings have a **Use default** button. See `docs/firebase.md`.
- `tool/build_apk.sh` builds the release APKs with build-time settings from `dart_defines.json` (gitignored; see `dart_defines.example.json`). `tool/check_dart_defines.py` checks it first: missing, placeholder or malformed values are left out with a warning so the built-in defaults are used, and the token is never printed.
- Your own app ID without editing the source: set `pulse.applicationId` in `android/pulse.local.properties` (not committed), pass `-Ppulse.applicationId=…`, or set `PULSE_APPLICATION_ID`. The default is `dev.pulseremote.pulse_remote`.

#### Relay server (`server/`)
- A small Dart relay that pairs two phones by a 10-character code and passes messages between them. It stores nothing and doesn't log connections.
- Code guessing is limited to 20 tries a minute per address, and only one controller is allowed at a time.
- After a dropped connection, the sharing phone has 2 minutes to resume with the same code.
- Deployment files:
  - systemd service;
  - Proxmox container script;
  - install script;
  - nginx and Caddy reverse-proxy examples.

#### Tools
- `tool/merge_pattern_names.py` rebuilds the bundled library. It:
  - restores real pattern names and authors;
  - with `--defaults-only`, keeps only Lovense's own default patterns (author "system");
  - excludes chosen toys;
  - guesses the toy for unlabelled patterns, keeping a toy that's already set;
  - drops duplicates.

### Changed
- Bluetooth library switched from `flutter_blue_plus` to `flutter_reactive_ble` (BSD-3 licence).
- The Control tab's motor controls now use the shared motor card, with presets, a live percentage and an off button.

### Fixed
- **Wrong battery level:** a stray reply such as `1;` could show 1% battery. Now only the reply to a battery check updates the level, and replies are matched to the request that expects them.
- **Rename crash:** the motor rename box threw an error when it closed.
- **No internet in release builds:** release builds were missing the internet permission needed for remote play and partner play.
- **Duplicate patterns:** 11 exact repeats were removed from the bundled library. Repeats are also dropped when patterns load, and imports skip patterns already in the library.
