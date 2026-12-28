#!/usr/bin/env python3
"""Builds a small pretend home folder for trying Purify safely. Usage: make-sample-home.py NEW_FOLDER"""
import json, os, pathlib, plistlib, random, shutil, sqlite3, subprocess, sys, time
h = pathlib.Path(sys.argv[1]).resolve()
if h.exists(): sys.exit("Choose a folder that does not exist yet.")
r = random.Random(4)
def f(rel, mb):
    p = h / rel; p.parent.mkdir(parents=True, exist_ok=True); p.write_bytes(r.randbytes(int(mb * 1e6))); return p
for n, mb in [("com.figma.Desktop", 6), ("com.spotify.client", 9), ("uv", 0), ("photo-tool-cache", 3), ("com.apple.Music", 2), ("Google/Chrome", 4)]:
    if mb: f(f"Library/Caches/{n}/data", mb)
f(".cache/uv/wheels", 8); f(".cache/huggingface/model", 7); f("Library/Developer/Xcode/DerivedData/Demo/out", 10)
f("Library/Logs/Zoom/log", 2); f("Library/Application Support/com.oldvendor.gone/data", 3)
f("Downloads/Installer.dmg", 5)
f("Movies/Beach trip.mov", 104); a = f("Documents/Budget report.pdf", 3); f("Projects/site/node_modules/lib/x.bin", 6)
(h / "Downloads/Budget report (1).pdf").write_bytes(a.read_bytes())
subprocess.run(["cp", "-c", h / "Movies/Beach trip.mov", h / "Movies/Beach trip copy.mov"], check=True)
app = h / "Applications/Sketchpad.app/Contents"; (app / "MacOS").mkdir(parents=True)
(app / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "com.sample.sketchpad", "CFBundleShortVersionString": "2.1", "CFBundleName": "Sketchpad"}))
(app / "MacOS/Sketchpad").write_bytes(r.randbytes(4_000_000)); f("Library/Application Support/Sketchpad/docs", 2)
for n, mb in [("Cache/data", 14), ("Code Cache/js", 5), ("GPUCache/data", 2), ("Library models/shapes", 24), ("Service Worker/CacheStorage/pages", 4)]: f("Library/Application Support/Sketchpad/" + n, mb)
f("Library/HTTPStorages/com.sample.sketchpad/store", 2)
la = h / "Library/LaunchAgents"; la.mkdir()
for n, p in [("com.sample.sketchpad.sync", "/bin/ls"), ("com.sample.updater", "/bin/ls"), ("com.example.unknown", "/bin/ls"), ("com.oldvendor.helper", "/Applications/Gone.app/helper")]:
    (la / f"{n}.plist").write_bytes(plistlib.dumps({"Label": n, "ProgramArguments": [p], "RunAtLoad": True}))
pics = h / "Pictures"; pics.mkdir()
src = next(p for p in sorted(pathlib.Path("/System/Library/Desktop Pictures").rglob("*.heic")) if p.stat().st_size > 1_000_000)
subprocess.run(["sips", "-s", "format", "jpeg", "-Z", "2400", src, "--out", pics / "IMG_0101.jpg"], check=True, capture_output=True)
subprocess.run(["sips", "-Z", "1600", pics / "IMG_0101.jpg", "--out", pics / "IMG_0101 edited.jpg"], check=True, capture_output=True)
if shutil.which("ffmpeg"):   # two copies of one video at different sizes, and one of the same length that is different
    for name, src, size in [("Parade", "testsrc2", "1280x720"), ("Parade small", "testsrc2", "640x360"), ("Fireworks", "mandelbrot", "1280x720")]:
        subprocess.run(["ffmpeg", "-v", "error", "-f", "lavfi", "-i", f"{src}=size=1280x720:rate=24", "-t", "8", "-s", size, "-b:v", "3M", "-pix_fmt", "yuv420p", h / f"Movies/{name}.mp4"], check=True)
# AI tools: past conversations with names, an old version, and two local models that share one layer
def talk(project, name, mb, days, extra=0):
    i = "%08x-0000-4000-8000-000000000000" % r.getrandbits(32); d = h / ".claude/projects" / (str(h).replace("/", "-").replace(".", "-") + "-" + project)
    d.mkdir(parents=True, exist_ok=True); p = d / f"{i}.jsonl"
    p.write_bytes(b'{"type":"user"}\n' + r.randbytes(int(mb * 1e6)).replace(b"\n", b" ") + b"\n" + json.dumps({"type": "ai-title", "aiTitle": name}).encode() + b"\n")
    if extra: f(f".claude/projects/{d.name}/{i}/tool-results/out.txt", extra); os.utime(d / i, (time.time() - days * 86400,) * 2)
    os.utime(p, (time.time() - days * 86400,) * 2)
talk("garden-planner", "Plan the spring garden layout", 38, 95, 6); talk("garden-planner", "Watering reminders", 12, 41); talk("recipe-site", "Fix the shopping list page", 21, 12)
talk("recipe-site", "Untangle the photo uploader", 9, 0); talk("recipe-site", "Small question", 0.4, 50)
f(".claude/debug/log.txt", 3); f(".claude/shell-snapshots/a.sh", 2); f(".claude/file-history/x", 4); (h / ".claude/settings.json").write_text("{}")
f(".local/share/claude/versions/2.0.1", 18); f(".local/share/claude/versions/2.1.0", 19); (h / ".local/bin").mkdir(parents=True); (h / ".local/bin/claude").symlink_to(h / ".local/share/claude/versions/2.1.0")
for n, layers in [("llama-small", [("aaa", 26), ("shared", 5)]), ("writer", [("bbb", 15), ("shared", 5)])]:
    for d, mb in layers:
        if not (h / f".ollama/models/blobs/sha256-{d}").exists(): f(f".ollama/models/blobs/sha256-{d}", mb)
    m = h / f".ollama/models/manifests/registry.ollama.ai/library/{n}/latest"; m.parent.mkdir(parents=True); m.write_text(json.dumps({"layers": [{"digest": f"sha256:{d}"} for d, _ in layers]}))
