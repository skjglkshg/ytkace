#!/usr/bin/env python3
"""Configure the bundled iOS launch screen before signing the app."""

import plistlib
import shutil
import subprocess
import sys
from pathlib import Path


def prepare_launch_logo(app):
    for scale in ("", "@2x", "@3x"):
        original = app / f"LaunchImageStoryboardCairo{scale}.png"
        logo = app / f"YTKACELaunchLogo{scale}.png"
        if not original.is_file():
            if not scale:
                raise SystemExit("The bundled launch logo is missing")
            continue

        with original.open("rb") as handle:
            is_optimized = handle.read(16)[12:16] == b"CgBI"
        if is_optimized:
            subprocess.run(
                ["xcrun", "--sdk", "iphoneos", "pngcrush",
                 "-q", "-revert-iphone-optimizations", str(original), str(logo)],
                check=True,
            )
        else:
            shutil.copyfile(original, logo)

        with logo.open("rb") as handle:
            header = handle.read(16)
        if not header.startswith(b"\x89PNG\r\n\x1a\n") or header[12:16] != b"IHDR":
            raise SystemExit(f"The launch logo is not a standard PNG: {logo.name}")


def patch_launch_screen(app):
    info_path = app / "Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    storyboard = Path(__file__).resolve().parents[1] / "Resources" / "YTKACEOLEDLaunch.storyboard"
    prepare_launch_logo(app)
    subprocess.run(["bash", str(storyboard.parents[1] / "Tools" / "probe_launch_catalog.sh"), str(app)], check=True)

    compiled = app / (storyboard.stem + ".storyboardc")
    subprocess.run(
        [
            "xcrun", "--sdk", "iphoneos", "ibtool",
            "--target-device", "iphone", "--target-device", "ipad",
            "--minimum-deployment-target", info["MinimumOSVersion"],
            "--compile", str(compiled),
            str(storyboard),
        ],
        check=True,
    )
    if not (compiled / "Info.plist").is_file() or not any(
        b"YTKACELaunchLogo.png" in nib.read_bytes() for nib in compiled.glob("*.nib")
    ):
        raise SystemExit("The compiled launch storyboard is missing the launch logo reference")

    info["UILaunchStoryboardName"] = storyboard.stem
    info["UIStatusBarStyle"] = "UIStatusBarStyleLightContent"
    info_path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY, sort_keys=False))


if __name__ == "__main__":
    patch_launch_screen(Path(sys.argv[1]))
