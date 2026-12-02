# Convert and import into Pulse Remote

> [!TIP]
> On the phone you don't need this page: **Patterns → Import → From Lovense app** reads the Lovense app's pattern files and names itself. See [Importing patterns](import-patterns.md).

You have copied the Lovense app's data to a folder (see the [unrooted](export-patterns-unrooted.md) or [rooted](export-patterns-rooted.md) guide). Now turn it into one file that Pulse Remote can import.

## 1. Convert (on a computer)

You need Python 3, with nothing else to install. From the Pulse Remote project folder, run:

```sh
python3 tool/extract_lovense_patterns.py lovense_data -o lovense_patterns.json
```

`lovense_data` is the folder you pulled, with `files/` (the pattern files) and, if you copied the database, `private/` inside. The script looks through every file under it, so the layout doesn't matter. It prints something like:

```
Wrote 169 patterns to lovense_patterns.json (48 named from 49 saved; 1 database(s), 356 pattern file(s)).
```

- **Saved patterns** keep their real names and authors.
- **Previewed or downloaded patterns** with no name are included too. Pulse Remote names them after their toy ("Edge pattern 3").
- Add `--saved-only` to leave out the unnamed ones.

If you'd rather do it on the phone, the same command works in Termux (`pkg install python`).

## 2. Import (on the phone)

1. Copy `lovense_patterns.json` to the phone's Downloads folder:
   ```sh
   adb push lovense_patterns.json /sdcard/Download/
   ```
2. In Pulse Remote, open the **Patterns** tab, tap **Import** (the download arrow), then **From files**.
3. Pick the file. A message says how many were imported and how many you already had.

Your patterns appear under **Imported**. Patterns you already have are skipped, so importing again is safe. **Remove all** next to the heading takes them out again.

You can also pick single pattern files (from `Android/data/com.lovense.wear/files/wear/pattern/`) or several at once, if you don't want to run the script.
