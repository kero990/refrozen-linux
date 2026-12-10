#!/usr/bin/env python3
"""Resolve the newest *real* gcc-14 libstdc++ debs from ubuntu-toolchain-r/test.

The PPA keeps old version numbers as transitional (virtual) packages whose .deb
contains no headers/library, so CI must not pin a version number and must not
take the first match.  This reads the archive's own Packages index, drops
transitional entries, and prints a manifest of the newest real package for each
name.  The manifest (plus the debs' SHA-256) is the cache key: when the PPA
rotates, the key changes and the toolchain prefix is rebuilt.

Usage:
  ppa_debs.py ARCH > manifest.json     # ARCH: arm64 or amd64

Only stdlib is used: the CI container has python3 but no python-apt.
"""

import gzip
import json
import re
import sys
import urllib.request

BASE = "https://ppa.launchpadcontent.net/ubuntu-toolchain-r/test/ubuntu"
SUITE = "bionic"
WANTED = (
    "gcc-14-base",
    "libgcc-14-dev",
    "libstdc++-14-dev",
    "libstdc++6",
    "libgcc-s1",
)
# A real libstdc++-14-dev is ~5 MB; a transitional stub is a few hundred bytes.
MIN_REAL_SIZE = 20000


def version_key(version):
    """Sort Debian-ish versions by leading integers, then lexically.

    Enough for choosing between 14.3.0 and 16-20260315 in the same PPA; a full
    dpkg --compare-ver implementation is intentionally avoided here.
    """
    nums = [int(n) for n in re.findall(r"\d+", version)[:4]]
    return (nums + [0] * 4)[:4] + [version]


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("arm64", "amd64"):
        sys.exit("usage: ppa_debs.py arm64|amd64")
    arch = sys.argv[1]
    url = f"{BASE}/dists/{SUITE}/main/binary-{arch}/Packages.gz"
    with urllib.request.urlopen(url, timeout=120) as response:
        raw = gzip.decompress(response.read()).decode("utf-8", "replace")

    found = []
    for block in re.split(r"\n\s*\n", raw):
        fields = {}
        for line in block.splitlines():
            if ": " in line:
                key, value = line.split(": ", 1)
                fields[key] = value
        name = fields.get("Package")
        if name not in WANTED:
            continue
        filename = fields.get("Filename", "")
        if not filename.endswith(f"_{arch}.deb"):
            continue
        try:
            size = int(fields.get("Size", "0"))
        except ValueError:
            continue
        if size < MIN_REAL_SIZE:
            continue  # transitional stub
        if not fields.get("SHA256"):
            continue
        found.append(
            {
                "package": name,
                "version": fields["Version"],
                "path": filename,
                "sha256": fields["SHA256"],
                "size": size,
            }
        )

    selected = {}
    for item in found:
        current = selected.get(item["package"])
        if current is None or version_key(item["version"]) > version_key(current["version"]):
            selected[item["package"]] = item

    missing = [name for name in WANTED if name not in selected]
    if missing:
        sys.exit(f"PPA Packages index has no real deb for: {', '.join(missing)}")

    manifest = {
        "source": f"{BASE} {SUITE}/main/binary-{arch}",
        "arch": arch,
        "packages": [selected[name] for name in WANTED],
    }
    json.dump(manifest, sys.stdout, indent=2, sort_keys=True)
    print()


if __name__ == "__main__":
    main()
