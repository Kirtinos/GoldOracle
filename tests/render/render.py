"""Draw the layout simulator's JSON into a PNG (2x). Only for looking at windows without WoW."""
import json, re, sys, hashlib, os
from PIL import Image, ImageDraw, ImageFont

S = 2
HERE = os.path.dirname(os.path.abspath(__file__))
MEDIA = os.path.join(HERE, "..", "..", "media")
NARROW = "/usr/share/fonts/truetype/liberation/LiberationSansNarrow-Regular.ttf"
DECO = "/usr/share/fonts/truetype/google-fonts/ofl/crimsontext/CrimsonText-SemiBold.ttf"
_fonts, _media = {}, {}


def font(deco, size):
    k = (deco, round(size * S))
    if k not in _fonts:
        _fonts[k] = ImageFont.truetype(DECO if deco else NARROW, max(6, round(size * S)))
    return _fonts[k]


def media(path):
    name = path.replace("\\", "/").split("/")[-1]
    if name not in _media:
        p = os.path.join(MEDIA, name + ".tga")
        _media[name] = Image.open(p).convert("RGBA") if os.path.exists(p) else None
    return _media[name]


def icon(path, w, h):
    hsh = int(hashlib.md5(path.encode()).hexdigest()[:6], 16)
    pal = [(60, 90, 40), (110, 40, 30), (40, 60, 110), (90, 70, 40), (80, 50, 110), (120, 110, 60), (50, 90, 90)]
    a = pal[hsh % len(pal)]
    b = tuple(min(255, int(c * 1.9)) for c in a)
    im = Image.new("RGBA", (w, h))
    d = ImageDraw.Draw(im)
    for i in range(max(1, w + h)):
        t = i / max(1, w + h - 1)
        col = tuple(int(a[k] + (b[k] - a[k]) * t) for k in range(3)) + (255,)
        d.line([(i, 0), (0, i)], fill=col)
    if "Coin" in path:
        im = Image.new("RGBA", (w, h), (0, 0, 0, 0))
        d = ImageDraw.Draw(im)
        d.ellipse([0, 0, w - 1, h - 1], fill=(240, 190, 60, 255))
        d.ellipse([w * 0.2, h * 0.2, w * 0.7, h * 0.6], fill=(255, 235, 150, 255))
    return im


def grad_image(w, h, g):
    mn, mx = g["min"], g["max"]
    im = Image.new("RGBA", (w, h))
    px = im.load()
    if g["dir"] == "HORIZONTAL":
        for x in range(w):
            t = x / max(1, w - 1)
            c = tuple(int(255 * (mn[k] + (mx[k] - mn[k]) * t)) for k in range(4))
            for y in range(h):
                px[x, y] = c
    else:
        for y in range(h):
            t = 1 - y / max(1, h - 1)  # min at the bottom
            c = tuple(int(255 * (mn[k] + (mx[k] - mn[k]) * t)) for k in range(4))
            for x in range(w):
                px[x, y] = c
    return im


def tint(im, c):
    if not c:
        return im
    r, g, b, a = im.split()
    r = r.point(lambda v: int(v * c[0]))
    g = g.point(lambda v: int(v * c[1]))
    b = b.point(lambda v: int(v * c[2]))
    a = a.point(lambda v: int(v * c[3]))
    return Image.merge("RGBA", (r, g, b, a))


def mul_alpha(im, k):
    if k >= 0.999:
        return im
    r, g, b, a = im.split()
    return Image.merge("RGBA", (r, g, b, a.point(lambda v: int(v * k))))


CODE = re.compile(r"\|c([0-9a-fA-F]{8})|\|r|\|H.*?\|h(.*?)\|h|\|T(.*?)\|t")


def segments(text, base):
    out, col, pos = [], base, 0
    for m in CODE.finditer(text):
        if m.start() > pos:
            out.append((text[pos:m.start()], col))
        if m.group(1):
            h = m.group(1)
            col = (int(h[2:4], 16) / 255, int(h[4:6], 16) / 255, int(h[6:8], 16) / 255, 1)
        elif m.group(0) == "|r":
            col = base
        elif m.group(2) is not None:
            out.append((m.group(2), col))
        elif m.group(3) is not None:
            out.append(("\x00" + m.group(3), col))
        pos = m.end()
    if pos < len(text):
        out.append((text[pos:], col))
    return out


