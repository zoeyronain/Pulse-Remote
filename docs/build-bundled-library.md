# Rebuild the bundled pattern library

The **Lovense library** section of the Patterns tab comes from `assets/patterns/lovense_shared.json`, which is built into the app. `tool/merge_pattern_names.py` builds that file.

You only need this to change what ships inside the APK. To add patterns to your own phone, **[Convert and import](convert-and-import.md)** is quicker, and needs no rebuild.

> [!NOTE]
> The library ships only **Lovense's default patterns** (author "system" in the Lovense database). Shared patterns you downloaded or added are left out with `--defaults-only`. Keep it that way for any APK you share. To have your own shared patterns on your phone, [import them](convert-and-import.md) instead.
>
> To ship no library at all, delete the file or replace its contents with `[]`. The app then shows no Lovense library section.

## What the script does

```
tool/merge_pattern_names.py [--exclude "toy,toy"] NAMED OUT SOURCE [SOURCE...]
```

| Argument | What it is |
| --- | --- |
| `NAMED` | The patterns to bundle: a JSON list with a `raw` field (the pattern text) and optionally `label`, `name` and `toy`. Use the output of `tool/extract_lovense_patterns.py`. |
| `OUT` | Where to write the library, normally `assets/patterns/lovense_shared.json`. |
| `SOURCE` | One or more JSON lists with `name`, `author` and `raw`. Patterns in `NAMED` with **identical** `raw` text get that real name and author. |
| `--defaults-only` | Keep only Lovense's default patterns: those whose data matches a `SOURCE` record by author `system`. Used for the bundled library. |
| `--exclude` | Toys to leave out completely, comma-separated, any case (e.g. `"lush,nora 2"`). |

Options go before `NAMED`.

It also:

- **Guesses a toy** for patterns whose header names none. An air-pump channel means Max. A name that mentions a toy ("edge my prostate") means that toy. Others show as **Any toy**.
- **Drops exact repeats**, meaning the same name and the same data.
- **Prints a summary**, e.g. `kept 17 of 180 patterns; 17 got a name from 48 known names; guessed a device for 2`.

Patterns still without a name are named after their toy in the app ("Edge pattern 3").

## Steps

1. Copy your Lovense app data to a `lovense_data` folder, using the [unrooted](export-patterns-unrooted.md) or [rooted](export-patterns-rooted.md) guide.
2. Extract every pattern, both saved and cached:
   ```sh
   python3 tool/extract_lovense_patterns.py lovense_data -o lovense_patterns.json
   ```
3. Build the library from the default patterns only. The same file serves as both input and name source:
   ```sh
   python3 tool/merge_pattern_names.py --defaults-only lovense_patterns.json assets/patterns/lovense_shared.json lovense_patterns.json
   ```
   Without `--defaults-only`, every pattern in the file is bundled, including shared ones you added. Only do that for a build that stays on your own phone.
4. Check it and rebuild the app:
   ```sh
   flutter test test/pattern_library_test.dart
   flutter build apk --release --flavor prod
   ```
   The library test expects certain patterns and toys from the current library. If you bundle different patterns, update its expectations.

## The current library

The bundled file holds Lovense's 17 default patterns. It was built from two earlier exports, `patterns_named.json` (one record per pattern file, with `label` and `toy`) and `patterns_complete.json`. To rebuild it exactly:

```sh
python3 tool/merge_pattern_names.py --defaults-only patterns_named.json assets/patterns/lovense_shared.json patterns_complete.json
```
