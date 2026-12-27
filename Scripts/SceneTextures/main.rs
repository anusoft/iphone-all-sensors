// Offline SceneKit material baker. See Surfaces.md for inputs and channel semantics.
use craft_texture::{Image, Kind};
use glam::{Vec2, vec2};
use std::{error::Error, f32::consts::TAU, fs::File, io::BufWriter, path::Path};

// TextureCraft's compose modules refer to these two sibling crates. Expose
// just the imported geometry and noise functions from their original sources.
extern crate self as texturecraft_geom;
extern crate self as texturecraft_texel;
pub use glam;
include!(concat!(env!("SCENE_TEXTURE_SOURCES"), "/modules.rs"));

use organic::{lattice_fbm, lattice_noise, smoothstep as smooth};
use random::FunctionRandom;

#[derive(Copy, Clone)]
struct Sample {
    tone: f32,   // sRGB variation, centered around the material's mean
    height: f32, // relief, in texels
    rough: f32,  // absolute linear roughness
}

type Recipe = fn(Vec2) -> Sample;

// Albedo maps modulate the ride and planet palettes. Centering each one
// preserves brightness as the geometry recedes into the lower mip levels.
const MATERIALS: &[(&str, u32, f32, Recipe)] = &[
    ("asphalt", 512, 0.88, asphalt),
    ("sand", 512, 0.90, sand),
    ("soil", 512, 0.88, soil),
    ("grass", 512, 0.89, grass),
    ("rock", 512, 0.88, rock),
    ("water", 512, 0.91, water),
    ("snow", 512, 0.92, snow),
    ("wood", 512, 0.89, wood),
    ("metal", 256, 0.91, metal),
    ("leather", 256, 0.89, leather),
    ("rubber", 256, 0.90, rubber),
    ("fur", 256, 0.90, fur),
    ("fabric", 256, 0.89, fabric_weave),
    ("carbon", 256, 0.88, carbon),
    ("hull", 512, 0.90, hull),
    ("concrete", 512, 0.89, concrete),
];

fn channel(v: f32) -> u8 {
    assert!(v.is_finite());
    (255.0 * v.clamp(0.0, 1.0)).round() as u8
}

fn write_map(path: &Path, n: u32, rgb: bool, data: &[u8]) -> Result<(), Box<dyn Error>> {
    let mut png = png::Encoder::new(BufWriter::new(File::create(path)?), n, n);
    png.set_color(if rgb {
        png::ColorType::Rgb
    } else {
        png::ColorType::Grayscale
    });
    png.set_compression(png::Compression::Best);
    let mut writer = png.write_header()?;
    writer.write_image_data(data)?;
    writer.finish()?;
    Ok(())
}

fn sample(recipe: Recipe, p: Vec2, size: f32) -> Sample {
    // Four subpixel samples reduce aliasing at thread crossings and joints.
    let mut s = Sample {
        tone: 0.0,
        height: 0.0,
        rough: 0.0,
    };
    for dx in [0.25, 0.75] {
        for dy in [0.25, 0.75] {
            let sub = recipe((p + vec2(dx, dy)) / size);
            s.tone += 0.25 * sub.tone;
            s.height += 0.25 * sub.height;
            s.rough += 0.25 * sub.rough;
        }
    }
    s
}

fn check_repeat(recipe: Recipe, size: f32) {
    // Compare the same texel on both sides of the repeat. Comparing the first
    // and last texels directly would unfairly reject real, steep features.
    for i in 0..size as u32 {
        let u = i as f32;
        for (p, step) in [(vec2(u, 0.0), Vec2::Y), (vec2(0.0, u), Vec2::X)] {
            let a = sample(recipe, p, size);
            let b = sample(recipe, p + size * step, size);
            assert!((a.tone - b.tone).abs() < 0.001);
            assert!((a.rough - b.rough).abs() < 0.001);
            assert!((a.height - b.height).abs() < 0.003);
        }
    }
}

