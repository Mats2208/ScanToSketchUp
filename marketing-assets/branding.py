#!/usr/bin/env python3
"""Brand assets for ScanToSketchUp (logo-forward, deterministic):

    python3 marketing-assets/branding.py

  branding/readme-banner.png        1280x640  — GitHub README / web header (wordmark hero)
  branding/wordmark-dark.png        transparent, light text  (for dark backgrounds)
  branding/wordmark-light.png       transparent, dark text   (for light backgrounds)
  branding/favicon-<n>.png          16..512 from the app icon
  branding/avatar-512.png           square social avatar (icon on brand vignette)
"""
import os, sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter

HERE = os.path.dirname(os.path.abspath(__file__))
os.chdir(HERE)
sys.path.insert(0, os.path.join(HERE, "..", ".claude", "skills", "promo-campaign", "scripts"))
import compose as C  # reuse _font / _rounded  # noqa: E402

ICON = "../ios-scanner/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png"
BG_L = "generated/bg-landscape-01.png"
OUT = "branding"
ACCENT, TEXT, MUTED = "#38BDF8", "#EEF3FA", "#93A4BF"
TAGLINE = "Escaneá con LiDAR y exportá un canvas 3D métrico para SketchUp."


def wordmark(text_color, path, s=132):
    icon = C._rounded(Image.open(ICON).convert("RGB").resize((s, s)), int(s * 0.22))
    f = C._font(int(s * 0.62), "Bold")
    tmp = ImageDraw.Draw(Image.new("RGB", (10, 10)))
    tw = tmp.textlength("ScanToSketchUp", font=f)
    gap = int(s * 0.32)
    W, H = s + gap + int(tw) + 8, s
    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    canvas.paste(icon, (0, 0), icon)
    ImageDraw.Draw(canvas).text((s + gap, (H - int(s * 0.62)) / 2 - s * 0.06),
                                "ScanToSketchUp", font=f, fill=text_color)
    canvas.save(path)


def readme_banner():
    W, H = 1280, 640
    canvas = Image.new("RGB", (W, H), "#080D16")
    if os.path.exists(BG_L):
        canvas.paste(C._fit_cover(Image.open(BG_L).convert("RGB"), W, H), (0, 0))
    d = ImageDraw.Draw(canvas)
    s = 150
    icon = C._rounded(Image.open(ICON).convert("RGB").resize((s, s)), int(s * 0.22))
    wf = C._font(96, "ExtraBold")
    cx = W // 2
    word = "ScanToSketchUp"
    tw = d.textlength(word, font=wf)
    total = s + 34 + tw
    x0 = int(cx - total / 2)
    y0 = 232
    canvas.paste(icon, (x0, y0 - 24), icon)
    d.text((x0 + s + 34, y0 + (s - 96) / 2 - 30), word, font=wf, fill=TEXT)
    tf = C._font(34, "Regular")
    ttw = d.textlength(TAGLINE, font=tf)
    d.text((cx - ttw / 2, y0 + s + 26), TAGLINE, font=tf, fill=MUTED)
    # accent underline
    d.rounded_rectangle([cx - 70, y0 + s + 92, cx + 70, y0 + s + 99], radius=4, fill=ACCENT)
    canvas.save(f"{OUT}/readme-banner.png")


def favicons():
    base = Image.open(ICON).convert("RGB")
    for n in (16, 32, 48, 64, 128, 180, 192, 512):
        base.resize((n, n)).save(f"{OUT}/favicon-{n}.png")


def avatar():
    W = 512
    base = Image.open(ICON).convert("RGB").resize((W, W))
    v = Image.new("L", (W, W), 0)
    ImageDraw.Draw(v).ellipse([-W * 0.2, -W * 0.2, W * 1.2, W * 1.2], fill=255)
    v = v.filter(ImageFilter.GaussianBlur(W // 8))
    base.save(f"{OUT}/avatar-512.png")


if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    wordmark(TEXT, f"{OUT}/wordmark-dark.png")
    wordmark("#141C28", f"{OUT}/wordmark-light.png")
    readme_banner()
    favicons()
    avatar()
    print("branding -> marketing-assets/branding/")
