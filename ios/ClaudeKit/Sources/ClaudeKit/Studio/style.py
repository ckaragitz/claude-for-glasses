"""Themes, fonts, text measuring and icons shared by the builders."""
import json, math, re, shutil, subprocess, tarfile
from functools import lru_cache
from pathlib import Path
from PIL import ImageFont

HERE = Path(__file__).parent

# bg/ink: normal pages. dark/on_dark: covers and closers. surface: panels. quiet: unhighlighted data.
THEMES = {
    "signal":   dict(bg="FFFFFF", ink="16181D", muted="5E6470", surface="F2F3F5", quiet="C3C8D0", accent="E4572E", accent2="1F3A5F", dark="14171F", on_dark="FFFFFF", head="Arial", body="Arial", motif="rings"),
    "forest":   dict(bg="FFFFFF", ink="13231B", muted="56655D", surface="EEF3EF", quiet="BCCBC1", accent="1E7F52", accent2="D99A1C", dark="0F2A1E", on_dark="FFFFFF", head="Georgia", body="Arial", motif="hills"),
    "cobalt":   dict(bg="FFFFFF", ink="10142B", muted="5A6078", surface="F0F2FA", quiet="BDC4DC", accent="3247E6", accent2="FF7A59", dark="10142B", on_dark="FFFFFF", head="Arial", body="Arial", motif="grid"),
    "plum":     dict(bg="FFFFFF", ink="2A1526", muted="6E5B69", surface="F6F0F4", quiet="D3C1CD", accent="9B2C6F", accent2="E0803A", dark="2A1526", on_dark="FFFFFF", head="Georgia", body="Arial", motif="rings"),
    "midnight": dict(bg="0F1218", ink="F3F5F8", muted="A3ABB9", surface="1B202A", quiet="4A5364", accent="F2A65A", accent2="6FB7E9", dark="0A0C10", on_dark="F3F5F8", head="Arial", body="Arial", motif="grid"),
}

# The brand kit for this job, when the app added one: brand.json, and maybe logo.png and template.pptx.
BRAND = HERE / "brand"
if (BRAND / "brand.json").exists():
    THEMES["brand"] = {**THEMES["signal"], **json.loads((BRAND / "brand.json").read_text())["theme"]}

def brand_logo():
    """The logo as a PNG: the one the wearer added, or the company's own published file. None if neither works."""
    if (BRAND / "logo.png").exists(): return str(BRAND / "logo.png")
    src = json.loads((BRAND / "brand.json").read_text()).get("logo_package") if (BRAND / "brand.json").exists() else None
    if not src: return None
    tmp = Path("/tmp/studio-brand"); png = tmp / "logo.png"
    if png.exists(): return str(png)
    try:
        tmp.mkdir(exist_ok=True)
        name = subprocess.run(["npm", "pack", src["name"], "--silent"], cwd=tmp, check=True, capture_output=True, text=True, timeout=120).stdout.split()[-1]
        with tarfile.open(tmp / name) as t: (tmp / "logo.svg").write_bytes(t.extractfile("package/" + src["path"]).read())
        from page import svg_to_png
        svg_to_png(tmp / "logo.svg", png); return str(png)
    except Exception as e:
        print(f"Couldn't get the logo ({type(e).__name__}), so it's left out."); return None

def logo(plan, spec):
    """The plan's own logo, or the brand's when its theme is used."""
    if plan.get("logo"): return plan["logo"]
    return brand_logo() if (spec.get("base") if isinstance(spec, dict) else spec) == "brand" else None

def theme(spec):
    """A theme by name, or {"base": "signal", "accent": "0055FF", ...} for someone's own brand."""
    if isinstance(spec, str): spec = {"base": spec}
    spec = dict(spec or {})
    base = spec.pop("base", "signal")
    if base not in THEMES: raise SystemExit(f"No theme '{base}'. Pick one of: {', '.join(THEMES)}")
    bad = set(spec) - set(THEMES[base])
    if bad: raise SystemExit(f"Unknown theme keys: {', '.join(sorted(bad))}")
    return {**THEMES[base], **{k: v.lstrip("#").upper() if k not in ("head", "body", "motif") else v for k, v in spec.items()}}

def contrast(a, b):
    def lum(h):
        c = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
        c = [x / 12.92 if x <= .03928 else ((x + .055) / 1.055) ** 2.4 for x in c]
        return .2126 * c[0] + .7152 * c[1] + .0722 * c[2]
    x, y = sorted((lum(a), lum(b)), reverse=True)
    return (x + .05) / (y + .05)

def on(color):
    """Text color that reads on a filled shape."""
    return "FFFFFF" if contrast("FFFFFF", color) >= 3.6 else "111318"

# Measuring ------------------------------------------------------------------

@lru_cache(None)
def _font(name, bold):
    out = subprocess.run(["fc-match", "-f", "%{file}", f"{name}:bold" if bold else name], capture_output=True, text=True).stdout
    return ImageFont.truetype(out, 100)

def width(text, name, bold, pt):
    """Inches. A little generous, because the real font may differ from the one here."""
    slack = 1.02 if name in ("Arial", "Calibri", "Cambria") else 1.0
    return _font(name, bold).getlength(text) * pt / 100 / 72 * slack