fn main() -> Result<(), Box<dyn Error>> {
    let out = std::env::args_os().nth(1).expect("output directory");
    let out = Path::new(&out);
    std::fs::create_dir_all(out)?;
    for &(name, n, mean, recipe) in MATERIALS {
        let size = n as f32;
        let count = (n * n) as f32;
        check_repeat(recipe, size);
        let surface: Vec<_> = (0..n * n)
            .map(|i| {
                // Move the tile boundary away from joints and thread crossings.
                let p = vec2(((i % n + 37) % n) as f32, ((i / n + 23) % n) as f32);
                sample(recipe, p, size)
            })
            .collect();
        let offset = mean - surface.iter().map(|s| s.tone).sum::<f32>() / count;
        let color: Vec<_> = surface
            .iter()
            .flat_map(|s| [channel(s.tone + offset); 3])
            .collect();
        let roughness: Vec<_> = surface.iter().map(|s| channel(s.rough)).collect();

        // Invoke MaterialCraft's normal node with wrapping on both axes, OpenGL
        // convention and no height in alpha. Preserve full precision until export.
        let heights = Image::gray(n, n, |x, y| surface[(x + y * n) as usize].height);
        let normals = height_to_normal(&heights, 1.0, false, true, false);
        let (pixels, tail) = normals.data().as_chunks::<4>();
        assert!(tail.is_empty());
        let normal: Vec<_> = pixels
            .iter()
            .flat_map(|&[x, y, z, _]| {
                let rgb = [x, y, z].map(channel);
                let decoded = glam::Vec3::from_array(rgb.map(|v| v as f32 / 127.5 - 1.0));
                assert!(decoded.z > 0.0 && (decoded.length() - 1.0).abs() < 0.007);
                rgb
            })
            .collect();

        let avg = |data: &[u8]| {
            data.iter().map(|&v| v as u64).sum::<u64>() as f32 / data.len() as f32 / 255.0
        };
        let mean_z = 2.0 * normals.mean()[2] - 1.0;
        println!(
            "{name:<10} {n}px   color {:.3}   roughness {:.3}   normal z {:.3}",
            avg(&color),
            avg(&roughness),
            mean_z
        );
        assert!((0.85..=0.93).contains(&avg(&color)));
        assert!((0.82..1.0).contains(&mean_z));
        assert!(roughness.iter().any(|&v| v != roughness[0]));
        write_map(&out.join(format!("{name}-color.png")), n, true, &color)?;
        write_map(&out.join(format!("{name}-normal.png")), n, true, &normal)?;
        write_map(
            &out.join(format!("{name}-roughness.png")),
            n,
            false,
            &roughness,
        )?;
    }
    Ok(())
}

// Periodic primitives. Use integer frequencies and wrap cell identities, but
// keep distances in the local unwrapped plane to avoid clipping edge features.
fn field(p: Vec2, scale: i32, seed: u32) -> f32 {
    lattice_fbm(
        p,
        &[
            (scale, 0.46),
            (scale * 2, 0.29),
            (scale * 4, 0.16),
            (scale * 8, 0.09),
        ],
        seed,
    ) - 0.5
}

fn bend(p: Vec2, scale: i32, amount: f32, seed: u32) -> Vec2 {
    p + amount * vec2(field(p, scale, seed), field(p, scale, seed + 1))
}

fn speckle(p: Vec2, seed: u32) -> f32 {
    FunctionRandom::pixel(seed, (p.fract() * 512.0).floor().to_array()).draw() - 0.5
}

// Distances to the closest grain and its Voronoi boundary, and its tone.
fn cells(p: Vec2, count: i32, seed: u32) -> (f32, f32, f32) {
    let uv = p * count as f32;
    let origin = uv.floor().as_ivec2();
    let mut first = f32::MAX;
    let mut second = f32::MAX;
    let mut tone = 0.0;
    for y in origin.y - 1..=origin.y + 1 {
        for x in origin.x - 1..=origin.x + 1 {
            let [a, b, c] =
                noise::pcg3d(x.rem_euclid(count) as u32, y.rem_euclid(count) as u32, seed)
                    .map(|v| v as f32 / u32::MAX as f32);
            let d = (uv - vec2(x as f32, y as f32) - 0.1 - vec2(a, b) * 0.8).length_squared();
            if d < first {
                second = first;
                first = d;
                tone = c;
            } else {
                second = second.min(d);
            }
        }
    }
    (first.sqrt(), second.sqrt() - first.sqrt(), tone)
}

