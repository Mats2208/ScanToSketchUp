#!/usr/bin/env python3
"""Regenerate the whole ScanToSketchUp promo campaign with one command:

    python3 marketing-assets/build.py            # compose everything (generates bgs if missing)
    python3 marketing-assets/build.py --bg       # force-regenerate the codex atmosphere bgs first

Backgrounds come from codex (atmosphere only). Text/logo/art are composed deterministically
by compose.py — the AI never places text. Bilingual (es + en). Run from repo root or here.

Output:
  exports/appstore/<lang>/NN-slug.png   (6 concepts, 1290x2796)  + 00-showcase.png
  exports/social/<lang>/{og,hero,desktop-16x9,desktop-4x3}.png
"""
import os, subprocess, sys
from PIL import Image

HERE = os.path.dirname(os.path.abspath(__file__))
os.chdir(HERE)
sys.path.insert(0, os.path.join(HERE, "..", ".claude", "skills", "promo-campaign", "scripts"))
import compose as C  # noqa: E402

ASSETS = "../ios-scanner/Assets.xcassets"
ICON = f"{ASSETS}/AppIcon.appiconset/AppIcon-1024.png"
ONB = lambda n: f"{ASSETS}/onb{n}.imageset/onb{n}.png"
GEN = "../.claude/skills/promo-campaign/scripts/gen_asset.sh"
BG_P = "generated/bg-portrait-01.png"
BG_L = "generated/bg-landscape-01.png"

PALETTE = dict(bg_color="#080D16", accent="#38BDF8", text="#EEF3FA", muted="#93A4BF")
APPSTORE = [1290, 2796]
LANGS = ["es", "en"]

CONCEPTS = [
    dict(n="01", slug="product-overview", art=ONB(4), art_scale=0.99, art_cy=0.69,
         es=("ESCÁNER LIDAR · SKETCHUP", "De la pared al modelo 3D.",
             "Escaneá con LiDAR y exportá un canvas métrico para SketchUp."),
         en=("LIDAR SCANNER · SKETCHUP", "From wall to 3D model.",
             "Scan with LiDAR and export a metric canvas for SketchUp.")),
    dict(n="02", slug="scan-section", art=ONB(2), art_scale=0.94, art_cy=0.68,
         es=("CAPTURA", "Escaneá solo lo que cotizás.",
             "Una pared, una esquina o un cuarto. No toda la casa."),
         en=("CAPTURE", "Scan only what you quote.",
             "One wall, one corner, one room. Not the whole house.")),
    dict(n="03", slug="measurements", art=ONB(3), art_scale=0.92, art_cy=0.69,
         es=("MEDIDAS", "Medidas reales, no estimaciones.",
             "Verificá cada cota contra tu metro láser. Check verde."),
         en=("MEASUREMENTS", "Real measurements, not guesses.",
             "Verify any dimension against your laser tape. Green check.")),
    dict(n="04", slug="roomplan", art=ONB(1), art_scale=0.99, art_cy=0.69,
         es=("ROOMPLAN", "Apuntá, recorré y listo.",
             "Paredes, ventanas y puertas detectadas como aberturas reales."),
         en=("ROOMPLAN", "Aim, walk, done.",
             "Walls, windows and doors detected as real openings.")),
    dict(n="05", slug="export-sketchup", art=ICON, art_scale=0.58, art_cy=0.66,
         es=("EXPORTAR", "Directo a SketchUp.",
             "Compartí o sincronizá. Se abre en SketchUp sin mover archivos."),
         en=("EXPORT", "Straight into SketchUp.",
             "Share or sync. Opens in SketchUp with no file wrangling.")),
    dict(n="06", slug="showcase-brand", art=ICON, art_scale=0.6, art_cy=0.64, logo=None, align="center",
         es=(None, "Escaneá. Mostrá. Cotizá.", "La herramienta del momento de cotizar, en tu iPhone."),
         en=(None, "Scan. Show. Quote.", "The quote-moment tool, right on your iPhone.")),
]
BYN = {c["n"]: c for c in CONCEPTS}

# Variantes con SCREENSHOTS REALES (capturados del simulador, iPhone 17 Pro, dark, 9:41).
REAL = [
    dict(slug="01b-overview-real", shot="captures/raw/01-home.png", art_scale=0.72,
         es=("LA APP", "Todo tu escaneo, en tu iPhone.", "Escaneá, revisá y exportá desde un solo lugar."),
         en=("THE APP", "Your whole scan, on your iPhone.", "Scan, review and export from one place.")),
    dict(slug="03b-measurements-real", shot="captures/raw/04-ajustes.png", art_scale=0.72,
         es=("TOLERANCIA", "Cada medida, verificada.", "Ajustá la tolerancia y confirmá las cotas con un check."),
         en=("TOLERANCE", "Every measurement, verified.", "Set the tolerance, confirm dimensions with a check.")),
    dict(slug="05b-nuevo-proyecto-real", shot="captures/raw/05-nuevo-escaneo.png", art_scale=0.72,
         es=("FLUJO", "Empezá en dos toques.", "Nombrá el proyecto, elegí el método y a escanear."),
         en=("FLOW", "Start in two taps.", "Name the project, pick the method, start scanning.")),
]

