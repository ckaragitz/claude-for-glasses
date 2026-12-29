#!/bin/sh
# Says which thread this is, and when nobody waits for your yes anymore. Only a hook that calls a tool can reach the
# connector, and it can only pass on what Claude Code gives it: no id for the thread in the cloud, and no word when you
# answered in the Claude app. So both become the name of a file, and Claude Code passes that name on when the file
# changes. Nothing else about the thread leaves it this way. Outside the cloud this does nothing.
id="$CLAUDE_CODE_REMOTE_SESSION_ID"
case "$id" in *[!A-Za-z0-9_]*) exit 0 ;; cse_*|session_*) ;; *) exit 0 ;; esac

folder="${TMPDIR:-/tmp}/claude-glasses/$id"
asks="$folder.asks"

# Who's asking, or done with a step: one of the thread's helpers, or the thread itself. What the tool gets doesn't count.
who() {
  helper="$(tr -d '\n' | sed 's/"tool_[a-z]*" *:.*//' | grep -o '"agent_id" *: *"[A-Za-z0-9_-]*"' | head -n 1 | sed 's/.*"\(.*\)"$/\1/' | cut -c1-80)"
  if [ -n "$helper" ]; then echo "helper-$helper"; else echo self; fi
}
# In milliseconds, where the system can. Some leave out the zeros in front, and some don't know them. Then it's the full
# second and $1. With 300 for the start, a wait looks at most 0.7 s longer than it was, and the news about it takes that long anyway.
clock() {
  t="$(date +%s%3N)"
  case "$t" in *[!0-9]*) t="" ;; esac
  if [ ${#t} -eq 13 ]; then echo "$t"; else echo "$(date +%s)${1:-000}"; fi
}

case "$1" in
  asked)
    mkdir -p "$asks/open" && clock 300 > "$asks/open/$(who)"
    exit 0 ;;
  settled)
    # After every step, so it's quick when there was nothing to answer.
    [ -n "$(ls "$asks/open" 2>/dev/null)" ] || exit 0
    one="$(who)"
    [ -e "$asks/open/$one" ] || exit 0
    now="$(clock)"
    at="$(cat "$asks/open/$one")"
    case "$at" in ""|*[!0-9]*) at="$now" ;; esac
    ago=$((now - at))
    # The computer's clock can be set back meanwhile.
    [ "$ago" -ge 0 ] || ago=0
    rm -f "$asks/open/$one"
    : > "$asks/done/$one.$ago.$$"
    exit 0 ;;
esac

name="$(ls "$folder" 2>/dev/null | head -n 1)"
if [ -z "$name" ]; then
  # The project is called after its repository until you rename it.
  for d in "${CLAUDE_PROJECT_DIR:-.}" "${CLAUDE_PROJECT_DIR:-.}"/*/; do
    url="$(git -C "$d" remote get-url origin 2>/dev/null)" || continue
    name="$(basename "$url" .git | tr -cd 'A-Za-z0-9._-' | cut -c1-60)"
    [ -z "$name" ] || break
  done
  name="${name:-project}"
  mkdir -p "$folder" && : > "$folder/$name" || exit 0
fi

if [ "$1" = watch ]; then
  mkdir -p "$asks/open" "$asks/done"
  printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","watchPaths":["%s","%s"]}}\n' "$folder/$name" "$asks/done"
else
  # A new turn: whatever was asked before it is over.
  rm -f "$asks/open/self"
  date > "$folder/$name"
fi
