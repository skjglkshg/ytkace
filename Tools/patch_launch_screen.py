#!/usr/bin/env python3
"""Configure the bundled iOS launch screen before signing the app."""

import plistlib
import subprocess
import sys
from pathlib import Path


def patch_launch_screen(app):
    info_path = app / "Info.plist"
    info = plistlib.loads(info_path.read_bytes())
    storyboard = Path(__file__).resolve().parents[1] / "Resources" / "YTKACELaunch.storyboard"
    if not (app / "LaunchImageStoryboardCairo.png").is_file():
        raise SystemExit("The bundled launch logo is missing")

    subprocess.run(
        [
            "xcrun", "--sdk", "iphoneos", "ibtool",
            "--target-device", "iphone", "--target-device", "ipad",
            "--minimum-deployment-target", info["MinimumOSVersion"],
            "--compile", str(app / (storyboard.stem + ".storyboardc")),
            str(storyboard),
        ],
        check=True,
    )
    info["UILaunchStoryboardName"] = storyboard.stem
    info["UIStatusBarStyle"] = "UIStatusBarStyleLightContent"
    info_path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY, sort_keys=False))


if __name__ == "__main__":
    patch_launch_screen(Path(sys.argv[1]))
