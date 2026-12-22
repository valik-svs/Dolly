#!/usr/bin/env python3
"""Prints release notes for a version from Resources/changelog.json. Usage: release-notes.py 1.2.3"""
import json, pathlib, sys

version = sys.argv[1]
entries = json.loads((pathlib.Path(__file__).parent.parent / "Resources/changelog.json").read_text("utf-8"))
entry = next((e for e in entries if e["version"] == version), None)
if entry is None:
    sys.exit(f"changelog.json has no entry for {version}")
titles = {"en": {"added": "Added", "changed": "Changed", "fixed": "Fixed"},
          "ru": {"added": "Добавлено", "changed": "Изменено", "fixed": "Исправлено"}}
for language, names in titles.items():
    print({"en": "## What's new\n", "ru": "## Что нового\n"}[language])
    for kind, name in names.items():
        lines = [c["text"][language] for c in entry["changes"] if c["kind"] == kind]
        if lines:
            print(f"**{name}**\n" + "\n".join(f"- {line}" for line in lines) + "\n")
print("Dolly is not notarized by Apple. On first launch: System Settings → Privacy & Security → Open Anyway. Requires macOS 14 or later.")