fn asphalt(p: Vec2) -> Sample {
    let (d, edge, id) = cells(bend(p, 60, 0.004, 114), 116, 9);
    let chip = smooth(0.58, 0.32, d) * smooth(0.0, 0.2, edge);
    let tar = field(p, 8, 47);
    let grit = speckle(p, 3);
    let (_, fissure, _) = cells(bend(p, 21, 0.068, 86), 4, 24);
    let crack = smooth(0.022, 0.002, fissure) * smooth(-0.03, 0.1, tar);
    Sample {
        tone: chip * (0.05 + 0.15 * id) + 0.16 * grit + 0.18 * tar - 0.33 * crack,
        height: (0.3 + 0.32 * id) * chip + 0.36 * grit + 0.5 * tar - 0.72 * crack,
        rough: 0.8 + 0.15 * tar - 0.18 * chip + 0.13 * grit,
    }
}

fn sand(p: Vec2) -> Sample {
    let q = bend(p, 3, 0.12, 512);
    let wave = (TAU * (12.0 * q.y + 3.0 * q.x)).sin();
    let ridge = (0.5 + 0.5 * wave).powf(2.4);
    let grain = speckle(p, 7);
    let dust = field(p, 35, 28);
    let ripple = ridge * (0.7 + 1.2 * field(p, 3, 21));
    Sample {
        tone: ripple * 0.13 + 0.15 * grain + 0.16 * dust,
        height: 1.72 * ripple + 0.28 * grain + 0.46 * dust,
        rough: 0.81 - 0.08 * ridge + 0.14 * grain,
    }
}

fn soil(p: Vec2) -> Sample {
    let q = bend(p, 17, 0.04, 25);
    let dirt = field(q, 9, 102) + field(q, 47, 139);
    let (_, edge, _) = cells(q, 15, 809);
    let crack = smooth(0.1, 0.0, edge) * smooth(-0.16, 0.1, field(p, 5, 28));
    let (radius, _, hue) = cells(p, 54, 137);
    let stone = smooth(0.015 + 0.35 * hue * hue, 0.0, radius);
    let dust = speckle(p, 129);
    Sample {
        tone: 0.36 * dirt + 0.13 * dust - 0.25 * crack + 0.24 * stone,
        height: 1.76 * dirt + 0.35 * dust - 0.99 * crack + 1.12 * stone,
        rough: 0.88 - 0.14 * stone + 0.18 * dirt - 0.09 * dust,
    }
}

// Tapered grass blades or thin abrasions. Each cell contributes one curved
// stroke. The orientation varies continuously across each patch of turf.
fn strokes(p: Vec2, count: i32, angle: f32, blades: bool) -> f32 {
    let uv = p * count as f32;
    let origin = uv.floor().as_ivec2();
    let mut marks: f32 = 0.0;
    for y in origin.y - 1..=origin.y + 1 {
        for x in origin.x - 1..=origin.x + 1 {
            let mut rng =
                FunctionRandom::pixel(62, [x.rem_euclid(count) as f32, y.rem_euclid(count) as f32]);
            let t = angle + (rng.draw() - 0.5) * if blades { 2.1 } else { 0.52 };
            let delta = uv - vec2(x as f32 + rng.draw(), y as f32 + rng.draw());
            let axis = Vec2::from_angle(t);
            let along = delta.dot(axis) / (0.23 + 0.65 * rng.draw());
            if along.abs() >= 1.0 {
                continue;
            }
            let across = delta.perp_dot(axis);
            let (width, curve) = if blades {
                (0.125 * (1.0 - along), 0.19 * along * along)
            } else {
                (0.023, 0.0)
            };
            let shape = smooth(width + 0.015, 0.0, (across - curve).abs());
            marks = marks.max(shape * (1.0 - along * along) * (0.3 + 0.7 * rng.draw()));
        }
    }
    marks
}

