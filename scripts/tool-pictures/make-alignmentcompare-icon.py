# Makes the picture of the Compare Alignments tool from the pictures of the other tools: the blue
# tile they are painted on, two alignment cards drawn here, and the ruler of the Compare Trees
# picture. Needs Pillow and numpy. Run scripts/make-help-icons.sh afterwards.
import os
import glob, numpy as np
from PIL import Image, ImageDraw, ImageFont, ImageFilter
tools = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "macgui", "Assets.xcassets", "tools")
# the tile every tool picture is painted on: what most of the pictures have at each place
stack = []
for path in sorted(glob.glob(tools + "/*.imageset/*.png")):
    if "alignmentcompare" in path: continue
    im = Image.open(path).convert("RGBA")
    if im.size == (512, 512): stack.append(np.asarray(im, dtype=np.float32))
print(len(stack), "pictures")
cube = np.stack(stack)                                  # (pictures, 512, 512, 4)
# (of the pictures, only what is the blue of the tile at a place counts there)
blue = (cube[..., 2] - cube[..., 0] > 12) & (cube[..., 2] >= cube[..., 1]) & (cube[..., 3] > 250)
masked = np.where(blue[..., None], cube, np.nan)
with np.errstate(all="ignore"):
    out = np.nanmedian(masked, axis=0)
plain = np.median(cube, axis=0)
few = blue.sum(axis=0) < 6
out[few] = plain[few]
out = np.nan_to_num(out)
tile = Image.fromarray(out.astype(np.uint8), "RGBA")
# (what is left of the things painted on the other pictures is smoothed away, inside the frame)
soft = tile.filter(ImageFilter.GaussianBlur(4))
inside = Image.new("L", tile.size, 0)
ImageDraw.Draw(inside).rounded_rectangle([44, 44, 468, 468], radius=20, fill=255)
tile = Image.composite(soft, tile, inside.filter(ImageFilter.GaussianBlur(6)))

def card(rows, seed):
    cols = len(rows[0]); cell = 30; pad = 12
    w, h = cols * cell + 2 * pad, len(rows) * cell + 2 * pad
    im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    d.rounded_rectangle([0, 0, w - 1, h - 1], radius=12, fill=(246, 239, 222, 255), outline=(196, 180, 148, 255), width=2)
    colors = {"A": (178, 214, 160), "C": (176, 202, 232), "G": (246, 214, 128), "T": (240, 178, 190), "-": (222, 222, 222)}
    font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Times New Roman Bold.ttf", 24)
    for r, row in enumerate(rows):
        for c, ch in enumerate(row):
            x, y = pad + c * cell, pad + r * cell
            d.rectangle([x, y, x + cell - 1, y + cell - 1], fill=colors[ch] + (255,))
            label = "\u2013" if ch == "-" else ch
            box = d.textbbox((0, 0), label, font=font)
            d.text((x + (cell - (box[2] - box[0])) / 2 - box[0], y + (cell - (box[3] - box[1])) / 2 - box[1]), label, font=font, fill=(40, 34, 28, 255))
    # a little grain of paper
    rng = np.random.default_rng(seed)
    a = np.asarray(im, dtype=np.int16).copy()
    a[..., :3] = np.clip(a[..., :3] + rng.integers(-5, 6, size=a.shape[:2])[..., None], 0, 255)
    return Image.fromarray(a.astype(np.uint8), "RGBA")

def place(base, im, center, angle):
    turned = im.rotate(angle, expand=True, resample=Image.BICUBIC)
    shadow = Image.new("RGBA", base.size, (0, 0, 0, 0))
    at = (int(center[0] - turned.width / 2), int(center[1] - turned.height / 2))
    dark = Image.new("RGBA", turned.size, (20, 40, 70, 150)); dark.putalpha(turned.getchannel("A").point(lambda v: int(v * 0.55)))
    shadow.alpha_composite(dark, (at[0] + 5, at[1] + 8))
    base.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(5)))
    base.alpha_composite(turned, at)

icon = tile.copy()
left = card(["ACGTA-", "ACGTAC", "A-GTAC", "ACGTGC"], 1)
right = card(["ACGTA-", "ACGT-C", "AG-TAC", "ACG-GC"], 2)
place(icon, left, (150, 215), 5)
place(icon, right, (362, 215), -5)
# the ruler of the Compare Trees picture: what is not the blue of the tile there
tc = np.asarray(Image.open(tools + "/treecompare.imageset/treecompare.png").convert("RGBA"), dtype=np.int16)
x0, x1, y0, y1 = 104, 410, 350, 410
piece = tc[y0:y1, x0:x1].copy()
r, g, b = piece[..., 0], piece[..., 1], piece[..., 2]
mask = (((r - b) > 20) & (r >= g + 6)).astype(np.uint8) * 255
full = np.where((mask > 0).sum(axis=1) > 270)[0]
mask[:max(full[0] - 1, 0)] = 0        # (what is above the ruler is the moss the trees stand on)
m = Image.fromarray(mask, "L").filter(ImageFilter.MedianFilter(5)).filter(ImageFilter.GaussianBlur(0.8))
ruler = Image.fromarray(piece.astype(np.uint8), "RGBA"); ruler.putalpha(m)
shadow = Image.new("RGBA", icon.size, (0, 0, 0, 0))
dark = Image.new("RGBA", ruler.size, (20, 40, 70, 255)); dark.putalpha(m.point(lambda v: int(v * 0.5)))
shadow.alpha_composite(dark, (x0 + 3, y0 + 6 + 6))
icon.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(4)))
icon.alpha_composite(ruler, (x0, y0 + 6))
icon.save(tools + "/alignmentcompare.imageset/alignmentcompare.png")
