"""Odaq simgesi ("Gece karosu") için platform ikon kaynaklarını üretir.

Tasarım: lila -> mavi dikey gradyanlı karo, üst-ortada yumuşak açık ışıma,
ortada koyu (#0B0C14) alev silueti ve alevin dibinde parlayan amber çekirdek.
2026-11-21'de halkalı eski işaretin (FocusMark) yerine seçildi.

Tüm ölçüler "görünen karo" boyutu `v`ye oranla tanımlı:
  - Play 512 ve eski kare launcher'da v = tuval.
  - Adaptive katmanlarda (108 dp tuval, 72 dp görünen alan) v = tuval * 72/108.

Adaptive zemin `android/app/src/main/res/drawable/ic_launcher_background.xml`
içinde aynı renk ve aynı ışıma formülüyle (Android radyal gradyanı doğrusal)
tanımlı; `render_background()` onun rasterize ikizi. Sapmayı
`test/android/launcher_icon_background_test.dart` yakalar.

Çalıştırma:
    python tool/generate_app_icon.py
"""

from __future__ import annotations

import os

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

SS = 4  # süperörnekleme

BG = (0x0B, 0x0C, 0x14)  # AppColors.dark().bg — alev silueti bu renkte
TILE_TOP = (0x8E, 0x7C, 0xF7)
TILE_BOTTOM = (0x4F, 0x8B, 0xF5)
HALO = (0xD7, 0xD0, 0xFF)
HALO_ALPHA = 0x59  # ~%35
HALO_CENTER = (0.50, 0.40)
HALO_RADIUS = 0.55

AMBER = (0xFF, 0xB0, 0x3A)
CREAM = (0xFF, 0xF4, 0xD6)

# Alev: görünen karoya oranla
FLAME_H = 0.62
FLAME_DY = 0.02  # merkezden aşağı kayma
FLAME_LEAN = 0.05
CORE_H = FLAME_H * 0.46
CORE_LIFT = FLAME_H * 0.09  # çekirdeğin dibi alevin dibinden bu kadar yukarıda
CORE_LEAN = 0.03
CORE_GLOW_R = 0.11
CORE_GLOW_ALPHA = 150

ADAPTIVE_VISIBLE = 72.0 / 108.0
NOTIFICATION_V = 1.0 / FLAME_H * 0.92  # alev 24 dp'nin %92'si
SPLASH_TILE = 0.86  # 128 dp splash içinde yuvarlak köşeli karo
SPLASH_RADIUS = 0.23

DENSITIES = ("mdpi", "hdpi", "xhdpi", "xxhdpi", "xxxhdpi")
SCALES = (1.0, 1.5, 2.0, 3.0, 4.0)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "android", "app", "src", "main", "res")


# --- Geometri ---------------------------------------------------------------


def _lerp(a, b, t):
    return tuple(a[i] + (b[i] - a[i]) * t for i in range(3))


def _bez(p0, p1, p2, p3, n=80):
    out = []
    for k in range(n + 1):
        t = k / n
        u = 1 - t
        out.append((
            u**3 * p0[0] + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t**3 * p3[0],
            u**3 * p0[1] + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t**3 * p3[1],
        ))
    return out


def flame_points(cx, cy, h, lean):
    """Gözyaşı alev: uç üstte ve hafif sağa yatık, gövde altta yuvarlak."""
    w = 0.33 * h
    tip = (cx + lean * h, cy - 0.5 * h)
    bot = (cx, cy + 0.5 * h)
    right = _bez(tip, (cx + 0.10 * h, cy - 0.28 * h), (cx + w, cy - 0.05 * h), (cx + w, cy + 0.17 * h)) \
        + _bez((cx + w, cy + 0.17 * h), (cx + w, cy + 0.38 * h), (cx + 0.18 * h, cy + 0.5 * h), bot)[1:]
    left = _bez(bot, (cx - 0.18 * h, cy + 0.5 * h), (cx - w, cy + 0.38 * h), (cx - w, cy + 0.17 * h)) \
        + _bez((cx - w, cy + 0.17 * h), (cx - w, cy - 0.02 * h), (cx - 0.16 * h, cy - 0.22 * h), tip)[1:]
    return right + left[1:]


def _mask(n, pts):
    m = Image.new("L", (n, n), 0)
    ImageDraw.Draw(m).polygon(pts, fill=255)
    return m


def _vgrad(n, y0, y1, top, bottom):
    ys = np.clip((np.arange(n) - y0) / max(y1 - y0, 1e-6), 0, 1)
    col = np.array([_lerp(top, bottom, t) for t in ys])
    return Image.fromarray(np.repeat(col[:, None, :], n, axis=1).round().astype(np.uint8), "RGB")


def _flame_geometry(n, v):
    c = n / 2
    fh = FLAME_H * v
    fcy = c + FLAME_DY * v
    ch = CORE_H * v
    ccy = fcy + fh / 2 - CORE_LIFT * v - ch / 2
    return c, fh, fcy, ch, ccy


# --- Katmanlar --------------------------------------------------------------


