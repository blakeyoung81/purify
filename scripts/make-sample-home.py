#!/usr/bin/env python3
"""Builds a small pretend home folder for trying Tidemark safely. Usage: make-sample-home.py NEW_FOLDER"""
import os, pathlib, plistlib, random, shutil, subprocess, sys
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
os.utime(h / "Movies/Beach trip.mov", (1.6e9, 1.6e9))
print(h)
