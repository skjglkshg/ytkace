"""Exercise the same size gates and target height as the Home layout hook."""
import pathlib
import subprocess
import tempfile
import unittest


class HomeThumbnailTest(unittest.TestCase):
    def test_card_geometry(self):
        source = r"""
#include "Tweak/Features/Interface/HomeThumbnailGeometry.hpp"
#include <cassert>
using namespace home_thumbnail;
int main() {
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
