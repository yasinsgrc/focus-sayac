"""Play magaza gorselleri: telefon cerceveli, birbirine bagli panorama + banner.

Girdi: `docs/play/assets/ham/*.jpg` - gercek telefondan (1080x2340).
Cikti: `docs/play/store/0{1..7}_*.png` (1080x1920, 9:16, alfasiz) ve
       `docs/play/store/feature_graphic_1024x500.png`.

Butun gorseller tek tuvalde cizilir ve 1080'lik dilimlere bolunur; isik
kurdelesi, yildizlar ve kivilcimlar sinirlardan gecer, Play'de yan yana
gorunen iki gorsel birbirinin devami gibi okunur.

Ham goruntude degistirilen tek sey sistem parcalari: durum cubugu (saat, sebeke,
pil) ve widget karesindeki alt uygulama sirasi zeminle kapatiliyor. Uygulamanin
kendi ekranina dokunulmuyor.

Baslik fontu Space Grotesk 700, git gecmisinden okunur (22411a2^, tam gecmisli
klon gerekir) ya da ODAQ_BASLIK_FONTU ile dosya yolu verilir.

Calistirma:
    python tool/generate_store_mockups.py
"""

from __future__ import annotations

import io
import math
import os
import random
import subprocess

from PIL import Image, ImageCms, ImageDraw, ImageFilter, ImageFont, ImageOps

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RAW = os.path.join(ROOT, "docs", "play", "assets", "ham")
STORE = os.path.join(ROOT, "docs", "play", "store")
FONTS = os.path.join(ROOT, "assets", "fonts")

W, H = 1080, 1920
BG_TOP, BG_BOTTOM = (0x0B, 0x0C, 0x14), (0x16, 0x14, 0x24)
WHITE, SUB = (0xF6, 0xF7, 0xFF), (0xC9, 0xCC, 0xDE)
SKY, LILAC = (0x6F, 0xB4, 0xFF), (0xB5, 0xAB, 0xFC)
AMBER, MINT = (0xFF, 0xB0, 0x3A), (0x5F, 0xE3, 0xB4)

# (cikti, ham dosya, baslik satirlari, alt satir, vurgu rengi)
SHOTS = (
    ("01_geri_sayim", "geri_sayim", ("Sınavına", "kaç gün kaldı?"), "Gün, saat, dakika tek ekranda", LILAC),
    ("02_odak", "odak", ("Tek düğme,", "tam odak"), "Başlat, telefonu bırak, meşale yansın", AMBER),
    ("03_bildirim", "bildirim", ("Ekranı kapat,", "sayaç sürsün"), "Kalan süre ve Duraklat bildirimde", SKY),
    ("04_widget", "widget", ("Ana ekranında", "canlı widget'lar"), "Halka, meşale, seri ve hızlı odak", AMBER),
    ("05_rozetler", "rozetler", ("Odaklandıkça", "meşalen büyür"), "On rozet, gün gün süren seri", MINT),
    ("06_ayarlar", "ayarlar", ("Süreni", "sen belirle"), "Odak, mola ve haftalık hedef sana göre", LILAC),
    ("07_istatistik", "istatistik", ("Haftanı", "sayılarla gör"), "Toplam odak, en uzun seri, tamamlanma", SKY),
)
N = len(SHOTS)
PW = W * N

RAW_SIZE = (1080, 2340)
STATUS_H = 96  # telefonun durum cubugu
SCR_W = 600
SCR_H = round(SCR_W * RAW_SIZE[1] / RAW_SIZE[0])
RIM, BEZEL, PAD = 5, 15, 12
PH_W, PH_H = SCR_W + 2 * (RIM + BEZEL), SCR_H + 2 * (RIM + BEZEL)
PH_Y = 548
OUTER_R, SCR_R = 82, 62
CARD = (37, 325, 1043, 709)  # bildirim karti, ham koordinat
CARD_W, CARD_R = 940, 96


def _lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def _ribbon_color(t):
    stops = (SKY, LILAC, AMBER, LILAC, SKY, LILAC, AMBER)
    t = max(0.0, min(1.0, t)) * (len(stops) - 1)
    i = min(int(t), len(stops) - 2)
    return _lerp(stops[i], stops[i + 1], t - i)


