#!/usr/bin/env python3
"""Builds a PowerPoint deck from a plan: python3 deck.py plan.json "/mnt/session/outputs/Name.pptx"

Everything stays native and editable: real titles, charts, tables and theme colors.
Prints what needs fixing, then renders pictures of every slide to look at.
"""
import json, math, re, shutil, subprocess, sys
from pathlib import Path
from lxml import etree
from pptx import Presentation
from pptx.chart.data import CategoryChartData
from pptx.enum.chart import XL_CHART_TYPE, XL_LABEL_POSITION, XL_LEGEND_POSITION, XL_MARKER_STYLE, XL_TICK_LABEL_POSITION, XL_TICK_MARK
from pptx.enum.dml import MSO_THEME_COLOR as TC
from pptx.enum.shapes import MSO_SHAPE as SH
from pptx.enum.text import MSO_ANCHOR as AN, PP_ALIGN as AL
from pptx.oxml.ns import qn
from pptx.util import Emu, Inches, Pt
import style

W, H, M = 13.333, 7.5, .8          # slide and margin, inches
CW = W - 2 * M                     # content width
TOP, BOTTOM = 2.35, 6.75           # content area under a two-line title
# Colors by role. Each is a theme color, so the whole deck restyles from PowerPoint's Design tab.
ROLE = dict(bg=TC.BACKGROUND_1, ink=TC.TEXT_1, dark=TC.TEXT_2, surface=TC.BACKGROUND_2, accent=TC.ACCENT_1, accent2=TC.ACCENT_2,
            quiet=TC.ACCENT_3, muted=TC.ACCENT_4, on_dark=TC.ACCENT_5, on_accent=TC.ACCENT_6)

