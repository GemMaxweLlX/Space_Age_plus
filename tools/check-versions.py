#!/usr/bin/env python3
"""Проверяет, что версии модулей согласованы.

- версия в info.json совпадает с верхней записью changelog.txt;
- в таблице модулей README.md у каждого модуля стоит та же версия (vX.Y);
- у всех модулей один factorio_version;
- зависимости на модули Space Age+ не требуют версию новее существующей.

Использование: tools/check-versions.py   (код возврата 1 при расхождениях)
"""
import json
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
errors = []


def vtuple(v):
    return tuple(int(x) for x in v.split("."))


mods = {}
for info_path in sorted(root.glob("space-age-plus-*/info.json")):
    info = json.loads(info_path.read_text(encoding="utf-8"))
    mods[info["name"]] = (info_path.parent, info)

if not mods:
    sys.exit("no modules found")

factorio_versions = {info["factorio_version"] for _, info in mods.values()}
if len(factorio_versions) > 1:
    errors.append(f"different factorio_version across modules: {sorted(factorio_versions)}")

readme = (root / "README.md").read_text(encoding="utf-8")

for name, (folder, info) in mods.items():
    version = info["version"]
    if folder.name != name:
        errors.append(f"{folder.name}/info.json: name is {name}, expected the folder name")

    changelog = folder / "changelog.txt"
    if changelog.exists():
        m = re.search(r"^Version:\s*(\S+)", changelog.read_text(encoding="utf-8"), re.M)
        if not m:
            errors.append(f"{name}: changelog.txt has no Version: line")
        elif m.group(1) != version:
            errors.append(f"{name}: info.json says {version}, changelog.txt says {m.group(1)}")
    else:
        errors.append(f"{name}: no changelog.txt")

    row = re.search(r"^\|\s*`" + re.escape(name) + r"`.*$", readme, re.M)
    if not row:
        errors.append(f"{name}: no row in the README.md module table")
    else:
        tags = re.findall(r"\bv(\d+\.\d+(?:\.\d+)?)", row.group(0))
        major_minor = ".".join(version.split(".")[:2])
        for tag in tags:
            if tag not in (version, major_minor):
                errors.append(f"{name}: README.md says v{tag}, info.json says {version}")

    for dep in info.get("dependencies", []):
        m = re.match(r"^[?!~()\s]*([\w-]+)\s*>=\s*([\d.]+)", dep)
        if m and m.group(1) in mods:
            have = mods[m.group(1)][1]["version"]
            if vtuple(m.group(2)) > vtuple(have):
                errors.append(f"{name}: needs {m.group(1)} >= {m.group(2)}, but it is {have}")

for e in errors:
    print("VERSION MISMATCH:", e)
if errors:
    sys.exit(1)
print("Versions OK: " + ", ".join(f"{n} {i['version']}" for n, (_, i) in mods.items()))
