#!/usr/bin/env bash
# Build the README's animated GIFs from the real clips and simulated glasses screens.
#   docs/media/make-media.sh   (needs ffmpeg; run ios/GlassesSim/simulate.sh first)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
sim="$here/../simulation/native"
clips="$here/../../ios/ClaudeGlasses/Clips"
W=420

gif_from_video() { # in out
  ffmpeg -v error -y -i "$1" -vf "fps=20,scale=$W:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=sierra2_4a" -loop 0 "$2"
}

slideshow() { # out hold fade img...
  local out=$1 hold=$2 fade=$3; shift 3
  local n=$# args=() fc="" prev="0:v" off i
  for img in "$@"; do args+=(-loop 1 -t "$hold" -i "$sim/$img.glass.png"); done
  for ((i=1; i<n; i++)); do
    off=$(awk "BEGIN{print $i*($hold-$fade)}")
    fc+="[$prev][$i:v]xfade=transition=fade:duration=$fade:offset=$off[x$i];"
    prev="x$i"
  done
  fc+="[$prev]fps=15,scale=$W:-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse=dither=sierra2_4a"
  ffmpeg -v error -y "${args[@]}" -filter_complex "$fc" -loop 0 "$out"
}

gif_from_video "$clips/intro.mp4" "$here/intro.gif"
gif_from_video "$clips/done.mp4" "$here/done.gif"
slideshow "$here/ask.gif" 1.6 0.35 01-home 02-listening 03-thinking 04-searching 04b-writing 05-answer 06-code
slideshow "$here/look.gif" 2.0 0.4 09-look-listen 10-look-answer
slideshow "$here/agents.gif" 1.8 0.35 11-agents-empty 12-agent-working 13-approval 14-agent-done 16-home-agents
slideshow "$here/code.gif" 1.8 0.35 17-home-code 18-code-pickup 19-code-listen 20-code-working 24-question 22-code-done
slideshow "$here/assistant.gif" 2.1 0.4 25-assistant 26-assistant-nudge 27-assistant-wrap 27b-work-or-personal 28-deck-working 29-deck-done
slideshow "$here/everyday.gif" 2.2 0.4 34-brief 35-promises 33-remind-set 32-reminder 31-help
slideshow "$here/away.gif" 2.0 0.4 23-alert 23b-alert-long 23c-alert-end 18c-code-offline 18b-code-switch
ls -la "$here"/*.gif
