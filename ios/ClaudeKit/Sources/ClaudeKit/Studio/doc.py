#!/usr/bin/env python3
"""Builds a Word document from Markdown: python3 doc.py draft.md "/mnt/session/outputs/Name.docx"

Real Word styles, lists, tables and page numbers, so it edits like a document someone made by hand.
"""
import json, re, sys
from pathlib import Path
from docx import Document
from docx.enum.table import WD_TABLE_ALIGNMENT, WD_CELL_VERTICAL_ALIGNMENT as VA
from docx.enum.text import WD_ALIGN_PARAGRAPH as AL
from docx.opc.constants import RELATIONSHIP_TYPE as RT
from docx.oxml import OxmlElement as El
from docx.oxml.ns import qn
from docx.shared import Inches, Pt, RGBColor
import style

WIDE = 6.5

def el(parent, tag, **attrs):
    e = El(tag); [e.set(qn("w:" + k), str(v)) for k, v in attrs.items()]; parent.append(e); return e

class Doc:
    def __init__(self, meta):
        self.t = style.theme(json.loads(meta["theme"]) if meta.get("theme", "").startswith("{") else meta.get("theme"))
        if style.contrast(self.t["bg"], "FFFFFF") > 1.2: raise SystemExit("Documents are read on white. Pick a light theme.")
        self.d, self.problems = Document(), []
        s = self.d.sections[0]; s.page_width, s.page_height = Inches(8.5), Inches(11)
        s.left_margin = s.right_margin = Inches(1); s.top_margin = Inches(.95); s.bottom_margin = Inches(.9)
        self.style("Normal", "body", 10.5, "ink", after=8, line=1.32)
        self.style("Title", "head", 32, "ink", bold=True, after=8, line=1.0)
        self.style("Subtitle", "body", 14, "muted", after=6, line=1.25)
        self.style("Heading 1", "head", 18, "ink", bold=True, before=24, after=6, line=1.1)
        self.style("Heading 2", "head", 13, "accent", bold=True, before=16, after=4, line=1.15)
        self.style("Heading 3", "head", 11, "ink", bold=True, before=12, after=2, line=1.2)
        self.style("Caption", "body", 9, "muted", before=4, after=14)
        for n in ("List Bullet", "List Number", "List Bullet 2"): self.style(n, "body", 10.5, "ink", after=4, line=1.3)
        pb = self.d.styles["Title"].element.pPr.find(qn("w:pBdr"))
        if pb is not None: pb.getparent().remove(pb)
        cp = self.d.core_properties; cp.title = meta.get("title", ""); cp.author = meta.get("author", "")
        if logo := style.logo(meta, meta.get("theme")):
            p = self.d.add_paragraph(); p.paragraph_format.space_after = Pt(16)
            p.add_run().add_picture(logo, height=Inches(.5))._inline.docPr.set("descr", "Company logo")
        self.d.add_paragraph(meta.get("title", "Untitled"), "Title")
        if meta.get("subtitle"): self.d.add_paragraph(meta["subtitle"], "Subtitle")
        if meta.get("meta"): self.run(self.d.add_paragraph(), meta["meta"], size=9.5, color="muted")
        z = self.d.settings.element.find(qn("w:zoom"))
        if z is not None: z.set(qn("w:percent"), "100")
        p = s.footer.paragraphs[0]; p.style = self.d.styles["Normal"]; el(el(p._p.get_or_add_pPr(), "w:tabs"), "w:tab", val="right", pos=int(WIDE * 1440))
        self.run(p, meta.get("footer", meta.get("title", "")) + "\t", size=8.5, color="muted")
        for tag, kind in (("w:fldChar", "begin"), ("w:instrText", None), ("w:fldChar", "end")):
            r = self.run(p, "", size=8.5, color="muted")
            if kind: el(r._r, tag, fldCharType=kind)
            else: el(r._r, tag).text = "PAGE"

    def rgb(self, c): return RGBColor.from_string(self.t.get(c, c))

    def style(self, name, font, size, color, bold=False, before=0, after=0, line=1.3):
        s = self.d.styles[name]; f = s.font; f.size = Pt(size); f.bold = bold; f.italic = False; f.color.rgb = self.rgb(color); f.name = self.t[font]
        rf = s.element.get_or_add_rPr().get_or_add_rFonts()
        for a in list(rf.attrib):
            if "heme" in a: del rf.attrib[a]
        for a in ("ascii", "hAnsi", "cs", "eastAsia"): rf.set(qn("w:" + a), self.t[font])
        for sp in s.element.rPr.findall(qn("w:spacing")): s.element.rPr.remove(sp)
        p = s.paragraph_format; p.space_before, p.space_after, p.line_spacing = Pt(before), Pt(after), line

    def run(self, p, text, size=None, color=None, bold=None, italic=None, font=None):
        r = p.add_run(text)
        if size: r.font.size = Pt(size)
        if color: r.font.color.rgb = self.rgb(color)
        if font: r.font.name = font
        r.bold, r.italic = bold, italic; return r

    def inline(self, p, text, **kw):
        """**bold**, *italic*, `code` and [links](https://…)."""
        for m in re.finditer(r"\*\*(.+?)\*\*|(?<![\w*])\*([^*\s][^*]*?)\*(?!\w)|`(.+?)`|\[(.+?)\]\((https?://[^)\s]+)\)|(.+?(?=\*|`|\[|$)|.)", text, re.S):
            b, i, c, label, url, t = m.groups()
            if b: self.run(p, b, **{**kw, "bold": True})
            elif i: self.run(p, i, **{**kw, "italic": True})
            elif c: self.run(p, c, **{**kw, "font": "Courier New"})
            elif url:
                h = El("w:hyperlink"); h.set(qn("r:id"), p.part.relate_to(url, RT.HYPERLINK, is_external=True))
                r = self.run(p, label, **{**kw, "color": "accent"}); r.font.underline = True; h.append(r._r); p._p.append(h)
            else: self.run(p, t, **kw)
        return p

    def shade(self, cell, color):
        el(cell._tc.get_or_add_tcPr(), "w:shd", val="clear", color="auto", fill=self.t[color])

    def grid(self, rows, cols, widths, pad=(90, 120)):
        t = self.d.add_table(rows, cols); t.alignment = WD_TABLE_ALIGNMENT.LEFT; t.autofit = False
        pr = t._tbl.tblPr; m = el(pr, "w:tblCellMar"); look = pr.find(qn("w:tblLook"))
        if look is not None: look.addprevious(m)
        # Word hangs a table's padding into the margin. Pull it back in line with the text.
        ind = el(pr, "w:tblInd", w=0, type="dxa"); lay = pr.find(qn("w:tblLayout")); (lay if lay is not None else m).addprevious(ind)
        for side, v in (("top", pad[0]), ("start", pad[1]), ("bottom", pad[0]), ("end", pad[1])): el(m, f"w:{side}", w=v, type="dxa")
        for c, w in enumerate(widths):
            t.columns[c].width = Inches(w)
            for row in t.rows: row.cells[c].width = Inches(w)
        return t

    def gap(self, pt=6):
        p = self.d.add_paragraph(); p.paragraph_format.space_after = Pt(0); p.paragraph_format.line_spacing = Pt(pt)

    def callout(self, text):
        c = self.grid(1, 1, [WIDE], pad=(170, 220)).cell(0, 0); self.shade(c, "surface")
        for i, para in enumerate(text.split("\n\n")):
            p = c.paragraphs[0] if i == 0 else c.add_paragraph()
            p.paragraph_format.space_after = Pt(0 if i == len(text.split("\n\n")) - 1 else 6); self.inline(p, para.replace("\n", " "), size=11.5)
        self.gap(12)

    def numbers(self, body):
        it = [[x.strip() for x in l.split("|")] for l in body.strip().split("\n")]
        if not 2 <= len(it) <= 4 or any(len(x) != 2 for x in it): return self.problems.append("numbers takes 2 to 4 lines of: value | label")
        w = WIDE / len(it); t = self.grid(1, len(it), [w] * len(it), pad=(60, 0))
        size = 30
        while size > 16 and max(style.width(v, self.t["head"], True, size) for v, _ in it) > w - .2: size -= 1
        for c, (v, l) in enumerate(it):
            cell = t.cell(0, c); p = cell.paragraphs[0]; p.paragraph_format.space_after = Pt(2); p.paragraph_format.line_spacing = 1.0
            self.run(p, v, size=size, color="accent" if c == 0 else "ink", bold=True, font=self.t["head"])
            q = cell.add_paragraph(); q.paragraph_format.space_after = Pt(0); q.paragraph_format.right_indent = Inches(.2); self.inline(q, l, size=9.5, color="muted")
        self.gap(14)

    def hold(self):
        """Keeps the sentence that introduces something on the same page as it."""
        ps = self.d.element.body.findall(qn("w:p"))
        if ps and self.d.paragraphs[-1].text.strip() and self.d.paragraphs[-1]._p.getnext() is self.d.element.body.sectPr: self.d.paragraphs[-1].paragraph_format.keep_with_next = True

    def table(self, rows):
        n = len(rows[0])
        if any(len(r) != n for r in rows): return self.problems.append(f"table rows don't match the header: {rows[0]}")
        if n > 6: self.problems.append("a table with more than 6 columns is cramped on a page")
        self.hold(); need = [min(3.2, max(style.width(style.plain(r[c]), self.t["body"], True, 9.5) for r in rows) + .3) for c in range(n)]
        k = WIDE / sum(need); wid = [x * k for x in need]
        num = [c > 0 and all(re.match(r"^[\s$€£+\-−–<>~]*[\d.,]+", r[c]) or r[c] in ("", "-", "–") for r in rows[1:]) for c in range(n)]
        t = self.grid(len(rows), n, wid, pad=(80, 90))
        for r, row in enumerate(rows):
            pr = t.rows[r]._tr.get_or_add_trPr(); el(pr, "w:cantSplit")
            if r == 0: el(pr, "w:tblHeader")
            for c, v in enumerate(row):
                cell = t.cell(r, c); cell.vertical_alignment = VA.CENTER; p = cell.paragraphs[0]; p.paragraph_format.space_after = Pt(0); p.paragraph_format.line_spacing = 1.15
                if num[c]: p.alignment = AL.RIGHT
                if r < len(rows) - 1: p.paragraph_format.keep_with_next = True
                self.inline(p, v, size=9 if r == 0 else 9.5, color="muted" if r == 0 else None, bold=True if r == 0 or c == 0 else None)
                pr = cell._tc.get_or_add_tcPr(); b = el(pr, "w:tcBorders"); va = pr.find(qn("w:vAlign")); va.addprevious(b); el(b, "w:bottom", val="single", sz=10 if r == 0 else 4, color=self.t["ink" if r == 0 else "quiet"])
        self.gap(14)

    def chart(self, body):
        """The same fields as a deck chart: kind, categories, series, highlight, format ($, %)."""
        import matplotlib; matplotlib.use("Agg")
        import matplotlib.font_manager, matplotlib.pyplot as plt
        d = json.loads(body); T = {k: "#" + v for k, v in self.t.items() if re.fullmatch(r"[0-9A-F]{6}", v)}
        have = {f.name for f in matplotlib.font_manager.fontManager.ttflist}
        plt.rcParams["font.family"] = next(f for f in ("Arial", "Liberation Sans", "Helvetica", "DejaVu Sans") if f in have)
        kind, cats, ser = d.get("kind", "column"), d["categories"], d["series"]; hi = d.get("highlight"); hi = cats.index(hi) if hi in cats else hi
        f, ax = plt.subplots(figsize=(WIDE, .5 + .42 * len(cats) if kind == "bar" else 2.7), dpi=220); tone = [T["accent"], T["accent2"], T["quiet"], T["muted"]]
        fmt = lambda v: d.get("format", "{:,g}").format(v)
        if any(len(s["values"]) != len(cats) for s in ser): return self.problems.append("chart values don't match the categories")
        for i, s in enumerate(ser):
            v = s["values"]
            if kind == "line":
                ax.plot(cats, v, color=tone[i], lw=2.4, label=s["name"], solid_capstyle="round"); ax.scatter([len(v) - 1], v[-1:], color=tone[i], s=34, zorder=3)
                ax.annotate(fmt(v[-1]), (len(v) - 1, v[-1]), xytext=(8, 0), textcoords="offset points", va="center", weight="bold", color=tone[i], fontsize=10)
            else:
                col = [T["accent"] if j == hi else T["quiet"] for j in range(len(v))] if hi is not None and len(ser) == 1 else tone[i]
                w = .66 / len(ser); pos = [j + (i - (len(ser) - 1) / 2) * w for j in range(len(v))]
                b = ax.barh(pos, v, w * .94, color=col, label=s["name"]) if kind == "bar" else ax.bar(pos, v, w * .94, color=col, label=s["name"])
                ax.bar_label(b, [fmt(x) for x in v], padding=4, fontsize=9.5, weight="bold", color=T["ink"])
        if kind == "bar": ax.set_yticks(range(len(cats)), cats); ax.invert_yaxis(); ax.xaxis.set_visible(False)
        else: ax.set_xticks(range(len(cats)), cats); ax.yaxis.set_visible(False)
        if kind == "line": ax.set_ylim(min(0, *(x for s in ser for x in s["values"])), None)
        for s in ax.spines.values(): s.set_visible(False)
        if kind != "bar": ax.spines["bottom"].set_visible(True); ax.spines["bottom"].set_color(T["quiet"])
        ax.tick_params(length=0, colors=T["ink"], labelsize=9.5)
        if len(ser) > 1: ax.legend(frameon=False, loc="upper left", bbox_to_anchor=(0, 1.16), ncols=len(ser), fontsize=9.5)
        out = Path(f"/tmp/studio-chart-{len(self.d.inline_shapes)}.png"); f.savefig(out, bbox_inches="tight", pad_inches=.04); plt.close(f)
        self.picture(out, d.get("alt") or d.get("caption") or "Chart", d.get("caption"))

    def picture(self, path, alt, caption=None):
        if not Path(path).exists(): return self.problems.append(f"no picture at {path}")
        self.hold(); p = self.d.add_paragraph(); p.paragraph_format.space_after = Pt(4); s = p.add_run().add_picture(str(path), width=Inches(WIDE))
        if s.height > Inches(5.5): s.width, s.height = int(s.width * Inches(5.5) / s.height), Inches(5.5)
        s._inline.docPr.set("descr", alt)
        if caption: p.paragraph_format.keep_with_next = True; self.inline(self.d.add_paragraph(style="Caption"), caption)

    def restart(self):
        """Each numbered list starts at 1."""
        num = self.d.part.numbering_part.element; sid = self.d.styles["List Number"].element.pPr.numPr.numId.val
        n = num.add_num(num.num_having_numId(sid).abstractNumId.val); n.add_lvlOverride(0).add_startOverride(1); return n.numId

    def build(self, text):
        lines = text.split("\n"); i = 0; num = None
        def start(l): return re.match(r"#{1,3} |[-*] |\s+[-*] |\d+\. |\||> ?|:::|!\[|---\s*$", l)
        while i < len(lines):
            l = lines[i]
            if not re.match(r"\d+\. ", l) and l.strip(): num = None
            if not l.strip(): i += 1; continue
            if m := re.match(r"(#{1,3}) (.+)", l): self.inline(self.d.add_paragraph(style=f"Heading {len(m[1])}"), m[2])
            elif re.match(r"---\s*$", l): self.d.add_page_break()
            elif m := re.match(r":::\s*(\w+)", l):
                body = []; i += 1
                while i < len(lines) and lines[i].strip() != ":::": body.append(lines[i]); i += 1
                fn = dict(numbers=self.numbers, chart=self.chart).get(m[1])
                fn("\n".join(body)) if fn else self.problems.append(f"no block called {m[1]}")
            elif l.startswith(">"):
                body = []
                while i < len(lines) and lines[i].startswith(">"): body.append(lines[i][1:].strip()); i += 1
                self.callout("\n".join(body)); continue
            elif l.startswith("|"):
                rows = []
                while i < len(lines) and lines[i].startswith("|"):
                    if not re.match(r"^[|\s:-]+$", lines[i]): rows.append([c.strip() for c in lines[i].strip().strip("|").split("|")])
                    i += 1
                self.table(rows); continue
            elif m := re.match(r'!\[(.*?)\]\((\S+?)(?: "(.+)")?\)', l): self.picture(m[2], m[1], m[3])
            elif m := re.match(r"(\s*)[-*] (.+)", l): self.inline(self.d.add_paragraph(style="List Bullet 2" if m[1] else "List Bullet"), m[2])
            elif m := re.match(r"\d+\. (.+)", l):
                p = self.d.add_paragraph(style="List Number"); num = num or self.restart()
                np = p._p.get_or_add_pPr().get_or_add_numPr(); np.get_or_add_ilvl().val = 0; np.get_or_add_numId().val = num; self.inline(p, m[1])
            else:
                body = [l]
                while i + 1 < len(lines) and lines[i + 1].strip() and not start(lines[i + 1]): i += 1; body.append(lines[i])
                p = self.inline(self.d.add_paragraph(), " ".join(body))
                if sum(map(len, body)) > 750: self.problems.append(f"a very long paragraph: “{body[0][:50]}…”")
            i += 1
        if re.search(r"lorem|\bTBD\b|\bTODO\b|\[insert", text, re.I): self.problems.append("there's placeholder text left")

if __name__ == "__main__":
    text, dest = Path(sys.argv[1]).read_text(), Path(sys.argv[2]); meta = {}
    if m := re.match(r"---\n(.*?)\n---\n", text, re.S):
        meta = {k.strip(): v.strip() for k, v in (l.split(":", 1) for l in m[1].split("\n") if ":" in l)}; text = text[m.end():]
    d = Doc(meta); d.build(text); dest.parent.mkdir(parents=True, exist_ok=True)
    # Pictures line up with the text in every app, not just Word.
    for p in d.d.inline_shapes:
        for side in "TBLR": p._inline.set("dist" + side, "0")
    d.d.save(dest)
    from deck import render
    prev = Path(sys.argv[3] if len(sys.argv) > 3 else "preview"); pics = render(dest, prev)
    print(f"{len(pics)} pages in {dest}\nLook at {prev}/sheet.png, then each {prev}/slide-N.png")
    print("Fix these, then build again:\n- " + "\n- ".join(d.problems) if d.problems else "No problems found by the builder. Your eyes are the real check.")