fn grass(p: Vec2) -> Sample {
    let patch = field(p, 5, 782);
    let meadow = field(p, 29, 131);
    let angle = 1.5 + 4.6 * patch;
    let blade = strokes(p, 58, angle, true) + 0.84 * strokes(p, 84, angle + 0.5, true);
    let thatch = speckle(p, 819);
    Sample {
        tone: 0.36 * patch + 0.34 * meadow + 0.42 * blade + 0.1 * thatch,
        height: patch + 1.28 * meadow + 1.68 * blade + 0.18 * thatch,
        rough: 0.83 - 0.28 * blade + 0.12 * meadow,
    }
}

fn rock(p: Vec2) -> Sample {
    let q = bend(bend(p, 4, 0.21, 912), 20, 0.022, 174);
    let (r, edge, id) = cells(q, 7, 133);
    let cleavage = field(p, 5, 824);
    let crevice = smooth(0.075, 0.0, edge) * smooth(-0.14, 0.11, cleavage);
    let strata = field(q, 7, 883) + 0.5 * lattice_noise(q, (9, 76), 256);
    let mineral = field(q, 11, 312).abs();
    let vein = smooth(0.032, 0.005, mineral) * smooth(-0.05, 0.15, field(q, 6, 684));
    let face = (id - 0.5) * smooth(0.0, 0.16, edge);
    let grit = field(q, 41, 146) + speckle(p, 22) * 0.35;
    Sample {
        tone: 0.11 * face + 0.27 * strata - 0.29 * crevice + 0.16 * vein + 0.25 * grit
            - 0.29 * mineral,
        height: 0.87 * face - 2.3 * r - 1.2 * crevice + 0.41 * vein + 1.05 * grit - 2.1 * mineral
            + 1.25 * strata,
        rough: 0.78 + 0.12 * crevice - 0.19 * vein + 0.25 * grit,
    }
}

fn water(p: Vec2) -> Sample {
    // Cross swells with fine capillary waves. Integer phase vectors tile.
    let swell = bend(p, 4, 0.109, 5);
    let chop = bend(p, 11, 0.039, 182);
    let mut h = 0.0;
    for (q, x, y, amplitude) in [
        (swell, 3.0, 8.0, 1.5),
        (swell, -2.0, 14.0, 0.96),
        (chop, -13.0, 16.0, 0.48),
        (chop, 8.0, 37.0, 0.32),
        (chop, 29.0, 56.0, 0.16),
        (chop, -18.0, 94.0, 0.073),
    ] {
        let phase = TAU * (x * q.x + y * q.y);
        h += amplitude * (phase.sin() - 0.135 * (2.0 * phase).cos());
    }
    let wind = field(p, 9, 91);
    let ripple = lattice_noise(chop, (29, 135), 289) - 0.5;
    let foam = smooth(1.7, 3.1, h) * smooth(-0.09, 0.27, wind);
    Sample {
        tone: 0.03 * h + 0.12 * foam + 0.10 * wind + 0.08 * ripple,
        height: h + 0.48 * ripple,
        rough: 0.17 + 0.16 * wind + 0.23 * foam + 0.12 * ripple,
    }
}

fn snow(p: Vec2) -> Sample {
    let q = bend(p, 4, 0.095, 915);
    let drift = lattice_noise(q, (6, 22), 315);
    let crust = field(q, 39, 74);
    let ice = speckle(p, 81);
    let frost = smooth(0.43, 0.5, ice);
    Sample {
        tone: 0.087 * drift + 0.16 * crust + 0.068 * ice,
        height: 1.92 * drift + 0.81 * crust + 0.17 * ice + 0.29 * frost,
        rough: 0.82 + 0.16 * crust - 0.49 * frost,
    }
}

