#!/usr/bin/env python3
"""Draws the app icon: an open iPhone Duo with its whole screen lit. Needs Pillow and numpy."""
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter
R = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."); K = 3; S = 1024 * K
def mask(box, r):
    m = Image.new("L", (S, S), 0); ImageDraw.Draw(m).rounded_rectangle([v * K for v in box], r * K, fill=255); return m
def ramp(a, b):
    t = np.add.outer(np.linspace(0, .5, 256), np.linspace(0, .5, 256))[..., None]
    return Image.fromarray((np.array(a) * (1 - t) + np.array(b) * t).astype(np.uint8)).resize((S, S), Image.BICUBIC)
img = Image.new("RGB", (S, S), (9, 11, 13))
body, screen = (132, 242, 892, 782), (166, 276, 858, 748)
glow = Image.new("L", (256, 256), 0); ImageDraw.Draw(glow).rounded_rectangle([44, 72, 212, 184], 20, fill=120)
img.paste(ramp((70, 235, 185), (40, 120, 240)), (0, 0), glow.filter(ImageFilter.GaussianBlur(26)).resize((S, S), Image.BICUBIC).point(lambda v: v // 2))
img.paste((226, 232, 236), (0, 0), mask(body, 92)); img.paste((9, 11, 13), (0, 0), mask((146, 256, 878, 768), 79))
img.paste(ramp((104, 248, 192), (44, 128, 245)), (0, 0), mask(screen, 60))
shade = Image.new("L", (S, S), 0); ImageDraw.Draw(shade).rectangle([507 * K, 276 * K, 517 * K, 748 * K], fill=70); img.paste((0, 20, 40), (0, 0), shade)
d = ImageDraw.Draw(img); c = (255, 255, 255)
for s in (-1, 1):                                       # two arrows pushing outward to the edges
    p = lambda dx, dy: ((512 + s * dx) * K, (512 + dy) * K)
    for a, b in ((p(84, 0), p(262, 0)), (p(262, 0), p(188, -74)), (p(262, 0), p(188, 74))):
        d.line([a, b], fill=c, width=40 * K)
        for q in (a, b): d.ellipse([q[0] - 20 * K, q[1] - 20 * K, q[0] + 20 * K, q[1] + 20 * K], fill=c)
img = img.resize((1024, 1024), Image.LANCZOS)
out = os.path.join(R, "Duoize", "Resources", "Assets.xcassets", "AppIcon.appiconset"); os.makedirs(out, exist_ok=True)
img.save(os.path.join(out, "AppIcon.png")); img.resize((256, 256), Image.LANCZOS).save(os.path.join(R, "docs", "icon.png"))