def draw_text(canvas, p, ox, oy):
    base = p["c"] or [1, 1, 1, 1]
    f = font(p["deco"], p["s"])
    lh = (p["s"] * 1.18 + p.get("sp", 0)) * S
    raw = p["txt"].split("\n")
    lines = []
    if p["fixedw"] and p.get("wrap", True):
        # word wrap like the game: break at spaces when a line is wider than the box
        for line in raw:
            words, cur = line.split(" "), ""
            for wd in words:
                trial = (cur + " " + wd) if cur else wd
                if f.getlength(CODE.sub(lambda m: m.group(2) or "", trial)) > p["w"] * S and cur:
                    lines.append(cur); cur = wd
                else:
                    cur = trial
            lines.append(cur)
    else:
        lines = raw
    x0, y0, w = (p["x"] - ox) * S, (p["y"] - oy) * S, p["w"] * S
    d = ImageDraw.Draw(canvas)
    for i, line in enumerate(lines):
        segs = segments(line, base)
        def tsize(parts):
            v = float(parts[2] if len(parts) > 2 else (parts[1] if len(parts) > 1 else 0) or 0)
            return v if v > 0 else p["s"] * 0.95          # 0 = the line's height, like the game

        def seglen(t):
            if t.startswith("\x00"):
                parts = t[1:].split(":")
                return tsize(parts) * S + 2 * S
            return f.getlength(t)
        total = sum(seglen(t) for t, _ in segs)
        if p["fixedw"] and total > w + 2:
            # truncate like the game does without word wrap
            keep, acc = [], 0
            for t, c in segs:
                if t.startswith("\x00"):
                    cw = seglen(t)
                    if acc + cw > w - f.getlength("..."):
                        break
                    keep.append((t, c)); acc += cw
                    continue
                for ch in t:
                    cw = f.getlength(ch)
                    if acc + cw > w - f.getlength("..."):
                        break
                    keep.append((ch, c)); acc += cw
                else:
                    continue
                break
            segs = [(ch, c) for ch, c in keep] + [("...", base)]
            total = sum(seglen(t) for t, _ in segs)
        if p["jh"] == "RIGHT" and p["fixedw"]:
            x = x0 + w - total
        elif p["jh"] == "CENTER" and p["fixedw"]:
            x = x0 + (w - total) / 2
        else:
            x = x0
        y = y0 + i * lh + (lh - p["s"] * S) / 2 - p["s"] * S * 0.12
        for t, c in segs:
            if t.startswith("\x00"):
                parts = t[1:].split(":")
                sz = int(tsize(parts) * S)
                src = media(parts[0])
                coin = {"Gold": (255, 205, 60), "Silver": (205, 210, 222), "Copper": (214, 128, 64)}
                kind = next((k for k in coin if f"UI-{k}Icon" in parts[0]), None)
                if src is None and kind:                 # stand-in for the game's coin icons
                    cy = y + (p["s"] * S - sz) / 2 + p["s"] * S * 0.15
                    d.ellipse((x + S, cy, x + S + sz, cy + sz), fill=coin[kind] + (255,), outline=(60, 40, 10, 255), width=max(1, S))
                elif src is not None:
                    im = src
                    tc = parts[7:11] if len(parts) >= 11 else None
                    if tc and int(tc[2]) > int(tc[3]):
                        im = im.transpose(Image.FLIP_TOP_BOTTOM)
                    im = im.resize((sz, sz), Image.LANCZOS)
                    if len(parts) >= 14:
                        im = tint(im, [int(parts[11]) / 255, int(parts[12]) / 255, int(parts[13]) / 255, 1])
                    canvas.alpha_composite(im, (int(x + S), int(y + (p["s"] * S - sz) / 2 + p["s"] * S * 0.15)))
                x += seglen(t)
                continue
            col = tuple(int(255 * v) for v in c[:3]) + (int(255 * (c[3] if len(c) > 3 else 1) * p["a"]),)
            d.text((x, y), t, font=f, fill=col)
            x += f.getlength(t)


