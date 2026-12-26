"""Replay the two portrait watch layouts and verify hook boundaries."""
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
UI = ROOT / "Tweak/Features/Interface"


class WatchPager(unittest.TestCase):
    def test_portrait_pages(self):
        program = r"""
#include "WatchPager.hpp"
#include <cassert>
#include <initializer_list>
int main() {
    using namespace watch_pager;
    // Same 402pt screen, observed compact card and stock card.
    assert(target(402,402,346,82)==378);
    assert(target(402,402,350,82)==378);
    assert(!target(402,402,378,82));
    assert(!target(402,402,375,82));
    assert(!target(402,346,346,82));
    assert(!target(402,402,346,44));
    assert(!target(874,874,346,82));
    assert(!target(402,402,NAN,82));
    assert(!strip(402,1080,346,1));
    assert(!strip(402,1080,346,6));
    assert(!strip(402,510,346,3));
    assert(!strip(402,2000,346,3));
    for (double screen : {375.,390.,402.,440.}) {
        for (double viewport : {screen,screen-24}) {
            for (int count=2; count<=5; ++count) {
                double native = screen-56;
                double width = target(screen,viewport,native,82);
                double content = (native+8)*count+16;
                assert(width == screen-24 && strip(viewport,content,native,count));
                double right = viewport*count-content;
                assert(content+right-viewport == (count-1)*viewport);
                assert(page(-25,viewport,count)==0);
                assert(page(count*viewport+50,viewport,count)==count-1);
                for (int i=0; i<count; ++i) {
                    double x = viewport*i;
                    double left = origin(i,viewport,width)-x;
                    assert(page(x,viewport,count)==i);
                    assert(page(x+viewport*.49,viewport,count)==i);
                    assert((screen-viewport)/2+left==12);
                    assert(origin(i+1,viewport,width)-x>=viewport);
                    assert(origin(i-1,viewport,width)+width<=x);
                }
            }
        }
    }
}
"""
        with tempfile.TemporaryDirectory() as tmp:
            exe = pathlib.Path(tmp) / "pager"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror", "-x", "c++",
                            "-", "-o", str(exe)], input=program, cwd=UI, text=True, check=True)
            subprocess.run([str(exe)], check=True)

    def test_watch_scope_and_cleanup(self):
        src = (UI / "WatchPager.inc").read_text()
        for key in ("id_elements_video_metadata_carousel", "YTWatchNextResultsViewController",
                    "Overlay.CommentsHidden", "WatchPageSurface(s)", "WatchPageID(marker.accessibilityIdentifier)",
                    "pager.dots.userInteractionEnabled = NO", "s.pagingEnabled = self.paging",
                    "attempt < 2", "list.hasUncommittedUpdates"):
            self.assertIn(key, src)
        for key in ("contentOffset", "contentSize"):
            self.assertIn(f'addObserver:pager forKeyPath:@"{key}"', src)
            self.assertIn(f'removeObserver:self forKeyPath:@"{key}"', src)
        for forbidden in ("setDelegate:", "delegate =", "reloadData", "CADisplayLink", "CGAffineTransformMakeScale"):
            self.assertNotIn(forbidden, src)

    def test_home_measurement_lifetime(self):
        hooks = (UI / "ContentVisibilityHooks.mm").read_text()
        body = hooks.split("static void YTKACEHostCellLayout(", 1)[1].split("\n}", 1)[0]
        self.assertLess(body.index("YTKACEPrepareHomeCell"), body.index("OriginalContentHostCellLayout"))
        self.assertLess(body.index("OriginalContentHostCellLayout"), body.index("YTKACEHomeThumbnailCell"))
        source = (UI / "OverlayVisibilityHooks.mm").read_text()
        for key in ("ReleaseHomePadding(cell, YES)", "ForgetHomeExtent(owner)", "owner.feed != feed",
                    "node != ThumbnailCellNode(cell)", "owner.cut = size.height - target",
                    "EmptyHomeText(layer, textNode)", "cell.contentView.frame = frame"):
            self.assertIn(key, source)
