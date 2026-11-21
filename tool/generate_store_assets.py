"""Play magaza varliklari: ust metinli ekran goruntuleri + 512'lik simge.

Girdi: `docs/play/assets/0{1..5}_*.png` (ham, 1080x1920, emulatorde cekildi).
Cikti:  ayni dizine `*_metinli.png` ve `icon_512.png`.

Sablon (1080x1920, zemin #0b0c14):
  baslik    x=72, y=150, Space Grotesk 700 62px #f6f7ff, tracking -0.02em
  alt satir basligin 18px alti, Poppins 400 32px #9397ab
  gorsel    787px genislik, x=146, y=460, 28px kose, 1px #292b31 cerceve

FONT KAYNAGI - Space Grotesk depoda YOK, bilerek:
  Uygulama 22411a2'de Poppins'e gecti ve `assets/fonts/SpaceGrotesk-*.ttf`
  silindi. Baslik fontu yalnizca bu betikte kullanildigi icin uygulama
  paketine geri eklenmiyor; `_space_grotesk_700()` onu git gecmisinden
  okuyor: `git show 22411a2^:assets/fonts/SpaceGrotesk-700.ttf`.
  Gereksinim: tam gecmisli bir klon. `--depth`/sig klonda ya da git'siz
  bir kopyada (zip indirme) 22411a2^ yoktur ve betik `CalledProcessError`
  ile durur. O durumda `git fetch --unshallow` yap.

Simge: duz #0b0c14 zemin, ortada uygulamanin alevi (geometri
`generate_app_icon.py`den), alfa yok, kose yuvarlama yok, alev kenarlara
80px'ten fazla yaklasmiyor.

Calistirma:
    python tool/generate_store_assets.py
"""

from __future__ import annotations

import io
import os
import subprocess
import sys

from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import generate_app_icon as icon  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "docs", "play", "assets")

W, H = 1080, 1920
BG = (0x0B, 0x0C, 0x14)
TITLE_COLOR = (0xF6, 0xF7, 0xFF)
SUB_COLOR = (0x93, 0x97, 0xAB)
BORDER = (0x29, 0x2B, 0x31)

TITLE_X, TITLE_Y, TITLE_SIZE, TITLE_MAX_LINES = 72, 150, 62, 2
TRACKING = -0.02 * TITLE_SIZE
SUB_GAP, SUB_SIZE = 18, 32
SHOT_W, SHOT_X, SHOT_Y, RADIUS = 787, 146, 460, 28
SS = 4  # kose ve cerceve icin superornekleme

SHOTS = (
    ("01_geri_sayim", "Sınavına kaç gün kaldı", "Gün, saat, dakika tek ekranda."),
    ("02_odak", "25 dakika, tek düğme", "Başlat, telefonu bırak, meşaleyi büyüt."),
    ("03_rozetler", "Serini kırmadan devam et", "On rozet, gün gün süren seri."),
    ("04_istatistik", "Haftanı sayılarla gör", "Toplam odak, en uzun seri, tamamlanma oranı."),
    ("05_basari_karti", "Gününü paylaş", "Hikâye boyutunda başarı kartı."),
)


def _space_grotesk_700() -> bytes:
    return subprocess.run(
        ["git", "show", "22411a2^:assets/fonts/SpaceGrotesk-700.ttf"],
        cwd=ROOT, check=True, capture_output=True,
    ).stdout


def _assert_glyphs(data: bytes, text: str, name: str) -> None:
    cmap = TTFont(io.BytesIO(data)).getBestCmap()
    missing = sorted({c for c in text if not c.isspace() and ord(c) not in cmap})
    if missing:
        raise SystemExit(f"{name}: eksik glif {missing}")


def _draw_tracked(draw, xy, text, font, fill):
    x, y = xy
    for ch in text:
        draw.text((x, y), ch, font=font, fill=fill, anchor="ls")
        x += font.getlength(ch) + TRACKING


def _tracked_width(text, font):
    return sum(font.getlength(c) for c in text) + TRACKING * max(0, len(text) - 1)


def _wrap(text, font, max_w):
    lines, cur = [], ""
    for word in text.split():
        cand = f"{cur} {word}".strip()
        if cur and _tracked_width(cand, font) > max_w:
            lines.append(cur)
            cur = word
        else:
            cur = cand
    lines.append(cur)
    if len(lines) > TITLE_MAX_LINES:
        raise SystemExit(f"baslik {TITLE_MAX_LINES} satira sigmiyor: {text}")
    return lines


