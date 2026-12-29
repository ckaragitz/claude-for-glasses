#!/usr/bin/env bash
# Runs the Claude Code server on your Mac at login, so the glasses can reach the
# sessions you leave at the keyboard. Uses your existing `claude` sign-in.
#   CODE_ROOTS=~/code ./install.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/../.." && pwd)"
label="com.claudeforglasses.code-server"
plist="$HOME/Library/LaunchAgents/$label.plist"
envfile="$HOME/.claude-code-server.env"

# Your folders: what you say now, what you said last time, or ~/code.
said="${CODE_ROOTS:-$(/usr/libexec/PlistBuddy -c 'Print :EnvironmentVariables:CODE_ROOTS' "$plist" 2>/dev/null || true)}"
roots=""
IFS=',' read -r -a list <<< "${said:-$HOME/code}"
for r in "${list[@]}"; do
  r="${r#"${r%%[![:space:]]*}"}"; r="${r%"${r##*[![:space:]]}"}"
  case "$r" in "~"|"~/"*) r="$HOME${r#\~}" ;; esac
  [ -z "$r" ] || { mkdir -p "$r"; roots="${roots:+$roots,}$r"; }
done
xml() { printf '%s' "$1" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }

node="$(command -v node || true)"
if [ -z "$node" ]; then
  echo "This needs Node.js 22 or newer. Get it from https://nodejs.org, then run this again." >&2
  exit 1
fi
if [ "$("$node" -p 'process.versions.node.split(".")[0]')" -lt 22 ]; then
  echo "This needs Node.js 22 or newer, and you have $("$node" -v). Get it from https://nodejs.org, then run this again." >&2
  exit 1
fi
command -v claude >/dev/null || echo "Claude Code isn't installed. That's fine for Cowork. Code mode on this Mac needs it: https://claude.com/claude-code"
(cd "$here" && npm install --omit=dev --no-audit --no-fund)

if [ ! -f "$envfile" ]; then
  umask 077
  printf 'CODE_SERVER_TOKEN=%s\n' "$(openssl rand -hex 24)" > "$envfile"
fi

mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>WorkingDirectory</key><string>$(xml "$here")</string>
  <key>ProgramArguments</key><array>
    <string>/bin/bash</string><string>-lc</string>
    <string>$(xml "set -a; . \"$envfile\"; set +a; exec \"$node\" --import tsx src/server.ts")</string>
  </array>
  <key>EnvironmentVariables</key><dict>
    <key>PATH</key><string>$(xml "$PATH")</string>
    <key>HOST</key><string>127.0.0.1</string>
    <key>PORT</key><string>8787</string>
    <key>CODE_ROOTS</key><string>$(xml "$roots")</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$(xml "$HOME/Library/Logs/claude-code-server.log")</string>
  <key>StandardErrorPath</key><string>$(xml "$HOME/Library/Logs/claude-code-server.log")</string>
</dict></plist>
PLIST
launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
# The old one can take a moment to go, and the new one can't start until it has.
for try in 1 2 3 4 5 6; do
  launchctl bootstrap "gui/$(id -u)" "$plist" 2>/dev/null && break
  if [ "$try" = 6 ]; then
    echo "macOS wouldn't start the server. Log out of your Mac and back in, then run this again." >&2
    exit 1
  fi
  sleep 1
done

# `claude-glasses`: Claude Code in your terminal, linked to your glasses.
bin="$HOME/.local/bin"
mkdir -p "$bin"
cat > "$bin/claude-glasses" <<LAUNCH
#!/bin/sh
exec "$here/node_modules/.bin/tsx" "$here/src/launch.ts" "\$@"
LAUNCH
chmod +x "$bin/claude-glasses"
case ":$PATH:" in *":$bin:"*) ;; *) echo "Add $bin to your PATH to use claude-glasses." ;; esac

for _ in $(seq 15); do
  curl -fsS --max-time 2 http://127.0.0.1:8787/v1/health >/dev/null 2>&1 && up=1 && break
  sleep 1
done
if [ -z "${up:-}" ]; then
  echo "The server didn't start. The reason is at the end of ~/Library/Logs/claude-code-server.log" >&2
  exit 1
fi

share=$("$here/node_modules/.bin/tsx" "$here/src/share.ts" 2>/dev/null) || share="tailscale serve --bg 8787"
if [ -n "$share" ]; then
  first="1. Share it privately with your phone (Tailscale on both):  $share
     (Not found? /Applications/Tailscale.app/Contents/MacOS/T${share#t})"
else
  first="1. It's already shared privately with your phone, so there's nothing to do here."
fi

cat <<NEXT

Claude Code server is running on this Mac (port 8787, local only).
$first
2. Show the pairing code, then point your iPhone's camera at it:
     cd "$here" && npm run pair
3. For slides and docs in Cowork, let the Claude app talk to your glasses, then reopen it:
     cd "$here" && npm run cowork
4. For Code mode, start Claude Code with \`claude-glasses\` instead of \`claude\`. What you say to the
   glasses then lands in that terminal, and its questions reach you when you walk away.
   Run lots of sessions? This links every new one:
     echo 'alias claude=claude-glasses' >> ~/.zshrc
5. Use Projects in the Claude app? In a project's folder, leave this running, then choose
   Work locally in the Project. Its threads show up on your glasses:
     claude-glasses projects
NEXT