# Downloads, marked the way macOS marks them
for name, mb, app, site in [("Garden photos.zip", 14, "Safari", "https://photos.example.com/a.zip"), ("Lease agreement.pdf", 2, "Chrome", "https://www.example.org/lease"), ("Voice memo.m4a", 4, "sharingd", None)]:
    p = f("Downloads/" + name, mb); subprocess.run(["xattr", "-w", "com.apple.quarantine", f"0081;6b000000;{app};", p], check=True)
    if site: subprocess.run(["xattr", "-wx", "com.apple.metadata:kMDItemWhereFroms", plistlib.dumps([site], fmt=plistlib.FMT_BINARY).hex(), p], check=True)
b = h / "Library/Application Support/MobileSync/Backup/00008-SAMPLE"; b.mkdir(parents=True); (b / "data").write_bytes(r.randbytes(11_000_000))
import datetime
(b / "Info.plist").write_bytes(plistlib.dumps({"Device Name": "Sam's iPhone", "Product Name": "iPhone 15", "Last Backup Date": datetime.datetime(2026, 3, 2)}))
t = h / "Library/Application Support/com.apple.TCC"; t.mkdir(parents=True); c = sqlite3.connect(t / "TCC.db")
c.execute("CREATE TABLE access (service TEXT, client TEXT, client_type INTEGER, auth_value INTEGER, last_modified INTEGER)")
c.executemany("INSERT INTO access VALUES (?,?,?,?,1770000000)", [("kTCCService" + s, a, 0, v) for s, a, v in [("Camera", "com.sample.sketchpad", 2), ("Camera", "com.sample.denied", 0), ("Microphone", "com.oldvendor.gone", 2), ("ScreenCapture", "com.sample.sketchpad", 2), ("SystemPolicyAllFiles", "com.oldvendor.gone", 2)]]); c.commit(); c.close()
# Protection: a harmless test file that every scanner knows, put together here so this script is not flagged itself
(h / "Downloads/free-movie-player.com").write_text("X5O!P%@AP[4\\PZX54(P^)7CC)7}$" + "EICAR-STANDARD-" + "ANTIVIRUS-TEST-FILE!$H+H*")
for n, mb in [("History", 7), ("History-journal", 0.1), ("Cookies", 1.4), ("Sessions/Tabs_1", 0.6), ("Login Data", 0.2)]: f("Library/Application Support/Google/Chrome/Default/" + n, mb)
# Cloud services, and a newer version of the sample app that nobody signed
f("Library/CloudStorage/GoogleDrive-sam@example.com/My Drive/Wedding video.mov", 32); f("Library/CloudStorage/GoogleDrive-sam@example.com/My Drive/Scans.zip", 9); f("Library/CloudStorage/Dropbox/Band demo.wav", 17)
(h / ".purify").mkdir()
new = h / ".purify/new/Sketchpad.app"; shutil.copytree(h / "Applications/Sketchpad.app", new)
(new / "Contents/Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": "com.sample.sketchpad", "CFBundleShortVersionString": "2.4", "CFBundleName": "Sketchpad", "CFBundlePackageType": "APPL"}))
subprocess.run(["ditto", "-ck", "--keepParent", new, h / ".purify/Sketchpad.zip"], check=True)
(h / ".purify/cask.json").write_text(json.dumps([{"token": "sketchpad", "version": "2.4", "url": (h / ".purify/Sketchpad.zip").as_uri(), "homepage": "https://example.com", "sha256": "no_check", "artifacts": [{"app": ["Sketchpad.app"]}]}]))
(h / ".purify/sizes.json").write_text(json.dumps({"date": time.time() - 978307200 - 86400 * 3, "sizes": {str(h): 100e6, str(h / "Movies"): 1e6}}))
os.utime(h / "Movies/Beach trip.mov", (1.6e9, 1.6e9))
# Things of different ages: forgotten tool folders, one in use, and packages inside coding projects
def age(rel, days):
    for p in [h / rel, *(h / rel).rglob("*")]: os.utime(p, (time.time() - days * 86400,) * 2)
f(".cache/puppeteer/chrome", 31); f("Library/Caches/old-render-tool/frame.png", 16); f(".cache/voice-lab/model.safetensors", 22); f(".cache/sketch-bot/data", 5); f(".npm/_npx/tool", 9)
for n, days, lock in [("weather-site", 400, "package-lock.json"), ("chat-demo", 1, "yarn.lock"), ("lost-list", 300, None)]:
    f(f"Projects/{n}/node_modules/lib/x.bin", 24); (h / f"Projects/{n}/index.js").write_text("//")
    if lock: (h / f"Projects/{n}/{lock}").write_text("{}")
    age(f"Projects/{n}", days)
age(".cache/puppeteer", 240); age("Library/Caches/old-render-tool", 500); age(".cache/voice-lab", 210); age(".cache/uv", 130); age("Movies/Parade small.mp4", 200)
print(h)
