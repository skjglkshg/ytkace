"""Check Shorts viewport and floating tab bar geometry without UIKit."""
import pathlib
import subprocess
import tempfile
import unittest


class ShortsBackdropTest(unittest.TestCase):
    def test_pager_and_bar(self):
        source = r"""
#include "Tweak/Features/Navigation/ShortsBackdrop.hpp"
#include <cassert>
#include <cmath>
#include <initializer_list>
using shorts_backdrop::height;
int main() {
    using shorts_backdrop::tabSlot;
    using shorts_backdrop::bottomEdge;
    using shorts_backdrop::lift;
    assert(bottomEdge(402,874,34,792) == 776);
    assert(bottomEdge(402,874,34,776) == 776);
    assert(lift(792,776,792) == 16);
    assert(lift(792,776,776) == 0);
    assert(lift(792,776,740) == 0);
    assert(lift(792,776,874) == 0);
    assert(lift(776,776,776) == 0);
    assert(lift(792,740,792) == 0);
    assert(lift(792,776,NAN) == 0);
    using shorts_backdrop::dockLift;
    assert(dockLift(true,792,bottomEdge(402,874,34,792))==16);
    assert(dockLift(true,791,776)==15);
    assert(dockLift(false,792,776)==0);
    assert(dockLift(true,776,776)==0);
    assert(dockLift(true,792,740)==0);
    assert(dockLift(true,NAN,776)==0);
    using shorts_backdrop::controlBottom;
    // The first layout has no scrubber and no page. The later 792pt
    // page must align with the same initial line without a double lift.
    for (double page : {0., 791., 792., 874.}) {
        double raw = controlBottom(874,83,page,740);
        assert(raw - dockLift(true,raw,bottomEdge(402,874,34,raw)) == 776);
    }
    assert(controlBottom(874,82,0,792)==792);
    assert(controlBottom(874,0,792,792)==0);
    assert(controlBottom(874,NAN,792,792)==0);
    assert(shorts_backdrop::nativeY(704,704,720)-16 == 704);
    assert(shorts_backdrop::nativeY(720,704,720)-16 == 704);
    assert(shorts_backdrop::nativeY(680,704,720)-16 == 664);
    using shorts_backdrop::arrivalPhase;
    assert(arrivalPhase(250,792,792,true)==1);
    assert(arrivalPhase(-250,792,792,true)==1);
    assert(arrivalPhase(0.33,791,792,true)==2);
    assert(arrivalPhase(400,792,792,true)==0);
    assert(arrivalPhase(0,792,792,false)==0);
    assert(arrivalPhase(0,128,792,true)==0);
    assert(arrivalPhase(NAN,792,792,true)==0);
    assert(shorts_backdrop::sameCenter(360.33,704.33,360,704));
    assert(!shorts_backdrop::sameCenter(360,720,360,704));
    assert(!shorts_backdrop::sameCenter(355,704,360,704));
    double placed = 704;
    for (int i=0; i<100; ++i)
        placed = shorts_backdrop::nativeY(placed+1./3,704,720)-16;
    assert(placed == 704);
    using shorts_backdrop::controlOrigin;
    // The title can change width (x) while a hidden action is being
    // compacted. Only y in the same parent determines the old correction.
    assert(controlOrigin(704,704,720,true) == 720);
    assert(controlOrigin(704,704,720,false) == 704);
    assert(controlOrigin(720,704,720,true) == 720);
    assert(controlOrigin(705,704,719,true)-16 == 704);
    assert(controlOrigin(656,704,720,true)-16 == 640);
    assert(controlOrigin(752,704,720,true)-16 == 736);
    for (int i=0; i<100; ++i)
        placed = controlOrigin(placed+1./3,704,720,true)-16;
    assert(placed == 704);
    using shorts_backdrop::keepUnvisited;
    assert(keepUnvisited(true,false,true,false));
    assert(!keepUnvisited(false,false,true,false));
    assert(!keepUnvisited(true,true,true,false));
    assert(!keepUnvisited(true,false,false,false));
    assert(!keepUnvisited(true,false,true,true));
    using shorts_backdrop::controlsLift;
    assert(controlsLift(true,792,776,776)==16);
    assert(controlsLift(true,791,776,775)==15);
    assert(controlsLift(false,792,776,776)==0);
    assert(controlsLift(true,792,776,792)==0);
    assert(controlsLift(true,792,776,740)==0);
    assert(controlsLift(true,776,776,776)==0);
    assert(controlsLift(true,792,776,NAN)==0);
    assert(controlsLift(true,792,740,740)==0);
    using shorts_backdrop::trackInset;
    using shorts_backdrop::stableEdge;
    assert(trackInset(791,740) == 0 && trackInset(792,741) == 0);
    assert(trackInset(792,789) == 3 && trackInset(792,793) == 0);
    assert(trackInset(792,NAN) == 0);
    assert(stableEdge(741,792,true) == 792);
    assert(stableEdge(791,792,false) == 791);
    assert(stableEdge(792,0,true) == 792);
    using shorts_backdrop::stripHeight;
    assert(stripHeight(792,874,791,true) == 0);
    assert(stripHeight(791,874,791,true) == 0);
    assert(stripHeight(776,874,791,true) == 15);
    assert(stripHeight(792,874,791,false) == 82);
    assert(stripHeight(792,874,900,true) == 82);
    assert(tabSlot(402,874,34,791) == 83);
    assert(tabSlot(402,874,34,776) == 98);
    assert(tabSlot(402,874,34,0) == 83);
    assert(tabSlot(402,874,34,874) == 83);
    assert(tabSlot(402,874,34,NAN) == 83);
    assert(tabSlot(874,402,0,345) == 0);
    assert(tabSlot(0,0,0,0) == 0);
    assert(shorts_backdrop::validTrack(402,790,402,776));
    assert(!shorts_backdrop::validTrack(402,790,402,420));
    assert(!shorts_backdrop::validTrack(402,790,402,880));
    assert(!shorts_backdrop::validTrack(402,790,60,776));
    assert(height(402,874,790,402,776) == 98);
    assert(height(402,874,790,0,0) == 84);
    assert(height(402,874,790,402,874) == 84);
    assert(height(402,874,790,160,700) == 84);
    assert(height(402,874,790,402,260) == 84);
    assert(height(402,874,790,402,NAN) == 84);
    assert(height(402,874,880,0,0) == 0);
    assert(height(402,874,0,0,0) == 0);
    assert(height(0,0,0,0,0) == 0);
    assert(height(874,402,340,874,330) == 72);
}
"""
        with tempfile.TemporaryDirectory() as directory:
            binary = pathlib.Path(directory) / "shorts"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                            "-x", "c++", "-", "-o", str(binary)],
                           cwd=pathlib.Path(__file__).resolve().parents[1],
                           check=True, input=source, text=True)
            subprocess.run([str(binary)], check=True)
