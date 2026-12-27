#!/bin/bash
# Rebuild the Solar System Scope source assets on macOS. See Solar/Credits.txt.
set -euo pipefail
cd "$(dirname "$0")/../.."
cache=build/solar-maps
out=iPhoneSensors/iPhoneSensors/SceneAssets/Solar
mkdir -p "$cache" "$out"

# Keep fine city lights, the first globe, the Milky Way and the radial ring profile
# at native resolution. Limit the other GPU textures to 1024px on the long side.
while read -r source name digest; do
    path="$cache/2k_$source"
    if [[ ! -f "$path" ]]; then
        curl -fsSL --retry 3 "https://www.solarsystemscope.com/textures/download/2k_$source" -o "$path.part"
        mv "$path.part" "$path"
    fi
    echo "$digest  $path" | shasum -a 256 --check
    case "$name" in
        Earth|Lights|MilkyWay|Rings) cp "$path" "$out/$name.${source##*.}" ;;
        *) sips -Z 1024 -s format jpeg -s formatOptions 92 "$path" --out "$out/$name.jpg" >/dev/null ;;
    esac
done <<'MAPS'
earth_daymap.jpg Earth 767ee1dc6eb3802699bfccf6f264880f8acd0b80de3191cd24984fe279b07b7c
earth_nightmap.jpg Lights c16fd1bc096ab91a5c5265c6ff9847c43f489f2e2ee790ccdbcbd03251cf3a5a
stars_milky_way.jpg MilkyWay ec2240e6f3784d962ab81609b228bfd470e87c86d1fed5e99134d4cd3de24239
saturn_ring_alpha.png Rings 4b0644b2f3ef259fd0bfaedd9dc52f9e7d9738f65f50363e8c4dd19f650d7334
earth_normal_map.tif Terrain f518ce2646ca935dbc17e316041de4fea7a5da0ec441e4eb22e711eabd843ba2
earth_specular_map.tif Oceans 6b90ecfce248591a1ecc9a3e49acca1a7059b6828877e718302ed9a6b4471bd7
earth_clouds.jpg Clouds fffd7f68d41b37274822150e54a6ef605af1d3ec35624d9f628c3b896bfa42ed
sun.jpg Sun ff0f076ba65e03b5ab518451bc96699325be38e3ccbdd5869ee1c00f3a0c8816
mercury.jpg Mercury 5a5c80607f643496bac9a631e71957def35ed788895f18b678ac849c2b38e48a
venus_atmosphere.jpg Venus 225012ad4911730605c4e189ca2a3bf674fce50cc48aab4102b936b47d6991ac
moon.jpg Moon 2764ba6535ea0481a062846ee033cc7a909dae05b31a8fd13f3e98f3a7fd92bd
mars.jpg Mars 2d187f3e77a98eaa8cea5f4cc722f633c122ef170b9e94ace6b5fb6cbc3f8e01
jupiter.jpg Jupiter b0f04d005350252636b0e3396fc592548cbd9e9126b269d32d5c6abd4b0e4f2b
saturn.jpg Saturn 54a900ca9bf7ab62e70f862852759abdf342e6d6436a95a2fe9ebdb6bcd3bbac
uranus.jpg Uranus d15239d46f82d3ea13d2b260b5b29b2a382f42f2916dae0694d0387b1204a09d
neptune.jpg Neptune cb42ea82709741d28b0af44d8b283cbc6dbd0c521a7f0e1e1e010ade00977df6
MAPS
