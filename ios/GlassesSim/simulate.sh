#!/usr/bin/env bash
# Render the native glasses screens to docs/simulation/native/ (PNG + see-through composites + sheet).
#   ios/GlassesSim/simulate.sh            (needs Swift 6 and `npm install` in glasses-app/)
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
out="${1:-$here/../../docs/simulation/native}"
mkdir -p "$out/frames"
cd "$here"
node -e "require(require('node:module').createRequire('$here/../../glasses-app/package.json').resolve('sharp'))('photo.svg').blur(1.2).jpeg().toFile('$out/photo.jpg')"
swift build --product GlassesSim
ASSETS="$here/../ClaudeGlasses/Resources/Assets.xcassets" PHOTO="$out/photo.jpg" .build/debug/GlassesSim "$out"
node render.mjs "$out"
# Keep only the see-through composites and the contact sheet.
find "${out:?}" -maxdepth 1 -type f \( -name "*.html" -o -name "photo.jpg" -o -name "code-*.svg" -o -name "scenes.tsv" \) -delete
find "${out:?}" -maxdepth 1 -type f -name "*.png" ! -name "*.glass.png" ! -name "sheet.png" -delete
