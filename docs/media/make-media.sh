#!/usr/bin/env bash
# Build the README's animated GIFs from the real clips and simulated glasses screens.
#   docs/media/make-media.sh   (needs ffmpeg; run ios/GlassesSim/simulate.sh first)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
sim="$here/../simulation/native"
clips="$here/../../ios/ClaudeGlasses/Clips"
W=420

gif_from_video() { # in out
  ffmpeg -v error -y -i "$1" -vf "fps=25,scale=$W:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=sierra2_4a" -loop 0 "$2"
}

# Plays the simulator's frames as they'd be sent: up to twelve a second, no fades.
play() {
  (cd "$sim/frames" && ffmpeg -v error -y -f concat -i "$1.txt" -vf "fps=12.5,scale=$W:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=bayer:bayer_scale=3:diff_mode=rectangle" -loop 0 "$here/$1.gif")
}

gif_from_video "$clips/intro.mp4" "$here/intro.gif"
gif_from_video "$clips/done.mp4" "$here/done.gif"
for name in ask look agents code board assistant everyday ahead away; do play "$name" & done
wait
ls -la "$here"/*.gif
