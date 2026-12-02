# Importing patterns

Pulse Remote can play the patterns you've saved in the Lovense Remote app (`com.lovense.wear`). Importing copies them into Pulse Remote. They're kept on this phone only and nothing is uploaded.

There are three ways in. All of them start from **Patterns → Import** (the download arrow next to **Create**):

| Way | Needs | Gives you |
| --- | --- | --- |
| **[From Lovense app](#from-lovense-app)** (recommended) | iAdb or Shizuku on the phone, or ADB to copy one folder | Every saved and previewed pattern, with a list to pick from. Real names too if you add the [optional database](#2-names-optional) |
| **[From files](#from-files)** | Pattern files or a JSON export you already have | Whatever is in those files |
| **[With a computer](#with-a-computer)** | ADB and Python 3 on a computer | One JSON file to import with **From files** |

## Where Lovense keeps patterns

| Path | What it holds | Needed? |
| --- | --- | --- |
| `/sdcard/Android/data/com.lovense.wear/files/wear/pattern/` | Pattern files for patterns you **saved** | Yes |
| `/sdcard/Android/data/com.lovense.wear/files/wear/cache/` | Pattern files for patterns you only **previewed or downloaded** | Optional (these have no names) |
| `/data/data/com.lovense.wear/databases/wear.db` (private) | **Names**, authors, toys and playlists of your saved patterns | Optional, only for names |

Android 11 and newer hide every app's `Android/data` folder from other apps. So the **pattern files can only be read through ADB, Shizuku or iAdb**. The database is in the app's private folder, which needs LSPatch's **Expose Private Data**, or Shizuku started with root.

Without the database, patterns still import. They're named after their toy instead: "Hush pattern 3", "Edge pattern 1".

## From Lovense app

**Patterns → Import → From Lovense app.** The screen has two parts: **1. Pattern files (required)** and **2. Lovense Remote data (optional, for names)**.

### 1. Pattern files (required)

#### Using iAdb (recommended, no computer)

[iAdb](https://play.google.com/store/apps/details?id=com.iadb.helper) (free, by File Container) uses the phone's own **Wireless debugging**, so it works without a computer, Termux or Shizuku.

1. Tap **Install iAdb**. It opens iAdb's Play Store page; install it there.
2. Turn on **Developer options**: Settings → About phone → tap **Build number** 7 times.
3. In Settings → Developer options, turn on **Wireless debugging**. This needs Wi-Fi.
4. Open iAdb, tap **Pairing** and confirm, then turn on **Start**.
5. Back in Pulse Remote, tap **Read with iAdb**, and allow Pulse Remote when iAdb asks.

The box shows iAdb's status as you go: "iAdb is not installed", "iAdb hasn't connected to Pulse Remote yet", "Running; Pulse Remote will ask for access", "Ready" and "Connected".

Through iAdb, Pulse Remote runs a small **read-only** helper. It reads the whole `/storage/emulated/0/Android/data/com.lovense.wear` folder (the pattern files are in its `files/`), and can open nothing else there. The one other folder it may open is Lovense Remote's private `databases` folder, and only when Shizuku runs with root (see [Names](#2-names-optional)); anything else is refused.

After the phone restarts, Wireless debugging and iAdb's **Start** are off again. Turn them back on before importing next time.

#### Using Shizuku or Shizuku-Next

[Shizuku](https://github.com/RikkaApps/Shizuku) does the same job as iAdb. If you already use it, or iAdb doesn't work on your phone, use it instead. Any Shizuku works: [Shizuku-Next](https://github.com/rushiranpise/Shizuku-Next) (an improved fork), the official Shizuku, or another fork that keeps its package name.

1. If no Shizuku is installed, the **Use Shizuku or Shizuku-Next** box offers **Download & install** for Shizuku-Next. It gets the latest release from GitHub, checks it against GitHub's SHA-256 checksum and its package name, then Android asks you to confirm. Shizuku-Next is signed differently from the official Shizuku, so the two can't be installed together; if you have the official one, just use it.
2. Open Shizuku and start it: with **Wireless debugging** (Android 11 and newer, no computer), with a computer over ADB, or with root.
3. Back in Pulse Remote, tap **Read with Shizuku**, and allow Pulse Remote in Shizuku's prompt.

The box shows Shizuku's status, including "Connected (root)" when Shizuku runs with root. Pulse Remote runs the same **read-only** helper as with iAdb, limited to Lovense Remote's folder. If Shizuku is the one running and iAdb isn't, its box is shown first.

**Both installed and running?** Then the screen shows one box with an **iAdb | Shizuku** switch instead of two boxes. Pick the one to read with; the choice is remembered. Switching it while the pattern files are being read through the other one reads them again through the one you picked.

Unless Shizuku is set to start on boot, start it again after the phone restarts.

> [!NOTE]
> Any Shizuku start method works for the **pattern files**. For the **Lovense Remote data** (names, from `wear.db`), Shizuku must be **started with root**; started with Wireless debugging or ADB it can't open Lovense Remote's private folder. Without root, use [LSPatch](#with-lspatch) for names.

#### Or copy the folder with ADB

If neither iAdb nor Shizuku works for you, copy the pattern files to `Download/lovense_files`, where any app can read them:

- **ADB from a computer:** the screen shows this command with a copy button:
  ```sh
  adb shell cp -r /sdcard/Android/data/com.lovense.wear/files /sdcard/Download/lovense_files
  ```
- **A file manager with Shizuku or root access:** copy `Android/data/com.lovense.wear/files` to `Download/lovense_files`.

Then tap **Choose** under the command, open **Download**, select `lovense_files` and tap **Use this folder**.

When you're done, you can delete the copy: `adb shell rm -r /sdcard/Download/lovense_files`.

### 2. Names (optional)

This only matches names and authors to the patterns automatically (and shows their playlists in the list), from the Lovense app's `databases/wear.db`. Skip it if you don't mind patterns being named after their toy.

There are two ways to get the database: **LSPatch** (any phone, no root) or **Shizuku, which needs root for this** (no patching). If both LSPatch and Shizuku are installed, an **LSPatch | Shizuku** switch picks which one; the choice is remembered, and Pulse Remote remembers your LSPatch folder while you use Shizuku, so you can switch back.

#### With Shizuku (root)

If Shizuku runs with **root**, tap **Read names with Shizuku**. It reads `wear.db` straight from `/data/data/com.lovense.wear/databases`, read-only, with no patching and nothing uninstalled.

This doesn't work when Shizuku is started with Wireless debugging or ADB: Android only lets root open another app's private folder. The box then says "Shizuku is running without root (ADB)" and the button is greyed out; use LSPatch instead.

#### With LSPatch

LSPatch needs Lovense Remote patched once with **Expose Private Data**. No modules are needed. Tap **Set up LSPatch** (in the "Optional: set up LSPatch" box) for the guided version:

1. **Install LSPatch.** **Download & install** gets the latest release from [JingMatrix/LSPatch](https://github.com/JingMatrix/LSPatch/releases). Pulse Remote checks the download against GitHub's SHA-256 checksum and its package name, then Android asks you to confirm. The first time, Android asks you to allow Pulse Remote to install apps ("Install unknown apps").
2. **Patch Lovense Remote.** In LSPatch: **Manage → +**, pick the installed Lovense Remote, select **Expose Private Data** in the patch options, then patch and install.
3. **Choose Lovense Remote in Pulse Remote.** Under **Lovense Remote data**, tap **Choose**. In the files picker, open the side menu (☰), select **Lovense Remote**, then tap **Use this folder** and allow access.

> [!WARNING]
> Android makes you uninstall the Play Store version of Lovense Remote before installing the patched one. That deletes patterns that exist only on this phone. **Import the pattern files first**, and sign in to Lovense Remote so your patterns are synced to your account. Sign in again in the patched app afterwards. The patched app doesn't update from the Play Store; patch the new version again to update.

### 3. Pick and import

After you choose a folder, Pulse Remote scans it ("Looking for patterns… checked 120 files"), then lists what it found:

- **Saved**: patterns saved in the Lovense app, with their names when the database was added.
- **All**: also patterns you only previewed or downloaded. These have no names and are named after their toy.

Each pattern shows its name, author, toy, length, playlists and a small preview. Ones you already have say **already in Pulse Remote** and can't be ticked again.

New saved patterns start ticked. Use **Select all new** or tick them one by one, then tap **Import N** at the bottom. A message confirms how many were imported.

Pulse Remote remembers the folders you chose. Next time, open **From Lovense app** and it scans again; the refresh button at the top (**Scan again**) does the same. A remembered iAdb or Shizuku source reconnects first, so that app has to be running.

## From files

**Patterns → Import → From files** opens the Android file picker. Pick one file or several at once:

- **Pattern files** from the Lovense app, e.g. from `Android/data/com.lovense.wear/files/wear/pattern/` (copied somewhere you can reach). Each file is named after its file name.
- **A JSON export**: a list of `{"name": …, "author": …, "raw": …}` records, such as `lovense_patterns.json` from the [computer route](#with-a-computer). A `toy` field is used too when present.

A message says how many were imported, how many you already had ("already saved"), and any that were empty or unreadable.

## With a computer

If you'd rather work on a computer, copy the Lovense app's data with ADB, convert it into one file, and import that with **From files**:

1. Copy the data: [phone not rooted](export-patterns-unrooted.md) or [phone rooted](export-patterns-rooted.md).
2. [Convert it](convert-and-import.md) with `tool/extract_lovense_patterns.py` into `lovense_patterns.json`.
3. Push it to the phone and import it with **From files**.

## After importing

- **Imported**: your patterns appear in their own section on the Patterns tab. Tap one to play it on your connected toys.
- **My toys**: the button at the top of the Patterns tab chooses which toys' patterns are shown, for both imported and library patterns. Every Lovense toy is listed; toys with patterns come first with their count. Your own recordings always show.
- **Player**: tap **Open player** on the Now playing card for the full player, with a graph, speed, loop, skip and play/pause.
- **Partner and remote play**: imported patterns can be played on a partner's toys or on Lovense remote play toys, from the **Patterns** card on those screens.
- **Duplicates**: importing the same pattern again is skipped, so re-importing is safe.
- **Remove all**: next to the **Imported** heading, removes every imported pattern. Your recordings stay. You can import again later.

## Troubleshooting

**"iAdb hasn't connected to Pulse Remote yet"**
iAdb has to be paired and started, with Wireless debugging on. If you started iAdb after opening Pulse Remote, close Pulse Remote fully (swipe it away from recent apps) and open it again. Also check that Pulse Remote is allowed under iAdb's **Permissions**.

**"Shizuku isn't running, or hasn't reached Pulse Remote yet"**
Open Shizuku and check it says it's running. If you started it after opening Pulse Remote, close Pulse Remote fully and open it again.

**"Shizuku access was denied"**
Open Shizuku, go to its list of authorized apps, and allow Pulse Remote. Then tap **Read with Shizuku** again.

**"Needs Android 11 or newer"**
iAdb needs Android 11. On older phones, use Shizuku (started with a computer or root), the ADB copy command, or a file manager to copy the folder to `Download/lovense_files`.

**"No pattern files found"**
Check that you're reading `Android/data/com.lovense.wear` (through iAdb or Shizuku) or chose your `Download/lovense_files` copy, not the Lovense Remote data. Open Lovense Remote once and let your patterns download, then tap **Scan again**.

**Patterns are named "Hush pattern 3" and so on**
The database wasn't found, or those patterns are previewed rather than saved. Add the [Lovense Remote data](#2-names-optional). The screen shows "wear.db found" or "wear.db not found" next to it.

**"Could not read a folder"**
Android may have dropped access to a folder you chose earlier. Tap **Choose** and pick it again.

## Privacy

Pulse Remote only reads from the Lovense app; it never changes or deletes anything there. Imported patterns are stored on this phone only.

The Lovense database also holds your account email and toy list. Pulse Remote reads it from a temporary copy that is deleted afterwards. If you copy `databases` anywhere yourself, keep it private.
