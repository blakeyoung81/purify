# Purify

A Mac cleaner made of glass. It shows what fills the disk, says in plain words what each thing is and whether it can go, and then deletes it to the Trash or burns it for good.

Build it with `./scripts/package.sh` (needs Xcode, macOS 14 or later), then open `Purify.app`. The first time it opens, it walks you through Full Disk Access: it opens System Settings, you drag the icon in, and Purify reopens. It asks once. macOS ties that permission to the signature, so the script signs with your own certificate when you have one. Without one, macOS wants the permission again after each new build. If an entry from an earlier build is in the way, setup says so: take it out with the minus button and add Purify again. Without the permission, Purify leaves out the folders macOS guards one by one, so you don't get a question for each app.

## What it does

Nine icons, each with one picture, a few words and one round button. The lists are a click further in.

- **Smart Scan**: what is safe to clear, ready to review, next to malware, startup items, clutter and updates. Your own files are only suggested, never ticked.
- **Cleanup**: caches, logs, build files, packages inside coding projects, installers, and what AI tools keep (conversations, models, old versions). Every item has a verdict (Safe, Downloads again, Probably safe or Check first), a sentence on what it is, and when it was last used. Items of open apps are locked. You can also empty the Trash.
- **Protection**: a malware scan, browser history, cookies and old tabs, and which apps can use your files, screen, camera and microphone.
- **Speed**: memory, processor, battery, heat, network and the busiest apps, startup items with what each is for, an internet speed test, and small repairs such as rebuilding search. A cleaning mode turns the screen black and ignores the keys.
- **Apps**: what each app keeps, part by part, a clean uninstall, and updates from the App Store, the makers and Homebrew's list.
- **Size and date together**: on caches, AI tools, downloads and big files, for example everything over 1 GB that was unused for six months.
- **Clutter**: downloads by where they came from, big files, exact copies, and photos and videos that look alike.
- **Disk**: a map of everything, a tray of papers that shows how full the disk is, and what grew since last time.
- **Cloud**: large files in iCloud, Google Drive, Dropbox, OneDrive, Box and others, without signing in. Copies on this Mac can go only when the service confirms it has the latest version.
- **What is this?** on every item: Apple's model, on this Mac, says in a sentence or two what it is. It never decides what is safe. That comes from Purify's written rules, which are always shown.
- **Cleanup history**: put deleted items back, or burn them. **Always leave this alone**, on right-click, keeps an item out of every suggestion.

## What the malware scan can and can't do

It reads the malware rules (XProtect) that Apple keeps up to date on every Mac, with Purify's own scanning engine. The rules are read where they are and are not part of this repository. It checks programs, scripts, startup items and downloads, passes over photos and other plain files that aren't marked as able to run, and also points out apps that were changed after signing and startup items that behave oddly.

It finds malware Apple already knows. It can't recognise brand-new threats or look inside unopened disk images and zip files. While Purify is open, menu bar included, it also checks what lands in Downloads and in your startup folder, and turns the menu bar icon into a warning when something matches. It is a second look, not a replacement for macOS's own protection.

## When it goes online

Only when you press Check for updates, install an update, or test your internet speed. The update check asks the App Store about App Store apps, asks makers about their own apps, and downloads Homebrew's whole public list, so Homebrew never learns which apps you have. Apple and each maker see only the question about their own apps. An update is installed only if its signature matches the maker of the app you already have and Apple has approved it. The old version goes to the Trash. If the connection drops, the download waits and carries on. An open app is closed only after you agree, right before the swap, and opens again afterwards. The speed test is Apple's own `networkQuality`.

## Glass and fire

The window is tinted glass over your desktop, with one colour per page. **Delete** moves things to the Trash and can be undone. **Burn** deletes them for good, asks first, and burns the review card away from the button outwards. The fire is a Metal program in `Sources/Purify/Burn.swift` that plays on a picture of the card. With Reduce Motion on, the fire and the falling papers stay still. With Reduce Transparency on, the colours are solid.

## Safety rules in the code

- File removal goes through `Sources/PurifyCore/Remover.swift`, which moves to the Trash first, and for Burn then deletes exactly those items from it. Nothing else in the Trash is touched, and what can't be deleted stays there with its way back. Photos library items go through Photos, which asks for its own confirmation.
- Refused: system folders, your main folders themselves, anything outside the home and Applications folders, and files that changed since the scan.
- Right before each move it checks again that the app is closed and that the copy you are keeping is still there.
- Scanning never downloads iCloud-only files, and never changes the dates that say when a file was last read.
- Not used for a long time is a hint, not proof: macOS doesn't note every read. So nothing is ticked because it is old, unknown folders are called probably safe at most, and your own files and backups are never called safe. Packages inside a project are only listed when the project still has the file needed to fetch them again.
- Networking is limited to `Updates.swift`, `Fetch.swift` and `NetworkSpeed` in `Sources/PurifyCore`, and only runs when you ask.
- Emptying the Trash and Burn are the only permanent actions, and both ask first.

## Support

Purify is free, and nothing in it is locked. If you like it you can [leave a tip](https://buy.stripe.com/14A4gA2mY5vhcyWaPQ9MY00).

## The App Store edition

`bash scripts/package-store.sh` builds a lighter edition for the Mac App Store in `build/store`. It runs in Apple's sandbox and works in the home folder you choose. It has no app updates, repairs, malware scan, permission list or cloud page, because the sandbox rules those out. Its store texts are in [docs/store](docs/store/listing.md), and the [privacy policy](PRIVACY.md) covers both editions.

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
