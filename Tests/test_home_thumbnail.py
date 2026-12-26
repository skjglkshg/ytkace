"""Exercise the same size gates and target height as the Home layout hook."""
import pathlib
import subprocess
import tempfile
import unittest


class HomeThumbnailTest(unittest.TestCase):
    def test_compact_toggle_is_independent_and_opt_in(self):
        root = pathlib.Path(__file__).resolve().parents[1]
        key = '"YTKACE.Preference.Feed.HomeCompactSpacing"'
        defaults = (root / "Tweak/Runtime/Preferences.mm").read_text()
        settings = (root / "Tweak/Settings/YTKACESettingsPages.mm").read_text()
        hooks = (root / "Tweak/Features/Interface/OverlayVisibilityHooks.mm").read_text()
        self.assertIn(key + ": @NO", defaults)
        self.assertEqual(settings.count(key), 1)
        self.assertIn("CompactHomeKey = @" + key, hooks)
        for language in ("ja", "en"):
            strings = (root / f"Resources/YTKACE.bundle/{language}.lproj/Localizable.strings").read_text()
            self.assertEqual(strings.count('"Reduce Spacing Between Home Videos" ='), 1)
        trim = hooks.split("static void TrimHomePadding(", 1)[1].split("\n}", 1)[0]
        self.assertIn("YTKACEFeatureEnabled(CompactHomeKey)", trim)
        self.assertIn("YTKACEIsHomeThumbnailFeed(feed)", trim)
        self.assertNotIn("HomeThumbFeed(", trim)
        change = hooks.split("if ([key isEqualToString:CompactHomeKey] || bylineChanged)", 1)[1].split("return;", 1)[0]
        self.assertIn("ReleaseHomePadding(", change)
        self.assertIn("RefreshHomeExtent(", change)
        self.assertNotIn("RestoreHomeThumb(", change)

    def test_search_filter_height_and_view_share_setting(self):
        code = (pathlib.Path(__file__).resolve().parents[1] /
                "Tweak/Features/Interface/ContentVisibilityHooks.mm").read_text()
        row = code.split("static BOOL YTKACESearchChipRow(", 1)[1].split("\n}", 1)[0]
        self.assertIn("YTChipCloudCollectionViewController", row)
        self.assertIn('isEqualToString:@"SEARCH"', row)
        self.assertIn("YTSearchResultsViewController", row)
        for function in ("YTKACEActiveSubheaderView", "YTKACETotalHeaderHeight", "YTKACEEnableSubheaderBar"):
            body = code.split(" " + function + "(", 1)[1].split("\n}", 1)[0]
            self.assertIn("YTKACEHideTopics()", body)
            self.assertIn("YTKACESearchChipRow(", body)
        height = code.split("static double YTKACETotalHeaderHeight(", 1)[1].split("\n}", 1)[0]
        self.assertIn("subheader = 0.0", height.split("YTKACESearchChipRow(", 1)[1])
        self.assertIn("receiver, selector, parent, header, subheader", height)

    def test_card_geometry(self):
        source = r"""
#include "Tweak/Features/Interface/HomeThumbnailGeometry.hpp"
#include <cassert>
using namespace home_thumbnail;
int main() {
    assert(work(0,false,false,false,true,false) == Work::inspect);
    assert(work(0,false,false,false,true,true) == Work::wait);
    assert(work(0,true,false,false,false,false) == Work::inspect);
    assert(work(0,true,false,false,false,true) == Work::wait);
    assert(work(1,false,false,false,false,false) == Work::inspect);
    assert(work(298,false,true,true,false,false) == Work::inspect);
    assert(work(298,false,true,true,false,true) == Work::wait);
    assert(reserve(.008,400,874,false));
    assert(reserve(.5,880,874,false));
    assert(reserve(.1,400,874,false));
    assert(reserve(.057,864.7,874,false));
    assert(reserve(.054,693.7,768,false));
    assert(reserve(.001,-543.7,874,false));
    assert(reserve(.001,-595.3,768,false));
    assert(reserve(1.37,-595.3,768,false,true));
    assert(!reserve(1.37,-595.3,768,true,true));
    assert(!reserve(.5,400,874,false));
    assert(!reserve(.008,-900,874,false));
    assert(!reserve(.008,400,874,true));
    assert(!reserve(.008,1800,874,false));
    assert(searchCanSize(106,768,false,false));
    assert(searchCanSize(790,768,true,false));
    assert(!searchCanSize(106,768,true,false));
    assert(!searchCanSize(751.3,768,true,false));
    assert(!searchCanSize(456.3,768,true,false));
    assert(!searchCanSize(-97.7,768,false,false));
    assert(!searchCanSize(810,768,false,true));
    assert(!searchCanSize(NAN,768,false,false));
    assert(!searchCanSize(0,0,false,false));
    unsigned elapsed = 0;
    for (unsigned i = 0; i < 4; ++i) {
        assert(rebindAttempt(i, true));
        elapsed += retryDelay(rebindAttempt(i, true));
    }
    assert(elapsed >= 180 && elapsed < 350);
    assert(!rebindAttempt(4, true) && !rebindAttempt(0, false));
    assert(retryDelay(0)==0 && retryDelay(1)==16);
    assert(work(0,false,true,false,false,false) == Work::inspect);
    assert(work(0,false,false,true,false,true) == Work::wait);
    assert(work(0,false,false,false,false,true) == Work::resize);
    assert(work(NAN,false,false,false,false,true) == Work::wait);
    std::string_view key;
    assert(collectID("https://i.ytimg.com/vi/short/x.jpg",key) && key.empty());
    assert(collectID("https://i.ytimg.com/vi/12345678901a/x.jpg",key) && key.empty());
    assert(collectID("https://i.ytimg.com/vi_webp/a-1_B567890/x.webp",key));
    assert(key == "a-1_B567890");
    assert(collectID("https://i.ytimg.com/vi/a-1_B567890/x.jpg",key));
    assert(!collectID("https://i.ytimg.com/vi/12345678901/x.jpg",key));
    assert(!validID("1234567890/"));
    assert(usableDownload(1280,720,true));
    assert(!usableDownload(120,90,true));
    assert(!usableDownload(320,180,true));
    assert(usableDownload(320,180,false));
    assert(!usableDownload(720,1280,true));
    assert(!usableDownload(320,240,false));
    assert(!usableDownload(4096,2304,true));
    assert(narrowArtwork(402,322,0,0,181,226.33));
    assert(narrowArtwork(402,302,110.5,0,181,226));
    assert(!narrowArtwork(402,322,0,0,402,226));
    assert(!narrowArtwork(402,599,0,0,181,226));
    assert(!narrowArtwork(402,322,0,80,181,226));
    assert(!narrowArtwork(402,322,0,0,72,90));
    assert(!narrowArtwork(402,322,NAN,0,181,226));
    // Recorded rows, including the two-line title and a second pass.
    assert(trimmedRow(402,322,226.3,298)==314);
    assert(trimmedRow(402,345,226.3,321)==337);
    assert(trimmedRow(402,314,226.3,298)==314);
    assert(trimmedRow(402,650,503,626)==650);
    // Empty metadata still reserves a row on some Home videos. Keep
    // 16 points after the last visible line, never clip a real control.
    for (double natural : {322.,337.,345.,362.}) {
        double target = trimmedRow(402,natural,226.3,298);
        double cut = natural - target;
        assert(target == 314);
        for (int i=0; i<100; ++i) {
            assert(listHeight(402,natural,402,natural,cut)==target);
            assert(listHeight(402,natural,402,target,cut)==target);
            assert(compactExtent(402,natural,402,target,cut));
            assert(rendererFits(402,natural,0,0,402,target,cut));
            assert(rendererFits(402,natural,0,0,402,natural,cut));
            assert(safePadding(natural,target,298,226.3,226.3,false,cut));
            assert(!safePadding(natural,target,321,226.3,226.3,false,cut));
            assert(!safePadding(natural,target,298,221,226.3,false,cut));
        }
    }
    assert(trimmedRow(402,386,226.3,298)==386);
    assert(trimmedRow(402,345,226.3,334)==345);
    assert(trimmedRow(402,322,221,298)==322);
    assert(trimmedRow(402,345,226.3,NAN)==345);
    assert(listHeight(402,322,402,322,200)==322);
    assert(listHeight(402,302,402,302)==294);
    assert(listHeight(402,302,402,294)==294);
    assert(listHeight(402,322,402,342)==342);
    assert(listHeight(402,322,390,322)==322);
    // Keep the original renderer even if Texture constrains it a second
    // time to the shortened list height. Reuse and rotation invalidate it.
    for (double natural : {302.,318.,322.,329.33,345.}) {
        double list = listHeight(402,natural,402,natural);
        assert(compactExtent(402,natural,402,list));
        assert(listHeight(402,natural,402,list) == list);
        assert(rendererFits(402,natural,0,0,402,natural));
        assert(rendererFits(402,natural,0,0,402,list));
        assert(safePadding(natural,list,natural-24,226,226,false));
        assert(!safePadding(natural,list,natural-24,221,226,false));
        assert(!safePadding(natural,list,natural-24,226,226,true));
        assert(!compactExtent(402,natural,402,natural));
        assert(!compactExtent(402,natural,390,list));
        assert(!rendererFits(402,natural,0,0,402,list-8));
        assert(!rendererFits(402,natural,0,12,402,list));
        assert(!rendererFits(402,natural,0,0,390,list));
    }
    assert(!rendererFits(402,322,0,0,402,NAN));
    assert(safePadding(302,294,278,226,226,false));
    assert(!safePadding(302,294,278,226,226,true));
    assert(!safePadding(322,314,292,221,226,false));
    assert(!safePadding(302,294,282,226,226,false));
    assert(!safePadding(302,294,-1,226,226,false));
    assert(canTransfer(true,true,true,402,402));
    assert(!canTransfer(false,true,true,402,402));
    assert(!canTransfer(true,false,true,402,402));
    assert(!canTransfer(true,true,false,402,402));
    assert(!canTransfer(true,true,true,402,390));
    assert(!canTransfer(true,true,true,402,NAN));
    assert(canRestore(true,true,"a-1_B567890","a-1_B567890"));
    assert(!canRestore(false,true,"a-1_B567890","a-1_B567890"));
    assert(!canRestore(true,false,"a-1_B567890","a-1_B567890"));
    assert(!canRestore(true,true,"a-1_B567890","a-1_B567891"));
    assert(!canRestore(true,true,"",""));
    assert(trimPadding(402,322,226,298));
    assert(trimPadding(402,302,226.33,278.33));
    assert(!trimPadding(402,314,226,298));
    assert(!trimPadding(402,322,226,314));
    assert(!trimPadding(402,599,503,575));
    assert(!trimPadding(402,322,226,-1));
    assert(sameCard(402,322,402,322.3));
    assert(!sameCard(402,322,402,314));
    assert(!sameCard(402,322,402,342));
    assert(!sameCard(402,322,390,322));
    assert(landscapeSource(1280,720));
    assert(landscapeSource(480,270));
    assert(landscapeSource(640,359));
    assert(!landscapeSource(720,1280));
    assert(!landscapeSource(402,502));
    assert(!landscapeSource(0,0));
    assert(!landscapeSource(320,240));
    assert(!landscapeSource(32,18));
    assert(!landscapeSource(NAN,720));
    assert(!landscapeSource(1280,INFINITY));
    assert(check(false,false,true,true,0) == Check::retry);
    assert(check(false,true,true,false,1) == Check::retry);
    assert(check(false,true,false,true,1) == Check::retry);
    assert(check(true,true,true,true,0) == Check::revert);
    assert(check(false,true,true,false,3) == Check::retry);
    assert(check(false,true,true,false,5) == Check::revert);
    assert(check(false,true,true,true,3) == Check::accept);
    assert(fillsRow(402,402,226));
    assert(!fillsRow(402,181,226));
    assert(!fillsRow(402,402,503));
    assert(candidate(402,402,598,0,0,402,502.5,true,true,false));
    assert(candidate(390,390,536,12,8,366,457.5,true,true,false));
    assert(candidate(402,402,606,0,0,402,502.667,true,true,false));
    assert(settled(402,502.667,606,226,329.33));
    assert(!settled(402,502.667,606,226,606));
    assert(!settled(402,502.667,606,502.667,329));
    assert(!settled(402,502.667,606,226,226));
    assert(!settled(402,502.667,606,NAN,329));
    // 21.51.1 portrait row, including the badge-to-preview transition.
    assert(candidate(402,402,579,0,0,402,502.667,true,true,false));
    assert(settled(402,502.667,579,226,302));
    assert(!settled(402,502.667,579,226,579));
    assert(retryTap(true,true,true,false,true));
    assert(!retryTap(false,true,true,false,true));
    assert(!retryTap(true,false,true,false,true));
    assert(!retryTap(true,true,false,false,true));
    assert(!retryTap(true,true,true,true,true));
    assert(!retryTap(true,true,true,false,false));
    assert(height(402) == 226.125);
    assert(height(384) == 216);
    assert(!candidate(402,402,322,0,0,402,226,true,true,false));
    assert(!candidate(402,160,275,8,5,144,180,true,true,false));
    assert(!candidate(402,402,598,0,0,402,502.5,false,true,false));
    assert(!candidate(402,402,598,0,0,402,502.5,true,false,false));
    assert(!candidate(402,402,598,0,0,402,502.5,true,true,true));
    assert(!candidate(402,402,502,0,0,402,502,true,true,false));
    assert(!candidate(402,402,598,0,0,402,NAN,true,true,false));
    assert(forcedPortrait(402,502.5,402,502,502));
    assert(!forcedPortrait(402,502.5,402,0,1000));
    assert(!forcedPortrait(402,502.5,402,226,226));
    assert(!forcedPortrait(402,502.5,320,502,502));
    assert(!forcedPortrait(402,502.5,402,640,640));
}
"""
        with tempfile.TemporaryDirectory() as directory:
            binary = pathlib.Path(directory) / "home"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                            "-x", "c++", "-", "-o", str(binary)],
                           cwd=pathlib.Path(__file__).resolve().parents[1],
                           check=True, input=source, text=True)
            subprocess.run([str(binary)], check=True)
