#!/usr/bin/env bash
# Runs as root on first boot (and every boot; each step is idempotent).
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

if ! command -v node >/dev/null; then
  apt-get update -y
  apt-get install -y ca-certificates curl git
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi
command -v tailscale >/dev/null || curl -fsSL https://tailscale.com/install.sh | sh
command -v claude >/dev/null || npm install -g @anthropic-ai/claude-code

id claude >/dev/null 2>&1 || useradd -m -s /bin/bash claude
if [ ! -d /home/claude/claude-for-glasses ]; then
  sudo -u claude git clone https://github.com/ckaragitz/claude-for-glasses.git /home/claude/claude-for-glasses
fi
sudo -u claude bash -c 'cd ~/claude-for-glasses/code-server && npm install --omit=dev --no-audit --no-fund && mkdir -p ~/code'

# Secrets live here, readable only by the service user. The pairing token is made here, once.
touch /etc/claude-code-server.env
chmod 600 /etc/claude-code-server.env
grep -q '^CODE_SERVER_TOKEN=' /etc/claude-code-server.env || printf 'CODE_SERVER_TOKEN=%s\n' "$(openssl rand -hex 24)" >> /etc/claude-code-server.env
chown claude:claude /etc/claude-code-server.env
chmod 600 /etc/claude-code-server.env

cat > /etc/systemd/system/claude-code-server.service <<'UNIT'
[Unit]
Description=Claude Code server for Claude for Glasses
After=network-online.target
Wants=network-online.target

[Service]
User=claude
WorkingDirectory=/home/claude/claude-for-glasses/code-server
EnvironmentFile=/etc/claude-code-server.env
Environment=HOST=127.0.0.1 PORT=8787 CODE_ROOTS=/home/claude/code REPOS_DIR=/home/claude/code
ExecStart=/usr/bin/node --import tsx src/server.ts
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable claude-code-server
systemctl restart claude-code-server || true
