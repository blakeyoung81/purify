# Tidemark

A Mac cleaner that shows what fills the disk, says what happens if you remove each thing, and can put things back.

Build it with `./scripts/package.sh` (needs Xcode, macOS 14 or later), then open `Tidemark.app`. For a complete scan, turn on Full Disk Access for it in System Settings, Privacy & Security.

## What it does

- **Overview**: the disk as a tank, with a dashed line where the level would drop to after clearing what rebuilds itself.
- **Caches and junk**: every item is tagged Rebuilds itself, Downloads again or Check first. Items of open apps are locked.
- **Big files, Duplicates, Similar photos, Disk map, Apps, Startup items.**
- **Cleanup history**: put items back, or delete for good only what Tidemark itself moved to the Trash.

## Safety rules in the code

- File removal goes through `Sources/TidemarkCore/Remover.swift`, which only moves to the Trash. Photos library items go through Photos, which asks for its own confirmation.
- Refused: system folders, your main folders themselves, anything outside the home and Applications folders, and files that changed since the scan.
- Right before each move it checks again that the app is closed and that the copy you are keeping is still there.
- Scanning never downloads iCloud-only files.
- The app contains no networking code.

## Build and test

```bash
./scripts/package.sh
```

```bash
swift test
```

To practise on made-up files, with their own Trash:

```bash
python3 scripts/make-sample-home.py /tmp/tidemark-sample && TIDEMARK_HOME=/tmp/tidemark-sample Tidemark.app/Contents/MacOS/Tidemark
```

See [docs/findings.md](docs/findings.md) for how Cleaner One works and what was changed.
