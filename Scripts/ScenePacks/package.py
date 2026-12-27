"""Bake the small offline starter, then build independent Apple-hosted on-demand packs."""
from pathlib import Path
import json
import shutil
import sys
import subprocess

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "iPhoneSensors/iPhoneSensors"
ART = APP / "SceneAssets"  # Source only. Never add this folder to Copy Bundle Resources.
START = APP / "SceneStarter"
OUT = ROOT / "build/scene-packs"
OUT.mkdir(parents=True, exist_ok=True)
packs = {name: [] for name in ("vehicles", "landscape", "interiors", "solar")}
surface_sets = {"asphalt", "concrete", "grass", "rock", "sand", "snow", "soil", "water"}

def paths(folder):
    return sorted(p.relative_to(folder).as_posix() for p in folder.glob("*/*") if p.is_file())

for name in paths(ART):
    src, dest = ART / name, START / name
    dest.parent.mkdir(parents=True, exist_ok=True)
    if src.name == "Credits.txt" or name == "Models/bicycle.usdz":
        shutil.copyfile(src, dest)
        continue
    if name.startswith("Models/") and src.suffix == ".usdz":
        pack = "vehicles"
    elif name.startswith("Solar/") and src.suffix in (".jpg", ".png"):
        pack = "solar"
        # Keep Earth, the Sun and the sky as the offline preview of the system.
        if src.stem in {"Earth", "Sun", "MilkyWay", "Rings", "Clouds", "Lights", "Saturn"}:
            image_type = "TrueColorAlpha" if src.suffix == ".png" else "TrueColor"
            subprocess.run(["magick", src, "-strip", "-resize", "256x128>", "-quality", "82",
                            "-type", image_type, dest], check=True)
    elif name.startswith("Surfaces/") and src.suffix == ".png":
        pack = "landscape" if src.name.split("-")[0] in surface_sets else "interiors"
        # Preserve vectors when reducing the normal maps. Each channel is linear data.
        subprocess.run(["magick", src, "-filter", "Box", "-resize", "96x96", "-strip",
                        "-define", "png:exclude-chunk=date,time",
                        "-define", "png:color-type=0" if "roughness" in name else "png:color-type=2", dest], check=True)
    else:
        raise ValueError("Unclassified source: " + name)
    packs[pack].append(name)

catalog = {}
for pack, files in packs.items():
    ident = "scenes-" + pack + "-v1"
    manifest = {"assetPackID": ident, "downloadPolicy": {"onDemand": {}}, "platforms": ["iOS"],
                "fileSelectors": [{"file": name} for name in files]}
    path = OUT / (ident + ".json")
    path.write_text(json.dumps(manifest, indent=2) + "\n")
    archive = OUT / (ident + ".aar")
    if "--starter-only" not in sys.argv:
        if archive.with_suffix(".aar.log").exists():
            raise FileExistsError(f"Preserve the original {archive.name} and its upload log together before repackaging")
        archive.unlink(missing_ok=True)
        subprocess.run(["xcrun", "ba-package", "package", path, "-o", archive, "--quiet"], check=True, cwd=ART)
    catalog[pack] = {"id": ident, "bytes": sum((ART / f).stat().st_size for f in files), "paths": files}
    print(ident, len(files), "files")
(START / "catalog.json").write_text(json.dumps(catalog, indent=2) + "\n")
size = sum(p.stat().st_size for p in START.rglob("*") if p.is_file())
assert size < 2_000_000, "Starter assets exceed the 2 MB budget"
assert not any(p.name != "bicycle.usdz" for p in START.rglob("*.usdz"))
print("Offline starter", size, "bytes")
