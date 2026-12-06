#!/usr/bin/env python3
"""Set the bundled iOS launch storyboard's background to OLED black."""

import argparse
import plistlib
import struct
from pathlib import Path


MAGIC = b"NIBArchive"
SYSTEM_COLOR_KEY = b"UISystemColorName"
IGNORED_COLOR_KEY = b"YTKACEIgnoredTint"
VALUE_SIZES = {0: 1, 1: 2, 2: 4, 3: 8, 4: 0, 5: 0, 6: 4, 7: 8, 9: 0, 10: 4}


def read_integer(data, offset):
    value = 0
    for shift in range(0, 35, 7):
        byte = data[offset]
        offset += 1
        value |= (byte & 0x7F) << shift
        if byte & 0x80:
            return value, offset
    raise ValueError("Invalid integer in launch storyboard")


def object_reference(data, value):
    kind, start, end = value
    if kind != 10 or end - start != 4:
        raise ValueError("Expected an object reference in the launch storyboard")
    return struct.unpack_from("<I", data, start)[0]


def blacken_background(data):
    if not data.startswith(MAGIC):
        raise ValueError("Launch storyboard does not use NIBArchive")
    header = struct.unpack_from("<10I", data, len(MAGIC))
    version, _, object_count, object_offset, key_count, key_offset = header[:6]
    value_count, value_offset, _, class_offset = header[6:]
    if version != 1 or not 50 <= object_offset <= key_offset <= value_offset <= class_offset <= len(data):
        raise ValueError("Unsupported launch storyboard archive layout")

    object_ranges = []
    offset = object_offset
    for _ in range(object_count):
        _, offset = read_integer(data, offset)  # Class index.
        first_value, offset = read_integer(data, offset)
        count, offset = read_integer(data, offset)
        object_ranges.append((first_value, first_value + count))
    if offset != key_offset:
        raise ValueError("Invalid object table in launch storyboard")

    keys = []
    key_positions = []
    for _ in range(key_count):
        size, offset = read_integer(data, offset)
        key_positions.append(offset)
        keys.append(data[offset : offset + size])
        offset += size
    if offset != value_offset:
        raise ValueError("Invalid key table in launch storyboard")

    fields = []
    for _ in range(value_count):
        key, offset = read_integer(data, offset)
        kind = data[offset]
        offset += 1
        if kind == 8:
            size, offset = read_integer(data, offset)
        else:
            size = VALUE_SIZES[kind]
        fields.append((keys[key], (kind, offset, offset + size)))
        offset += size
    if offset != class_offset:
        raise ValueError("Invalid value table in launch storyboard")

    backgrounds = [value for key, value in fields if key == b"UIBackgroundColor"]
    if len(backgrounds) != 1:
        raise ValueError("Expected one launch storyboard background")
    first, last = object_ranges[object_reference(data, backgrounds[0])]
    color = dict(fields[first:last])
    name_field = color.get(SYSTEM_COLOR_KEY) or color.get(IGNORED_COLOR_KEY)
    if name_field is None:
        raise ValueError("Expected the standard launch storyboard background color")
    first, last = object_ranges[object_reference(data, name_field)]
    if not any(kind == 8 and data[start:end] == b"systemGray6Color" for _, (kind, start, end) in fields[first:last]):
        raise ValueError("Unknown launch storyboard background color")

    patched = bytearray(data)
    if SYSTEM_COLOR_KEY in color:
        if sum(key == SYSTEM_COLOR_KEY for key, _ in fields) != 1:
            raise ValueError("The launch storyboard shares the system background color key")
        start = key_positions[keys.index(SYSTEM_COLOR_KEY)]
        # Removing the recognized key lets UIKit decode the explicit RGB values.
        # Keep every field the same size to preserve offsets, logo, and layout.
        patched[start : start + len(SYSTEM_COLOR_KEY)] = IGNORED_COLOR_KEY
    for component in (b"UIRed", b"UIGreen", b"UIBlue"):
        for key, expected_kind in ((component, 6), (component + b"-Double", 7)):
            kind, start, end = color[key]
            if kind != expected_kind:
                raise ValueError("Invalid RGB components in launch storyboard")
            patched[start:end] = bytes(end - start)

    kind, start, end = color[b"NSRGB"]
    black_rgb = b"0.000 0.000 0.000"
    if kind != 8 or end - start != len(black_rgb):
        raise ValueError("Invalid RGB string in launch storyboard")
    patched[start:end] = black_rgb
    return bytes(patched)


def patch_launch_screen(app):
    info_path = app / "Info.plist"
    info_data = info_path.read_bytes()
    info = plistlib.loads(info_data)
    storyboard = app / (info["UILaunchStoryboardName"] + ".storyboardc")
    views = list(storyboard.glob("*-view-*.nib"))
    if len(views) != 1:
        raise ValueError("Expected one launch storyboard view")
    view = views[0]
    patched = blacken_background(view.read_bytes())

    info["UIStatusBarStyle"] = "UIStatusBarStyleLightContent"
    info_format = plistlib.FMT_BINARY if info_data.startswith(b"bplist00") else plistlib.FMT_XML
    view.write_bytes(patched)
    info_path.write_bytes(plistlib.dumps(info, fmt=info_format, sort_keys=False))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    args = parser.parse_args()
    try:
        patch_launch_screen(args.app)
    except (OSError, ValueError, IndexError, KeyError, struct.error) as error:
        parser.exit(1, f"Launch screen: {error}\n")