class Deck:
    def __init__(self, plan):
        self.plan, self.t = plan, style.theme(plan.get("theme"))
        self.t["on_accent"] = style.on(self.t["accent"]); self.logo = style.logo(plan, plan.get("theme"))
        # Colored words on dark slides use whichever accent reads better there.
        self.glow = max(("accent", "accent2"), key=lambda k: style.contrast(self.t[k], self.t["dark"])) if style.contrast(self.t["accent"], self.t["dark"]) < 4.5 else "accent"
        self.problems, self.n, self.dark = [], 0, False
        self.p = Presentation()
        self.p.slide_width, self.p.slide_height = Inches(W), Inches(H)
        self.p.core_properties.title = plan.get("title", "")
        self.p.core_properties.author = plan.get("author", "")
        self._master()

    def bad(self, what): self.problems.append(f"Slide {self.n}: {what}" if self.n else what)

    # Theme and layouts ------------------------------------------------------

    def _master(self):
        t, m = self.t, self.p.slide_master
        part = next(r.target_part for r in m.part.rels.values() if r.reltype.endswith("/theme"))
        root = etree.fromstring(part.blob); A = "{http://schemas.openxmlformats.org/drawingml/2006/main}"
        root.set("name", self.plan.get("title", "Studio"))
        cs = root.find(f".//{A}clrScheme"); cs.set("name", "Studio")
        for tag, key in dict(dk1="ink", lt1="bg", dk2="dark", lt2="surface", accent1="accent", accent2="accent2", accent3="quiet",
                             accent4="muted", accent5="on_dark", accent6="on_accent", hlink="accent", folHlink="muted").items():
            el = cs.find(A + tag)
            for c in list(el): el.remove(c)
            etree.SubElement(el, A + "srgbClr").set("val", t[key])
        for f, key in (("majorFont", "head"), ("minorFont", "body")): root.find(f".//{A}{f}/{A}latin").set("typeface", t[key])
        part._blob = etree.tostring(root, xml_declaration=True, encoding="UTF-8", standalone=True)
        # Two layouts: ordinary slides, and the big moments. The rest of the stock ones go.
        ids = m._element.find(qn("p:sldLayoutIdLst")); keep = {0: "Moment", 5: "Content"}
        for i, l in reversed(list(enumerate(list(m.slide_layouts)))):
            if i not in keep: m.part.drop_rel(ids[i].get(qn("r:id"))); ids.remove(ids[i])
        for l, name in zip(m.slide_layouts, keep.values()):
            l._element.cSld.set("name", name)
            for ph in list(l.placeholders):
                if ph.placeholder_format.type not in (1, 3): ph._element.getparent().remove(ph._element)
                else: self._box(ph, M, .7, CW, 1.2)
        for ph in list(m.placeholders):
            if ph.placeholder_format.type == 1: self._box(ph, M, .7, CW, 1.2)
            elif ph.placeholder_format.type == 2: self._box(ph, M, TOP, CW, BOTTOM - TOP)
            else: ph._element.getparent().remove(ph._element)
        ppr = m._element.find(f".//{qn('p:titleStyle')}/{qn('a:lvl1pPr')}"); ppr.set("algn", "l")
        ppr.find(qn("a:defRPr")).set("sz", "3600"); ppr.find(qn("a:defRPr")).set("b", "1")

    @staticmethod
    def _box(s, x, y, w, h): s.left, s.top, s.width, s.height = Inches(x), Inches(y), Inches(w), Inches(h)

    # Drawing ----------------------------------------------------------------

    def new(self, spec, dark=False, fill=None, moment=False):
        self.s = self.p.slides.add_slide(self.p.slide_master.slide_layouts[0 if moment else 1])
        self.n += 1; self.dark = dark or bool(fill)
        if self.dark:
            f = self.s.background.fill; f.solid(); f.fore_color.theme_color = ROLE[fill or "dark"]
        self.fg = "on_accent" if fill == "accent" else "on_dark" if dark else "ink"
        if spec.get("notes"): self.s.notes_slide.notes_text_frame.text = spec["notes"]
        elif spec["layout"] not in ("cover", "section"): self.bad("no speaker notes")
        if not self.dark:
            self.text(str(self.n), W - M - 1, 7.0, 1, .25, 10, "muted", align="r", field="slidenum")
            lw = self.mark(M, 7.01, .23) if self.logo else 0
            if self.plan.get("footer"): self.text(self.plan["footer"], M + (lw + .12 if lw else 0), 7.0, 7, .25, 10, "muted")
        return self.s

    def paint(self, frame, text, pt, color, bold, font, align, leading, field=None, hot=None):
        """Fills a text frame. **words** turn accent (headings) or bold (body)."""
        frame.word_wrap = True
        frame.margin_left = frame.margin_right = frame.margin_top = frame.margin_bottom = 0
        for i, para in enumerate(text.split("\n")):
            p = frame.paragraphs[0] if i == 0 else frame.add_paragraph()
            p.alignment = {"l": AL.LEFT, "c": AL.CENTER, "r": AL.RIGHT}[align]; p.line_spacing = leading
            if field:
                f = etree.SubElement(p._p, qn("a:fld")); f.set("id", "{5B2A3A34-7C1B-4C6E-9C25-6F2D0F6B1A11}"); f.set("type", field)
                rp = etree.SubElement(f, qn("a:rPr")); rp.set("lang", "en-US"); rp.set("sz", str(pt * 100))
                etree.SubElement(etree.SubElement(rp, qn("a:solidFill")), qn("a:schemeClr")).set("val", "accent4")
                etree.SubElement(f, qn("a:t")).text = para; continue
            for j, bit in enumerate(re.split(r"\*\*(.+?)\*\*", para)):
                if not bit: continue
                r = p.add_run(); r.text = bit; strong = j % 2 == 1
                r.font.size = Pt(pt); r.font.bold = bold or strong
                r.font.name = "+mj-lt" if font == "head" else "+mn-lt"
                r.font.color.theme_color = ROLE[hot if strong and hot else color]

    def size(self, text, w, h, pt, low, bold, font, leading, what):
        for s in range(int(pt), int(low) - 1, -1):
            if style.fits(text, self.t[font], bold, s, w, h, leading): return s
        n = len(style.plain(text).split())
        self.bad(f"{what} is too long ({n} words): “{style.plain(text)[:50]}…”. Cut it, or split the slide.")
        return low

    def text(self, text, x, y, w, h, pt, color=None, bold=False, font="body", align="l", anchor="t", low=None, leading=1.12, field=None, hot=None, what="text", name=None):
        if not text: return
        pt = self.size(text, w, h, pt, low or pt, bold, font, leading, what)
        ls = style.lines(text, self.t[font], bold, pt, w)
        if align == "l" and len(ls) > 1 and " " not in ls[-1]:   # a lone last word: pull one down to join it
            for k in range(1, 13):
                t = style.lines(text, self.t[font], bold, pt, w * (1 - k / 40))
                if len(t) > len(ls): break
                if " " in t[-1]:
                    w *= 1 - (k + (len(style.lines(text, self.t[font], bold, pt, w * (1 - (k + 1) / 40))) == len(ls))) / 40; break
        b = self.s.shapes.add_textbox(Inches(x), Inches(y), Inches(w), Inches(h))
        if name: b.name = name
        b.text_frame.vertical_anchor = {"t": AN.TOP, "m": AN.MIDDLE, "b": AN.BOTTOM}[anchor]
        self.paint(b.text_frame, text, pt, color or self.fg, bold, font, align, leading, field, hot)
        return pt

    def title(self, text, x=M, y=.65, w=CW, h=1.3, pt=36, low=28, anchor="t", leading=1.02, color=None, hot="accent"):
        if not text: return self.bad("no title")
        pt = self.size(text, w, h, pt, low, True, "head", leading, "the title")
        n = len(style.lines(text, self.t["head"], True, pt, w)); bw = w
        # Balance the lines, so no word is left alone on the last one.
        while n > 1 and bw > w * .55 and len(style.lines(text, self.t["head"], True, pt, bw - .1)) == n: bw -= .1
        if n > 1: bw = min(w, bw + .06)
        self.top = 1.95 if n == 1 else TOP
        if self.fg == "on_dark" and hot == "accent": hot = self.glow
        ph = self.s.shapes.title; self._box(ph, x, y, bw, h)
        ph.text_frame.vertical_anchor = {"t": AN.TOP, "m": AN.MIDDLE, "b": AN.BOTTOM}[anchor]
        self.paint(ph.text_frame, text, pt, color or self.fg, True, "head", "l", leading, hot=hot)
        return n * pt * leading * 1.17 / 72

    def shape(self, kind, x, y, w, h, fill=None, line=None, weight=1, alpha=None, radius=None, behind=False):
        s = self.s.shapes.add_shape(kind, Inches(x), Inches(y), Inches(w), Inches(h))
        self._flat(s)
        if fill: s.fill.solid(); s.fill.fore_color.theme_color = ROLE[fill]
        else: s.fill.background()
        if line: s.line.color.theme_color = ROLE[line]; s.line.width = Pt(weight)
        else: s.line.fill.background()
        if radius is not None and kind == SH.ROUNDED_RECTANGLE: s.adjustments[0] = min(.5, radius / min(w, h))
        if alpha is not None:
            for c in s._element.spPr.iter(qn("a:schemeClr")): etree.SubElement(c, qn("a:alpha")).set("val", str(int(alpha * 1000)))
        return s

    @staticmethod
    def _flat(s):
        for e in s._element.iter(qn("a:effectRef")): e.set("idx", "0")

    def panel(self, x, y, w, h, fill="surface"): return self.shape(SH.ROUNDED_RECTANGLE, x, y, w, h, fill, radius=.14)
    def rule(self, x, y, w, color="quiet", weight=.75):
        c = self.s.shapes.add_connector(1, Inches(x), Inches(y), Inches(x + w), Inches(y))
        c.line.color.theme_color = ROLE[color]; c.line.width = Pt(weight); self._flat(c); return c

    def icon(self, name, x, y, size, color="accent"):
        """A Lucide icon as an editable outline."""
        paths = style.icon(name); k = 1000
        f = self.shape(SH.RECTANGLE, x, y, size, size, line=color, weight=size * 72 / 24 * 1.9); f.name = f"Icon: {name}"
        sp = f._element.spPr; sp.remove(sp.find(qn("a:prstGeom")))
        g = etree.Element(qn("a:custGeom"))
        for tag in ("avLst", "gdLst", "ahLst", "cxnLst"): etree.SubElement(g, qn(f"a:{tag}"))
        r = etree.SubElement(g, qn("a:rect"));  [r.set(a, b) for a, b in zip("ltrb", "ltrb")]
        path = etree.SubElement(etree.SubElement(g, qn("a:pathLst")), qn("a:path")); path.set("w", str(24 * k)); path.set("h", str(24 * k)); path.set("fill", "none")
        for pts, closed in paths:
            for i, (a, b) in enumerate(pts):
                e = etree.SubElement(etree.SubElement(path, qn("a:lnTo" if i else "a:moveTo")), qn("a:pt")); e.set("x", str(round(a * k))); e.set("y", str(round(b * k)))
            if closed: etree.SubElement(path, qn("a:close"))
        sp.insert(1, g); ln = sp.find(qn("a:ln")); ln.set("cap", "rnd"); etree.SubElement(ln, qn("a:round"))

    def picture(self, path, x, y, w, h, alt, contain=False):
        if not Path(path).exists(): return self.bad(f"no picture at {path}")
        p = self.s.shapes.add_picture(str(path), 0, 0); r = p.width / p.height
        if min(p.image.size[0] / w, p.image.size[1] / h) < 110: self.bad(f"{path} is too small to look sharp at this size")
        if contain:
            nw, nh = (w, w / r) if w / r <= h else (h * r, h); self._box(p, x + (w - nw) / 2, y + (h - nh) / 2, nw, nh)
        else:
            if r > w / h: p.crop_left = p.crop_right = (1 - w / h / r) / 2
            else: p.crop_top = p.crop_bottom = (1 - r * h / w) / 2
            self._box(p, x, y, w, h)
        if not alt: self.bad(f"{path} needs alt text")
        p._element.nvPicPr.cNvPr.set("descr", alt or ""); return p

    def mark(self, x, y, h):
        """The logo, never stretched. Returns its width."""
        p = self.s.shapes.add_picture(self.logo, Inches(x), Inches(y), height=Inches(h))
        p.name = "Logo"; p._element.nvPicPr.cNvPr.set("descr", f"{self.plan.get('company', 'Company')} logo"); return p.width / Inches(1)

    def motif(self):
        """Quiet artwork for the big moments, drawn with shapes."""
        k = self.t["motif"]
        if k == "none": return
        if k == "rings":
            for i, r in enumerate((4.0, 3.15, 2.3, 1.45)):
                self.shape(SH.OVAL, 12.0 - r, 3.2 - r, 2 * r, 2 * r, line="accent", weight=1.5, alpha=22 + i * 18)
            self.shape(SH.OVAL, 11.4, 2.6, 1.2, 1.2, "accent")
        elif k == "hills":
            for i, (x, y, w, h, c, a) in enumerate(((8.1, 3.1, 8.5, 9, "accent", 45), (9.6, 4.5, 8, 7, "accent", 85), (7.0, 6.1, 7.4, 5, "accent2", 90))):
                self.shape(SH.OVAL, x, y, w, h, c, alpha=a)
            self.shape(SH.OVAL, 10.7, 1.0, 1.15, 1.15, "accent2")
        elif k == "grid":
            hot = {(2, 6), (3, 5), (3, 6), (4, 4), (4, 5), (4, 6), (5, 3), (5, 4), (5, 5), (5, 6)}
            for c in range(7):
                for r in range(8):
                    on = (c, r) in hot; d = .34 if on else .14
                    self.shape(SH.OVAL, 8.95 + c * .62 - d / 2, 1.1 + r * .72 - d / 2, d, d, "accent" if on else "on_dark", alpha=None if on else 32)

    # Layouts ----------------------------------------------------------------

    def cover(self, d):
        self.new(d, dark=True, moment=True)
        w = 7.4
        if d.get("image"): self.picture(d["image"], 7.6, 0, W - 7.6, H, d.get("alt")); w = 6.2
        else: self.motif()
        if self.logo: self.mark(M, .7, .62)
        self.title(d["title"], M, 1.5, w, 3.3, pt=60, low=38, anchor="b", leading=.96)
        self.text(d.get("subtitle"), M, 5.1, w, .95, 21, low=17, what="the subtitle")
        self.text(d.get("meta"), M, 6.45, w, .3, 13)

    def section(self, d):
        self.new(d, fill="accent", moment=True)
        self.text(str(d.get("number", "")), M, .75, 3, 1, 28, bold=True, font="head")
        self.title(d["title"], M, 2.4, 10.4, 4.3, pt=66, low=44, anchor="b", leading=.96, hot=None)

    def statement(self, d):
        dark = d.get("dark", False); self.new(d, dark=dark, moment=True)
        self.title(d["title"], M, 1.1, 11.2, 4.1, pt=54, low=36, anchor="m", leading=1.02)
        self.text(d.get("support"), M, 5.45, 8.4, 1.1, 20, None if dark else "muted", low=16, what="the support line")

    def numbers(self, d):
        self.new(d); self.title(d["title"]); it = d["items"]
        if not 1 <= len(it) <= 4: return self.bad("numbers takes 1 to 4 items")
        if len(it) == 1:
            a = it[0]
            self.text(a["value"], M, 2.2, 7.3, 3.3, 200, "accent", True, "head", anchor="m", low=96, leading=.9, what="the number")
            self.text(a["label"], 8.5, 2.75, W - M - 8.5, 1.3, 24, bold=True, font="head", low=18, what="the label", anchor="b")
            self.text(a.get("note"), 8.5, 4.2, W - M - 8.5, 1.6, 17, "muted", low=14, what="the note")
        else:
            g = .5; w = (CW - g * (len(it) - 1)) / len(it); big = min(self._biggest([a["value"] for a in it], w, 88, 40), 88)
            for i, a in enumerate(it):
                x = M + i * (w + g); self.rule(x, 2.75, w, "accent" if i == 0 else "quiet", 2 if i == 0 else 1)
                self.text(a["value"], x, 3.0, w, 1.5, big, "accent" if i == 0 else "ink", True, "head", anchor="m", leading=.9, what="the number")
                self.text(a["label"], x, 4.65, w, .75, 21, bold=True, low=15, what="a label")
                self.text(a.get("note"), x, 5.45, w, 1.1, 17, "muted", low=13, what="a note")
        self.source(d)

    def _biggest(self, texts, w, hi, lo):
        for s in range(hi, lo, -2):
            if all(style.width(t, self.t["head"], True, s) <= w * .97 for t in texts): return s
        return lo

    def source(self, d): self.text(d.get("source") and f"Source: {d['source']}", M, 6.62, 9, .25, 10.0, "muted")

    def points(self, d):
        """The title on the left, 2 to 5 points on the right, each a bold lead and one line."""
        self.new(d); it = d["items"]
        if not 2 <= len(it) <= 5: return self.bad("points takes 2 to 5 items")
        self.title(d["title"], M, .7, 3.9, 4.2, pt=34, low=26); x = 5.6; w = W - M - x
        self.text(d.get("aside"), M, 5.2, 3.6, 1.4, 15, "muted", anchor="b", low=13, what="the aside")
        y0, y1 = .78, 6.7; h = (y1 - y0) / len(it)
        for i, a in enumerate(it):
            y = y0 + i * h
            if i: self.rule(x, y, w)
            tx = x
            if a.get("icon"): self.icon(a["icon"], x, y + .3, .46); tx = x + .95
            tw = W - M - tx; lead = min(.42 if len(it) > 3 else .5, h * .4)
            self.text(a["lead"], tx, y + .24, tw, lead, 20 if len(it) > 3 else 23, bold=True, font="head", low=17, what="a lead")
            self.text(a.get("text"), tx, y + .24 + lead + .06, tw, h - lead - .42, 18, "muted", low=14, what="a point")

    def cards(self, d):
        self.new(d); self.title(d["title"]); it = d["items"]; n = len(it)
        if not 2 <= n <= 6: return self.bad("cards takes 2 to 6 items")
        cols = {2: 2, 3: 3, 4: 4, 5: 3, 6: 3}[n]; rows = math.ceil(n / cols); g = .3
        w = (CW - g * (cols - 1)) / cols; h = (6.6 - self.top - g * (rows - 1)) / rows; pad = .32
        deep = max(len(style.lines(a.get("text") or "", self.t["body"], False, 18, w - 2 * pad)) for a in it)
        for i, a in enumerate(it):
            x, y = M + i % cols * (w + g), self.top + i // cols * (h + g); hot = a.get("highlight")
            self.panel(x, y, w, h, "accent" if hot else "surface"); fg = "on_accent" if hot else "ink"
            if rows == 1:
                if a.get("icon"): self.icon(a["icon"], x + pad, y + pad, .62, "on_accent" if hot else "accent")
                tw = w - 2 * pad
                th = min(h - 2.2, deep * 18 * 1.12 * 1.17 / 72 + .05); hy = y + h - pad - th - .15 - .8
                self.text(a["head"], x + pad, hy, tw, .8, 24, fg, True, "head", low=17, what="a card heading", anchor="b")
                self.text(a.get("text"), x + pad, hy + .95, tw, th, 18, fg if hot else "muted", low=14, what="a card")
            else:
                ix = .7 if a.get("icon") else 0
                if ix: self.icon(a["icon"], x + pad, y + pad, .42, "on_accent" if hot else "accent")
                self.text(a["head"], x + pad + ix, y + pad, w - 2 * pad - ix, .5, 18, fg, True, "head", low=15, what="a card heading", anchor="m")
                self.text(a.get("text"), x + pad, y + pad + .65, w - 2 * pad, h - pad * 2 - .65, 15, fg if hot else "muted", low=13, what="a card")

    def compare(self, d):
        self.new(d); self.title(d["title"]); g = .3; w = (CW - g) / 2; h = 6.6 - self.top
        for i, k in enumerate(("left", "right")):
            a = d[k]; x = M + i * (w + g); hot = i == 1
            # On a dark theme a dark panel would vanish.
            loud = hot and style.contrast(self.t["dark"], self.t["bg"]) < 1.5
            self.panel(x, self.top, w, h, "accent" if loud else "dark" if hot else "surface"); fg = "on_accent" if loud else "on_dark" if hot else "ink"
            self.text(a["head"], x + .4, self.top + .36, w - .8, .5, 24, fg, True, "head", low=18, what="a heading")
            it = a["items"]; y0 = self.top + 1.1; ih = (h - 1.35) / max(len(it), 3)
            if len(it) > 5: self.bad("compare takes up to 5 lines a side")
            for j, line in enumerate(it):
                y = y0 + j * ih
                self.icon("check" if hot else a.get("icon", "minus"), x + .4, y + .06, .27, fg if loud else self.glow if hot else "muted")
                self.text(line, x + .88, y, w - 1.28, ih - .1, 20, fg, low=15, what="a line")

    def steps(self, d):
        """A timeline or process of 3 to 6 steps. "now": index of where things stand."""
        self.new(d); self.title(d["title"]); it = d["items"]; n = len(it); now = d.get("now", -1)
        if not 3 <= n <= 6: return self.bad("steps takes 3 to 6 items")
        g = .35; w = (CW - g * (n - 1)) / n; y = 3.45; r = .19
        self.rule(M, y, (n - 1) * (w + g), "quiet", 2.25)
        if now > 0: self.rule(M, y, now * (w + g), "accent", 2.25)
        for i, a in enumerate(it):
            x = M + i * (w + g); done = i <= now or now < 0
            if i == now: self.shape(SH.OVAL, x - .1, y - r - .1, 2 * r + .2, 2 * r + .2, "accent", alpha=25)
            self.shape(SH.OVAL, x, y - r, 2 * r, 2 * r, "accent" if done else "bg", line="accent" if done else "quiet", weight=2.25)
            self.text(a.get("when"), x, 2.55, w, .45, 18, "accent" if i == now else "muted", True, low=13, anchor="b", what="a date")
            self.text(a["head"], x, 3.95, w, .8, 24 if n < 5 else 19, "ink", True, "head", low=15, what="a step")
            self.text(a.get("text"), x, 4.85, w, 1.6, 18 if n < 5 else 15, "muted", low=13, what="a step's text")

    def quote(self, d):
        self.new(d, dark=True, moment=True)
        self.text("“", M - .08, .7, 2, 2.7, 150, self.glow, True, "head", leading=.8)
        self.title(d["title"], M, 2.1, 10.6, 3.4, pt=46, low=28, anchor="t", leading=1.08)
        self.text(d["who"], M, 5.85, 8, .35, 18, bold=True); self.text(d.get("role"), M, 6.25, 8, .3, 15)

    def image(self, d):
        """side: left or right (half the slide), full (behind the title), or fit (a diagram under the title)."""
        side = d.get("side", "right"); self.new(d, dark=side == "full")
        if side == "fit":
            self.title(d["title"]); self.picture(d["image"], M, self.top - .1, CW, 6.6 - self.top + .1, d.get("alt"), contain=True); return self.source(d)
        if side == "full":
            self.picture(d["image"], 0, 0, W, H, d.get("alt"))
            self.shape(SH.RECTANGLE, 0, 4.2, W, 3.3, "dark", alpha=78)
            self.title(d["title"], M, 4.5, 10.5, 1.5, pt=44, low=30, anchor="b")
            t = self.s.shapes.title._element; t.getparent().append(t)   # in front of the picture
            return self.text(d.get("text"), M, 6.15, 9, .8, 18, low=15, what="the text")
        ix, tx = (0, 7.2) if side == "left" else (6.9, M)
        self.picture(d["image"], ix, 0, W - 6.9, H, d.get("alt")); w = 5.3
        self.title(d["title"], tx, 1.0, w, 2.9, pt=36, low=26, anchor="b"); self.text(d.get("text"), tx, 4.15, w, 2.3, 18, "muted", low=15, what="the text")

    def table(self, d):
        self.new(d); self.title(d["title"]); rows = [d["columns"], *d["rows"]]; nc = len(d["columns"])
        if len(rows) > 9 or nc > 6: self.bad("a table this big can't be read from a chair. Keep up to 8 rows and 6 columns, or make a chart")
        if any(len(r) != nc for r in rows): return self.bad("table rows don't all match the columns")
        pt = 20 if len(rows) <= 5 else 17 if len(rows) <= 7 else 14; name = self.t["body"]
        need = [max(style.width(str(r[c]), name, True, pt) for r in rows) + .35 for c in range(nc)]
        if sum(need) > CW: need = [max(1.0, v * CW / sum(need)) for v in need]
        extra = max(0, CW - sum(need)); wid = [v + extra * (.4 if c == 0 else .6 / max(1, nc - 1)) for c, v in enumerate(need)]
        rh = min(.85, (6.5 - self.top) / len(rows))
        f = self.s.shapes.add_table(len(rows), nc, Inches(M), Inches(self.top), Inches(sum(wid)), Inches(rh * len(rows))); t = f.table
        f._element.nvGraphicFramePr.cNvPr.set("descr", style.plain(d["title"]))
        pr = t._tbl.tblPr; [pr.attrib.pop(k, None) for k in ("bandRow",)]; sid = pr.find(qn("a:tableStyleId")); sid.text = "{2D5ABB26-0587-4C30-8999-92F81FD0307C}"
        hi = d.get("highlight_row"); hc = d.get("highlight_column")
        for c, v in enumerate(wid): t.columns[c].width = Inches(v)
        for r, row in enumerate(rows):
            t.rows[r].height = Inches(rh)
            for c, v in enumerate(row):
                cell = t.cell(r, c); cell.vertical_anchor = AN.MIDDLE; hot = (hi is not None and r == hi + 1) or (c == hc and r)
                num = c and all(re.match(r"^[\s$€£+\-−–<>~]*[\d.,]+", str(x[c])) or str(x[c]) in ("", "-", "–", "n/a") for x in d["rows"])
                self.paint(cell.text_frame, str(v), 14 if r == 0 else pt, "muted" if r == 0 else "accent" if hot and c == hc else "ink", r == 0 or c == 0 or bool(hot), "body", "r" if num else "l", 1.0)
                if sum(need) >= CW - .01 and not style.fits(str(v), name, True, pt, wid[c] - .3, rh - .05, 1): self.bad(f"“{str(v)[:30]}” doesn't fit its table cell")
                cell.margin_left = Inches(.15); cell.margin_right = Inches(.15)
                if hi is not None and r == hi + 1: cell.fill.solid(); cell.fill.fore_color.theme_color = ROLE["surface"]
                b = etree.SubElement(cell._tc.get_or_add_tcPr(), qn("a:lnB")); b.set("w", str(Pt(1.75 if r == 0 else .5)))
                etree.SubElement(etree.SubElement(b, qn("a:solidFill")), qn("a:schemeClr")).set("val", "tx1" if r == 0 else "accent3")
                tc = cell._tc.tcPr; tc.remove(b); tc.insert(0, b)
        self.source(d)

    def chart(self, d):
        """kind: column, bar, line, area, stacked or doughnut. highlight: the category that proves the title."""
        self.new(d); self.title(d["title"]); kind = d["kind"]; ser = d["series"]; cats = d["categories"]
        kinds = dict(column=XL_CHART_TYPE.COLUMN_CLUSTERED, bar=XL_CHART_TYPE.BAR_CLUSTERED, line=XL_CHART_TYPE.LINE, area=XL_CHART_TYPE.AREA, stacked=XL_CHART_TYPE.COLUMN_STACKED, doughnut=XL_CHART_TYPE.DOUGHNUT)
        if kind not in kinds: return self.bad(f"no chart kind {kind}")
        if any(len(s["values"]) != len(cats) for s in ser): return self.bad("chart values don't match the categories")
        if kind == "doughnut" and len(cats) > 5: self.bad("a doughnut with more than 5 parts can't be read. Use a bar chart")
        if len(ser) > 4: self.bad("more than 4 series is a tangle. Keep the ones that prove the title")
        data = CategoryChartData(number_format=d.get("format", "General")); data.categories = cats
        for s in ser: data.add_series(s["name"], s["values"])
        side = d.get("callout"); w = 7.9 if side else CW
        gf = self.s.shapes.add_chart(kinds[kind], Inches(M - .05), Inches(self.top - .05), Inches(w), Inches(6.5 - self.top), data); ch = gf.chart
        gf._element.nvGraphicFramePr.cNvPr.set("descr", f"{kind} chart: {style.plain(d['title'])}")
        ch.has_title = False; ch.font.size = Pt(14); ch.font.color.theme_color = ROLE["muted"]; ch.font.name = "+mn-lt"
        pl = ch.plots[0]; hi = d.get("highlight"); hi = cats.index(hi) if hi in cats else hi if isinstance(hi, int) else None
        ch.has_legend = len(ser) > 1 or kind == "doughnut"
        if ch.has_legend:
            ch.legend.position = XL_LEGEND_POSITION.RIGHT if kind == "doughnut" else XL_LEGEND_POSITION.TOP; ch.legend.include_in_layout = False; ch.legend.font.size = Pt(15 if kind == "doughnut" else 14); ch.legend.font.color.theme_color = ROLE["ink"]
        tone = ["accent", "accent2", "quiet", "muted", "ink"]
        def fill(o, c): o.format.fill.solid(); o.format.fill.fore_color.theme_color = ROLE[c]
        if kind == "doughnut":
            pl._element.find(qn("c:holeSize")).set("val", "66")
            for i in range(len(cats)):
                pt = pl.series[0].points[i]; fill(pt, tone[i]); pt.format.line.color.theme_color = ROLE["bg"]; pt.format.line.width = Pt(2.5)
            pl.has_data_labels = True; dl = pl.data_labels; dl.font.size = Pt(14); dl.font.bold = True; dl.show_value = True; dl.number_format = d.get("format", "General"); dl.number_format_is_linked = False
            for i in range(len(cats)):
                f = pl.series[0].points[i].data_label.font; f.size = Pt(14); f.bold = True
                f.color.theme_color = ROLE["bg" if style.contrast(self.t["bg"], self.t[tone[i]]) > 3 else "ink"]
        else:
            va, ca = ch.value_axis, ch.category_axis
            va.has_major_gridlines = False; va.visible = False; va.major_tick_mark = ca.major_tick_mark = XL_TICK_MARK.NONE
            if d.get("min") is not None: va.minimum_scale = d["min"]
            elif kind in ("column", "bar", "stacked", "area"): va.minimum_scale = min(0, *(v for s in ser for v in s["values"]))
            ca.format.line.color.theme_color = ROLE["quiet"]; ca.tick_labels.font.size = Pt(14); ca.tick_labels.font.color.theme_color = ROLE["ink"]; ca.tick_label_position = XL_TICK_LABEL_POSITION.LOW
            if kind == "bar": ca.reverse_order = True; ca.format.line.fill.background()
            if kind in ("column", "bar", "stacked"):
                pl.gap_width = 55; pl.overlap = 100 if kind == "stacked" else -8
                for i, s in enumerate(pl.series):
                    s.invert_if_negative = False; fill(s, "quiet" if hi is not None and len(ser) == 1 else tone[i])
                    if hi is not None and len(ser) == 1: fill(s.points[hi], "accent")
                pl.has_data_labels = len(cats) * len(ser) <= 16
                if pl.has_data_labels:
                    dl = pl.data_labels; dl.show_value = True; dl.number_format = d.get("format", "General"); dl.number_format_is_linked = False; dl.font.size = Pt(15); dl.font.bold = True; dl.font.color.theme_color = ROLE["ink"]
                    dl.position = XL_LABEL_POSITION.CENTER if kind == "stacked" else XL_LABEL_POSITION.OUTSIDE_END
                    if kind == "stacked":
                        for i, s in enumerate(pl.series):
                            f = s.data_labels; f.show_value = True; f.position = XL_LABEL_POSITION.CENTER; f.number_format = d.get("format", "General"); f.number_format_is_linked = False
                            f.font.size = Pt(14); f.font.bold = True; f.font.color.theme_color = ROLE["bg" if style.contrast(self.t["bg"], self.t[tone[i]]) > 3 else "ink"]
            else:
                for i, s in enumerate(pl.series):
                    if kind == "area": fill(s, tone[i]); continue
                    s.smooth = False; s.format.line.width = Pt(3.5 if i == 0 else 2.25); s.format.line.color.theme_color = ROLE[tone[i]]; s.marker.style = XL_MARKER_STYLE.NONE
                    for j in {len(cats) - 1} | ({0 if hi is None else hi} if i == 0 else set()):
                        p = s.points[j]; p.marker.style = XL_MARKER_STYLE.CIRCLE; p.marker.size = 10; p.marker.format.fill.solid(); p.marker.format.fill.fore_color.theme_color = ROLE[tone[i]]; p.marker.format.line.color.theme_color = ROLE["bg"]
                        l = p.data_label; l.position = XL_LABEL_POSITION.ABOVE; l.font.size = Pt(16); l.font.bold = True; l.font.color.theme_color = ROLE["ink" if tone[i] == "quiet" else tone[i]]
                        e = l._dLbl
                        for tag, v in (("showVal", "1"), ("showLegendKey", "0"), ("showCatName", "0"), ("showSerName", "0")): (e.find(qn(f"c:{tag}")) if e.find(qn(f"c:{tag}")) is not None else etree.SubElement(e, qn(f"c:{tag}"))).set("val", v)
        if side:
            x = M + w + .45; cw = W - M - x
            self.panel(x, self.top, cw, 6.5 - self.top)
            self.text(side["value"], x + .35, self.top + .5, cw - .7, 1.2, self._biggest([side["value"]], cw - .7, 66, 30), "accent", True, "head", anchor="b", leading=.9, what="the callout")
            self.text(side["text"], x + .35, self.top + 1.95, cw - .7, 2.0, 18, "ink", low=15, what="the callout text")
        self.source(d)

    def close(self, d):
        """The ask, and who does what by when."""
        self.new(d, dark=True, moment=True); it = d.get("items", [])
        if self.logo: self.mark(M, .7 if not it else 5.4, .62)
        if not it: self.motif(); return self.title(d["title"], M, 1.6, 7.2, 4.2, pt=54, low=36, anchor="m")
        self.title(d["title"], M, .9, 4.9, 4.6, pt=44, low=30, leading=1.0)
        self.text(d.get("contact"), M, 6.3, 4.9, .35, 15)
        if len(it) > 5: self.bad("close takes up to 5 next steps")
        x = 6.5; w = W - M - x; h = min(1.75, 5.8 / len(it))
        for i, a in enumerate(it):
            y = .95 + i * h
            if i: self.rule(x, y, w, "muted")
            self.text(a["head"], x, y + .2, w - 2.1, h - .35, 23, bold=True, font="head", low=15, what="a next step")
            self.text(a.get("when"), W - M - 1.9, y + .2, 1.9, .35, 16, self.glow, True, align="r", low=12, what="a date")
            self.text(a.get("who"), W - M - 1.9, y + .55, 1.9, .3, 13, align="r", low=11, what="a name")

    LAYOUTS = ("cover", "section", "statement", "numbers", "points", "cards", "compare", "steps", "quote", "image", "table", "chart", "close")

    def build(self):
        s = self.plan["slides"]; run = 0
        for i, d in enumerate(s):
            if d.get("layout") not in self.LAYOUTS: raise SystemExit(f"Slide {i + 1}: layout must be one of {', '.join(self.LAYOUTS)}")
            try: getattr(self, d["layout"])(d)
            except KeyError as e: self.bad(f"{d['layout']} needs {e}")
        self.n = 0
        for i in range(1, len(s)):
            if s[i]["layout"] == s[i - 1]["layout"]: self.problems.append(f"Slides {i} and {i + 1}: same layout twice in a row. Would another show it better?")
        body = [d for d in s if d["layout"] not in ("cover", "section", "close", "quote", "statement")]
        if len(body) > 3 and not any(d["layout"] in ("chart", "numbers", "table", "image", "steps", "compare") for d in body): self.bad("all words. Something here can be a chart, a number, a timeline or a comparison")
        for a, b, what in (("ink", "bg", "text"), ("muted", "bg", "quiet text"), ("on_dark", "dark", "text on dark slides")):
            if style.contrast(self.t[a], self.t[b]) < 4.5: self.bad(f"{what} is hard to read ({a} on {b})")
        if style.contrast(self.t["accent"], self.t["bg"]) < 3: self.bad("the accent is too pale for big numbers and icons on this background. Use a deeper shade")
        words = json.dumps(self.plan)
        if re.search(r"lorem|\bTBD\b|\bTODO\b|\[insert|xxx", words, re.I): self.bad("there's placeholder text left")