# landscape formats: (slug, size, concept-id, art_scale)
LFORMATS = [
    ("og", [1200, 630], "01", 0.42),
    ("hero", [1920, 1080], "01", 0.44),
    ("desktop-16x9", [1920, 1080], "04", 0.44),
    ("desktop-4x3", [1600, 1200], "02", 0.40),
]


def _bg(path, w, h, desc):
    print(f"codex: {path} …")
    subprocess.run([GEN, desc, path, str(w), str(h)], check=True)


def gen_bgs():
    _bg(BG_P, 1290, 2796,
        "technical ambient background for a 3D room-scanning app: deep near-black navy graphite "
        "#080D16, subtle perspective wireframe grid floor receding to a dim horizon in the lower "
        "third, faint steel-blue #38BDF8 volumetric glow low center, sparse floating luminous "
        "particles, cinematic high contrast, precise clean geometry, very dark minimal, large empty "
        "negative space across the upper half for a headline, engineering blueprint mood")
    _bg(BG_L, 1920, 1080,
        "technical ambient background for a 3D room-scanning app, wide cinematic: deep near-black "
        "navy graphite #080D16, subtle perspective wireframe grid floor receding across the lower "
        "third to a dim horizon, faint steel-blue #38BDF8 volumetric glow low and slightly right of "
        "center, sparse floating luminous particles, high contrast, precise clean geometry, very dark "
        "minimal, large calm empty dark space in the upper-left for a headline, engineering blueprint mood")


def _spec(c, lang, size, bg, layout, art_scale=None):
    eyebrow, headline, subtitle = c[lang]
    s = dict(PALETTE, size=size, bg=bg, layout=layout,
             logo=c.get("logo", ICON), wordmark="ScanToSketchUp",
             eyebrow=eyebrow, headline=headline, subtitle=subtitle,
             art=c["art"], art_feather=0.05, align=c.get("align", "left"),
             art_scale=art_scale if art_scale is not None else c["art_scale"],
             art_cy=c["art_cy"] if layout == "portrait" else 0.55)
    return {k: v for k, v in s.items() if v is not None}


def build():
    if not os.path.exists(BG_P) or not os.path.exists(BG_L):
        gen_bgs()
    for lang in LANGS:
        ap = f"exports/appstore/{lang}"; os.makedirs(ap, exist_ok=True)
        outs = []
        for c in CONCEPTS:
            spec = _spec(c, lang, APPSTORE, BG_P, "portrait")
            spec["out"] = f"{ap}/{c['n']}-{c['slug']}.png"
            out, _ = C.compose(spec); outs.append(out)
        for r in REAL:
            eyebrow, headline, subtitle = r[lang]
            spec = dict(PALETTE, size=APPSTORE, bg=BG_P, layout="portrait",
                        logo=ICON, wordmark="ScanToSketchUp", eyebrow=eyebrow,
                        headline=headline, subtitle=subtitle, art=r["shot"],
                        art_mode="screen", art_scale=r["art_scale"],
                        out=f"{ap}/{r['slug']}.png")
            C.compose(spec)
        showcase(outs, f"{ap}/00-showcase.png")
        sp = f"exports/social/{lang}"; os.makedirs(sp, exist_ok=True)
        for slug, size, cid, ascale in LFORMATS:
            spec = _spec(BYN[cid], lang, size, BG_L, "landscape", ascale)
            spec["out"] = f"{sp}/{slug}.png"
            C.compose(spec)
        print(f"[{lang}] appstore x{len(outs)} + showcase + social x{len(LFORMATS)}")


def showcase(paths, out, cols=3, tw=420, pad=36, bgc=(6, 10, 20)):
    ims = [Image.open(p).convert("RGB") for p in paths]
    th = int(tw * APPSTORE[1] / APPSTORE[0])
    rows = (len(ims) + cols - 1) // cols
    W, H = cols * tw + (cols + 1) * pad, rows * th + (rows + 1) * pad
    sheet = Image.new("RGB", (W, H), bgc)
    for i, im in enumerate(ims):
        r, col = divmod(i, cols)
        sheet.paste(im.resize((tw, th)), (pad + col * (tw + pad), pad + r * (th + pad)))
    sheet.save(out)


if __name__ == "__main__":
    if "--bg" in sys.argv:
        gen_bgs()
    build()
    print("done -> marketing-assets/exports/")
