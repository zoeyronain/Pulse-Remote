# Export Lovense patterns without root

Two parts:

- **Pattern files** (required) are in `/sdcard/Android/data/com.lovense.wear/files`. ADB can read them directly. No patching is needed for these.
- **The database** (optional, only for matching names) is in the app's private folder. **[LSPatch](https://github.com/JingMatrix/LSPatch)** by JingMatrix opens it up with its **Expose Private Data** option. No modules are needed.

> [!TIP]
> No computer? Pulse Remote can do this on the phone: **Patterns → Import → From Lovense app**. It reads the pattern files with iAdb, and LSPatch can be installed from **Set up LSPatch**. See [Importing patterns](import-patterns.md). This guide is the ADB route.

## What you need

- An Android 9 or newer phone.
- A computer with **ADB**, from [Android platform tools](https://developer.android.com/tools/releases/platform-tools).
- **USB debugging** turned on. To get it: Settings → About phone → tap **Build number** 7 times, then Settings → Developer options → **USB debugging**.

Connect the phone and check it shows up as `device` (accept the prompt on the phone the first time):

```sh
adb devices
```

## 1. Pull the pattern files

Close the Lovense app first, so nothing changes mid-copy, then pull its pattern files:

```sh
adb shell am force-stop com.lovense.wear
mkdir lovense_data
adb pull /sdcard/Android/data/com.lovense.wear/files lovense_data/files
```

On Windows PowerShell the commands are the same. `mkdir` works there too.

That's enough to import: patterns without names are named after their toy ("Hush pattern 3"). For the real names, add the database (steps 2–4).

**Importing on the phone instead of a computer:** copy the pattern files to Download, where Pulse Remote's picker can reach them:

```sh
adb shell cp -r /sdcard/Android/data/com.lovense.wear/files /sdcard/Download/lovense_files
```

Then in Pulse Remote go to **Patterns → Import → From Lovense app** and choose `Download/lovense_files` as the pattern files. Remove the copy afterwards with `adb shell rm -r /sdcard/Download/lovense_files`.

## 2. Install LSPatch (optional, for names)

Installing [Shizuku](https://shizuku.rikka.app/) is optional, but lets LSPatch install apps without extra prompts. On Android 16 and later it's recommended.

> [!WARNING]
> The patched app is signed differently from the Play Store one, so Android makes you **uninstall the original first**. That deletes the app's local data, and with it any patterns that exist only on this phone.
>
> Before you start, sign in to Lovense Remote and make sure your patterns are synced to your account. After patching, sign in again and let them download. **Pull the pattern files (step 1) before patching**, in case anything is lost.
>
> The patched app also won't update from the Play Store. To update, patch the new version again.

1. Open the [LSPatch releases page](https://github.com/JingMatrix/LSPatch/releases) and download the `manager-…-release.apk` file from the latest release (e.g. `manager-v1.2-487-release.apk`). Skip the `-debug` and `.jar` files.
2. Install it from the computer:
   ```sh
   adb install manager-v1.2-487-release.apk
   ```

## 3. Patch Lovense Remote with "Expose Private Data"

1. Install **Lovense Remote** from the Play Store, if it isn't installed already.
2. Open **LSPatch**, go to **Manage**, and tap **+** (add / new patch).
3. Choose the installed app option and pick **Lovense Remote** (`com.lovense.wear`).
4. In the patch **options**, select **Expose Private Data**. No modules are needed.
   This adds a Storage Access Framework provider to the patched app, so the Android files picker can open its private folder.
5. Start the patch and install the result. Uninstall the original app when asked (see the warning above).
6. Open the patched **Lovense Remote** once, and sign in so your patterns download.

## 4. Get the database

**On the phone, in Pulse Remote:** go to **Patterns → Import → From Lovense app**. Under **Lovense Remote data**, tap **Choose**. In the files picker, open the side menu (☰), select **Lovense Remote**, and tap **Use this folder**. Pulse Remote reads `databases/wear.db` from there itself.

**For the computer route:** copy the database out with the system **Files** app (or another file manager that uses the Android files picker). Open its side menu, select **Lovense Remote**, and copy the `databases` folder into `Download/lovense_data/`. Then pull it:

```sh
adb pull /sdcard/Download/lovense_data/ lovense_data/private
adb shell rm -r /sdcard/Download/lovense_data
```

Then follow **[Convert and import](convert-and-import.md)** with the `lovense_data` folder.

## Afterwards

The patched app still works as normal. If you'd rather go back:

- Restore the original from LSPatch (**Manage → the app → Restore**).
- Or uninstall it and reinstall from the Play Store.
