#!/usr/bin/env python3
"""Draws docs/media/architecture.svg. Edit the text here and run it when the design changes."""
from pathlib import Path

W, H = 1240, 990
ORANGE, SKY, GREEN, ICE, INK = "#D97757", "#6A9BCC", "#A6C686", "#BFD4E8", "#F2EDE6"
out = []
def add(s): out.append(s)
def text(x, y, s, size=15, color=INK, weight=400, anchor="start", mono=False, op=1):
    fam = "ui-monospace,SFMono-Regular,Menlo,monospace" if mono else "-apple-system,Segoe UI,Helvetica,Arial,sans-serif"
    s = s.replace("&", "&amp;").replace("<", "&lt;")
    add(f'<text x="{x}" y="{y}" font-family="{fam}" font-size="{size}" font-weight="{weight}" fill="{color}" text-anchor="{anchor}" opacity="{op}">{s}</text>')
def box(x, y, w, h, color, title, sub="", dash=False):
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="22" fill="#1B1714" stroke="{color}" stroke-width="2"{" stroke-dasharray=\"7 6\"" if dash else ""}/>')
    text(x + 24, y + 36, title, 20, color, 700)
    if sub: text(x + 24, y + 59, sub, 13.5, op=.65)
def card(x, y, w, title, *lines, color=INK):
    h = 34 + 20 * len(lines)
    add(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="12" fill="#26201C"/>')
    text(x + 14, y + 23, title, 14.5, color, 650)
    for i, l in enumerate(lines): text(x + 14, y + 43 + 20 * i, l, 13, op=.72)
def link(d, color, both=True):
    m = {ORANGE: "o", SKY: "s", GREEN: "g", ICE: "i"}[color]
    add(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="2.5" marker-end="url(#{m})"{f" marker-start=\"url(#{m})\"" if both else ""}/>')

add(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" role="img" aria-label="Architecture: the glasses talk to the iPhone over Bluetooth. The iPhone calls Anthropic directly, and optionally your own computer over a private network, Google Drive and ElevenLabs.">')
add("<defs>" + "".join(f'<marker id="{i}" viewBox="0 0 10 10" refX="8" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="{c}"/></marker>' for i, c in (("o", ORANGE), ("s", SKY), ("g", GREEN), ("i", ICE))) + "</defs>")
add(f'<rect width="{W}" height="{H}" rx="28" fill="#110E0C"/>')

# Glasses
box(30, 220, 230, 400, ICE, "Glasses", "Meta Ray-Ban Display")
card(48, 298, 194, "Display", "draws what the app sends")
card(48, 366, 194, "Microphone", "speech turned into text")
card(48, 434, 194, "Buttons and band", "action, capture, pinch")
card(48, 502, 194, "Camera", "one photo, when asked")
text(145, 598, "No app of ours runs here", 12.5, anchor="middle", op=.6)

# iPhone
box(410, 40, 330, 820, ORANGE, "iPhone app", "Swift. Everything meets here.")
card(430, 118, 290, "Voice router", "“Claude, …” becomes an action, right here.", "The rest is dropped, unless Assistant is on.", color=ORANGE)
card(430, 206, 290, "Chat", "answers, search, Look, your calendar", color=ORANGE)
card(430, 274, 290, "Assistant", "live board, nudges, finished notes", color=ICE)
card(430, 342, 290, "Agents", "built-in, and the ones you connect", color=SKY)
card(430, 410, 290, "Code", "several places to run, one active", color=GREEN)
card(430, 478, 290, "Alerts and reminders", "glasses cards and iPhone notifications,", "with Allow, Deny and Reply")
card(430, 566, 290, "Screens", "one design for the display and its mirror")
card(430, 634, 290, "Keychain (this phone only)", "Claude key, and tokens you add")
card(430, 702, 290, "Encrypted file (this phone only)", "notes, memory, reminders, open jobs")
text(575, 800, "No server of ours. No analytics.", 13, anchor="middle", op=.65)
text(575, 822, "Demo mode runs all of this offline.", 13, anchor="middle", op=.65)

# Anthropic
box(890, 40, 320, 330, ORANGE, "Anthropic", "your account, your API key")
card(910, 118, 280, "Messages API", "POST /v1/messages, streamed", "Chat and Assistant", color=ORANGE)
card(910, 206, 280, "Managed Agents", "/v1/agents, /v1/sessions, live events", "decks, docs and flyers, reviewed", color=SKY)
card(910, 294, 280, "Vaults and git proxy", "GitHub access the sandbox never sees")

# Computer
box(890, 440, 320, 380, GREEN, "Your Mac or cloud VM", "optional, on your own Claude plan", dash=True)
card(910, 512, 280, "code-server", "small API, listens on localhost only", "chat, Look, Assistant, plans, email", color=GREEN)
card(910, 600, 280, "Your open terminal", "claude-glasses, through channels", color=GREEN)
card(910, 668, 280, "Claude Agent SDK", "new coding sessions")
card(910, 736, 280, "Claude app", "slides and docs in Cowork")

# Outside services
box(890, 858, 320, 70, SKY, "GitHub")
text(914, 915, "code and pull requests", 13, op=.65)
box(410, 890, 168, 70, ICE, "Google Drive", dash=True)
text(434, 947, "optional, your files", 13, op=.65)
box(588, 890, 152, 70, ICE, "ElevenLabs", dash=True)
text(612, 947, "optional, voice", 13, op=.65)

# Links
link("M264 420H402", ICE); text(333, 404, "Bluetooth", 14, ICE, 650, "middle"); text(333, 444, "Meta’s toolkit", 12.5, anchor="middle", op=.65)
link("M744 165H882", ORANGE); text(813, 149, "HTTPS", 14, ORANGE, 650, "middle"); text(813, 189, "chat, assistant", 12.5, anchor="middle", op=.65)
link("M744 265H882", SKY); text(813, 249, "HTTPS", 14, SKY, 650, "middle"); text(813, 289, "agents, code", 12.5, anchor="middle", op=.65)
link("M744 560H882", GREEN); text(813, 544, "Tailscale", 14, GREEN, 650, "middle"); text(813, 584, "private network", 12.5, anchor="middle", op=.65); text(813, 602, "+ pairing token", 12.5, anchor="middle", op=.65)
link("M1050 436V378", GREEN); text(1066, 412, "your Claude sign-in", 12.5, op=.65)
link("M1050 824V850", GREEN, False)
link("M494 864V882", ICE, False)
link("M664 864V882", ICE, False)
link("M1214 250C1236 250 1236 270 1232 300V858C1232 890 1226 894 1216 894", SKY, False)
add("</svg>")
Path(__file__).with_name("architecture.svg").write_text("\n".join(out) + "\n")
