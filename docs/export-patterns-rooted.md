# Export Lovense patterns with root

With root you can copy the Lovense Remote app's data straight out, without patching anything. Pick one way.

## Option A: from a computer with adb

You need [Android platform tools](https://developer.android.com/tools/releases/platform-tools) and USB debugging turned on (Settings → Developer options).

1. Close Lovense Remote so its database is fully written:
   ```sh
   adb shell am force-stop com.lovense.wear
   ```
2. Pack the pattern parts into Downloads. Allow the root prompt on the phone the first time:
   ```sh
   adb shell su -c "tar -C /data/data/com.lovense.wear -cf /sdcard/Download/lovense_data.tar databases"
   ```
3. Copy the archive to the computer, unpack it, and tidy up the phone:
   ```sh
   adb pull /sdcard/Download/lovense_data.tar
   mkdir -p lovense_data/private && tar -xf lovense_data.tar -C lovense_data/private
   adb shell rm /sdcard/Download/lovense_data.tar
   ```
4. Pull the **pattern files**. They live in shared storage, not in the private folder:
   ```sh
   adb pull /sdcard/Android/data/com.lovense.wear/files lovense_data/files
   ```

## Option B: on the phone with a root file manager

1. Force-stop Lovense Remote (Settings → Apps → Lovense Remote → Force stop).
2. In a root-capable file manager (e.g. MiXplorer or Material Files with root enabled), open `/data/data/com.lovense.wear/`.
3. Copy the `databases` folder to `Download/lovense_data/`.
4. Pull it, together with the app's shared folder, to the computer:
   ```sh
   mkdir lovense_data
   adb pull /sdcard/Download/lovense_data/ lovense_data/private
   adb pull /sdcard/Android/data/com.lovense.wear/files lovense_data/files
   ```

## Next

Follow **[Convert and import](convert-and-import.md)** with the `lovense_data` folder.

Your copy holds only your patterns and settings. It doesn't include your password, but `databases` does include your account email and toy list, so keep it private.
