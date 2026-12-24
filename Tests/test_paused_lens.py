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
    assert(hold(true,true,true,0));
    assert(hold(true,true,true,.32));
    assert(!hold(true,true,true,.48));
    assert(!hold(false,true,true,.1));
    assert(!hold(true,false,true,.1));
    assert(!hold(true,true,false,.1));
    assert(label("レンズ") && label("google レンズ") && label("lens"));
    assert(!label("レンズの紹介") && !label("検索") && !label("pause"));
    assert(neon(402,792,201,328,82,32,true,true));
    assert(neon(402,776,201,328,82,32,true,true));
    assert(!neon(402,792,201,328,82,32,false,true));
    assert(!neon(402,792,201,328,82,32,true,false));
    assert(!neon(402,792,201,396,82,32,true,true));
    assert(!neon(402,792,145,348,178,32,true,true));
    assert(!neon(402,792,219,311,100,24,true,true));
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
