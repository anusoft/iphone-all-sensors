#!/bin/bash
# Rebuild the tileable SceneKit material maps without building either editor.
set -euo pipefail
cd "$(dirname "$0")/../.."
work="$PWD/build/assets-work"
export CARGO_TARGET_DIR="$work/scene-textures"
export SCENE_TEXTURE_SOURCES="$CARGO_TARGET_DIR/sources"
mkdir -p "$SCENE_TEXTURE_SOURCES"

# Load unmodified upstream modules into the build directory. Use a previously
# cloned repo if available, or fetch only the required files at the pinned SHA.
source_file() {
    local path="$1" blob="$2" file="$SCENE_TEXTURE_SOURCES/${1##*/}"
    if [[ -f "$file" && "$(git hash-object --no-filters "$file")" == "$blob" ]]; then return; fi
    if [[ -d "$work/$repo/.git" ]] && git -C "$work/$repo" cat-file blob "$rev:$path" > "$file.tmp"; then
        :
    else
        curl --fail --silent --show-error --location --retry 3 \
            "https://raw.githubusercontent.com/storytold/$repo/$rev/$path" -o "$file.tmp"
    fi
    if [[ "$(git hash-object --no-filters "$file.tmp")" != "$blob" ]]; then
        echo "Unexpected contents for $repo/$path" >&2
        exit 1
    fi
    mv "$file.tmp" "$file"
}

repo=texturecraft
rev=b7ce09a0476635466e057dc75b9cc1540ddce437
source_file crates/texel/src/noise.rs      2c50ca90f2d771e58fc7920086738395512ab360
source_file crates/compose/src/organic.rs  89589dd057ec28ce9d483ecdf8d65a123b8d1621
source_file crates/compose/src/fur_lock.rs 981e05dbb33856a4b84c04ba15035d93a2f235ee
source_file crates/compose/src/fabric.rs   b18a05322a6f53842a345246b6f656978a12841c
source_file crates/compose/src/timber.rs   36823b5d796dc83c0866b27a27ed57cae5b7a6cc

repo=materialcraft
rev=90845e4bcf67697fbc64daf4b9dc8d2371373ee8
source_file crates/nodes/src/random.rs        2091fd100cc4c5417a6afed21bd300265941fd9e
source_file crates/nodes/src/atomic/normal.rs f523b1d6231218a280a678462b628bc0c068d960
# Only the height_to_normal kernel is needed from the node. Its parameters
# are supplied here by the recipes instead of the editor's graph evaluator.
cd "$SCENE_TEXTURE_SOURCES"
sed -n '/^pub fn height_to_normal(/,$p' normal.rs > height_to_normal.rs
cat > modules.rs <<'RUST'
#[allow(dead_code)] mod noise;
#[allow(dead_code)] mod fur_lock;
#[allow(dead_code)] mod organic;
#[allow(dead_code)] mod fabric;
#[allow(dead_code)] mod timber;
#[allow(dead_code)] mod random;
include!("height_to_normal.rs");
RUST
cd - > /dev/null
cargo run --release --locked --manifest-path Scripts/SceneTextures/Cargo.toml -- \
    "${1:-iPhoneSensors/iPhoneSensors/SceneAssets/Surfaces}"
