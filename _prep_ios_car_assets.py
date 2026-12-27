"""
Prepare optimized, zero-bloat iOS bundle assets for the Design #7 iPhone Duo app
and Clear-Glass Full-Color WidgetKit extension:
  - Resources/CarHome/frames/car_off_00..47.webp (1.93 MB -> 120fps 360° spin!)
  - Resources/CarHome/lamps/*.webp + lamps.txt   (441 pixel-aligned US-spec lamp crops!)
  - Resources/CarHome/open/*.webp + open.txt     (292 compositional open door/trunk/handle crops!)
  - Resources/Wallpapers/nebula.jpg & starfield.jpg (stock ccNC wallpapers for instant offline match!)
  - Assets.xcassets/widget_car_18.imageset (+ _drl, _00, _42 PNGs @ 640x299 -> ultra-low WidgetKit RAM!)
"""
import io
import json
import os
import shutil
import zipfile
import numpy as np
from PIL import Image

SCRATCH = r"C:\Users\mcleg\.gemini\antigravity\scratch\nocturne-recolor"
STAGE = os.path.join(SCRATCH, "stage_ccnc_home_v1")
APK_BAK = os.path.join(SCRATCH, "dist", "car_backup", "dev.ccnc.home-1.apk")
IOS_ROOT = r"C:\Users\mcleg\.gemini\antigravity\scratch\ioniq6-obd-bridge\ios-obd-bridge\Ioniq6OBDBridge"
RES_CAR = os.path.join(IOS_ROOT, "Resources", "CarHome")
RES_WALL = os.path.join(IOS_ROOT, "Resources", "Wallpapers")
ASSETS = os.path.join(IOS_ROOT, "Assets.xcassets")

# 1) Copy 48-frame 360° 1A Velvet Satin spin frames + 441 US lamps + 292 open doors/trunk/handles
for sub in ("frames", "lamps", "open"):
    src = os.path.join(STAGE, sub)
    dst = os.path.join(RES_CAR, sub)
    if os.path.exists(dst):
        shutil.rmtree(dst)
    shutil.copytree(src, dst)

# 2) Extract stock ccNC wallpapers (nebula.jpg & starfield.jpg) for instant offline ccNC theme parity
os.makedirs(RES_WALL, exist_ok=True)
with zipfile.ZipFile(APK_BAK) as zf:
    for wname in ("nebula.jpg", "starfield.jpg"):
        data = zf.read(f"assets/ccnc/wallpaper/{wname}")
        with open(os.path.join(RES_WALL, wname), "wb") as fh:
            fh.write(data)

# 3) Create crisp low-RAM WidgetKit PNG imagesets (640x299) for .widgetAccentedRenderingMode(.fullColor)!
def save_imageset(name, pil_rgba):
    idir = os.path.join(ASSETS, f"{name}.imageset")
    os.makedirs(idir, exist_ok=True)
    fn = f"{name}.png"
    pil_rgba.save(os.path.join(idir, fn), "PNG", optimize=True)
    contents = {
        "images": [{"filename": fn, "idiom": "universal"}],
        "info": {"author": "xcode", "version": 1},
        "properties": {"preserves-vector-representation": False},
    }
    with open(os.path.join(idir, "Contents.json"), "w", encoding="utf-8") as fh:
        json.dump(contents, fh, indent=2)

# Read 18_drl coords from lamps.txt
drl_entry = None
for ln in open(os.path.join(STAGE, "lamps", "lamps.txt"), encoding="utf-8"):
    ps = ln.split()
    if len(ps) >= 8 and ps[0] == "lamp" and ps[1] == "18" and ps[2] == "drl":
        drl_entry = (int(ps[3]), int(ps[4]), int(ps[5]), int(ps[6]), ps[7])
        break

for fidx, nm in [(18, "widget_car_18"), (0, "widget_car_00"), (42, "widget_car_42")]:
    im = Image.open(os.path.join(STAGE, "frames", f"car_off_{fidx:02d}.webp")).convert("RGBA")
    save_imageset(nm, im.resize((640, 299), Image.Resampling.LANCZOS))
    if fidx == 18 and drl_entry:
        # Alpha-preserving screen blend of Amber DRLs onto transparent car_18 for Clear-Glass Widget!
        lx, ly, lw, lh, lfn = drl_entry
        base = np.asarray(im, dtype=np.float32) / 255.0
        drl = np.asarray(Image.open(os.path.join(STAGE, "lamps", lfn)).convert("RGB"), dtype=np.float32) / 255.0
        reg = base[ly:ly+lh, lx:lx+lw, :3]
        reg_a = base[ly:ly+lh, lx:lx+lw, 3]
        drl_max = drl.max(axis=-1)
        out_rgb = 1.0 - (1.0 - reg) * (1.0 - drl)
        out_a = np.maximum(reg_a, np.clip(drl_max * 1.15, 0.0, 1.0))
        mask = drl_max > (3.0 / 255.0)
        base[ly:ly+lh, lx:lx+lw, :3] = np.where(mask[..., None], out_rgb, reg)
        base[ly:ly+lh, lx:lx+lw, 3] = np.where(mask, out_a, reg_a)
        im_drl = Image.fromarray(np.clip(np.round(base * 255.0), 0, 255).astype(np.uint8), "RGBA")
        save_imageset("widget_car_18_drl", im_drl.resize((640, 299), Image.Resampling.LANCZOS))

# Report total sizes
tot = 0
for r, _, fs in os.walk(os.path.join(IOS_ROOT, "Resources")):
    for f in fs:
        tot += os.path.getsize(os.path.join(r, f))
print(f"Prepared iOS CarHome + Wallpapers ({tot // 1024} KB total) + 4 WidgetKit full-color PNG imagesets!")
