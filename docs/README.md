# Pulse Remote docs

## Importing patterns

**[Importing patterns](import-patterns.md)** is the main guide. It covers all three ways in, from **Patterns → Import**:

- **From Lovense app** (recommended): reads Lovense Remote's pattern files on the phone through [iAdb](import-patterns.md#using-iadb-recommended-no-computer) or [Shizuku / Shizuku-Next](import-patterns.md#using-shizuku-or-shizuku-next), or a copy made with ADB. You tick which ones to import. Real names are optional, through LSPatch's **Expose Private Data**, or Shizuku if it's started with root.
- **From files**: pattern files or a JSON export you already have.
- **With a computer**: copy with ADB, convert with a script, import the file.

It also explains [where Lovense keeps patterns](import-patterns.md#where-lovense-keeps-patterns), [what you can do after importing](import-patterns.md#after-importing) (My toys, the player, partner and remote play, removing them) and [troubleshooting](import-patterns.md#troubleshooting).

In short: the **pattern files** in `/sdcard/Android/data/com.lovense.wear/files` are required, and can only be read through iAdb, Shizuku or ADB. The **database** (`wear.db`) is optional and only used to name them.

## Computer guides

Use these if you'd rather copy the Lovense app's data with **ADB** on a computer:

- **[Phone is not rooted](export-patterns-unrooted.md)**: pulls the pattern files with ADB; LSPatch's Expose Private Data for the database.
- **[Phone is rooted](export-patterns-rooted.md)**: copies the folders directly.
- **[Convert and import](convert-and-import.md)**: turns the copied data into one `lovense_patterns.json` and imports it with **From files**.

## For developers

- **[Defaults from Firebase](firebase.md)**: serve the Lovense developer token, Website Name and relay address from Firebase Remote Config, with the build-time values as a fallback.
- **[Rebuild the bundled pattern library](build-bundled-library.md)**: change the "Lovense library" that ships inside the APK, using `tool/merge_pattern_names.py`.
