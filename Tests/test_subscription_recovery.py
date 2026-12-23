"""Exercise the iPhone subscriptions recovery predicates without an iOS runtime."""
import pathlib
import subprocess
import tempfile
import unittest


class SubscriptionRecoveryTest(unittest.TestCase):
    def test_filter_row_is_subtracted_only_once(self):
        source = (pathlib.Path(__file__).resolve().parents[1] /
                  "Tweak/Features/Interface/ContentVisibilityHooks.mm").read_text()
        hide = source.split("static BOOL YTKACESubsHideView(", 1)[1].split("\n}", 1)[0]
        self.assertNotIn("YTKACESubsChipRowKey", hide)
        header = source.split("static CGSize YTKACESubsHeaderSize(", 1)[1].split("// Voice search:", 1)[0]
        self.assertEqual(header.count("subs_geometry::withoutChips("), 1)
        self.assertIn("subs_geometry::channelTop(", header)
        self.assertIn("header.clipsToBounds = YES", header)
        self.assertNotIn("CGFloat y = 0.0;", header)
        self.assertIn("YTKACEStyleSubscriptionsHeader(receiver)", header)

    def test_portrait_geometry_and_scroll(self):
        source = r"""
#include "Tweak/Features/Interface/SubscriptionGeometry.hpp"
#include <cassert>
#include <initializer_list>
using namespace subs_geometry;
int main() {
    assert(withoutChips(148,100,48) == 100);
    assert(withoutChips(100,100,48) == 100);
    assert(withoutChips(52,100,48) == 52);
    for (int h : {100, 52, 21, 2, 0}) {
        assert(channelTop(h-148,h,100,48) == h-100);
        assert(channelTop(h-100,h,100,48) == h-100);
    }
    assert(channelTop(-37,52,100,48) == -37);
    // Stale column, full parent, and a different-size phone.
    assert(staleColumn(402, 62, 278, 62, 278));
    assert(staleColumn(402, 0, 402, 62, 278));
    assert(staleColumn(390, 59, 272, 60, 270));
    assert(!staleColumn(402, 0, 402, 0, 402));
    assert(!staleColumn(402, 0, 402, 0, 0));
    assert(!staleColumn(402, 62, 278, 0, 402));
    // Tabs in transition, a left-side drawer and normal margins.
    assert(!staleColumn(402, 0, 278, 0, 278));
    assert(!staleColumn(402, 40, 278, 62, 278));
    assert(!staleColumn(402, 16, 370, 16, 370));
    assert(!staleColumn(402, 62, 278, 88, 226));
    assert(!staleColumn(402, 62, 278, 464, 278));
    assert(!narrow(0, 0, 0));
    assert(!narrow(402, 62, NAN));
    assert(scrollLocked(true, false, true, 2000, 830));
    assert(scrollLocked(true, true, false, 2000, 830));
    assert(!scrollLocked(true, true, true, 2000, 830));
    assert(!scrollLocked(false, false, false, 2000, 830));
    assert(!scrollLocked(true, false, false, 828, 830));
    assert(!scrollLocked(true, false, false, 828, 0));
    // Normal, transient, persistent, in use, and diagnostic-only checks.
    assert(decideRecovery(0, false, false, false, false, false) == Action::done);
    assert(decideRecovery(0, false, true, false, false, false) == Action::confirm);
    assert(decideRecovery(1, false, false, false, true, false) == Action::done);
    assert(decideRecovery(1, false, true, false, true, false) == Action::repair);
    assert(decideRecovery(1, false, false, true, true, false) == Action::done);
    assert(decideRecovery(1, false, false, true, false, true) == Action::repair);
    assert(decideRecovery(1, true, true, false, true, false) == Action::confirm);
    assert(decideRecovery(2, true, true, false, true, false) == Action::done);
    assert(decideRecovery(2, false, true, false, true, false) == Action::repair);
    assert(decideRecovery(3, false, true, true, true, true) == Action::done);
}
"""
        root = pathlib.Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            binary = pathlib.Path(directory) / "subs"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                            "-x", "c++", "-", "-o", str(binary)],
                           cwd=root, check=True, input=source, text=True)
            subprocess.run([str(binary)], check=True)


if __name__ == "__main__":
    unittest.main()
