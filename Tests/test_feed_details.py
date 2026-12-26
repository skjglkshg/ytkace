"""Home metadata, Search chip reservations and channel-only reel layout."""
import json
import pathlib
import re
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
UI = ROOT / "Tweak/Features/Interface"


class FeedDetails(unittest.TestCase):
    def test_preference_and_binding_lifetime(self):
        hooks = (UI / "OverlayVisibilityHooks.mm").read_text()
        byline = (UI / "HomeByline.inc").read_text()
        key = '"YTKACE.Preference.Feed.HomeShortenChannelName"'
        defaults = (ROOT / "Tweak/Runtime/Preferences.mm").read_text()
        settings = (ROOT / "Tweak/Settings/YTKACESettingsPages.mm").read_text()
        self.assertIn(key + ": @NO", defaults)
        self.assertEqual(settings.count(key), 1)
        self.assertIn("ShortenHomeKey = @" + key, hooks)
        for lang in ("en", "ja"):
            strings = (ROOT / f"Resources/YTKACE.bundle/{lang}.lproj/Localizable.strings").read_text()
            for title in ("Shorten Long Channel Names on Home", "Shorten only the channel name with an ellipsis to keep the view count and upload time on one line."):
                self.assertIn('@"' + title + '"', settings)
                self.assertEqual(strings.count('"' + title + '" ='), 1)
        self.assertNotIn("CompactHomeKey", byline)
        self.assertIn("shorten && !search && !state.verifying", hooks)
        self.assertIn("YTKACEIsHomeThumbnailFeed(feed)", hooks)
        self.assertIn("if (byline && (reuse || !cell.window", hooks)
        self.assertIn("shortenedHomeCells.allObjects", hooks)
        self.assertIn("if (RestoreHomeByline(cell)) RefreshHomeExtent(saved.feed)", hooks)
        self.assertIn("isEqualToAttributedString:saved.shortened", byline)
        self.assertIn("rangeOfComposedCharacterSequenceAtIndex:", byline)
        self.assertIn("appendAttributedString:suffix", byline)
        self.assertNotIn("setNumberOfLines:", byline)
        self.assertIn('withString:@"…"', byline)

    def test_count_and_time_preserved(self):
        # The expression uses the common ICU/Python regexp subset.
        code = (UI / "HomeByline.inc").read_text()
        def literal(name):
            line = next(x for x in code.splitlines() if "NSString *" + name + " =" in x)
            return json.loads(line[line.index('@"')+1:line.index('";')+1])
        sep = literal("separator")
        pattern = re.compile(sep + literal("count") + sep + literal("age") + r"[\s\u200E\u200F]*$", re.I)
        for name, suffix in [
            ("ONE PIECE 公式 YouTube チャンネル", "  ▷2.7万   3 時間前"),
            ("公式チャンネル 2026", "\u00a0\ufffc\u2009\ufffc2.7万  3時間前"),
            ("Channel 101", " • 1,234 views • 2 days ago"),
            ("長いチャンネル名", " \ue001 1.2億 回視聴 · 1 か月前"),
            ("🏳️‍🌈家族チャンネル", " ▷2994  6 時間前"),
            ("Studio 7", " · 1.1M views · 1 year ago"),
        ]:
            match = pattern.search(name + suffix)
            self.assertIsNotNone(match)
            self.assertEqual(match.group(), suffix)
            self.assertEqual(match.start(), len(name))
        for text in ["3 時間前", "長い動画のタイトルに 2026 が入る", "ライブ 402 人が視聴中",
                     "ニュース · 3 時間前", "Title • 1.2M views", "0:37"]:
            self.assertIsNone(pattern.search(text))

    def test_search_scope(self):
        hooks = (UI / "ContentVisibilityHooks.mm").read_text()
        fix = (UI / "SearchChipSpace.inc").read_text()
        self.assertIn("if (state.results) UpdateSearchChipSpace(feed)", hooks)
        self.assertIn("YTKACESearchChipRow(owner, receiver)", hooks)
        self.assertIn("YTKACEHideTopics()", fix)
        self.assertIn("YTSearchResultsViewController", fix)
        self.assertIn("primary && primary != feed", fix)
        self.assertIn("searchChipMarker", fix)
        self.assertIn("feed.refreshControl.refreshing", fix)
        self.assertIn("if (allowDeferral && feed.window", fix)
        self.assertIn("!objc_getAssociatedObject(feed, &searchChipPending)", fix)
        self.assertIn("UpdateSearchChipSpace(list, NO)", fix)
        self.assertNotIn("HomeTabsHidden", fix)
        self.assertNotIn("reloadData", fix)

    def test_channel_rail_order(self):
        code = (ROOT / "Tweak/Features/Navigation/TabBarHooks.mm").read_text()
        arrival = code.split("static void PrepareArrivingShort(", 1)[1].split("\n}", 1)[0]
        self.assertLess(arrival.index("!shortsReplacement"), arrival.index("YTKACEPrepareChannelRail(child)"))
        self.assertLess(arrival.index("YTKACEPrepareChannelRail(child)"), arrival.index("YTKACEPrepareReelSpacing(child)"))
        self.assertNotIn("layoutIfNeeded", arrival)
        self.assertNotIn("contentOffset =", arrival)

    def test_geometry(self):
        source = r"""
#include "Tweak/Features/Interface/HomeThumbnailGeometry.hpp"
#include "Tweak/Features/Interface/SearchChipSpace.hpp"
#include <cassert>
#include <initializer_list>
int main() {
    using namespace home_thumbnail;
    for (bool compact : {false, true}) for (bool shorten : {false, true}) {
        assert(inspectDetails(compact, false, shorten) == (compact || shorten));
        assert(inspectDetails(compact, true, shorten) == shorten);
        double row = shorten ? 322 : 338;
        double end = shorten ? 298 : 314;
        double result = compact ? trimmedRow(402, row, 226, end) : row;
        assert(result - end == (compact ? 16 : 24));
        assert(trimmedRow(402, result, 226, end) == (compact ? result : row-8));
    }
    assert(bylineBox(402,56,55.7,290,32));
    assert(bylineBox(402,56,35.7,290,32));
    assert(!bylineBox(402,56,11.7,290,40));
    assert(!bylineBox(402,56,55.7,290,16));
    assert(!bylineBox(402,56,55.7,45,32));
    assert(!bylineBox(402,56,55.7,390,32));
    using namespace search_chips;
    assert(pinned(-106,106,false));
    assert(!pinned(-106,106,true));
    assert(!pinned(-106,44,false));
    assert(!pinned(190,44,false));
    assert(reserved(106,0,44,106,44) == 44);
    assert(reserved(106,0,44,62,44) == 0);
    assert(reserved(106,106,0,44,0) == 44);
    assert(reserved(106,106,0,0,44) == 0);
    assert(reserved(106,62,0,44,0) == 0);
    assert(reserved(106,62,0,106,44) == 0);
    assert(reserved(106,106,0,48,60) == 48);
    assert(reserved(106,106,0,15,0) == 0);
    assert(reserved(106,106,0,96,0) == 0);
    assert(reserved(106,106,0,NAN,44) == 0);
    assert(reserved(106,106,0,44,44) == 44);
    // Aligned list and first cell, toolbar plus hidden reservation.
    for (double measured : {0.,48.,60.}) {
        assert(correction(106,106,0,92,measured,0,44)==92);
        assert(correction(106,106,0,92,measured,92,44)==92);
        assert(correction(106,106,0,44,measured,92,44)==44);
        assert(correction(106,106,0,0,measured,92,44)==0);
    }
    assert(std::abs(correction(106,106,0,91.67,0,0,44)-91.67)<.001);
    assert(correction(106,106,0,92,0,0,48)==92);
    assert(correction(106,106,0,96,0)==0);
    assert(correction(106,106,0,106,0)==0);
    assert(correction(106,106,0,92,52)==0);
    assert(correction(106,92,0,92,0)==0);
    assert(correction(106,106,12,92,0)==0);
    assert(correction(106,106,0,92,0,0,62)==0);
    assert(!pinned(-92,92,true));
    assert(!attaching(106,106,0,92,-135,92));
    // First paint: the list has moved below the bar, but its offset
    // is still the old full-screen top. Correct both in one layout.
    double gap = correction(106,106,0,44,0);
    assert(gap == 44 && attaching(106,106,0,44,-106,gap));
    assert(44-gap == 0);
    assert(!attaching(106,106,0,44,56,gap));
    assert(!attaching(106,106,0,44,-145,gap));
    assert(!attaching(106,0,44,106,-120,gap));
    assert(!attaching(106,106,0,44,-106,0));
    // Post-refresh trace plus other header sizes, both with and
    // without the old adjustment still present.
    assert(pinned(56,-56,false) && !pinned(56,-56,true));
    for (double inset : {-56., -38., -64.}) {
        assert(correction(106,106,0,inset,0) == inset);
        assert(correction(106,106,0,inset,0,inset) == inset);
        assert(correction(96,96,0,inset+44,44,44) == inset+44);
    }
    assert(correction(106,106,0,0,44,44) == 0);
    assert(correction(106,106,0,44,44,44) == 44);
    assert(correction(106,106,0,0,0) == 0);
    assert(correction(106,0,0,-56,0) == 0);
    assert(correction(106,106,45,-56,0) == 0);
    assert(correction(106,106,0,-160,0) == 0);
    assert(correction(106,106,0,NAN,0) == 0);
    double native = 44, applied = native;
    for (int i=0; i<50; ++i) {
        const double measured = applied + (native-applied);
        applied = native - reserved(106,106,0,measured,44);
        assert(applied == 0);
    }
}
"""
        with tempfile.TemporaryDirectory() as folder:
            exe = pathlib.Path(folder) / "details"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror", "-x", "c++", "-", "-o", str(exe)],
                           input=source, cwd=ROOT, text=True, check=True)
            subprocess.run([str(exe)], check=True)
