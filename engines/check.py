"""Compare the public release with the reviewed version. Never publish or execute upstream files."""
import json
from pathlib import Path
import sys

approved = json.loads(Path(__file__).with_name("alloy.json").read_text())
release = json.loads(Path(sys.argv[1]).read_text())
tag = "engine-" + approved["id"]
if release["tag_name"] != tag:
    sys.exit("New Alloy release needs review. See https://github.com/FlakeIdea/alloy-engine/releases/latest")
archive = "alloy-" + approved["id"] + ".tar.xz"
asset = next(a for a in release["assets"] if a["name"] == archive)
if asset["size"] != approved["bytes"] or asset.get("digest") != "sha256:" + approved["sha256"]:
    sys.exit("Alloy asset metadata changed. Review the upstream archive before approving it.")
print("Alloy matches the reviewed package " + tag)
