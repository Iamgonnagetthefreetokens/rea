#!/usr/bin/env bash
# Rebuild the git-ignored _reference/ folder that the sprite exporter needs (no APK required):
#   _reference/bcu/org            BCU asset packs (all unit / enemy / effect / background art)
#   _reference/catpage            the game's DataLocal / ImageLocal / ImageDataLocal (AAGaming138/Cat-Page)
#   _reference/battlecats/{extracted,apk_install/assets,ui}   views of the above in the layout the tools expect
#   _reference/battlecats/.venv   python with the packages the tools use
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
REF="$ROOT/_reference"
BC="$ROOT/examples/battle-cats"
mkdir -p "$REF/battlecats" "$REF/bcu"
if [ ! -x "$REF/battlecats/.venv/bin/python" ]; then
  python3 -m venv "$REF/battlecats/.venv"
  "$REF/battlecats/.venv/bin/pip" install -q pycryptodome pillow numpy lupa zstandard markdown imagequant
fi
PY="$REF/battlecats/.venv/bin/python"
if [ ! -d "$REF/catpage/Game Files" ]; then
  git clone -q --depth 1 --filter=blob:none --sparse https://github.com/AAGaming138/Cat-Page.git "$REF/catpage"
  (cd "$REF/catpage" && git sparse-checkout set "Game Files/ImageLocal" "Game Files/ImageDataLocal" "Game Files/DataLocal" "Game Files/assets")
fi
GF="$REF/catpage/Game Files"
# the English sheets share the Japanese cut tables
for n in img004 img006 img024; do
  [ -f "$GF/ImageDataLocal/${n}_en.imgcut" ] || cp "$GF/ImageDataLocal/${n}_ja.imgcut" "$GF/ImageDataLocal/${n}_en.imgcut"
done
mkdir -p "$REF/battlecats/extracted" "$REF/battlecats/apk_install" "$REF/battlecats/ui"
for d in DataLocal ImageLocal ImageDataLocal; do ln -sfn "$GF/$d" "$REF/battlecats/extracted/$d"; done
ln -sfn "$GF/ImageLocal" "$REF/battlecats/apk_install/assets"
for f in "$GF"/ImageLocal/{img001_en,img002_en,img004_en,img006_en,img008_en,img022_en,img024_en,img029_en,evolveAnimation,gatya_000,gatya_001,gatya_002}.png \
         "$GF"/ImageDataLocal/{img001_en,img002_en,img008_en,img022_en,evolveAnimation,gatya_000,gatya_001,gatya_002}.imgcut \
         "$GF"/ImageDataLocal/evolveAnimation_*.ma* "$GF"/ImageDataLocal/gatya_00[0-2]_*.ma*; do
  [ -e "$f" ] && ln -sfn "$f" "$REF/battlecats/ui/$(basename "$f")"
done
if [ ! -d "$REF/bcu/org" ]; then
  (cd "$BC" && "$PY" bcu_assets.py list | awk '{print $1}' | sed 's/.asset.bcuzip//' > "$REF/bcu/packs.txt")
  (cd "$BC" && "$PY" bcu_assets.py fetch "$REF/bcu/packs" $(cat "$REF/bcu/packs.txt"))
  for f in "$REF"/bcu/packs/*.bcuzip; do (cd "$BC" && "$PY" bcu_assets.py unpack "$f" "$REF/bcu"); done
fi
echo "reference ready: $REF"
