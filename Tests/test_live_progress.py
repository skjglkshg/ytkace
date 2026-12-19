"""Compile the same clock used by the iOS player, without UIKit or a device."""
import pathlib
import subprocess
import tempfile
import unittest


class LiveProgressTest(unittest.TestCase):
    def test_live_clock(self):
        source = r"""
#include "Tweak/Features/Playback/LiveProgress.hpp"
#include <cassert>
using P = ytkace::LiveProgress;
int main() {
    P p;
    for (int i = 0; i < 34; ++i)
        assert(p.sample(i, 100+i, false, false, false) == P::none);
    assert(p.sample(34, 133, false, false, false) == P::none);
    assert(p.sample(35, 133, false, false, false) == P::stalled);
    assert(p.sample(36, 133, false, true, false) == P::none);
    assert(p.sample(37, 133, false, true, false) == P::none);
    assert(p.sample(38, 134, false, false, false) == P::resumed);
    assert(p.duration == 5);
    for (int i = 39; i < 50; ++i)
        assert(p.sample(i, 134, true, false, false) == P::none);
    assert(p.sample(50, 135, false, false, false) == P::none);
    assert(p.sample(51, 135, false, true, false) == P::stalled);
    assert(p.sample(52, 120, false, false, true) == P::interrupted);
    assert(p.sample(53, 121, false, false, false) == P::none);
    assert(p.sample(80, 121, false, false, false) == P::none);
    assert(p.sample(81, 121, false, false, false) == P::none);
    P missing;
    assert(missing.sample(0, NAN, false, true, false) == P::stalled);
    assert(missing.sample(2, NAN, false, false, false) == P::resumed);
}
"""
        root = pathlib.Path(__file__).resolve().parents[1]
        with tempfile.TemporaryDirectory() as directory:
            binary = pathlib.Path(directory) / "live-clock"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                            "-x", "c++", "-", "-o", str(binary)],
                           cwd=root, check=True, input=source, text=True)
            subprocess.run([str(binary)], check=True)
