"""Verify the development-only packaging gate without a device or Xcode."""
from pathlib import Path
import os
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class FlexPackaging(unittest.TestCase):
    def test_embedding(self):
        src = (ROOT / "Scripts/sideload-repack.sh").read_text()
        block = src[src.index("# Embed before"):src.index("# Optional Open in")]
        self.assertLess(src.index(block), src.index("sign-bundle.sh"))
        self.assertNotIn("FLEX", src[:src.index(block)])
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp) / "Device.app"
            dest = app / "Frameworks/FLEX.framework"
            dest.parent.mkdir(parents=True)
            source = Path(tmp) / "FLEX.framework"
            source.mkdir()
            env = dict(os.environ, APP=str(app), YTKACE_FLEX_FRAMEWORK="")
            def package():
                return subprocess.run(["bash", "-eu", "-c", block], env=env).returncode
            self.assertEqual(package(), 0)
            self.assertFalse(dest.exists())
            env["YTKACE_FLEX_FRAMEWORK"] = str(source)
            self.assertNotEqual(package(), 0)
            for name in ("Info.plist", "FLEX", "LICENSE.txt"):
                (source / name).write_text(name)
            self.assertEqual(package(), 0)
            self.assertEqual((dest / "FLEX").read_text(), "FLEX")
            self.assertTrue((dest / "LICENSE.txt").exists())
            self.assertNotEqual(package(), 0)

    def test_manual_load(self):
        settings = (ROOT / "Tweak/Settings/YTKACESettingsPages.mm").read_text()
        body = settings.split("static NSArray *YTKACEFlexRows(void) {")[1].split("\n}")[0]
        self.assertLess(body.index("fileExistsAtPath:"), body.index("YTKACEActionDetail"))
        self.assertLess(body.index("YTKACEActionDetail"), body.index("loadAndReturnError:"))
        self.assertIn("showExplorerFromScene:", body)
        self.assertNotIn("FLEX", (ROOT / "Makefile").read_text())

    def test_build_gate(self):
        workflow = (ROOT / ".github/workflows/build-ipa.yml").read_text()
        self.assertIn("default: false", workflow.split("include_flex:")[1].split("ipa_url:")[0])
        self.assertIn("if: inputs.include_flex", workflow)
        self.assertIn("Unexpected FLEX", workflow)
        self.assertIn("_FLEX.ipa", workflow)
        script = ROOT / "Scripts/build-flex.sh"
        self.assertRegex(script.read_text(), r"revision=[a-f0-9]{40}\n")
        subprocess.run(["bash", "-n", str(script)], check=True)
