#!/bin/sh
# Sends what a hook was told to the user's own computer, and gives Claude Code back what that answers. $1 is how many
# seconds that may take. Where it goes is in the file next to this one, which `npm run projects` writes into the plugin.
# Outside the cloud this does nothing.
# Claude Code takes it for an error when a hook is done before it has read everything, and a long answer from a tool takes a while.
trap 'cat > /dev/null' EXIT
id="$CLAUDE_CODE_REMOTE_SESSION_ID"
case "$id" in *[!A-Za-z0-9_]*) exit 0 ;; cse_*|session_*) ;; *) exit 0 ;; esac
to="$(dirname "$0")/address" most="${1:-4}"
[ -s "$to" ] || exit 0

# When the computer doesn't answer twice in a row, nobody waits for it again for a minute. What needs an answer is still
# sent: a request for a yes, and the end of a turn. When the thread's network settings don't allow the address, nothing
# is sent for an hour.
folder="${TMPDIR:-/tmp}/claude-glasses"
missed="$folder/$id.missed" off="$folder/$id.off" shut="$folder/$id.shut"
[ -z "$(find "$shut" -mmin -60 2>/dev/null)" ] || exit 0
[ "$most" -gt 4 ] || [ -z "$(find "$off" -mmin -1 2>/dev/null)" ] || exit 0

# The address holds a key, so it's read from the file and isn't on the command line.
answer="$(curl -sS -K "$to" --connect-timeout 4 --max-time "$most" -H 'content-type: application/json' -H "x-glasses-cloud: $id" --data-binary @- -w '\n%{http_code} %{http_connect}' 2>/dev/null)"
code="$(printf '%s\n' "$answer" | tail -n 1)"
case "$code" in
  200\ *) rm -f "$missed" "$off"; printf '%s\n' "$answer" | sed '$d' | sed 's/^ *//' ;;
  *\ 403|*\ 407) mkdir -p "$folder" && : > "$shut" ;;
  000\ *)
    mkdir -p "$folder"
    if [ -n "$(find "$missed" -mmin -5 2>/dev/null)" ]; then : > "$off"; else : > "$missed"; fi ;;
esac
exit 0
