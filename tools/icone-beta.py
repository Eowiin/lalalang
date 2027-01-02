"""L'icône de « lalalang β » (`AppIconBeta`) : la forme de lalalang sur bleu nuit, avec une
pastille « β ». Tirée des PNG d'`AppIcon` :

    cd server && uv run python ../tools/icone-beta.py ../AssimilES/Assets.xcassets/AppIcon.appiconset ../AssimilES/Assets.xcassets/AppIconBeta.appiconset
"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

src = Path(sys.argv[1]); dst = Path(sys.argv[2]); dst.mkdir(exist_ok=True)
light = Image.open(src / "AppIcon-light.png").convert("RGB")
# Le masque de la forme : les pixels crème (clairs).
masque = light.convert("L").point(lambda v: 255 if v > 200 else 0).convert("L")
N = 1024

def degrade(c1, c2):
    im = Image.new("RGB", (N, N))
    px = im.load()
    for y in range(N):
        for x in range(N):
            t = (x + y) / (2 * N - 2)
            px[x, y] = tuple(round(a + (b - a) * t) for a, b in zip(c1, c2))
    return im

for p in ["/System/Library/Fonts/SFNS.ttf", "/System/Library/Fonts/Helvetica.ttc", "/Library/Fonts/Arial Unicode.ttf"]:
    try:
        police = ImageFont.truetype(p, 160); break
    except OSError:
        pass

def pastille(im, fond, lettre):
    d = ImageDraw.Draw(im)
    cx, cy, r = 828, 828, 100
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=fond)
    d.text((cx, cy + 6), "β", font=police, fill=lettre, anchor="mm")
    return im

creme = (250, 246, 240)
# Clair : bleu nuit, forme crème, pastille crème à β bleu.
fond = degrade((52, 84, 140), (30, 50, 92))
im = Image.composite(Image.new("RGB", (N, N), creme), fond, masque)
pastille(im, creme, (30, 50, 92)).save(dst / "AppIcon-light.png")
# Sombre : presque noir, forme bleu clair.
fond = degrade((22, 30, 48), (12, 16, 28))
im = Image.composite(Image.new("RGB", (N, N), (150, 182, 232)), fond, masque)
pastille(im, (150, 182, 232), (12, 16, 28)).save(dst / "AppIcon-dark.png")
# Teinté : l'original en niveaux de gris, avec la pastille blanche.
im = Image.open(src / "AppIcon-tinted.png").convert("RGB")
pastille(im, (255, 255, 255), (0, 0, 0)).save(dst / "AppIcon-tinted.png")
