"""Paused Short Lens matching for compact buttons, independent of UIKit."""
import pathlib
import subprocess
import tempfile
import unittest


class PausedLensTest(unittest.TestCase):
    def test_control_bounds_and_exact_label(self):
        source = r"""
#include "Tweak/Features/Shorts/PausedLens.hpp"
#include <cassert>
int main() {
    using namespace paused_lens;
    assert(label("レンズ") && label("google レンズ") && label("lens"));
    assert(!label("レンズの紹介") && !label("検索") && !label("pause"));
    // Recorded vertical Short and a landscape layout.
    assert(pill(402, 776, 201, 320, 84, 32));
    assert(pill(874, 402, 437, 140, 96, 34));
    assert(!pill(402, 776, 201, 388, 72, 72));
    assert(!pill(402, 776, 201, 388, 402, 776));
    assert(!pill(402, 776, 201, 45, 84, 32));
    assert(!pill(402, 776, 201, 691, 84, 32));
    assert(!pill(402, 776, 360, 320, 84, 32));
    assert(!pill(402, 776, 201, 320, 0, 0));
}
"""
        with tempfile.TemporaryDirectory() as temp:
            binary = pathlib.Path(temp) / "lens"
            subprocess.run(["c++", "-std=c++17", "-I.", "-x", "c++", "-", "-o", str(binary)],
                           input=source, text=True, check=True,
                           cwd=pathlib.Path(__file__).resolve().parents[1])
            subprocess.run([str(binary)], check=True)
