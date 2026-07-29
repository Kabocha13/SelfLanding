"""SELF LANDING app icon: two pilots side by side, in the cockpit palette."""
from PIL import Image, ImageDraw, ImageFilter
from pathlib import Path

S = 4                      # supersample
N = 1024 * S               # working canvas

CYAN = (108, 205, 245)     # Theme.cyan, slightly toned down
MAGENTA = (233, 104, 220)  # Theme.magenta, slightly toned down
AMBER = (255, 199, 56)     # Theme.lcdAmber
DARK = (7, 9, 13)          # separation / knockout
BG_TOP = (20, 26, 34)
BG_BOTTOM = (5, 6, 9)


def px(v):
    return int(round(v * S))


def background():
    img = Image.new("RGB", (N, N), BG_BOTTOM)
    d = ImageDraw.Draw(img)
    for y in range(N):
        t = (y / N) ** 0.9
        d.line([(0, y), (N, y)],
               fill=tuple(round(a + (b - a) * t) for a, b in zip(BG_TOP, BG_BOTTOM)))
    img = img.convert("RGBA")

    # Faint radar rings, echoing the lobby scope
    rings = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    rd = ImageDraw.Draw(rings)
    ccx, ccy = px(512), px(600)
    for r in (px(250), px(380), px(510), px(640)):
        rd.ellipse([ccx - r, ccy - r, ccx + r, ccy + r],
                   outline=CYAN + (30,), width=px(2.5))
    img = Image.alpha_composite(img, rings.filter(ImageFilter.GaussianBlur(px(1.5))))

    # Role glows behind each figure
    glow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    gd.ellipse([px(110), px(300), px(590), px(800)], fill=CYAN + (52,))
    gd.ellipse([px(434), px(300), px(914), px(800)], fill=MAGENTA + (46,))
    return Image.alpha_composite(img, glow.filter(ImageFilter.GaussianBlur(px(95))))


def pilot(layer, cx, color, outline=0):
    """One pilot bust: peaked cap, open collar, shoulder stripes."""
    d = ImageDraw.Draw(layer)
    shade = tuple(round(c * 0.30) for c in color)

    def body(fill, g=0):
        # torso — runs off the bottom edge
        d.rounded_rectangle([px(cx - 170 - g), px(628 - g), px(cx + 170 + g), px(1120)],
                            radius=px(112), fill=fill)
        # neck
        d.rounded_rectangle([px(cx - 44 - g), px(556 - g), px(cx + 44 + g), px(660)],
                            radius=px(18), fill=fill)
        # face
        d.ellipse([px(cx - 78 - g), px(424 - g), px(cx + 78 + g), px(600 + g)], fill=fill)
        # cap crown — a flat dome, wider than tall
        d.ellipse([px(cx - 106 - g), px(346 - g), px(cx + 106 + g), px(496)], fill=fill)
        # cap peak — lower half only, so it projects forward
        d.pieslice([px(cx - 104 - g), px(452 - g), px(cx + 104 + g), px(516 + g)],
                   start=0, end=180, fill=fill)

    if outline:
        body(DARK + (255,), g=outline)
    body(color + (255,))

    # Cap band: dark strip between crown and peak
    d.rounded_rectangle([px(cx - 106), px(450), px(cx + 106), px(478)],
                        radius=px(10), fill=shade + (255,))
    # Peak redrawn under the band
    d.pieslice([px(cx - 104), px(456), px(cx + 104), px(516)],
               start=0, end=180, fill=color + (255,))
    # Shadow line under the peak, so it reads as projecting
    d.pieslice([px(cx - 104), px(456), px(cx + 104), px(498)],
               start=0, end=180, fill=DARK + (90,))
    # Cap badge
    d.ellipse([px(cx - 17), px(392), px(cx + 17), px(426)], fill=AMBER + (255,))

    # Open collar
    d.polygon([(px(cx - 60), px(632)), (px(cx + 60), px(632)), (px(cx), px(738))],
              fill=shade + (255,))

    # Jacket opening / tie
    d.polygon([(px(cx - 17), px(730)), (px(cx + 17), px(730)),
               (px(cx + 27), px(1120)), (px(cx - 27), px(1120))],
              fill=shade + (255,))

    # Shoulder stripes
    for sign in (-1, 1):
        ex = cx + sign * 122
        for i in range(2):
            top = 706 + i * 44
            d.rounded_rectangle([px(ex - 46), px(top), px(ex + 46), px(top + 22)],
                                radius=px(11), fill=AMBER + (255,))


def build():
    img = background()

    figures = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    pilot(figures, 662, tuple(round(c * 0.9) for c in MAGENTA))  # back / right
    pilot(figures, 362, CYAN, outline=8)     # front / left

    k = 0.96
    small = figures.resize((round(N * k), round(N * k)), Image.LANCZOS)
    figures = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    figures.paste(small, (round(N * (1 - k) / 2), N - small.height), small)

    bloom = figures.filter(ImageFilter.GaussianBlur(px(30)))
    img = Image.alpha_composite(
        img, Image.blend(Image.new("RGBA", (N, N), (0, 0, 0, 0)), bloom, 0.5))
    img = Image.alpha_composite(img, figures)

    return img.convert("RGB").resize((1024, 1024), Image.LANCZOS)


SIZES = {
    "AppIcon-20@2x.png": 40, "AppIcon-20@3x.png": 60,
    "AppIcon-29@2x.png": 58, "AppIcon-29@3x.png": 87,
    "AppIcon-40@2x.png": 80, "AppIcon-40@3x.png": 120,
    "AppIcon-60@2x.png": 120, "AppIcon-60@3x.png": 180,
    "AppIcon-1024.png": 1024,
}

if __name__ == "__main__":
    master = build()
    out = Path(__file__).resolve().parent.parent / "SelfLanding/Assets.xcassets/AppIcon.appiconset"
    for name, size in SIZES.items():
        img = master if size == 1024 else master.resize((size, size), Image.LANCZOS)
        img.save(out / name, optimize=True)
    print("wrote", len(SIZES), "icons to", out)
