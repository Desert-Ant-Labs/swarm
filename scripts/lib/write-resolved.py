"""Writes Package.resolved from the packages xcodebuild just resolved into .build/spm: each one's
location, version or branch, and exact commit. Usage: python3 scripts/lib/write-resolved.py"""
import json
import pathlib

state = json.loads(pathlib.Path(".build/spm/workspace-state.json").read_text())
pins = []
for dep in state["object"]["dependencies"]:
    ref, checkout = dep["packageRef"], dep["state"].get("checkoutState")
    if not checkout or ref.get("kind") != "remoteSourceControl":
        continue
    pin = {"revision": checkout["revision"]}
    if checkout.get("version"):
        pin["version"] = checkout["version"]
    elif checkout.get("branch"):
        pin["branch"] = checkout["branch"]
    pins.append({"identity": ref["identity"], "kind": "remoteSourceControl", "location": ref["location"],
                 "state": dict(sorted(pin.items()))})
pins.sort(key=lambda p: p["identity"])
text = json.dumps({"pins": pins, "version": 2}, indent=2, separators=(",", " : "))
pathlib.Path("Package.resolved").write_text(text + "\n")
print(f"Package.resolved: {len(pins)} packages")
