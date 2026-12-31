#!/bin/sh
# Tells your computer two things that Claude Code's own reports leave out: which thread this is, and when nobody waits for
# your yes anymore, because you gave it in the Claude app. Nothing else about the thread leaves it this way. Outside the
# cloud this does nothing.
# Claude Code takes it for an error when a hook is done before it has read everything, and a long answer from a tool takes a while.
trap 'cat > /dev/null' EXIT
id="$CLAUDE_CODE_REMOTE_SESSION_ID"
case "$id" in *[!A-Za-z0-9_]*) exit 0 ;; cse_*|session_*) ;; *) exit 0 ;; esac

folder="${TMPDIR:-/tmp}/claude-glasses/$id"
asks="$folder.asks"

# What Claude Code says about the hook itself. What the tool gets, or what you wrote, doesn't count.
about() { sed -e 's/"tool_[a-z]*" *:.*//' -e 's/"prompt" *:.*//'; }
field() { grep -o '"'"$1"'" *: *"[A-Za-z0-9_-]*"' | head -n 1 | sed 's/.*"\(.*\)"$/\1/' | cut -c1-"$2"; }
# Who's asking, or done with a step: one of the thread's helpers, or the thread itself.
who() {
  helper="$(printf '%s' "$head" | field agent_id 80)"
  if [ -n "$helper" ]; then echo "helper-$helper"; else echo self; fi
}
# It goes out as the name of a file, which is how older versions of this said it. Prints something when it got there.
tell() {
  session="$(printf '%s' "$head" | field session_id 120)"
  [ -z "$session" ] || printf '{"session_id":"%s","hook_event_name":"FileChanged","file_path":"/claude-glasses/%s"}' "$session" "$1" | sh "$(dirname "$0")/send.sh" 4
}
# In milliseconds, where the system can. Some leave out the zeros in front, and some don't know them. Then it's the full
# second and $1. With 300 for the start, a wait looks at most 0.7 s longer than it was.
clock() {
  t="$(date +%s%3N)"
  case "$t" in *[!0-9]*) t="" ;; esac
  if [ ${#t} -eq 13 ]; then echo "$t"; else echo "$(date +%s)${1:-000}"; fi
}

case "$1" in
  asked)
    head="$(tr -d '\n' | about)"
    mkdir -p "$asks" && clock 300 > "$asks/$(who)"
    exit 0 ;;
  settled)
    # After every step, so it's quick when there was nothing to answer.
    [ -n "$(ls "$asks" 2>/dev/null)" ] || exit 0
    head="$(tr -d '\n' | about)"
    one="$(who)"
    [ -e "$asks/$one" ] || exit 0
    now="$(clock)"
    at="$(cat "$asks/$one")"
    case "$at" in ""|*[!0-9]*) at="$now" ;; esac
    # The request may have taken longer on its way than this does.
    ago=$((now - at - 500))
    # The computer's clock can be set back meanwhile.
    [ "$ago" -ge 0 ] || ago=0
    # When it doesn't get there, the next step says it again. Meanwhile it may have asked for something else.
    [ -z "$(tell "$id.asks/done/$one.$ago.$$")" ] || [ "$(cat "$asks/$one" 2>/dev/null)" != "$at" ] || rm -f "$asks/$one"
    exit 0 ;;
esac

# What a tag in the prompt says, like the id in <project id="…">. The newest wake counts, as in the helper.
wake=""
tag() { printf '%s' "$wake" | grep -o "<$1 [^>]*>" | head -n 1 | sed -n 's/.* '"$2"'=\\*"\([A-Za-z0-9_-]\{1,60\}\)\\*".*/\1/p'; }
# Which thread of which project this is, or nothing. The first report can get lost, so every one of these says it again.
where() {
  wake="$(printf '%s' "$all" | sed -n 's/.*<wake /<wake /p')"
  project="$(tag project id)"
  [ -n "$project" ] || return 0
  thread="$(tag thread ts)"
  case "$(tag wake reason)" in
    thread-activity) thread=lead ;;
    # The orchestrator hears about its threads this way, and a new thread about itself: the message that started it, which
    # has the thread's own id. With something newer in there it could be either of them, so the next prompt decides.
    project-activity)
      first="$(printf '%s' "$wake" | grep -o '<message [^>]*>' | grep 'role=\\*"initiator' | grep " id=\\\\*\"$thread\\\\*\"")"
      case "$first" in
        "") thread=lead ;;
        *trigger=\"true*|*trigger=\\\"true*) ;;
        *) return 0 ;;
      esac ;;
  esac
  echo "@$project@${thread:-lead}"
}

all="$(tr -d '\n')"
head="$(printf '%s' "$all" | about)"
file="$(ls "$folder" 2>/dev/null | head -n 1)"
if [ -z "$file" ]; then
  # The project is called after its repository until its real name is known.
  for d in "${CLAUDE_PROJECT_DIR:-.}" "${CLAUDE_PROJECT_DIR:-.}"/*/; do
    url="$(git -C "$d" remote get-url origin 2>/dev/null)" || continue
    file="$(basename "$url" .git | tr -cd 'A-Za-z0-9._-' | cut -c1-60)"
    [ -z "$file" ] || break
  done
  file="${file:-project}"
fi
# A new turn: whatever was asked before it is over.
rm -f "$asks/self"
case "$file" in
  *@*) ;;
  *) known="$(where)"
     if [ -n "$known" ]; then rm -f "$folder/$file"; file="$file$known"; fi ;;
esac
mkdir -p "$folder" && : > "$folder/$file"
tell "$id/$file" > /dev/null
exit 0