def _framed(shot: Image.Image) -> Image.Image:
    """Olceklenmis goruntu + 28px kose maskesi + 1px ic cerceve."""
    h = round(shot.height * SHOT_W / shot.width)
    big = shot.convert("RGB").resize((SHOT_W * SS, h * SS), Image.LANCZOS)
    mask = Image.new("L", big.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, big.width - 1, big.height - 1), RADIUS * SS, fill=255)
    ImageDraw.Draw(big).rounded_rectangle(
        (0, 0, big.width - 1, big.height - 1), RADIUS * SS, outline=BORDER, width=SS
    )
    tile = Image.new("RGBA", big.size, (0, 0, 0, 0))
    tile.paste(big, (0, 0), mask)
    return tile.resize((SHOT_W, h), Image.LANCZOS)


def build_captioned(title_font_data: bytes) -> None:
    title_font = ImageFont.truetype(io.BytesIO(title_font_data), TITLE_SIZE)
    sub_path = os.path.join(ROOT, "assets", "fonts", "Poppins-400.ttf")
    sub_font = ImageFont.truetype(sub_path, SUB_SIZE)
    sub_data = open(sub_path, "rb").read()
    t_asc, t_desc = title_font.getmetrics()
    s_asc, _ = sub_font.getmetrics()

    for name, title, sub in SHOTS:
        _assert_glyphs(title_font_data, title, "Space Grotesk 700")
        _assert_glyphs(sub_data, sub, "Poppins 400")
        shot = Image.open(os.path.join(ASSETS, f"{name}.png"))
        if shot.size != (W, H):
            raise SystemExit(f"{name}: {shot.size} != {(W, H)}")

        canvas = Image.new("RGB", (W, H), BG)
        d = ImageDraw.Draw(canvas)
        y = TITLE_Y
        for line in _wrap(title, title_font, W - 2 * TITLE_X):
            _draw_tracked(d, (TITLE_X, y + t_asc), line, title_font, TITLE_COLOR)
            y += t_asc + t_desc
        d.text((TITLE_X, y + SUB_GAP + s_asc), sub, font=sub_font, fill=SUB_COLOR, anchor="ls")

        tile = _framed(shot)
        if SHOT_Y + tile.height > H:
            raise SystemExit(f"{name}: gorsel tuvale sigmiyor")
        canvas.paste(tile, (SHOT_X, SHOT_Y), tile)
        out = os.path.join(ASSETS, f"{name}_metinli.png")
        canvas.save(out, "PNG", optimize=True)
        print(f"  {os.path.relpath(out, ROOT)}  alt bosluk {H - SHOT_Y - tile.height}px")


def build_icon(size: int = 512, flame_h: float = 300.0) -> None:
    """Duz zemin + uygulamanin alevi (govde + cekirdek), SSx cizilip kucultulur."""
    n = size * SS
    s = flame_h * SS / icon.FLAME_H
    img = Image.new("RGBA", (n, n), BG + (255,))

    bx0 = (n - icon.FLAME_W * s) / 2
    by0 = (n - icon.FLAME_H * s) / 2
    body_box = (bx0, by0, bx0 + icon.FLAME_W * s, by0 + icon.FLAME_H * s)
    body_pts = icon._rounded_polygon(body_box, tuple((rx * s, ry * s) for rx, ry in icon.FLAME_RADII))
    body = icon._vertical_gradient(n, body_box, icon.FLAME_STOPS).convert("RGBA")
    body.putalpha(icon._polygon_mask(n, body_pts))
    img.alpha_composite(body)

    cy1 = body_box[3] - icon.CORE_BOTTOM * s
    cx0 = (n - icon.CORE_W * s) / 2
    core_box = (cx0, cy1 - icon.CORE_H * s, cx0 + icon.CORE_W * s, cy1)
    core = Image.new("RGBA", (n, n), icon.CORE_COLOR)
    core.putalpha(icon._polygon_mask(n, icon._rounded_polygon(
        core_box, tuple((rx * s, ry * s) for rx, ry in icon.CORE_RADII))))
    img.alpha_composite(core)

    out = os.path.join(ASSETS, "icon_512.png")
    img.convert("RGB").resize((size, size), Image.LANCZOS).save(out, "PNG", optimize=True)
    print(f"  {os.path.relpath(out, ROOT)}")


def main() -> None:
    build_captioned(_space_grotesk_700())
    build_icon()


if __name__ == "__main__":
    main()
