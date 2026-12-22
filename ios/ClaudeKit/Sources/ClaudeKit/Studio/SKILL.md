---
name: glasses-studio
description: Designs finished slide decks (PowerPoint), Word documents, and one-page designs such as flyers, posters, one-pagers, invitations, infographics and social images. Use it whenever you make something new that a person will look at, present, print or send. For editing a file someone gave you, use the pptx or docx skill instead.
---

# Glasses Studio

You decide what to say and how each idea is best shown. The builders handle type, color, spacing and alignment, and tell you when something doesn't fit. Don't write your own python-pptx or python-docx code for a new file: extend the plan instead.

Work in a scratch folder such as `/tmp/studio`, never in the outputs folder. Only finished files go in `/mnt/session/outputs/`. Below, `$STUDIO` is the folder this file is in.

## How to work

1. **Settle the brief.** Who is it for, what should they do or feel afterwards, and will it be presented or read? If the notes don't say, choose sensibly and mention it at the end.
2. **Write the story first.** For a deck, write only the titles, in order. Read alone, they should tell the whole story. Fix the story before you design anything.
3. **Pick how to show each idea** (see below), and write the plan.
4. **Build.** Fix everything the builder lists.
5. **Look.** Open `preview/sheet.png` with the read tool and judge the whole. Then open every slide or page image, one at a time.
6. **Fix and rebuild** until you'd be proud to put your name on it. The first build is never the last.

## Never make things up

Use only facts, numbers, names and quotes from the request, the notes, files you were given, or pages you read. If a slide needs a number nobody gave you, change the slide so it doesn't, and list what's missing in your final message. Don't put guesses, placeholder text or "TBD" in the file. Don't invent quotes or sources. A short deck that is true beats a long one that isn't.

## What good looks like

- **Titles make a point.** "Setup time fell by more than half", not "Setup metrics". No period at the end.
- **One idea a slide.** If the title needs "and", it's probably two slides.
- **Few words.** Presented slides: about 30 words, with the detail in the notes. Read-alone decks can carry more.
- **Notes are what the presenter says**, in their voice: two to four sentences, not a copy of the slide.
- **Rhythm.** Change layouts as you go. Follow a dense slide with a quiet one. Use `statement` or `quote` once or twice, for the moments that matter.
- **One thing stands out** on each slide. Highlight one bar, one card or one row, not three.
- **Length follows the content.** Most talks need 6 to 12 slides. Don't pad. Use `section` only in decks over 12 slides.
- **End with the ask:** who does what, by when.
- Plain words. No buzzwords, no exclamation marks, no emoji.

## Theme

Pick one to suit the subject, not at random:

| Theme | Feels like |
|---|---|
| `signal` | Confident and warm. Launches, updates, pitches |
| `forest` | Natural and settled. Community, health, food, places |
| `cobalt` | Clear and technical. Products, data, finance |
| `plum` | Rich and personal. Culture, events, people |
| `midnight` | Dark and cinematic. Keynotes on a big screen. Decks and pages only, not documents |

### Work or personal

If there's a `brand/` folder next to this file, the wearer has a work brand. `brand/brand.json` names the company.

