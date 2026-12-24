"""Draws the test files: a photo with labelled corners and a three-page PDF."""
import math
import sys
from PIL import Image, ImageDraw, ImageFont

out = sys.argv[1]
font = lambda s: ImageFont.load_default(s)
W, H = 1600, 1200
im = Image.new("RGB", (W, H))
px = im.load()
for y in range(H):
    for x in range(W):
        sky = y / H
        px[x, y] = (int(250 - 120 * sky), int(170 - 40 * sky + 20 * math.sin(x / 90)), int(90 + 120 * sky))
d = ImageDraw.Draw(im)
d.ellipse((1050, 180, 1350, 480), fill=(255, 236, 170))
d.polygon([(0, 1200), (0, 800), (420, 480), (800, 860), (1100, 620), (1600, 980), (1600, 1200)], fill=(40, 62, 84))
for text, pos in (("TL", (30, 20)), ("TR", (1480, 20)), ("BL", (30, 1110)), ("BR", (1480, 1110))):
    d.text(pos, text, font=font(70), fill="white")
im.save(out + "/photo.jpg", quality=92)

pages = []
for n in range(1, 4):
    p = Image.new("RGB", (1240, 1754), "white")
    d = ImageDraw.Draw(p)
    d.rectangle((8, 8, 1231, 1745), outline="black", width=4)
    d.text((100, 100), "Page %d" % n, font=font(120), fill="black")
    for i in range(18):
        d.text((100, 320 + i * 60), "The quick brown fox prints line %d without any ads." % (i + 1), font=font(34), fill="black")
    d.rectangle((100, 1450, 400, 1600), fill=(0, 145, 200))
    d.rectangle((450, 1450, 750, 1600), fill=(220, 30, 110))
    d.rectangle((800, 1450, 1100, 1600), fill=(250, 210, 0))
    pages.append(p)
pages[0].save(out + "/document.pdf", save_all=True, append_images=pages[1:], resolution=150)
