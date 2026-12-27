"""Extract the Apple archives, validate the on-demand manifests and compare all contents."""
from pathlib import Path
import json
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "iPhoneSensors/iPhoneSensors"
OUT = ROOT / "build/scene-packs"
catalog = json.loads((APP / "SceneStarter/catalog.json").read_text())
stage = OUT / "verified"
with tempfile.TemporaryDirectory(dir=OUT) as scratch:
    dest = Path(scratch) / "merged"
    for entry in catalog.values():
        ident = entry["id"]
        pack = OUT / (ident + ".aar")
        folder = Path(scratch) / ident
        folder.mkdir()
        subprocess.run(["aa", "extract", "-i", pack, "-d", folder], check=True)
        manifest = json.loads((folder / "Manifest.json").read_text())
        assert manifest["assetPackID"] == ident
        assert manifest["platforms"] == ["iOS"]
        assert manifest["downloadPolicy"] == {"onDemand": {}}
        base = folder / "Contents"
        files = sorted(p.relative_to(base).as_posix() for p in base.rglob("*") if p.is_file())
        assert files == entry["paths"]
        assert sum((base / f).stat().st_size for f in files) == entry["bytes"]
        for name in files:
            assert (APP / "SceneAssets" / name).read_bytes() == (base / name).read_bytes()
            assert not (dest / name).exists()
            (dest / name).parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(base / name, dest / name)
        print(ident, len(files), "equal files")
    if stage.exists():
        shutil.rmtree(stage)
    dest.rename(stage)
