#!/usr/bin/env python3
import re
import subprocess
import sys
from pathlib import Path

project = Path("AIYIMAS400Controller.xcodeproj/project.xcproj")
version_pattern = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")

if len(sys.argv) != 2 or not version_pattern.fullmatch(sys.argv[1]):
    sys.exit("Usage: python3 scripts/bump-macos-version.py X.Y.Z")

version = sys.argv[1]
source = project.read_text()
marketing_pattern = re.compile(r'("MARKETING_VERSION"\s*:\s*)"([^"]+)"')
build_pattern = re.compile(r'("CURRENT_PROJECT_VERSION"\s*:\s*)"([1-9][0-9]*)"')
marketing_versions = marketing_pattern.findall(source)
build_versions = build_pattern.findall(source)

if not marketing_versions or len(marketing_versions) != len(build_versions):
    sys.exit("Could not read the Xcode project versions.")

requested_version = tuple(map(int, version.split(".")))
current_versions = []
for _, current in marketing_versions:
    if not re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?", current):
        sys.exit(f"Invalid current project version: {current}")
    current_versions.append(tuple(map(int, (current + ".0").split(".")[:3])))

tags = subprocess.check_output(["git", "tag", "--list", "v*"], text=True).splitlines()
for tag in tags:
    if version_pattern.fullmatch(tag[1:]):
        current_versions.append(tuple(map(int, tag[1:].split("."))))

if requested_version < max(current_versions):
    sys.exit("The release version must be at least the current project and tagged versions.")

build_number = max(int(build) for _, build in build_versions) + 1
updated = marketing_pattern.sub(lambda match: f'{match[1]}"{version}"', source)
updated = build_pattern.sub(lambda match: f'{match[1]}"{build_number}"', updated)
project.write_text(updated)
print(f"Version {version}, build {build_number}")
