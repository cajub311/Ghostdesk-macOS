#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out=.build/browser-markup
mkdir -p "$out"
cp extras/browser-markup/manifest.json extras/browser-markup/worker.js "$out/"
{
    cat web/targets.js web/markup.js
    printf '\n;globalThis.gdeskInk("toggle")\n'
} > "$out/ink.js"
printf '%s\n' "$PWD/$out"
