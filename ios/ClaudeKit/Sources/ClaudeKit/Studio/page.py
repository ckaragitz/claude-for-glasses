#!/usr/bin/env python3
"""Turns a designed HTML page into a sharp PDF or PNG: python3 page.py page.html letter "/mnt/session/outputs/Name.pdf"

For one-pagers, posters, invitations, social images and diagrams. Theme colors and fonts arrive as CSS variables.
"""
import json, os, shutil, subprocess, sys
from pathlib import Path
import style

SIZES = {"letter": (816, 1056), "a4": (794, 1123), "poster": (1728, 2592), "wide": (1920, 1080), "square": (1080, 1080), "story": (1080, 1920)}

def chrome():
    for c in (os.environ.get("CHROMIUM_PATH"), "/opt/pw-browsers/chromium", shutil.which("chromium"), shutil.which("google-chrome")):
        if c and Path(c).is_file(): return c
    raise SystemExit("No Chromium here")

def svg_to_png(svg, png):
    """A sharp, see-through PNG, trimmed to the drawing."""
    from PIL import Image
    html = Path(png).with_suffix(".html"); html.write_text(f"<style>*{{margin:0}}img{{width:1200px;height:1200px;object-fit:contain}}</style><img src='{Path(svg).resolve().as_uri()}'>")
    subprocess.run([chrome(), "--headless", "--no-sandbox", "--hide-scrollbars", "--allow-file-access-from-files", "--default-background-color=00000000",
                    "--window-size=1200,1200", f"--screenshot={png}", html.resolve().as_uri()], check=True, capture_output=True, timeout=90)
    im = Image.open(png).convert("RGBA"); im.crop(im.getchannel("A").getbbox()).save(png)

def css(t, w, h):
    v = "".join(f"--{k.replace('_', '-')}:{'#' + x if len(x) == 6 and k not in ('head', 'body', 'motif') else x};" for k, x in {**t, "on_accent": style.on(t["accent"])}.items())
    return (f"<style>@page{{size:{w}px {h}px;margin:0}}:root{{{v}}}*{{box-sizing:border-box;margin:0;-webkit-print-color-adjust:exact;print-color-adjust:exact}}"
            f"html,body{{width:{w}px;height:{h}px;overflow:hidden}}body{{background:var(--bg);color:var(--ink);font-family:var(--body),Helvetica,sans-serif;line-height:1.4}}"
            "h1,h2,h3{font-family:var(--head),serif;line-height:1.05;text-wrap:balance}p{text-wrap:pretty}</style>")

# Says what sticks out or is cut off, since a screenshot can hide it.
CHECK = """<script>addEventListener('load',()=>{const o=[];for(const e of document.body.querySelectorAll('*')){if(e.closest('svg')||e.dataset.bleed!==undefined)continue;
const r=e.getBoundingClientRect(),t=e.innerText&&e.children.length==0?e.innerText.slice(0,40):e.tagName;if(!r.width)continue;
if(r.right>innerWidth+1||r.bottom>innerHeight+1||r.left<-1||r.top<-1)o.push('off the page: '+t);
else if(e.scrollWidth>e.clientWidth+2&&e.clientWidth&&!e.querySelector('[data-bleed]'))o.push('too wide for its box: '+t);
if(e.children.length==0&&e.innerText&&parseFloat(getComputedStyle(e).fontSize)<MIN)o.push('too small to read: '+t)}
document.title='CHECK'+JSON.stringify([...new Set(o)].slice(0,12))})</script>"""

if __name__ == "__main__":
    src, size, dest = Path(sys.argv[1]), sys.argv[2], Path(sys.argv[3]).resolve(); th = sys.argv[4] if len(sys.argv) > 4 else "signal"
    if size not in SIZES: raise SystemExit(f"Sizes: {', '.join(SIZES)}")
    w, h = SIZES[size]; t = style.theme(json.loads(th) if th.startswith("{") else th)
    if th == "brand" and (logo := style.brand_logo()): shutil.copy(logo, src.resolve().with_name("logo.png"))
    tmp = src.resolve().with_name(src.stem + ".built.html"); tmp.write_text("<!doctype html><meta charset=utf-8>" + css(t, w, h) + src.read_text() + CHECK.replace("MIN", str(round(w / 80))))
    base = [chrome(), "--headless", "--no-sandbox", "--hide-scrollbars", "--allow-file-access-from-files", "--virtual-time-budget=4000", f"--window-size={w},{h}"]
    go = lambda *a: subprocess.run([*base, *a, tmp.as_uri()], capture_output=True, text=True, timeout=90).stdout
    dest.parent.mkdir(parents=True, exist_ok=True); prev = Path("preview"); prev.mkdir(exist_ok=True); shot = (prev / "page.png").resolve()
    go(f"--screenshot={shot}", "--force-device-scale-factor=" + ("2" if w < 1500 else "1"))
    if dest.suffix == ".pdf":
        go(f"--print-to-pdf={dest}", "--no-pdf-header-footer")
        n = subprocess.run(["pdfinfo", str(dest)], capture_output=True, text=True).stdout.split("Pages:")[1].split()[0]
        if n != "1": print(f"- it runs to {n} pages")
    else: shutil.copy(shot, dest)
    dom = go("--dump-dom"); found = json.loads(dom.split("<title>CHECK", 1)[1].split("</title>", 1)[0].replace("&amp;", "&").replace("&lt;", "<").replace("&gt;", ">")) if "<title>CHECK" in dom else ["the page didn't load"]
    print(f"{dest}\nLook at {shot}"); print("Fix these, then build again:\n- " + "\n- ".join(found) if found else "No problems found by the builder. Your eyes are the real check.")