def plain(t): return re.sub(r"\*\*(.+?)\*\*", r"\1", t)

def lines(text, name, bold, pt, w):
    out = []
    for para in plain(text).split("\n"):
        cur = ""
        for word in para.split():
            t = f"{cur} {word}".strip()
            if cur and width(t, name, bold, pt) > w: out.append(cur); cur = word
            else: cur = t
        out.append(cur)
    return out

def fits(text, name, bold, pt, w, h, leading):
    ls = lines(text, name, bold, pt, w)
    return len(ls) * pt * leading * 1.17 / 72 <= h + .02 and all(width(l, name, bold, pt) <= w for l in ls)

# Icons ----------------------------------------------------------------------

ICONS = json.loads((HERE / "icons.json").read_text())

def _arc(x1, y1, rx, ry, phi, large, sweep, x2, y2):
    if not rx or not ry or (x1, y1) == (x2, y2): return [(x2, y2)]
    p = math.radians(phi); c, s = math.cos(p), math.sin(p)
    dx, dy = (x1 - x2) / 2, (y1 - y2) / 2
    a, b = c * dx + s * dy, -s * dx + c * dy
    k = a * a / rx ** 2 + b * b / ry ** 2
    if k > 1: rx *= math.sqrt(k); ry *= math.sqrt(k)
    q = max(0, (rx * ry) ** 2 - (rx * b) ** 2 - (ry * a) ** 2) / ((rx * b) ** 2 + (ry * a) ** 2)
    q = math.sqrt(q) * (-1 if large == sweep else 1)
    cx1, cy1 = q * rx * b / ry, -q * ry * a / rx
    cx, cy = c * cx1 - s * cy1 + (x1 + x2) / 2, s * cx1 + c * cy1 + (y1 + y2) / 2
    t1 = math.atan2((b - cy1) / ry, (a - cx1) / rx); t2 = math.atan2((-b - cy1) / ry, (-a - cx1) / rx)
    d = t2 - t1
    if sweep and d < 0: d += 2 * math.pi
    if not sweep and d > 0: d -= 2 * math.pi
    n = max(4, int(abs(d) / .2))
    return [(cx + rx * math.cos(t) * c - ry * math.sin(t) * s, cy + rx * math.cos(t) * s + ry * math.sin(t) * c) for t in (t1 + d * i / n for i in range(1, n + 1))]

@lru_cache(None)
def icon(name):
    """The icon as point lists on a 24x24 grid: [(points, closed)]."""
    if name not in ICONS: raise SystemExit(f"No icon '{name}'. Run: python3 deck.py --icons")
    out = []
    for d in ICONS[name]:
        toks = re.findall(r"[a-zA-Z]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?", d)
        i = 0; x = y = sx = sy = 0.0; pts = []; cmd = ""; last = None
        def num():
            nonlocal i
            i += 1; return float(toks[i - 1])
        def flag():
            # Arc flags can be glued to what follows: "0 011".
            nonlocal i
            t = toks[i]
            if len(t) > 1 and t[0] in "01": toks[i] = t[1:]
            else: i += 1
            return int(t[0])
        while i < len(toks):
            if toks[i].isalpha(): cmd = toks[i]; i += 1
            r = cmd.islower(); C = cmd.upper(); ox, oy = (x, y) if r else (0, 0)
            if C == "Z":
                if pts: out.append((pts, True))
                pts = [(sx, sy)]; x, y = sx, sy; last = None; continue
            if C == "M":
                if len(pts) > 1: out.append((pts, False))
                x, y = num() + ox, num() + oy; sx, sy = x, y; pts = [(x, y)]; cmd = "l" if r else "L"; last = None
            elif C == "L": x, y = num() + ox, num() + oy; pts.append((x, y)); last = None
            elif C == "H": x = num() + ox; pts.append((x, y)); last = None
            elif C == "V": y = num() + oy; pts.append((x, y)); last = None
            elif C in "CSQ":
                if C == "C": c1 = (num() + ox, num() + oy)
                elif C == "S": c1 = (2 * x - last[0], 2 * y - last[1]) if last else (x, y)
                c2 = (num() + ox, num() + oy); e = (num() + ox, num() + oy)
                if C == "Q": q = c2; c1 = (x + 2 / 3 * (q[0] - x), y + 2 / 3 * (q[1] - y)); c2 = (e[0] + 2 / 3 * (q[0] - e[0]), e[1] + 2 / 3 * (q[1] - e[1]))
                for k in range(1, 11):
                    t = k / 10; u = 1 - t
                    pts.append(tuple(u ** 3 * a + 3 * u * u * t * b + 3 * u * t * t * c + t ** 3 * f for a, b, c, f in zip((x, y), c1, c2, e)))
                x, y = e; last = c2
            elif C == "A":
                rx, ry, phi, la, sw = num(), num(), num(), flag(), flag(); ex, ey = num() + ox, num() + oy
                pts += _arc(x, y, rx, ry, phi, la, sw, ex, ey); x, y = ex, ey; last = None
            else: raise SystemExit(f"icon {name}: {cmd}")
        if len(pts) > 1: out.append((pts, False))
    return out
