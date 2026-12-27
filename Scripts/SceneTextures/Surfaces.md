# Ride Cockpits and Solar Flight surface maps

The two surface packs use 16 sets of PNGs from [SceneAssets/Surfaces](../../iPhoneSensors/iPhoneSensors/SceneAssets/Surfaces). The Rust utility runs during asset authoring only. An ordinary Xcode build uses the checked-in images and needs neither Rust nor network access for these surfaces.

## Regeneration

From the repository root, use Bash, Git, curl and Rust with Cargo. Tested with Rust 1.98.0 on Apple silicon. The first run fetches the pinned sources and locked dependencies. It can also use matching local Git repositories in `build/assets-work/{materialcraft,texturecraft}`.

```sh
Scripts/SceneTextures/bake.sh
```

An optional output directory lets you check a second bake without touching the source assets. Once the source cache is populated, this works offline.

```sh
CARGO_NET_OFFLINE=true Scripts/SceneTextures/bake.sh build/surface-check
diff -qr -x Credits.txt build/surface-check iPhoneSensors/iPhoneSensors/SceneAssets/Surfaces
```

[The recipes](main.rs) use fixed seeds and four samples per texel. Each recipe produces color, height and roughness together so grain, wear and seams line up. Every bake compares samples one full tile apart on both axes and checks the mean albedo, roughness variation and length and direction of the encoded normals.

| PNG suffix | Format | Material use |
| --- | --- | --- |
| `-color` | RGB8 with equal channels | Multiply the base tint by this neutral sRGB detail. Mean channel values are 0.85–0.93. |
| `-normal` | RGB8 | Read as linear tangent-space normals, OpenGL +Y. Heights wrap across both texture boundaries. |
| `-roughness` | Grayscale 8-bit | Read as linear roughness, where black is smooth. |

Fur, metal, leather, rubber, fabric and carbon are 256 × 256. Asphalt, sand, soil, grass, rock, water, snow, wood, hull and concrete are 512 × 512. Use repeat addressing and mipmaps for all three channels.

## Sources

These maps are original procedural outputs. The utility uses the following code under the MIT license option. [The source loader](bake.sh) checks the Git blob ID of each fetched module before compilation.

- [TextureCraft at b7ce09a](https://github.com/storytold/texturecraft/tree/b7ce09a0476635466e057dc75b9cc1540ddce437) supplies the texel noise, periodic lattice and fractal noise, goose-eye weave and knotty wood patterns.
- [MaterialCraft at 90845e4](https://github.com/storytold/materialcraft/tree/90845e4bcf67697fbc64daf4b9dc8d2371373ee8) supplies the pixel random streams and the `height_to_normal` kernel of its normal node. The utility calls the kernel directly with tiling enabled.
- [craft-libs at 1692910](https://github.com/storytold/craft-libs/tree/1692910065610368cbbe416056b0fcf86771329f) supplies MaterialCraft's floating-point image planes through the `craft-texture` crate. [Cargo.lock](Cargo.lock) pins the Rust dependencies.

### MIT notices for the offline tools

```text
MIT License

Copyright (c) 2026 ArtCraft Team and the MaterialCraft contributors
Copyright (c) 2026 ArtCraft Team and the TextureCraft contributors
Copyright (c) 2026 ArtCraft Team and the craft-libs contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
