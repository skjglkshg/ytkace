"""Exercise the iPhone subscriptions recovery predicates without an iOS runtime."""
import pathlib
import subprocess
import tempfile
import unittest


class SubscriptionRecoveryTest(unittest.TestCase):
    def test_portrait_geometry_and_scroll(self):
        source = r"""
#include "Tweak/Features/Interface/SubscriptionGeometry.hpp"
#include <cassert>
using namespace subs_geometry;
int main() {
    // Natural height and animated clipping are different measurements.
    assert(measuredHeader(148,100,48) == 100);
    assert(measuredHeader(100,100,48) == 100);
    assert(measuredHeader(52,100,48) == 100);
    assert(measuredHeader(0,100,48) == 0);
    assert(measuredHeader(160,100,48) == 160);
    assert(measuredHeader(148,0,48) == 148);
    assert(avatarY(-48,100,100,48) == 0);
    assert(avatarY(-96,52,100,48) == -48);
    assert(avatarY(-48,52,100,48) == -48);
    assert(avatarY(-98,2,100,48) == -98);
    assert(avatarY(-20,100,100,48) == -20);
    assert(avatarY(0,148,100,48) == 0);
    assert(avatarY(-44,95,95,44) == 0);
    assert(avatarY(-48,100,100,0) == -48);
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
