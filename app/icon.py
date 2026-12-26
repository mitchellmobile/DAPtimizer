# /// script
# dependencies = ["pillow"]
# ///
# Draws the app icon: level bars over a warm record.
import sys
from PIL import Image, ImageDraw
N = 2048
m = Image.new("L", (N, N)); ImageDraw.Draw(m).rounded_rectangle((200, 200, 1848, 1848), 370, fill=255)
bg = Image.new("RGB", (N, N)); d = ImageDraw.Draw(bg)
for y in range(N):
    t = min(max((y - 200) / 1648, 0), 1); d.line((0, y, N, y), fill=(int(255 - 6 * t), int(184 - 88 * t), int(74 + 26 * t)))
c = N // 2
d.ellipse((c - 640, c - 640, c + 640, c + 640), fill=(22, 20, 27))
for r in (560, 480, 400): d.ellipse((c - r, c - r, c + r, c + r), outline=(48, 44, 56), width=10)
for i, h in enumerate((190, 380, 560, 380, 190)):
    x = c + (i - 2) * 150; d.rounded_rectangle((x - 45, c - h // 2, x + 45, c + h // 2), 45, fill=(255, 190, 92))
im = Image.new("RGBA", (N, N)); im.paste(bg, mask=m); im.resize((1024, 1024), Image.LANCZOS).save(sys.argv[1])
