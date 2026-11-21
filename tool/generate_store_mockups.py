"""Play magaza ekran goruntuleri: telefon cerceveli, birbirine bagli panorama.

Girdi: `docs/play/assets/0{1..5}_*.png` (ham, 1080x1920).
Cikti: ayni dizine `0{1..5}_*_telefon.png` (1080x1920, 9:16, alfasiz).

Bes gorsel tek bir 5400x1920 tuvalde cizilir ve 1080'lik dilimlere bolunur.
Arka plandaki isik kurdelesi (uygulama halkasinin mavi -> lila -> amber
gecisi), yildizlar ve kivilcimlar dilim sinirlarindan gecer; Play'de yan
yana gorunen iki gorsel boylece birbirinin devami gibi okunur.

Baslik fontu Space Grotesk 700, `generate_store_assets.py` ile ayni yoldan
(git gecmisi, 22411a2^) okunur; tam gecmisli klon gerekir.

Calistirma:
    python tool/generate_store_mockups.py
"""

from __future__ import annotations

import io
import math
import os
import random
import sys

from PIL import Image, ImageDraw, ImageFilter, ImageFont

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from generate_store_assets import _assert_glyphs, _space_grotesk_700  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASSETS = os.path.join(ROOT, "docs", "play", "assets")

W, H = 1080, 1920
N = 5
PW = W * N
BG_TOP = (0x0B, 0x0C, 0x14)
BG_BOTTOM = (0x16, 0x14, 0x24)
WHITE = (0xF6, 0xF7, 0xFF)
SUB = (0xC9, 0xCC, 0xDE)

# uygulama halkasinin renkleri
SKY = (0x6F, 0xB4, 0xFF)
LILAC = (0xB5, 0xAB, 0xFC)
AMBER = (0xFF, 0xB0, 0x3A)
MINT = (0x5F, 0xE3, 0xB4)

# (dosya, baslik satirlari, alt satir, vurgu rengi)
SHOTS = (
    ("01_geri_sayim", ("Sınavına", "kaç gün kaldı?"), "Gün, saat, dakika tek ekranda", LILAC),
    ("02_odak", ("25 dakika,", "tek düğme"), "Başlat, telefonu bırak, meşaleyi büyüt", AMBER),
    ("03_rozetler", ("Serini kırmadan", "devam et"), "On rozet, gün gün süren seri", AMBER),
    ("04_istatistik", ("Haftanı", "sayılarla gör"), "Toplam odak, en uzun seri, tamamlanma", SKY),
    ("05_basari_karti", ("Gününü", "paylaş"), "Hikâye boyutunda başarı kartı", AMBER),
)

TITLE_SIZE, TITLE_TOP, TITLE_LEAD = 104, 128, 112
SUB_SIZE, SUB_GAP = 40, 34

# telefon
SCR_W = 640
SCR_H = round(SCR_W * 16 / 9)
BEZEL = 16
RIM = 5
PH_W = SCR_W + 2 * (BEZEL + RIM)
PH_H = SCR_H + 2 * (BEZEL + RIM)
PH_Y = 572
OUTER_R, SCR_R = 82, 62
SS = 3


def _lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def _ribbon_color(t):
    stops = (SKY, LILAC, AMBER, LILAC, SKY)
    t = max(0.0, min(1.0, t)) * (len(stops) - 1)
    i = min(int(t), len(stops) - 2)
    return _lerp(stops[i], stops[i + 1], t - i)