def _rounded(size, r) -> Image.Image:
    ss = 4
    m = Image.new("L", (size[0] * ss, size[1] * ss), 0)
    ImageDraw.Draw(m).rounded_rectangle((0, 0, size[0] * ss - 1, size[1] * ss - 1), r * ss, fill=255)
    return m.resize(size, Image.BOX)


def _soft(size, draw, blur) -> Image.Image:
    """Genis isimalar ceyrek boyda cizilip bulaniklastirilir."""
    q = Image.new("RGBA", (size[0] // 4, size[1] // 4), (0, 0, 0, 0))
    draw(ImageDraw.Draw(q), 0.25)
    return q.filter(ImageFilter.GaussianBlur(blur / 4)).resize(size, Image.BICUBIC)


def _background(pw, h, glows, waves, seed=7, stars=52, embers=18, dot=1.0, clear=0) -> Image.Image:
    col = Image.new("RGB", (1, h))
    for y in range(h):
        col.putpixel((0, y), _lerp(BG_TOP, BG_BOTTOM, y / (h - 1)))
    img = col.resize((pw, h)).convert("RGBA")

    def glow(d, k):
        for cx, cy, rx, ry, c in glows:
            d.ellipse(((cx - rx) * k, (cy - ry) * k, (cx + rx) * k, (cy + ry) * k), fill=c + (60,))

    img.alpha_composite(_soft((pw, h), glow, h * 0.09))

    def path(phase, amp, base, period):
        return [(x, base + amp * math.sin(x / period * 2 * math.pi + phase)
                 + amp * 0.18 * math.sin(x / 470 + phase)) for x in range(-40, pw + 41, 8)]

    for phase, amp, base, period, width, alpha in waves:
        pts = path(phase, amp, base, period)
        segs = [(p, q, _ribbon_color(p[0] / pw)) for p, q in zip(pts, pts[1:])]

        def soft(d, k):
            for (x0, y0), (x1, y1), c in segs:
                d.line((x0 * k, y0 * k, x1 * k, y1 * k), fill=c + (alpha,), width=max(1, round(width * 3 * k)))

        img.alpha_composite(_soft((pw, h), soft, 60 if h > 1000 else 24))
        sharp = Image.new("RGBA", (pw, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(sharp)
        for (x0, y0), (x1, y1), c in segs:
            d.line((x0, y0, x1, y1), fill=c + (alpha,), width=width // 3 + 2)
        img.alpha_composite(sharp.filter(ImageFilter.GaussianBlur(2)))

    rnd = random.Random(seed)
    layer = Image.new("RGBA", (pw, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    panels = pw / W
    for _ in range(round(stars * panels)):
        x, y, r = rnd.uniform(clear, pw), rnd.uniform(0, h), dot * rnd.choice((1.2, 1.6, 2.2, 3.0))
        d.ellipse((x - r, y - r, x + r, y + r), fill=WHITE + (rnd.randint(60, 190),))
    phase, amp, base, period, _, _ = waves[0]
    for _ in range(round(embers * panels)):
        x, r = rnd.uniform(clear, pw), dot * rnd.uniform(2.5, 6)
        y = base + amp * math.sin(x / period * 2 * math.pi + phase) + rnd.uniform(-0.8, 0.8) * amp
        d.ellipse((x - r, y - r, x + r, y + r), fill=AMBER + (rnd.randint(90, 200),))
    img.alpha_composite(layer)
    return img


def _constellations(img) -> None:
    """Dilim sinirlarindan gecen takimyildizlar."""
    rnd = random.Random(11)
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for k in range(1, N):
        sx, y0 = k * W, 505 if k % 2 else 1868
        pts = [(sx - 150, y0 + 22), (sx - 60, y0 - 18), (sx + 30, y0 + 15), (sx + 140, y0 - 25 + rnd.randint(-4, 4))]
        d.line(pts, fill=LILAC + (120,), width=3)
        for x, y in pts:
            d.ellipse((x - 7, y - 7, x + 7, y + 7), fill=LILAC + (90,))
            d.ellipse((x - 4, y - 4, x + 4, y + 4), fill=WHITE + (235,))
    img.alpha_composite(layer)


def _fill_rows(im, top, bottom, a, b) -> None:
    """[top, bottom) araligini a ve b satirlarinin gecisiyle kapatir (zemin)."""
    ra = im.crop((0, a, im.width, a + 1)).filter(ImageFilter.BoxBlur(0))
    rb = im.crop((0, b, im.width, b + 1))
    pair = Image.new("RGB", (im.width, 2))
    pair.paste(ra, (0, 0))
    pair.paste(rb, (0, 1))
    n = bottom - top
    im.paste(pair.resize((im.width, n), Image.BILINEAR, box=(0, 0.5, im.width, 1.5)), (0, top))


def load_shot(name) -> Image.Image:
    im = ImageOps.exif_transpose(Image.open(os.path.join(RAW, f"{name}.jpg"))).convert("RGB")
    icc = im.info.get("icc_profile")
    if icc:  # telefon Display P3 kaydedebiliyor; magazaya sRGB
        im = ImageCms.profileToProfile(im, ImageCms.ImageCmsProfile(io.BytesIO(icc)), ImageCms.createProfile("sRGB"))
    if im.size != RAW_SIZE:
        raise SystemExit(f"{name}: {im.size} != {RAW_SIZE}")
    if name == "widget":
        _fill_rows(im, 0, STATUS_H, STATUS_H, STATUS_H)
        _fill_rows(im, 1905, 2340, 1900, 2270)  # sayfa noktalari + alt sira
    elif name == "bildirim":
        _fill_rows(im, 60, 180, 58, 182)  # operator + sistem simgeleri
    else:
        # uygulama zemini duz renk; ince cerceve satirina denk gelmesin
        im.paste(im.getpixel((4, STATUS_H + 4)), (0, 0, im.width, STATUS_H))
    return im


def phone(shot, scr_w=SCR_W) -> Image.Image:
    k = scr_w / SCR_W
    s = lambda v: max(1, round(v * k))  # noqa: E731
    scr = (scr_w, round(scr_w * RAW_SIZE[1] / RAW_SIZE[0]))
    rim, bez, pad = s(RIM), s(BEZEL), s(PAD)
    body = (scr[0] + 2 * (rim + bez), scr[1] + 2 * (rim + bez))
    img = Image.new("RGBA", (body[0] + 2 * pad, body[1]), (0, 0, 0, 0))
    for bx, by, bh in ((pad - s(6), 300, 90), (pad - s(6), 420, 150), (pad + body[0] - s(2), 340, 130)):
        m = _rounded((s(8), s(bh)), s(4))
        img.paste((0xB8, 0xBB, 0xC8, 255), (bx, s(by)), m)
    img.paste((0xC9, 0xCC, 0xD8, 255), (pad, 0), _rounded(body, s(OUTER_R)))
    inner = (body[0] - 2 * rim, body[1] - 2 * rim)
    img.paste((6, 6, 9, 255), (pad + rim, rim), _rounded(inner, s(OUTER_R - RIM)))
    img.paste(shot.resize(scr, Image.LANCZOS), (pad + rim + bez, rim + bez), _rounded(scr, s(SCR_R)))
    return img


def place(canvas, tile, x, y, blur=40, drop=30, strength=150) -> None:
    m = 3 * blur
    size = ((tile.width + 2 * m) // 4 * 4, (tile.height + 2 * m) // 4 * 4)
    a = Image.new("L", size, 0)
    a.paste(tile.getchannel("A").point(lambda v: strength if v else 0), (m, m + drop))
    a = a.resize((size[0] // 4, size[1] // 4), Image.BOX).filter(ImageFilter.GaussianBlur(blur / 4)).resize(size, Image.BICUBIC)
    sh = Image.new("RGBA", canvas.size if size[0] > canvas.width else size, (0, 0, 0, 0))
    sh.putalpha(a if sh.size == size else a.crop((0, 0) + sh.size))
    ox, oy = x - m, y - m
    canvas.alpha_composite(sh, (max(0, ox), max(0, oy)), (max(0, -ox), max(0, -oy)))
    canvas.alpha_composite(tile, (x, y))


def _title_font(size):
    path = os.environ.get("ODAQ_BASLIK_FONTU")
    data = open(path, "rb").read() if path else subprocess.run(
        ["git", "show", "22411a2^:assets/fonts/SpaceGrotesk-700.ttf"], cwd=ROOT, check=True, capture_output=True).stdout
    return ImageFont.truetype(io.BytesIO(data), size)


def _poppins(weight, size):
    return ImageFont.truetype(os.path.join(FONTS, f"Poppins-{weight}.ttf"), size)


def _notification_card(shot) -> Image.Image:
    card = shot.crop(CARD)
    size = (CARD_W, round(card.height * CARD_W / card.width))
    out = card.resize(size, Image.LANCZOS).convert("RGBA")
    r = round(CARD_R * CARD_W / card.width)
    edge = Image.new("RGBA", (size[0] + 4, size[1] + 4), (0, 0, 0, 0))
    edge.paste((0x5A, 0x5E, 0x78, 255), (0, 0), _rounded(edge.size, r + 2))
    edge.paste(out, (2, 2), _rounded(size, r))
    return edge


def panorama() -> None:
    tfont, sfont = _title_font(104), _poppins(500, 40)
    cy = PH_Y + PH_H // 2
    pano = _background(
        PW, H, [(i * W + W // 2, cy, 470, 620, s[4]) for i, s in enumerate(SHOTS)],
        ((0.0, 330, 1180, 2700, 46, 150), (1.9, 260, 1300, 2700, 18, 110)))
    _constellations(pano)
    d = ImageDraw.Draw(pano)
    for i, (_, raw, lines, sub, accent) in enumerate(SHOTS):
        cx, y = i * W + W // 2, 118
        for j, line in enumerate(lines):
            if tfont.getlength(line) > W - 120:
                raise SystemExit(f"baslik sigmiyor: {line}")
            d.text((cx, y), line, font=tfont, fill=accent if j == 0 else WHITE, anchor="mt")
            y += 112
        if sfont.getlength(sub) > W - 100:
            raise SystemExit(f"alt satir sigmiyor: {sub}")
        d.text((cx, y + 34), sub, font=sfont, fill=SUB, anchor="mt")
        shot = load_shot(raw)
        shot_raw = shot.copy()
        if raw == "bildirim":  # kart onde buyuk duruyor, arkada ikincisi kalmasin
            _fill_rows(shot, CARD[1] - 5, CARD[3] + 8, CARD[1] - 8, CARD[3] + 12)
        ph = phone(shot)
        place(pano, ph, cx - ph.width // 2, PH_Y)
        if raw == "bildirim":
            card = _notification_card(shot_raw)
            place(pano, card, cx - card.width // 2, PH_Y + 250, blur=50, strength=220)
    for i, s in enumerate(SHOTS):
        out = os.path.join(STORE, f"{s[0]}.png")
        pano.crop((i * W, 0, (i + 1) * W, H)).convert("RGB").save(out)
        print("  " + os.path.relpath(out, ROOT))


def banner() -> None:
    """1024x500 tanitim gorseli: ayni zemin, geri sayim + odak telefonlari."""
    w, h = 1024, 500
    img = _background(w, h, [(720, 250, 260, 200, LILAC), (900, 330, 160, 160, AMBER)],
                      ((0.4, 95, 300, 900, 20, 150), (2.2, 80, 330, 900, 9, 110)), seed=3, stars=60, embers=14, dot=0.55, clear=370)
    d = ImageDraw.Draw(img)
    d.text((64, 128), "Odaq", font=_title_font(104), fill=WHITE, anchor="lt")
    d.text((66, 254), "Sınav geri sayımı", font=_poppins(500, 32), fill=SUB, anchor="lt")
    d.text((66, 298), "ve odak sayacı", font=_poppins(500, 32), fill=SUB, anchor="lt")
    for raw, x, y in (("geri_sayim", 484, 92), ("odak", 738, 40)):
        place(img, phone(load_shot(raw), 218), x, y, blur=20, drop=12)
    img.convert("RGB").save(os.path.join(STORE, "feature_graphic_1024x500.png"))


if __name__ == "__main__":
    panorama()
    banner()
