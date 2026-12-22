"""Check dismissal, rapid reopening and cast picker lifetimes without UIKit."""
import pathlib
import subprocess
import tempfile
import unittest


class OverlayCastTest(unittest.TestCase):
    def test_visibility_and_discovery(self):
        source = r"""
#include "Tweak/UI/OverlayVisibility.hpp"
#include "Tweak/Features/Streaming/CastWindow.hpp"
#include <cassert>
int main() {
    overlay_visibility::Fade a, b;
    assert(!a.cleared && a.visible);
    assert(a.change(false));
    unsigned old = a.revision;
    assert(!a.change(false) && !a.cleared);
    assert(a.change(true) && !a.finish(old));
    assert(a.change(false) && !a.finish(old));
    assert(a.finish(a.revision) && a.cleared && !b.cleared);
    assert(!a.finish(a.revision));
    assert(a.change(true) && !a.cleared);
    assert(cast_window::keep(true,false,false,0));
    assert(cast_window::keep(true,true,true,12));
    assert(!cast_window::keep(true,true,false,0.4));
    assert(!cast_window::keep(true,false,false,8));
    assert(!cast_window::keep(false,true,true,1));
    assert(!cast_window::keep(true,true,true,120));
}
"""
        with tempfile.TemporaryDirectory() as directory:
            binary = pathlib.Path(directory) / "ui"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                            "-x", "c++", "-", "-o", str(binary)],
                           cwd=pathlib.Path(__file__).resolve().parents[1],
                           check=True, input=source, text=True)
            subprocess.run([str(binary)], check=True)