def render(path, out, pad=26):
    data = json.load(open(path))
    if not data:
        return
    xs = [p.get("x", min(p.get("x1", 0), p.get("x2", 0))) for p in data]
    ys = [p.get("y", min(p.get("y1", 0), p.get("y2", 0))) for p in data]
    x2 = [p.get("x", 0) + p.get("w", 0) if p["t"] != "line" else max(p["x1"], p["x2"]) for p in data]
    y2 = [p.get("y", 0) + p.get("h", 0) if p["t"] != "line" else max(p["y1"], p["y2"]) for p in data]
    ox, oy = min(xs) - pad, min(ys) - pad
    W, H = int((max(x2) - ox + pad) * S), int((max(y2) - oy + pad) * S)
    canvas = Image.new("RGBA", (W, H), (34, 31, 28, 255))
    bg = grad_image(W, H, {"dir": "VERTICAL", "min": [0.12, 0.11, 0.10, 1], "max": [0.25, 0.23, 0.21, 1]})
    canvas.alpha_composite(bg)
    for p in data:
        if p["t"] == "text":
            draw_text(canvas, p, ox, oy)
            continue
        if p["t"] == "line":
            c = p["c"] or [1, 1, 1, 1]
            col = tuple(int(255 * v) for v in c[:3]) + (int(255 * c[3] * p["a"]),)
            layer = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
            ImageDraw.Draw(layer).line([((p["x1"] - ox) * S, (p["y1"] - oy) * S), ((p["x2"] - ox) * S, (p["y2"] - oy) * S)],
                                       fill=col, width=max(1, round(p["w"] * S)))
            canvas.alpha_composite(layer)
            continue
        w, h = max(1, round(p["w"] * S)), max(1, round(p["h"] * S))
        x, y = round((p["x"] - ox) * S), round((p["y"] - oy) * S)
        if p["grad"]:
            im = grad_image(w, h, p["grad"])
        elif p["c"] and not p["file"]:
            im = Image.new("RGBA", (w, h), tuple(int(255 * v) for v in p["c"]))
        elif p["file"]:
            f = p["file"]
            src = media(f) if "media" in f.replace("\\", "/") else None
            if src is not None:
                im = src
                if p["tc"]:
                    l, r, t, b = p["tc"]
                    sw, sh = im.size
                    xa, xb = sorted([l, r]); ya, yb = sorted([t, b])
                    crop = im.crop((int(xa * sw), int(ya * sh), max(int(xa * sw) + 1, int(xb * sw)), max(int(ya * sh) + 1, int(yb * sh))))
                    if l > r:
                        crop = crop.transpose(Image.FLIP_LEFT_RIGHT)
                    if t > b:
                        crop = crop.transpose(Image.FLIP_TOP_BOTTOM)
                    im = crop
                im = im.resize((w, h), Image.LANCZOS)
            elif "Icons" in f:
                im = icon(f, w, h)
            else:
                im = Image.new("RGBA", (w, h), (150, 150, 150, 120))
            im = tint(im, p["vc"])
        else:
            continue
        if p["mask"]:
            m = media(p["mask"])
            if m is not None:
                ma = m.split()[3].resize((w, h), Image.LANCZOS)
                r_, g_, b_, a_ = im.split()
                from PIL import ImageChops
                im = Image.merge("RGBA", (r_, g_, b_, ImageChops.multiply(a_, ma)))
        im = mul_alpha(im, p["a"])
        canvas.alpha_composite(im, (x, y)) if x >= 0 and y >= 0 else canvas.paste(im, (x, y), im)
    canvas.convert("RGB").save(out)
    print("saved", out, canvas.size)


if __name__ == "__main__":
    for a in sys.argv[1:]:
        render(a, a.replace(".json", ".png"))
