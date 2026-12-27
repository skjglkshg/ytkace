"""FLEX measurements for the development feed controls."""
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class FeedExtras(unittest.TestCase):
    def test_slots_and_rebinding(self):
        source = r"""
#include "FeedExtras.hpp"
#include "HomeThumbnailGeometry.hpp"
#include "RowMotion.hpp"
#include <cassert>
int main() {
    using namespace feed_extras;
    assert(searchSlot(402,373,0,305,402,44,12,12,378,32));
    assert(searchSlot(402,374,0,298,402,52,12,12,378,40));
    assert(searchSlot(402,650,0,582,402,44,12,12,378,32));
    assert(!searchSlot(402,374,0,298,402,52,0,0,402,52));
    assert(!searchSlot(402,374,0,240,402,52,12,12,378,40));
    assert(!searchSlot(402,374,0,298,402,52,12,12,378,32));
    assert(detail("概要　本文",32) && detail("description, details",32));
    assert(detail("12 個のチャプター",40) && detail("3 chapters",40));
    assert(detail("チャプター数：12",40));
    assert(!detail("概要欄を見てください",32));
    assert(!detail("チャプター",32) && !detail("概要",40));
    assert(!detail("3 件の返信",40) && !detail("通常の動画",32));
    assert(community(true,true,true,true,402,52));
    assert(!community(false,true,true,true,402,52));
    assert(!community(true,false,true,true,402,52));
    assert(!community(true,true,false,true,402,52));
    assert(!community(true,true,true,false,402,52));
    assert(!community(true,true,true,true,402,105));
    assert(extent(402,373,402,373,44)==373);
    assert(extent(402,346,402,346,44)==346);
    assert(extent(402,650,402,650,44)==650);
    unsigned char strip[402*8*4]={};
    assert(blankPixels(strip,402*8));
    strip[sizeof(strip)-1]=255;
    assert(!blankPixels(strip,402*8));
    assert(!blankPixels(nullptr,402*8));
    assert(extent(402,374,402,374,52)==374);
    assert(extent(402,52,402,52,52)==0);
    assert(extent(402,329,402,373,44)==329);
    assert(extent(402,374,402,373,44)==374);
    assert(extent(380,373,402,373,44)==373);
    assert(extent(402,373,402,373,400)==373);
    int edge = 918 + 329;
    for (int j=0; j<4; ++j) {
        assert(home_thumbnail::emptyStrip(402,8,402,1247+8*j-edge,0));
        edge += 8;
    }
    assert(edge==1279);
    assert(!home_thumbnail::emptyStrip(402,8,402,0,3));
    assert(!home_thumbnail::emptyStrip(402,24,402,0,0));
    assert(row_motion::matches(28,7,true,false));
    assert(!row_motion::matches(28,6,true,false));
    assert(home_thumbnail::narrowArtwork(402,329,0,0,181,226));
    assert(!home_thumbnail::narrowArtwork(402,329,0,0,402,226));
    assert(!home_thumbnail::narrowArtwork(402,329,0,0,52,52));
}
"""
        with tempfile.TemporaryDirectory() as temp:
            executable = Path(temp) / "extras"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                            "-I", str(ROOT / "Tweak/Features/Interface"),
                            "-x", "c++", "-", "-o", str(executable)],
                           input=source, text=True, check=True)
            subprocess.run([str(executable)], check=True)

    def test_settings(self):
        prefs = (ROOT / "Tweak/Runtime/Preferences.mm").read_text()
        controls = (ROOT / "Tweak/Settings/YTKACESettingsPages.mm").read_text()
        hooks = (ROOT / "Tweak/Features/Interface/FeedExtras.inc").read_text()
        self.assertIn('@"YTKACE.Preference.Feed.SearchExtrasHidden": @NO', prefs)
        for key in ("Feed.SearchExtrasHidden", "Comments.CommunityHidden"):
            self.assertEqual(controls.count("YTKACE.Preference." + key), 1)
            self.assertIn("YTKACE.Preference." + key, hooks)
        for locale in ("en", "ja"):
            table = ROOT / f"Resources/YTKACE.bundle/{locale}.lproj/Localizable.strings"
            self.assertEqual(table.read_text().count('"Hide Search Result Details" ='), 1)
