"""Draws the app icon, a sheet hanging from a printer slot, and writes every size both phones need."""
import json
import os
from PIL import Image, ImageDraw

CYAN, BLACK, LINE = (0, 174, 239), (16, 20, 24), (205, 214, 220)
S = 2048


def draw(scale, background):
    im = Image.new("RGBA", (S, S), (*CYAN, 255) if background else (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    p = lambda v: S / 2 + (v - 512) * S / 1024 * scale
    box = lambda *r, **k: d.rounded_rectangle([p(v) for v in r[:4]], radius=r[4] * S / 1024 * scale, **k)
    box(312, 330, 712, 800, 14, fill="white")
    for y, right in ((470, 640), (550, 600), (630, 640), (710, 520)):
        box(384, y, right, y + 30, 15, fill=LINE if y > 470 else BLACK)
    box(212, 270, 812, 390, 60, fill=BLACK)
    return im


def save(im, size, path, opaque=False):
    out = im.resize((size, size), Image.LANCZOS)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    (out.convert("RGB") if opaque else out).save(path)


res = "android/app/src/main/res"
full, front = draw(1.0, True), draw(0.66, False)
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).ellipse((0, 0, S, S), fill=255)
round_icon = full.copy()
round_icon.putalpha(mask)
for name, k in (("mdpi", 1), ("hdpi", 1.5), ("xhdpi", 2), ("xxhdpi", 3), ("xxxhdpi", 4)):
    save(round_icon, int(48 * k), f"{res}/mipmap-{name}/ic_launcher.png")
    save(front, int(108 * k), f"{res}/mipmap-{name}/ic_launcher_foreground.png")
os.makedirs(f"{res}/mipmap-anydpi-v26", exist_ok=True)
with open(f"{res}/mipmap-anydpi-v26/ic_launcher.xml", "w") as f:
    f.write('''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/ic_launcher_background"/>
    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>
</adaptive-icon>
''')
with open(f"{res}/values/colors.xml", "w") as f:
    f.write('''<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="ic_launcher_background">#00AEEF</color>
</resources>
''')
ios = "ios/Runner/Assets.xcassets/AppIcon.appiconset"
for i in json.load(open(f"{ios}/Contents.json"))["images"]:
    if "filename" in i:
        save(full, round(float(i["size"].split("x")[0]) * int(i["scale"][0])), f"{ios}/{i['filename']}", opaque=True)
save(full, 512, "docs/icon.png")
