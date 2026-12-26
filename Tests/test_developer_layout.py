"""Regression cases measured on the FLEX development build."""
import pathlib
import re
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
TWEAK = ROOT / "Tweak"


class DeveloperLayout(unittest.TestCase):
    def test_independent_switches(self):
        prefs = (TWEAK / "Runtime/Preferences.mm").read_text()
        header = (TWEAK / "Runtime/Preferences.h").read_text()
        ui = (TWEAK / "Settings/YTKACESettingsPages.mm").read_text()
        keys = re.findall(r'@"YTKACE\.Developer\.(\w+)"', prefs)
        self.assertEqual(len(set(keys)), 8)
        self.assertEqual(keys, re.findall(r'^    YTKACEDev(\w+),$', header, re.M))
        self.assertCountEqual(keys, re.findall(r'YTKACEDevKey\(YTKACEDev(\w+)\)', ui))
        self.assertIn('hasPrefix:@"YTKACE.Developer."', ui)
        register = prefs.split("static void RegisterDeveloperSwitches(void) {")[1].split("\n}")[0]
        self.assertLess(register.index("FLEX.framework/FLEX"), register.index("developmentMask"))
        self.assertIn("= @YES;", register)
        self.assertNotIn("setBool:", register)
        hooks = "\n".join((TWEAK / "Features" / name).read_text() for name in (
            "Interface/OverlayVisibilityHooks.mm", "Interface/SearchChipSpace.inc",
            "Interface/SubscriptionRecovery.inc", "Navigation/TabBarHooks.mm"))
        for key in keys:
            self.assertIn("YTKACEDev" + key, hooks)
        self.assertIn('@"dev-active"', (TWEAK / "Features/Downloads/DownloadLog.mm").read_text())

    def test_measurements(self):
        code = r"""
#include "Tweak/Features/Interface/HomeThumbnailGeometry.hpp"
#include "Tweak/Features/Interface/SearchChipSpace.hpp"
#include "Tweak/Features/Navigation/ShortsBackdrop.hpp"
#include <cassert>
#include <initializer_list>
int main() {
    using namespace home_thumbnail;
    // 7 search rows: ID arrives on a subsequent pass after first presentation.
    for (double top : {0.,650.,745.3,708.3,732.3,708.7,716.3}) {
        assert(!searchCanSize(top,768,true,false));
        assert(firstSearchPass(top,768,.004,false,top>650,true));
        assert(!firstSearchPass(top,768,.004,false,false,false));
        assert(!firstSearchPass(top,768,.004,true,false,true));
        assert(!firstSearchPass(top,768,.25,false,false,true));
    }
    assert(!firstSearchPass(-1,768,.003,false,false,true));
    assert(!firstSearchPass(230,768,.003,false,true,true));
    assert(settled(402,502.667,650,226,373.333));
    assert(!settled(402,502.667,650,226,329));
    assert(trimmedRow(402,345,226,321)==337);
    assert(trimmedRow(402,345,226,321,true)==329);
    assert(trimmedRow(402,322,226,298,true)==306);
    assert(trimmedRow(402,322,226,314,true)==322);
    assert(safePadding(345,329,321,226,226,false,16,true));
    assert(!safePadding(345,329,321,226,226,false,16,false));
    assert(!safePadding(345,329,321,226,226,true,16,true));
    assert(!safePadding(345,329,321,221,226,false,16,true));
    assert(!safePadding(345,329,326,226,226,false,16,true));
    assert(emptyStrip(402,8,402,0,0));
    assert(!emptyStrip(402,24,402,0,0));
    assert(!emptyStrip(278,8,402,0,0));
    assert(!emptyStrip(402,8,402,3,0));
    using search_chips::refreshRemainder;
    assert(refreshRemainder(106,106,0,3,-3,3,true)==3);
    assert(refreshRemainder(106,106,0,3,0,0,true)==3);
    assert(!refreshRemainder(106,106,0,3,-3,3,false));
    assert(!refreshRemainder(106,106,0,3,40,3,true));
    assert(!refreshRemainder(106,106,0,3,-30,3,true));
    assert(!refreshRemainder(106,106,8,0,0,0,true));
    assert(!refreshRemainder(106,106,0,44,-44,44,true));
    using shorts_backdrop::intersectsDot;
    assert(intersectsDot(402,168,-5,12,12));
    assert(intersectsDot(402,0,-10,20,20));
    assert(!intersectsDot(402,168,-12,12,12));
    assert(!intersectsDot(402,168,60,12,12));
    assert(!intersectsDot(402,168,-10,72,24));
    assert(!intersectsDot(402,404,-5,12,12));
}
"""
        with tempfile.TemporaryDirectory() as folder:
            exe = pathlib.Path(folder) / "layout"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                            "-x", "c++", "-", "-o", str(exe)], input=code,
                           cwd=ROOT, text=True, check=True)
            subprocess.run([str(exe)], check=True)