- **For work** (they said so, or it's plainly about their job): use the theme `brand`. The builders add the logo.
  On a page, the logo is saved next to your HTML as `logo.png`. Give it clear space and never stretch, recolor or redraw it.
- **Personal:** pick another theme, and leave the company out of it completely.
- **Can't tell?** Ask with `ask_wearer`: "Is this for work or personal?", options Work and Personal. Ask once per file.
- **`brand/template.pptx`** is the company's own template. For a work deck, build from it with the pptx skill instead of
  `deck.py`, using its layouts, fonts and logo as they are. Everything here about the story, few words, notes and looking
  at every slide still applies. If it's a `.potx`, save the finished deck as a normal `.pptx`: in `[Content_Types].xml`,
  change `presentationml.template.main+xml` to `presentationml.presentation.main+xml`.

### Someone else's brand

Change the base: `{"base": "signal", "accent": "0055FF", "dark": "001A4D"}`. Keys: `bg ink muted surface quiet accent accent2 dark on_dark head body motif`. Motifs: `rings hills grid none`. A top-level `"logo": "file.png"` in a deck plan, or `logo: file.png` in a document's top block, places a logo. If the request names a company and you have web tools, look up its published brand colors on its own site and set them here. Never redraw, recolor or guess a logo. Fonts must be ones people have, such as Arial, Georgia, Calibri or Cambria.

## Slide decks

```bash
python3 "$STUDIO/deck.py" plan.json "/mnt/session/outputs/Fall launch.pptx"
```

```json
{"title": "Fall launch", "theme": "signal", "footer": "Fall launch plan", "slides": [
  {"layout": "cover", "title": "Ship the fall launch on October 14", "subtitle": "…", "meta": "Product review"},
  {"layout": "chart", "kind": "column", "title": "Setup time fell by more than half", "categories": ["June", "July"], "series": [{"name": "Minutes", "values": [4.6, 1.9]}], "highlight": "July", "source": "Beta analytics", "notes": "…"}
]}
```

Every slide takes `layout`, `title` and `notes`. In titles, `**words**` get the accent color. In other text they turn bold.

| To show | Layout | Fields |
|---|---|---|
| The opening | `cover` | `subtitle`, `meta`, `image`+`alt` |
| A new part | `section` | `number` |
| The one thing to remember | `statement` | `support`, `dark` |
| Size or results | `numbers` | `items` (1-4): `value`, `label`, `note`; `source` |
| A trend or comparison in data | `chart` | `kind` (`column bar line area stacked doughnut`), `categories`, `series`, `highlight`, `format` (Excel style: `0%`, `$#,##0`), `callout` (`value`, `text`), `source`, `min` |
| Exact values to look up | `table` | `columns`, `rows` (text), `highlight_row`, `source` |
| Before and after, or two options | `compare` | `left`, `right`: `head`, `items` |
| Order or time | `steps` | `items` (3-6): `when`, `head`, `text`; `now` (index of the current step) |
| Reasons or parts, in order | `points` | `items` (2-5): `lead`, `text`, `icon`; `aside` |
| Equal options or areas | `cards` | `items` (2-6): `head`, `text`, `icon`, `highlight` |
| Someone's real words | `quote` | `who`, `role` |
| A picture that says it | `image` | `image`, `alt`, `text`, `side` (`left right full fit`) |
| The ask | `close` | `items` (up to 5): `head`, `who`, `when`; `contact` |

Use a chart rather than a table when the shape matters more than the exact values. Use `bar` for long names, `line` for time, and `doughnut` only for up to five parts of a whole. `python3 "$STUDIO/deck.py" --icons` lists the icons. For a diagram the layouts can't show, draw it as a page (below) at size `wide`, save it as PNG, and use `image` with `"side": "fit"`. You can't take or generate photographs. Use pictures you were given, or ones from the web that are clearly free to use, and credit them when their license asks.

## Word documents

```bash
python3 "$STUDIO/doc.py" draft.md "/mnt/session/outputs/Lease proposal.docx"
```

Write Markdown. The top block sets the title and look:

```markdown
---
title: Why we should lease the lot next door
subtitle: The answer in one or two sentences.
meta: Prepared for the spring meeting
theme: forest
---
> **The decision:** what you need from the reader, in a shaded box.

## A heading that says something

Short paragraphs, **bold**, *italics*, [links](https://example.com), lists, tables and `![alt](picture.png "caption")`.

::: numbers
47 | volunteers, up from 17
53 | families waiting
:::

::: chart
{"kind": "bar", "categories": ["Maple", "Harbor"], "series": [{"name": "Families", "values": [19, 14]}], "highlight": 0, "format": "{:,.0f}", "caption": "Families waiting, by street"}
:::
```

`---` on its own line starts a new page. Chart kinds are `column`, `bar` and `line`, and `format` is Python style here. Lead with the answer. A reader who stops after the first half page should still know what matters. Write in paragraphs where there's reasoning, lists only for real lists. Leave no heading alone at the bottom of a page, and no last page with only a line or two.

Letters, résumés and forms want restraint: skip the numbers and charts, and keep to one or two pages.

## Flyers, posters, one-pagers, images

```bash
python3 "$STUDIO/page.py" page.html letter "/mnt/session/outputs/Planting day.pdf" forest
```

Sizes: `letter a4 poster wide square story`. End the name in `.pdf` to print or `.png` to post. The size and theme are already set, so write only a `<style>` and the body. Use the theme's variables: `var(--bg) var(--ink) var(--muted) var(--surface) var(--quiet) var(--accent) var(--on-accent) var(--accent2) var(--dark) var(--on-dark) var(--head) var(--body)`. Draw with CSS and inline SVG, and save any picture you use next to the page rather than linking to it.

Design it like a poster, not a web page:

- One dominant element takes a third of the page or more: a huge headline, a number, or a bold shape.
- Three type sizes with big jumps between them. On letter, the headline is 70px or more and body text is 17px or more.
- Margins of at least 56px on letter. Everything lines up on a shared edge.
- Large flat shapes and one accent color. No gradients, glows, drop shadows, thin borders around everything, or stripes along card edges.
- What, when, where and what to do next can be read in three seconds.
- Mark anything meant to run off the page with `data-bleed`.

## Before you finish

Look at the final images once more and check each of these:

- Nothing is cut off, overlapping, crowded, or oddly empty.
- Every number matches its source, and totals add up. Dates and names are right everywhere they appear.
- Titles, read in order, tell the story.
- The outputs folder holds only the finished file, with a plain name people would recognize.

When asked for a change, edit the plan and rebuild to the same file name. Change what was asked and leave the rest alone.
