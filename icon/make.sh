#!/bin/zsh
# Draws the icon and packs it into Ghostdesk.icns.
set -e
cd ${0:A:h}
t=$(mktemp -d)
trap 'rm -rf $t' EXIT
cp ghost.png $t/big.png
mkdir $t/i.iconset
for s in 16 32 128 256 512; do
  sips -z $s $s $t/big.png --out $t/i.iconset/icon_${s}x$s.png >/dev/null
  sips -z $((s * 2)) $((s * 2)) $t/big.png --out $t/i.iconset/icon_${s}x$s@2x.png >/dev/null
done
iconutil -c icns $t/i.iconset -o ../Ghostdesk.icns
