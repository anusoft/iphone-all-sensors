"""Read back the four uploaded version UUIDs using the repository's ASC client."""
import hashlib
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "Scripts/appstore"))
import asc

app = asc.app_id()
assert app == "6776145177"
out = ROOT / "build/scene-packs"
entries = json.loads((ROOT / "iPhoneSensors/iPhoneSensors/SceneStarter/catalog.json").read_text())
code, inventory = asc.api("GET", f"/v1/apps/{app}/backgroundAssets?limit=200")
assert code == 200
assets = {item["id"]: item["attributes"]["assetPackIdentifier"] for item in inventory["data"]}
report = {}
for pack in entries.values():
    name = pack["id"]
    archive = out / (name + ".aar")
    log = (out / (name + ".aar.log")).read_text()
    assert "Status: READY_FOR_TESTING" in log
    uid = re.search(r"ASSET PACK UUID: ([0-9a-f-]+)", log)[1]
    version = re.search(r"ASSET PACK VERSION UUID: ([0-9a-f-]+)", log)[1]
    assert assets[uid] == name
    status, body = asc.api("GET", f"/v1/backgroundAssetVersions/{version}")
    assert status == 200
    info = body["data"]["attributes"]
    assert info["state"] == "COMPLETE" and info["platforms"] == ["IOS"], info
    report[name] = dict(asset=uid, versionID=version, version=info["version"], state=info["state"],
                        archiveBytes=archive.stat().st_size, sha256=hashlib.sha256(archive.read_bytes()).hexdigest())
    print(name, info["version"], info["state"], flush=True)
(out / "verified.json").write_text(json.dumps(report, indent=2) + "\n")
