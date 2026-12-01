#!/usr/bin/env python3
"""Writes Swarm/Resources/Symbols.json from this Mac's SF Symbols: every symbol a session
can use as its icon, in Apple's order, with its categories and search words. Leaves out
language variants and symbols Apple restricts to its own products. Run it when a new
macOS brings new symbols: scripts/symbols.py"""
import json, plistlib, subprocess, pathlib

R = pathlib.Path("/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources")
load = lambda name: plistlib.loads((R / name).read_bytes())

order = load("symbol_order.plist")
available = load("name_availability.plist")["symbols"]
categories = load("categories.plist")
symbol_categories = load("symbol_categories.plist")
search = load("symbol_search.plist")
restricted = json.loads(subprocess.run(
    ["plutil", "-convert", "json", "-o", "-", str(R / "symbol_restrictions.strings")],
    capture_output=True, check=True).stdout)

languages = {"ar", "hi", "he", "ja", "ko", "th", "zh", "zh.traditional", "rtl", "my", "km", "bn", "gu",
             "kn", "ml", "mr", "or", "pa", "sat", "si", "ta", "te", "mni", "ur", "el", "ru", "tr", "vi",
             "hy", "ka", "am", "chr", "dv", "ne", "ug", "sa", "as", "mai", "bo", "lo"}

def wanted(name):
    if name in restricted:
        return False
    parts = name.split(".")
    if parts[-1] in languages or ".".join(parts[-2:]) in languages:
        return False
    year = str(available.get(name, "9999"))
    return year.split(".")[0] <= "2025"

symbols = []
for name in order:
    if not wanted(name):
        continue
    cats = [c for c in symbol_categories.get(name, []) if c not in ("variable", "multicolor", "whatsnew")]
    words = " ".join(search.get(name, []))
    symbols.append({"n": name, "c": cats, **({"k": words} if words else {})})

used = {c for s in symbols for c in s["c"]}
keep = ({c["key"] for c in categories} - {"all", "whatsnew", "variable", "multicolor"}) & used
out = {
    "categories": [{"key": c["key"], "icon": c["icon"]} for c in categories if c["key"] in keep],
    "symbols": symbols,
}
dest = pathlib.Path(__file__).resolve().parent.parent / "Swarm/Resources/Symbols.json"
dest.write_text(json.dumps(out, separators=(",", ":")))
print(f"{len(symbols)} symbols, {len(out['categories'])} categories -> {dest.name}")
