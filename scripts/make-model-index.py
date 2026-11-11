#!/usr/bin/env python3
"""Writes index.json for a folder of library models.

The folder macgui/ModelLibrary is both what the application carries and what
goes on the web site: copy it, with its index.json, to the address the
application asks (https://revbayes.github.io/models/ unless changed).

Run this after adding a model or changing one. When a model changes, raise the
number on its "#@ version:" line first: the application downloads a model only
if the repository's version is higher than the one it has.

Usage: scripts/make-model-index.py [folder]
"""

import hashlib
import json
import os
import re
import sys

folder = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), "..", "macgui", "ModelLibrary")
entries = []
for name in sorted(os.listdir(folder)):
    if not name.endswith(".Rev"):
        continue
    with open(os.path.join(folder, name), "rb") as f:
        data = f.read()
    text = data.decode("utf-8")
    if not re.search(r"^#@ title: *\S", text, re.M):
        sys.exit(name + ": no '#@ title:' line")
    version = re.search(r"^#@ version: *(\d+)", text, re.M)
    entries.append({
        "id": name[:-4],
        "file": name,
        "version": int(version.group(1)) if version else 1,
        "sha256": hashlib.sha256(data).hexdigest(),
    })

with open(os.path.join(folder, "index.json"), "w") as f:
    json.dump({"models": entries}, f, indent=2)
    f.write("\n")
print("%d models in %s" % (len(entries), os.path.join(folder, "index.json")))