fn wood(p: Vec2) -> Sample {
    let q = bend(p, 4, 0.027, 282);
    let grain = timber::knotty_wood(q.extend(0.0), 92);
    let pore = lattice_noise(q, (18, 244), 884);
    let fibre = lattice_noise(q, (7, 98), 44);
    let growth = lattice_noise(q, (3, 36), 871);
    let marks = strokes(p, 13, 0.0, false);
    Sample {
        tone: 0.21 * grain + 0.14 * fibre + 0.14 * pore - 0.18 * marks + 0.14 * growth,
        height: 1.3 * grain + 0.53 * pore + 0.45 * fibre - 0.45 * marks + 0.33 * growth,
        rough: 0.58 - 0.21 * grain + 0.15 * pore + 0.23 * marks,
    }
}

fn metal(p: Vec2) -> Sample {
    let brush = lattice_noise(p, (5, 186), 8) + lattice_noise(p, (12, 98), 43) - 1.0;
    let wear = strokes(p, 8, 0.2, false) + strokes(p, 13, -0.38, false);
    let oxide = field(p, 4, 442);
    let pits = speckle(p, 99);
    Sample {
        tone: 0.11 * brush + 0.10 * oxide + 0.07 * pits - 0.25 * wear,
        height: 0.22 * brush + 0.12 * pits - 0.6 * wear,
        rough: 0.33 + 0.17 * brush + 0.12 * oxide + 0.13 * pits + 0.31 * wear,
    }
}

fn leather(p: Vec2) -> Sample {
    let q = bend(p, 18, 0.021, 92);
    let (r, edge, id) = cells(q, 39, 2);
    let crease = smooth(0.23, 0.0, edge);
    let fold = smooth(0.11, 0.0, cells(bend(p, 7, 0.105, 47), 5, 117).1);
    let pores = field(p, 82, 78);
    let grain = 0.4 * id * (1.0 - crease) - crease - 0.38 * r;
    Sample {
        tone: 0.19 * grain + 0.18 * pores - 0.12 * fold,
        height: 0.55 * grain + 0.65 * pores - 0.49 * fold,
        rough: 0.52 - 0.14 * grain + 0.12 * fold + 0.17 * pores,
    }
}

fn rubber(p: Vec2) -> Sample {
    let tread = |t: f32| smooth(0.14, 0.03, (t - t.round()).abs());
    let cut = tread(16.0 * (p.x + p.y)).max(tread(16.0 * (p.x - p.y)));
    let wear = field(p, 4, 149);
    let depth = cut * (0.83 + 0.43 * wear);
    let grit = field(p, 72, 239);
    Sample {
        tone: 0.10 * wear + 0.16 * grit - 0.15 * depth,
        height: -0.63 * depth + 0.55 * grit,
        rough: 0.65 + 0.16 * wear + 0.11 * depth + 0.2 * grit,
    }
}

fn fur(p: Vec2) -> Sample {
    // Comb the undercoat in patches and pick out a few longer guard hairs.
    let curl = field(p, 5, 201);
    let flow = bend(p, 7, 0.018, 282);
    let nap = field(flow * vec2(5.0, 1.0), 19, 421);
    let strand = strokes(flow, 69, 1.57 + curl, false);
    let tip = speckle(p, 32);
    Sample {
        tone: 0.32 * nap + 0.12 * curl + 0.45 * strand + 0.115 * tip,
        height: 0.47 * nap + 0.9 * strand + 0.32 * tip,
        rough: 0.83 + 0.14 * nap - 0.26 * strand,
    }
}

fn fabric_weave(p: Vec2) -> Sample {
    let wrinkle = field(p, 5, 874);
    let warp = bend(p, 7, 0.013, 327).extend(0.0);
    let thread = fabric::goose_eye(warp * 2.0, 444);
    let fuzz = speckle(p, 968);
    Sample {
        tone: 0.34 * thread + 0.13 * wrinkle + 0.12 * fuzz,
        height: 0.93 * thread + 1.43 * wrinkle + 0.37 * fuzz,
        rough: 0.89 - 0.14 * thread + 0.12 * fuzz,
    }
}

