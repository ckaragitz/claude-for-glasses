#!/bin/sh
# Says which thread this is. Only a hook that calls a tool can reach the connector, and it can only pass on what Claude
# Code gives it, which has no id for the thread in the cloud. So the id becomes the name of an empty file, and Claude
# Code passes that name on when the file changes. Outside the cloud this does nothing.
id="$CLAUDE_CODE_REMOTE_SESSION_ID"
case "$id" in *[!A-Za-z0-9_]*) exit 0 ;; cse_*|session_*) ;; *) exit 0 ;; esac

folder="${TMPDIR:-/tmp}/claude-glasses/$id"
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
  printf '{"hookSpecificOutput":{"hookEventName":"SessionStart","watchPaths":["%s"]}}\n' "$folder/$name"
else
  date > "$folder/$name"
fi
