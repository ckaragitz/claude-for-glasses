#!/bin/sh
# Sends what a hook was told to the user's own computer, and gives Claude Code back what that answers. $1 is how many
# seconds that may take. Where it goes is in the file next to this one, which `npm run projects` writes into the plugin.
# Outside the cloud this does nothing.
id="$CLAUDE_CODE_REMOTE_SESSION_ID"
case "$id" in *[!A-Za-z0-9_]*) exit 0 ;; cse_*|session_*) ;; *) exit 0 ;; esac
to="$(dirname "$0")/address"
[ -s "$to" ] || exit 0

# When it doesn't get through, nobody waits for it again for a while: a minute when the computer doesn't answer, and an
# hour when the thread's network settings don't allow the address.
folder="${TMPDIR:-/tmp}/claude-glasses"
off="$folder/$id.off" shut="$folder/$id.shut"
[ -z "$(find "$off" -mmin -1 2>/dev/null)$(find "$shut" -mmin -60 2>/dev/null)" ] || exit 0

# The address holds a key, so it's read from the file and isn't on the command line.
answer="$(curl -sS -K "$to" --connect-timeout 4 --max-time "${1:-4}" -H 'content-type: application/json' -H "x-glasses-cloud: $id" --data-binary @- -w '\n%{http_code} %{http_connect}' 2>/dev/null)"
code="$(printf '%s\n' "$answer" | tail -n 1)"
case "$code" in
  200\ *) printf '%s\n' "$answer" | sed '$d' | sed 's/^ *//' ;;
  *\ 403|*\ 407) mkdir -p "$folder" && : > "$shut" ;;
  *) mkdir -p "$folder" && : > "$off" ;;
esac
exit 0
