#!/usr/bin/env python3
"""Genera los iconos de LiveMixer (tres faders de mezcladora con brillo de neón).
Uso: python3 make_icon.py Payload/LiveMixer.app
Solo necesita Pillow. Dibuja una imagen maestra de 1024 px y la reduce a cada tamaño."""
import os
import sys
from PIL import Image, ImageDraw, ImageFilter, ImageChops

S = 1024
LANCZOS = getattr(Image, "Resampling", Image).LANCZOS


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(3))


def background():
    """Degradado diagonal índigo -> azul noche."""
    c0, c1 = (38, 30, 104), (7, 11, 31)
    row = Image.new("RGB", (S, 1))
    px = row.load()
    for x in range(S):
        px[x, 0] = lerp(c0, c1, x / (S - 1))
    base = row.resize((S, S))
    col = Image.new("RGB", (1, S))
    cx = col.load()
    for y in range(S):
        cx[0, y] = lerp((0, 0, 0), (0, 0, 0), 0)
    # mezcla vertical: más oscuro hacia abajo
    shade = Image.linear_gradient("L").resize((S, S))            # 0 arriba -> 255 abajo
    dark = Image.new("RGB", (S, S), (4, 6, 18))
    base = Image.composite(dark, base, shade.point(lambda v: int(v * 0.55)))
    return base.convert("RGBA")


def glow(layer_size, center, radius, color, alpha):
    g = Image.new("RGBA", layer_size, (0, 0, 0, 0))
    d = ImageDraw.Draw(g)
    d.ellipse((center[0] - radius, center[1] - radius, center[0] + radius, center[1] + radius), fill=color + (alpha,))
    return g.filter(ImageFilter.GaussianBlur(radius * 0.55))


def rounded(draw, box, radius, fill):
    draw.rounded_rectangle(box, radius=radius, fill=fill)


def master():
    img = background()
    # Luces de ambiente (violeta arriba a la izquierda, cian abajo a la derecha)
    img = Image.alpha_composite(img, glow((S, S), (260, 230), 330, (150, 80, 255), 105))
    img = Image.alpha_composite(img, glow((S, S), (800, 860), 320, (0, 200, 255), 80))

    xs = [312, 562, 812]
    colors = [(51, 224, 255), (255, 84, 168), (255, 200, 61)]
    knob_y = [470, 355, 565]
    top, bottom = 205, 819
    track_w = 40

    # Marcas de escala a la izquierda de cada pista
    ticks = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    td = ImageDraw.Draw(ticks)
    for x in xs:
        for i in range(9):
            y = top + 10 + i * (bottom - top - 20) / 8.0
            w = 30 if i % 4 == 0 else 18
            td.rounded_rectangle((x - 92 - w, y - 3, x - 92, y + 3), radius=3, fill=(255, 255, 255, 62))
    img = Image.alpha_composite(img, ticks)

    # Pistas
    tracks = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(tracks)
    for x in xs:
        rounded(d, (x - track_w // 2, top, x + track_w // 2, bottom), track_w // 2, (255, 255, 255, 36))
    img = Image.alpha_composite(img, tracks)

    # Relleno de color (de la perilla hacia abajo) con resplandor
    fills = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    fd = ImageDraw.Draw(fills)
    for x, c, ky in zip(xs, colors, knob_y):
        rounded(fd, (x - track_w // 2, ky, x + track_w // 2, bottom), track_w // 2, c + (255,))
    halo = fills.filter(ImageFilter.GaussianBlur(26))
    img = Image.alpha_composite(img, halo)
    img = Image.alpha_composite(img, halo)
    img = Image.alpha_composite(img, fills)

    # Perillas: sombra, cuerpo blanco con degradado y línea de color
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    kw, kh = 150, 84
    for x, ky in zip(xs, knob_y):
        rounded(sd, (x - kw // 2, ky - kh // 2 + 16, x + kw // 2, ky + kh // 2 + 16), 28, (0, 0, 0, 170))
    img = Image.alpha_composite(img, shadow.filter(ImageFilter.GaussianBlur(20)))

    knob_grad = Image.linear_gradient("L").resize((kw, kh))     # 0 arriba -> 255 abajo
    top_c, bot_c = (255, 255, 255), (196, 206, 228)
    knob = Image.new("RGBA", (kw, kh))
    kp = knob.load()
    gp = knob_grad.load()
    for yy in range(kh):
        col = lerp(top_c, bot_c, gp[0, yy] / 255.0)
        for xx in range(kw):
            kp[xx, yy] = col + (255,)
    mask = Image.new("L", (kw, kh), 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, kw - 1, kh - 1), radius=28, fill=255)
    for x, ky, c in zip(xs, knob_y, colors):
        k = knob.copy()
        kd = ImageDraw.Draw(k)
        kd.rounded_rectangle((16, kh // 2 - 5, kw - 17, kh // 2 + 5), radius=5, fill=c + (255,))   # línea de color
        img.paste(k, (x - kw // 2, ky - kh // 2), mask)

    return img.convert("RGB")


def main():
    app = sys.argv[1] if len(sys.argv) > 1 else "."
    os.makedirs(app, exist_ok=True)
    m = master()
    sizes = [58, 76, 80, 152, 167]
    names = []
    for s in sizes:
        name = "AppIcon%dx%d~ipad" % (s, s)
        m.resize((s, s), LANCZOS).save(os.path.join(app, name + ".png"))
        names.append(name)
    print("Iconos creados:", ", ".join(names))
    return names


if __name__ == "__main__":
    main()
