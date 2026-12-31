#!/usr/bin/env python3
"""Check en/uk/ru parity for iOS Localizable.xcstrings and Android strings.xml."""
import json, re, sys
import xml.etree.ElementTree as ET
from pathlib import Path

root = Path(__file__).resolve().parent.parent
errors = []

def placeholders(s):
    return sorted(re.findall(r"%(?:\d+\$)?[@df%]|%\d+\$[@df]", s or ""))

# iOS catalog
cat_path = root / "MeditateAndNote/Localization/Localizable.xcstrings"
if cat_path.exists():
    cat = json.loads(cat_path.read_text(encoding="utf-8"))
    for key, entry in cat.get("strings", {}).items():
        locs = entry.get("localizations", {})
        for lang in ("en", "uk", "ru"):
            if lang not in locs:
                errors.append(f"xcstrings: {key!r} missing {lang}")
        if all(l in locs for l in ("en", "uk", "ru")):
            vals = {l: locs[l].get("stringUnit", {}).get("value", "") for l in ("en", "uk", "ru")}
            base = placeholders(vals["en"])
            for l in ("uk", "ru"):
                if placeholders(vals[l]) != base:
                    errors.append(f"xcstrings: {key!r} placeholder mismatch {l}: {vals[l]!r} vs {vals['en']!r}")

def parse_android(path):
    tree = ET.parse(path)
    strings, plurals = {}, {}
    for el in tree.getroot():
        if el.tag == "string" and el.get("name"):
            strings[el.get("name")] = el.text or ""
        elif el.tag == "plurals" and el.get("name"):
            plurals[el.get("name")] = {i.get("quantity"): (i.text or "") for i in el}
    return strings, plurals

base_dir = root / "Android/app/src/main/res"
en_path = base_dir / "values/strings.xml"
if en_path.exists():
    en_s, en_p = parse_android(en_path)
    for locale in ("values-uk", "values-ru"):
        p = base_dir / locale / "strings.xml"
        if not p.exists():
            errors.append(f"android: missing {p}")
            continue
        s, pl = parse_android(p)
        for k, v in en_s.items():
            if k not in s:
                errors.append(f"android {locale}: missing string {k}")
            elif placeholders(s[k]) != placeholders(v):
                errors.append(f"android {locale}: placeholder mismatch {k}")
        for k, items in en_p.items():
            if k not in pl:
                errors.append(f"android {locale}: missing plurals {k}")
                continue
            for q in ("one", "few", "many", "other"):
                if q not in pl[k]:
                    errors.append(f"android {locale}: plurals {k} missing quantity {q}")

if errors:
    print("\n".join(errors))
    sys.exit(1)
print("OK")