def render_background(n):
    """Karo zemini: dikey gradyan + açık ışıma. Adaptive XML'in ikizi."""
    base = np.asarray(_vgrad(n, 0, n - 1, TILE_TOP, TILE_BOTTOM), dtype=np.float64)
    ax = np.arange(n)
    dx = (ax[None, :] - HALO_CENTER[0] * n) / (HALO_RADIUS * n)
    dy = (ax[:, None] - HALO_CENTER[1] * n) / (HALO_RADIUS * n)
    a = (1.0 - np.clip(np.hypot(dx, dy), 0.0, 1.0)) * (HALO_ALPHA / 255.0)
    rgb = base * (1 - a[..., None]) + np.array(HALO, np.float64) * a[..., None]
    return Image.fromarray(rgb.round().astype(np.uint8), "RGB").convert("RGBA")


def render_mark(n, v, mono=False):
    """Alev + çekirdek, saydam zemin. `v` görünen karo boyutu (piksel)."""
    c, fh, fcy, ch, ccy = _flame_geometry(n, v)
    img = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    body = _mask(n, flame_points(c, fcy, fh, FLAME_LEAN))
    core = _mask(n, flame_points(c, ccy, ch, CORE_LEAN))

    if mono:
        # tek renk: beyaz siluet, çekirdek oyuk
        alpha = Image.fromarray(np.minimum(np.asarray(body), 255 - np.asarray(core)))
        img.paste(Image.new("RGBA", (n, n), (255, 255, 255, 255)), (0, 0), alpha)
        return img

    img.paste(Image.new("RGBA", (n, n), BG + (255,)), (0, 0), body)
    glow = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    r = CORE_GLOW_R * v
    ImageDraw.Draw(glow).ellipse((c - r, ccy - r, c + r, ccy + r), fill=AMBER + (CORE_GLOW_ALPHA,))
    glow = glow.filter(ImageFilter.GaussianBlur(r * 0.45))
    # ışıma alevin dışına taşmasın: siluetle kırp
    glow.putalpha(Image.fromarray(np.minimum(np.asarray(glow.getchannel("A")), np.asarray(body))))
    img.alpha_composite(glow)
    grad = _vgrad(n, ccy - ch / 2, ccy + ch / 2, CREAM, AMBER).convert("RGBA")
    img.paste(grad, (0, 0), core)
    return img


def compose(size, *, visible, mono=False, background=False, tint=None):
    n = size * SS
    v = n * visible
    canvas = render_background(n) if background else Image.new("RGBA", (n, n), (0, 0, 0, 0))
    mark = render_mark(n, v, mono=mono)
    if tint is not None:
        solid = Image.new("RGBA", mark.size, tint + (255,))
        solid.putalpha(mark.getchannel("A"))
        mark = solid
    canvas.alpha_composite(mark)
    return canvas.resize((size, size), Image.LANCZOS)


def compose_splash(size):
    """Eski açılış ekranı (API < 31): her iki temada görünen yuvarlak köşeli karo."""
    n = size * SS
    t = int(round(n * SPLASH_TILE))
    tile = render_background(t)
    tile.alpha_composite(render_mark(t, t))
    m = Image.new("L", (t, t), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, t - 1, t - 1), t * SPLASH_RADIUS, fill=255)
    canvas = Image.new("RGBA", (n, n), (0, 0, 0, 0))
    canvas.paste(tile, ((n - t) // 2, (n - t) // 2), m)
    return canvas.resize((size, size), Image.LANCZOS)


def _write(img, *parts, rgb=False):
    path = os.path.join(*parts)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    (img.convert("RGB") if rgb else img).save(path, "PNG", optimize=True)
    print("  " + os.path.relpath(path, ROOT).replace("\\", "/"))


def play_icon(size=512):
    return compose(size, visible=1.0, background=True).convert("RGB")


def main():
    print("01 · launcher (mipmap-*/ic_launcher.png)")
    for dpi, k in zip(DENSITIES, SCALES):
        _write(compose(int(48 * k), visible=1.0, background=True), RES, "mipmap-" + dpi, "ic_launcher.png")

    print("02 · adaptive foreground (mipmap-*/ic_launcher_foreground.png)")
    for dpi, k in zip(DENSITIES, SCALES):
        _write(compose(int(108 * k), visible=ADAPTIVE_VISIBLE), RES, "mipmap-" + dpi, "ic_launcher_foreground.png")

    print("03 · monochrome (mipmap-*/ic_launcher_monochrome.png)")
    for dpi, k in zip(DENSITIES, SCALES):
        _write(compose(int(108 * k), visible=ADAPTIVE_VISIBLE, mono=True), RES, "mipmap-" + dpi,
               "ic_launcher_monochrome.png")

    print("04 · bildirim (drawable-*/ic_notification.png)")
    for dpi, k in zip(DENSITIES, SCALES):
        _write(compose(int(24 * k), visible=NOTIFICATION_V, mono=True), RES, "drawable-" + dpi,
               "ic_notification.png")

    print("05 · açılış (drawable-*/ic_splash_logo.png · 128 dp)")
    for dpi, k in zip(DENSITIES, SCALES):
        _write(compose_splash(int(128 * k)), RES, "drawable-" + dpi, "ic_splash_logo.png")

    print("06 · mağaza (assets/logo/export/play_store_512.png · alfa yok)")
    _write(play_icon(), ROOT, "assets", "logo", "export", "play_store_512.png", rgb=True)


if __name__ == "__main__":
    main()