def _background() -> Image.Image:
    bg = Image.new("RGB", (1, H))
    for y in range(H):
        bg.putpixel((0, y), _lerp(BG_TOP, BG_BOTTOM, y / (H - 1)))
    img = bg.resize((PW, H)).convert("RGBA")

    # panel basina vurgu isimasi (telefonun arkasi)
    glow = Image.new("RGBA", (PW, H), (0, 0, 0, 0))
    gd = ImageDraw.Draw(glow)
    for i, (_, _, _, accent) in enumerate(SHOTS):
        cx, cy = i * W + W // 2, PH_Y + PH_H // 2
        gd.ellipse((cx - 470, cy - 620, cx + 470, cy + 620), fill=accent + (60,))
    img.alpha_composite(glow.filter(ImageFilter.GaussianBlur(170)))

    # kesintisiz isik kurdelesi: tum panoramayi dolasan iki sinus
    def path(phase, amp, base):
        return [(x, base + amp * math.sin(x / PW * 2 * math.pi * 2.0 + phase)
                 + 60 * math.sin(x / 470 + phase)) for x in range(-40, PW + 41, 8)]

    for phase, amp, base, width, alpha in ((0.0, 330, 1180, 46, 150), (1.9, 260, 1300, 18, 110)):
        pts = path(phase, amp, base)
        soft = Image.new("RGBA", (PW, H), (0, 0, 0, 0))
        sharp = Image.new("RGBA", (PW, H), (0, 0, 0, 0))
        sd, hd = ImageDraw.Draw(soft), ImageDraw.Draw(sharp)
        for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
            c = _ribbon_color(x0 / PW)
            sd.line((x0, y0, x1, y1), fill=c + (alpha,), width=width * 3)
            hd.line((x0, y0, x1, y1), fill=c + (alpha,), width=width // 3 + 2)
        img.alpha_composite(soft.filter(ImageFilter.GaussianBlur(60)))
        img.alpha_composite(sharp.filter(ImageFilter.GaussianBlur(2)))

    # yildizlar ve sinirlardan gecen takimyildizlar
    rnd = random.Random(7)
    stars = Image.new("RGBA", (PW, H), (0, 0, 0, 0))
    sd = ImageDraw.Draw(stars)
    for _ in range(260):
        x, y = rnd.uniform(0, PW), rnd.uniform(0, H)
        r = rnd.choice((1.2, 1.6, 2.2, 3.0))
        sd.ellipse((x - r, y - r, x + r, y + r), fill=WHITE + (rnd.randint(60, 190),))
    for k in range(1, N):
        sx = k * W
        # ust: alt satir (~440) ile telefon (572) arasi; alt: telefonun alti
        y0 = rnd.uniform(500, 515) if k % 2 else rnd.uniform(1820, 1840)
        pts = [(sx - 150, y0 + 22), (sx - 60, y0 - 18), (sx + 30, y0 + 15), (sx + 140, y0 - 25)]
        sd.line(pts, fill=LILAC + (120,), width=3)
        for x, y in pts:
            sd.ellipse((x - 7, y - 7, x + 7, y + 7), fill=LILAC + (90,))
            sd.ellipse((x - 4, y - 4, x + 4, y + 4), fill=WHITE + (235,))
    img.alpha_composite(stars)

    # kivilcimlar: kurdele boyunca amber noktalar
    embers = Image.new("RGBA", (PW, H), (0, 0, 0, 0))
    ed = ImageDraw.Draw(embers)
    for _ in range(90):
        x = rnd.uniform(0, PW)
        y = 1180 + 330 * math.sin(x / PW * 4 * math.pi) + rnd.uniform(-260, 260)
        r = rnd.uniform(2.5, 6)
        ed.ellipse((x - r, y - r, x + r, y + r), fill=AMBER + (rnd.randint(90, 200),))
    img.alpha_composite(embers.filter(ImageFilter.GaussianBlur(1.2)))
    return img


def _phone(shot: Image.Image) -> Image.Image:
    """Telefon kasasi: acik metal kenar, siyah cerceve, yan dugmeler, ekran."""
    pad = 12  # yan dugmeler icin
    w, h = (PH_W + 2 * pad) * SS, PH_H * SS
    img = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    x0 = pad * SS
    # yan dugmeler
    for (bx, by, bh) in ((x0 - 6 * SS, 300, 90), (x0 - 6 * SS, 420, 150), (x0 + PH_W * SS - 2 * SS, 340, 130)):
        d.rounded_rectangle((bx, by * SS, bx + 8 * SS, (by + bh) * SS), 4 * SS, fill=(0xB8, 0xBB, 0xC8, 255))
    # kasa
    d.rounded_rectangle((x0, 0, x0 + PH_W * SS - 1, h - 1), OUTER_R * SS, fill=(0xC9, 0xCC, 0xD8, 255))
    r = RIM * SS
    d.rounded_rectangle((x0 + r, r, x0 + PH_W * SS - 1 - r, h - 1 - r), (OUTER_R - RIM) * SS, fill=(6, 6, 9, 255))
    # ekran
    sx, sy = x0 + (RIM + BEZEL) * SS, (RIM + BEZEL) * SS
    scr = shot.convert("RGB").resize((SCR_W * SS, SCR_H * SS), Image.LANCZOS)
    mask = Image.new("L", scr.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, scr.width - 1, scr.height - 1), SCR_R * SS, fill=255)
    img.paste(scr, (sx, sy), mask)
    return img.resize((PH_W + 2 * pad, PH_H), Image.LANCZOS)


def _shadow(phone: Image.Image) -> Image.Image:
    a = phone.getchannel("A").point(lambda v: 150 if v else 0)
    sh = Image.new("RGBA", phone.size, (0, 0, 0, 0))
    sh.putalpha(a)
    big = Image.new("RGBA", (phone.width + 200, phone.height + 200), (0, 0, 0, 0))
    big.paste(sh, (100, 130))
    return big.filter(ImageFilter.GaussianBlur(40))


def main() -> None:
    title_data = _space_grotesk_700()
    sub_path = os.path.join(ROOT, "assets", "fonts", "Poppins-500.ttf")
    sub_data = open(sub_path, "rb").read()
    tfont = ImageFont.truetype(io.BytesIO(title_data), TITLE_SIZE)
    sfont = ImageFont.truetype(sub_path, SUB_SIZE)

    pano = _background()
    d = ImageDraw.Draw(pano)
    for i, (name, lines, sub, accent) in enumerate(SHOTS):
        for line in lines:
            _assert_glyphs(title_data, line, "Space Grotesk 700")
        _assert_glyphs(sub_data, sub, "Poppins 500")
        shot = Image.open(os.path.join(ASSETS, f"{name}.png"))
        if shot.size != (W, H):
            raise SystemExit(f"{name}: {shot.size} != {(W, H)}")
        cx = i * W + W // 2
        y = TITLE_TOP
        for j, line in enumerate(lines):
            if tfont.getlength(line) > W - 120:
                raise SystemExit(f"{name}: baslik sigmiyor: {line}")
            d.text((cx, y), line, font=tfont, fill=accent if j == 0 else WHITE, anchor="mt")
            y += TITLE_LEAD
        if sfont.getlength(sub) > W - 120:
            raise SystemExit(f"{name}: alt satir sigmiyor: {sub}")
        d.text((cx, y + SUB_GAP), sub, font=sfont, fill=SUB, anchor="mt")

        phone = _phone(shot)
        px = cx - phone.width // 2
        sh = _shadow(phone)
        pano.alpha_composite(sh, (px - 100, PH_Y - 100))
        pano.alpha_composite(phone, (px, PH_Y))

    for i, (name, *_rest) in enumerate(SHOTS):
        out = os.path.join(ASSETS, f"{name}_telefon.png")
        pano.crop((i * W, 0, (i + 1) * W, H)).convert("RGB").save(out, "PNG", optimize=True)
        print(f"  {os.path.relpath(out, ROOT)}")


if __name__ == "__main__":
    main()