fn carbon(p: Vec2) -> Sample {
    // Two-over, two-under twill with axial filament bundles under clear resin.
    let uv = p * 24.0;
    let col = uv.x.floor() as i32;
    let row = uv.y.floor() as i32;
    let phase = (col - row).rem_euclid(4);
    let (cross, along, gloss) = if phase < 2 {
        (uv.y.fract(), phase as f32 + uv.x.fract(), 1.0)
    } else {
        (uv.x.fract(), (3 - phase) as f32 + uv.y.fract(), 0.54)
    };
    let crown = (0.5 * std::f32::consts::PI * along).sin();
    let fibre = 0.87 + 0.13 * (TAU * 4.0 * cross).cos();
    let thread = (4.0 * cross * (1.0 - cross)).sqrt() * (0.48 + 0.52 * crown) * fibre;
    let resin = field(p, 5, 79);
    Sample {
        tone: 0.48 * gloss * thread + 0.055 * resin,
        height: 0.76 * thread + 0.12 * resin,
        rough: 0.36 - 0.16 * gloss * thread + 0.075 * resin,
    }
}

fn hull(p: Vec2) -> Sample {
    // Stagger sheet joints and chamfer the corners of each access panel.
    let row = (p.y * 4.0).floor() as i32 % 4;
    let columns = [2.0, 3.0, 2.0, 2.0][row as usize];
    let x = p.x * columns + [0.23, 0.81, 0.63, 0.34][row as usize];
    let half_size = vec2(256.0 / columns, 64.0);
    let local = vec2(x.fract() - 0.5, (p.y * 4.0).fract() - 0.5) * half_size * 2.0;
    let d = half_size - local.abs();
    let dist = d.min_element().min(0.707 * (d.x + d.y - 8.0));
    let seam = smooth(2.6, 0.2, dist);
    let lip = smooth(1.45, 0.0, (dist - 3.1).abs());
    let panel = noise::cell_hash((x.floor() as i32).rem_euclid(columns as i32), row, 0, 38);
    let r = (d - 11.0).length();
    let fastener = smooth(0.96, 0.1, (r - 3.0).abs()) + smooth(1.5, 0.4, r);
    let frame = (local - vec2(0.0, 18.0)).abs() - vec2(35.0, 20.0);
    let vent = if panel < 0.14 && frame.max_element() < 0.0 {
        let v = (local.y - 18.0) * 0.125;
        smooth(0.32, 0.14, (v - v.round()).abs()) * smooth(0.0, -6.0, frame.x)
    } else {
        0.0
    };
    let paint = field(p, 5, 221);
    let grain = speckle(p, 12);
    let wear = strokes(p, 14, -0.09, false);
    let grime = smooth(19.0, 2.0, dist) * (0.6 + paint);
    let recess = seam + 0.85 * fastener + 0.86 * vent;
    Sample {
        tone: 0.105 * panel + 0.08 * paint + 0.046 * grain - 0.50 * recess + 0.08 * lip
            - 0.11 * grime
            - 0.23 * wear,
        height: 0.10 * grain - 2.15 * recess + 0.27 * lip - 0.55 * wear,
        rough: 0.41 + 0.11 * paint + 0.07 * grain + 0.34 * recess + 0.17 * grime - 0.14 * lip
            + 0.22 * wear,
    }
}

fn concrete(p: Vec2) -> Sample {
    let cement = field(p, 4, 819) + field(p, 21, 410);
    let (r, _, id) = cells(p, 62, 200);
    let bubble = smooth(0.035 + 0.28 * id.powi(5), 0.005, r);
    let form = lattice_noise(p, (28, 3), 461);
    let grit = speckle(p, 23);
    Sample {
        tone: 0.21 * cement + 0.08 * form + 0.15 * grit - 0.36 * bubble,
        height: 0.83 * cement + 0.55 * form + 0.34 * grit - 1.16 * bubble,
        rough: 0.76 + 0.17 * bubble + 0.16 * cement + 0.12 * grit,
    }
}
