#!/usr/bin/env bash
# Runs the Claude Code server on your Mac at login, so the glasses can reach the
# sessions you leave at the keyboard. Uses your existing `claude` sign-in.
#   CODE_ROOTS=~/code ./install.sh
set -euo pipefail
here="$(cd "$(dirname "$0")/../.." && pwd)"
label="com.claudeforglasses.code-server"
plist="$HOME/Library/LaunchAgents/$label.plist"
envfile="$HOME/.claude-code-server.env"
roots="${CODE_ROOTS:-$HOME/code}"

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

mkdir -p "$roots" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>WorkingDirectory</key><string>$here</string>
  <key>ProgramArguments</key><array>
    <string>/bin/bash</string><string>-lc</string>
    <string>set -a; . "$envfile"; set +a; exec "$node" --import tsx src/server.ts</string>
  </array>
  <key>EnvironmentVariables</key><dict>
    <key>PATH</key><string>$PATH</string>
    <key>HOST</key><string>127.0.0.1</string>
    <key>PORT</key><string>8787</string>
    <key>CODE_ROOTS</key><string>$roots</string>
  </dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$HOME/Library/Logs/claude-code-server.log</string>
  <key>StandardErrorPath</key><string>$HOME/Library/Logs/claude-code-server.log</string>
</dict></plist>
PLIST
launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$plist"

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

cat <<NEXT

Claude Code server is running on this Mac (port 8787, local only).
1. Share it privately with your phone (Tailscale on both):  tailscale serve --bg 8787
     (Not found? /Applications/Tailscale.app/Contents/MacOS/Tailscale serve --bg 8787)
2. Show the pairing code, then point your iPhone's camera at it:
     cd "$here" && npm run pair
3. For slides and docs in Cowork, let the Claude app talk to your glasses, then reopen it:
     cd "$here" && npm run cowork
4. For Code mode, start Claude Code with \`claude-glasses\` instead of \`claude\`. What you say to the
   glasses then lands in that terminal, and its questions reach you when you walk away.
NEXT
