"""Print a new release tag only when both version fields advance on main."""
import plistlib
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path


def version(value):
    if not re.fullmatch(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", value):
        raise ValueError("Expected a stable major.minor.patch version")
    return tuple(map(int, value.split(".")))


def next_tag(info, previous):
    display = info["CFBundleShortVersionString"]
    current = version(display)
    build = int(info["CFBundleVersion"])
    if build < 1:
        raise ValueError("CFBundleVersion must be positive")
    if previous is not None:
        ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
        channel = ET.fromstring(previous).find("channel")
        if channel.findtext(ns + "bundleIdentifier") != info["CFBundleIdentifier"]:
            raise ValueError("Unexpected app in published feed")
        item = channel.find("item")
        old = version(item.findtext(ns + "shortVersionString"))
        old_build = int(item.findtext(ns + "version"))
        if (current, build) == (old, old_build):
            return ""
        if current <= old or build <= old_build:
            raise ValueError("Increase both CFBundleShortVersionString and CFBundleVersion")
    return "v" + display


if __name__ == "__main__":
    previous = Path(sys.argv[1]).read_bytes() if len(sys.argv) > 1 else None
    print(next_tag(plistlib.loads(Path("Info.plist").read_bytes()), previous))
