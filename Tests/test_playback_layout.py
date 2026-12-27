"""Regression cases from the 402pt player and measured attachment heights."""
import pathlib
import subprocess
import tempfile
import unittest


class PlaybackLayout(unittest.TestCase):
    def test_motion_bar_and_badge(self):
        source = r"""
#include "Tweak/Features/Appearance/WatchInset.hpp"
#include "Tweak/Features/Interface/RowMotion.hpp"
#include "Tweak/Features/Navigation/SubscriptionDot.hpp"
#include "Tweak/Features/Navigation/ShortsBackdrop.hpp"
#include <cassert>
#include <cstring>
int main() {
    using watch_inset::paint;
    using watch_inset::handoff;
    assert(paint(true,true,false,402,874,62,402));
    assert(!paint(true,false,false,402,874,62,402));
    assert(!paint(true,true,true,402,874,62,402));
    assert(!paint(true,true,false,874,402,62,874));
    assert(!paint(true,true,false,402,874,0,402));
    assert(!paint(true,true,false,402,874,62,160));
    assert(!paint(false,true,false,402,874,62,402));
    // The two observed returns reached portrait before the watch layout.
    assert(!handoff(false,true,true,true));
    assert(!handoff(true,true,false,true));
    assert(!handoff(true,false,true,true));
    assert(!handoff(true,true,true,false));
    assert(handoff(true,true,true,true));
    using shorts_backdrop::bottomEdge;
    assert(bottomEdge(402,874,34,791)==776);
    assert(bottomEdge(402,874,34,792)==776);
    assert(bottomEdge(402,874,34,776)==776);
    assert(bottomEdge(402,874,34,740)==740);
    assert(bottomEdge(874,402,21,332)==332);
    assert(bottomEdge(402,874,34,874)==874);
    using row_motion::matches;
    using row_motion::combinedHomeShift;
    // Pagination can trim a preceding row in the same transaction.
    assert(combinedHomeShift(277,146.5,277));
    assert(combinedHomeShift(276.67,146.5,277));
    assert(!combinedHomeShift(277,138.5,277));
    assert(!combinedHomeShift(0,146.5,277));
    assert(!combinedHomeShift(8,12,8));
    assert(!combinedHomeShift(277,-146.5,277));
    assert(!combinedHomeShift(277,NAN,277));
    assert(matches(128,128,false,true));
    assert(matches(64,128,true,true));
    assert(matches(192,128,true,true));
    assert(matches(277,277,true,false));
    assert(!matches(64,128,true,false));
    assert(!matches(-128,128,true,false));
    assert(!matches(400,128,false,true));
    assert(!matches(0,0,true,true));
    unsigned char rgba[32*32*4]={}, base[sizeof rgba]={};
    for(int y=0;y<32;++y) for(int x=0;x<32;++x) {
        int dx=2*x-31,dy=2*y-31;
        if(dx*dx+dy*dy>32*32) continue;
        auto p=rgba+4*(32*y+x);
        p[dx*dx+dy*dy<22*22?0:1]=255;
        p[3]=255;
    }
    using subscription_dot::clean;
    memcpy(base,rgba,sizeof rgba);
    assert(clean(rgba,32)>0);
    for(int i=0;i<1024;++i) {
        if(base[4*i]) assert(!memcmp(base+4*i,rgba+4*i,4));
        else assert(!rgba[4*i+3]);
    }
    assert(!clean(rgba,32));
    for(int i=0;i<1024;++i) if(base[4*i]) {base[4*i]=0; base[4*i+1]=255;}
    assert(!clean(base,32));
    assert(!clean(nullptr,32));
    // 12pt indicator at 3x. A one-sided green accent must survive.
    unsigned char dot[36*36*4]={};
    for(int y=0;y<36;++y) for(int x=0;x<36;++x) {
        int dx=2*x-35,dy=2*y-35;
        auto p=dot+4*(36*y+x);
        if(dx*dx+dy*dy<24*24) p[0]=p[3]=255;
        else if(dx*dx+dy*dy<36*36 && x<18) p[1]=p[3]=255;
    }
    assert(!clean(dot,36));
    for(int y=0;y<36;++y) for(int x=18;x<36;++x)
        memcpy(dot+4*(36*y+x), dot+4*(36*y+35-x), 4);
    assert(clean(dot,36)>0);
    assert(dot[4*(36*18+18)]==255);
    assert(!clean(dot,36));
}
"""
        with tempfile.TemporaryDirectory() as tmp:
            out = pathlib.Path(tmp) / "test"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                            "-x", "c++", "-", "-o", str(out)], input=source, text=True,
                           cwd=pathlib.Path(__file__).resolve().parents[1], check=True)
            subprocess.run([str(out)], check=True)
