"""Exercise the same work limits, snapshot invalidation and menu bindings as the iOS hooks."""
import pathlib
import re
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]


class LayoutWorkTest(unittest.TestCase):
    def test_idle_scans_and_preferences(self):
        program = r"""
#include "Tweak/Runtime/LayoutWork.hpp"
#include <cassert>
static int reads = 0, calls = 0;
struct Flags { bool hidden; int version; };
static Flags load() { return {true, ++reads}; }
static int unrelated() { return ++calls; }
int main() {
    using namespace layout_work;
    auto saved = snapshot<load>(7, true);
    saved.hidden = false;
    assert(!saved.hidden);
    for (int i = 0; i < 10000; ++i) assert(snapshot<load>(7, true).hidden);
    assert(reads == 1);
    assert(snapshot<unrelated>(7,true) == 1);
    assert(snapshot<load>(8,true).version == 2);
    assert(snapshot<load>(8,false).version == 3);
    assert(snapshot<load>(8,true).version == 2);
    assert(snapshot<unrelated>(8,true) == 2);
    assert(startupDelay(true,0) == 0);
    double total = 0;
    for (unsigned i = 1; i < 28; ++i) {
        assert(startupDelay(false,i) == .35);
        assert(startupDelay(true,i) >= .05);
        total += startupDelay(true,i);
    }
    assert(total >= 8 && total < 10);
    for (int hz : {60,120}) {
        int scans = 0;
        double last = 0;
        for (int i = 0; i < hz; ++i) {
            double now = double(i)/hz;
            if (scanImages(!i,1000./hz,false,false,false,now-last)) { ++scans; last=now; }
        }
        assert(scans >= 9 && scans <= 10);
    }
    assert(scanImages(false,41,false,false,false,0));
    assert(scanImages(false,8,true,false,false,0));
    assert(scanImages(false,8,false,true,false,0));
    assert(scanImages(false,8,false,false,true,0));
    assert(!scanImages(false,8,false,false,false,.09));
}
"""
        with tempfile.TemporaryDirectory() as temp:
            exe = pathlib.Path(temp) / "layout"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror", "-x", "c++",
                            "-", "-o", str(exe)], input="#include <initializer_list>\n"+program,
                           text=True, cwd=ROOT, check=True)
            subprocess.run([str(exe)], check=True)

    def test_overlay_bindings(self):
        source = (ROOT / "Tweak/Features/Interface/OverlayVisibilityHooks.mm").read_text()
        fields = dict(re.findall(r'BOOL (\w+) = YTKACEFeatureEnabled\(@"YTKACE.Preference.Overlay.(\w+)"\)', source))
        bindings = re.findall(r'NSSelectorFromString\(@"(\w+)"\), &YTKACEOverlayOptions::(\w+)', source)
        expected = {
            "AutoplayHidden": ["autoplaySwitch", "autoplayButton"],
            "CaptionsButtonHidden": ["captionsButton", "closedCaptionsButton", "closedCaptionsOrSubtitlesButton"],
            "CastHidden": ["castButton", "playbackRouteButton"],
            "InfoCardsHidden": ["infoCardButton"],
            "WatermarkHidden": ["watermarkView", "featuredChannelWatermarkImageView"],
            "EndScreenHidden": ["endscreenView", "creatorEndscreenView"],
            "PlayPauseHidden": ["playPauseButton"],
            "MoreButtonHidden": ["overflowButton", "settingsButton"],
        }
        self.assertCountEqual([(selector, fields[field]) for selector, field in bindings],
                              [(selector, key) for key, names in expected.items() for selector in names])

    def test_invalidation_and_reuse(self):
        settings = (ROOT / "Tweak/Runtime/LayoutWork.hpp").read_text()
        for event in ("NSUserDefaultsDidChangeNotification", "YTKACEPreferencesDidChangeNotification",
                      "UIApplicationWillEnterForegroundNotification"):
            self.assertIn("addObserverForName:" + event, settings)
        shorts = (ROOT / "Tweak/Features/Shorts/ShortsHooks.mm").read_text()
        self.assertIn("shortsDownloadButtons = [NSHashTable weakObjectsHashTable]", shorts)
        self.assertEqual(shorts.count("download.tag = YTKACEShortsDownloadTag;"), 1)
        self.assertIn("[shortsDownloadButtons addObject:download]", shorts)
        self.assertIn("[other isDescendantOfView:downloadHost]", shorts)
        self.assertIn("other != download", shorts)
        self.assertIn("YTKACESetShortsHidden(receiver, NO)", shorts)