def render(path, out):
    """Pictures of every slide, plus one sheet of all of them."""
    from PIL import Image
    out.mkdir(parents=True, exist_ok=True)
    for f in out.glob("slide-*.png"): f.unlink()
    subprocess.run([shutil.which("soffice") or shutil.which("libreoffice") or "soffice", "-env:UserInstallation=file:///tmp/studio-office", "--headless", "--convert-to", "pdf", "--outdir", str(out), str(path)], check=True, capture_output=True, timeout=240)
    pdf = out / (path.stem + ".pdf"); subprocess.run(["pdftoppm", "-png", "-r", "100", str(pdf), str(out / "slide")], check=True)
    pics = sorted(out.glob("slide-*.png")); im = [Image.open(p).convert("RGB") for p in pics]
    c = 3; w = 640; h = round(w * im[0].height / im[0].width); g = 14
    sheet = Image.new("RGB", (c * w + (c + 1) * g, math.ceil(len(im) / c) * (h + g) + g), "#8a8d93")
    for i, p in enumerate(im): sheet.paste(p.resize((w, h), Image.LANCZOS), (g + i % c * (w + g), g + i // c * (h + g)))
    sheet.save(out / "sheet.png"); return pics

if __name__ == "__main__":
    if "--icons" in sys.argv: print(" ".join(style.ICONS)); sys.exit()
    plan, dest = json.loads(Path(sys.argv[1]).read_text()), Path(sys.argv[2])
    d = Deck(plan); d.build(); dest.parent.mkdir(parents=True, exist_ok=True); d.p.save(dest)
    prev = Path(sys.argv[3] if len(sys.argv) > 3 else "preview"); render(dest, prev)
    print(f"{len(plan['slides'])} slides in {dest}\nLook at {prev}/sheet.png, then each {prev}/slide-N.png")
    print("Fix these, then build again:\n- " + "\n- ".join(d.problems) if d.problems else "No problems found by the builder. Your eyes are the real check.")
