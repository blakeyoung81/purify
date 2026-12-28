# Purify

A Mac cleaner made of glass. It shows what fills the disk, says what happens if you remove each thing, burns it away on screen, and can still put it back.

Build it with `./scripts/package.sh` (needs Xcode, macOS 14 or later), then open `Purify.app`. For a complete scan, turn on Full Disk Access for it in System Settings, Privacy & Security.

## What it does

- **Overview**: the disk as a glass of water, with a line where the level would drop to after clearing what is safe.
- **Smart Scan**: one list of what is safe to clear, already ticked for you to review. Your own big files, duplicates and unused apps are listed separately and never ticked.
- **Caches and junk**: every item is tagged Rebuilds itself, Downloads again or Check first. Items of open apps are locked.
- **AI tools**: conversations, models and old versions kept by coding assistants and local model runners. Conversations are listed by title and age, and never ticked for you.
- **Downloads**: sorted by the app or site they came from.
- **iCloud copies**: frees the local copy of files that macOS confirms are safe in iCloud. If it can't confirm that, nothing is offered.
- **Duplicates, Photos and videos**: exact copies and near-identical shots. Select extras keeps the newest or the best, and one always stays.
- **Apps**: what each app keeps, part by part. Smart clean selects only what the app can make or download again.
- **Startup items**: what each one is for, grouped into leftovers, your choice and keep.
- **Speed**: memory, processor, battery, heat and network, with the busiest apps and a menu bar view. There is no "free up memory" button, because macOS fills it again at once.
- **Permissions**: which apps can use your files, screen, camera and microphone. Purify only reads the list.
- **Always leave this alone**: right-click any item and Purify won't suggest or remove it again.
- **Big files, Disk map**: tick files, folders or map tiles. Shift-click selects a range, and Select all is on every list.
- Folders get an emoji or the real app icon. Unknown names are matched by Apple's on-device model, so nothing leaves the Mac.
- **Cleanup history**: put items back, or delete for good only what Purify itself moved to the Trash.

## Glass and fire

The window is tinted glass over your desktop, with one colour per page. Removing something burns the review card away from the button outwards. The fire is a Metal program in `Sources/Purify/Burn.swift` that only plays on a picture of the card: the files go to the Trash. With Reduce Motion on, nothing burns. With Reduce Transparency on, the colours are solid.

## Safety rules in the code

- File removal goes through `Sources/PurifyCore/Remover.swift`, which only moves to the Trash. Photos library items go through Photos, which asks for its own confirmation.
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
python3 scripts/make-sample-home.py /tmp/purify-sample && PURIFY_HOME=/tmp/purify-sample Purify.app/Contents/MacOS/Purify
```

See [docs/findings.md](docs/findings.md) for how Cleaner One works and what was changed.

Purify was called Tidemark until version 3. It is not connected to any other product named Purify, or to MacPaw or Trend Micro.
