"""Check the comment attachment boundary without UIKit."""
import pathlib
import subprocess
import tempfile
import unittest


class CommentGIFTest(unittest.TestCase):
    def test_dedicated_wrappers(self):
        source = r"""
#include "Tweak/Features/Interface/CommentGIFGeometry.hpp"
#include <cassert>
#include <cmath>
using comment_gif::attachmentOnly;
int main() {
    using comment_gif::initialSlot;
    assert(comment_gif::attachmentID("id.comment_image_attachment"));
    assert(comment_gif::attachmentID("id.comment_image_attachment_1"));
    assert(!comment_gif::attachmentID("id.comment_author"));
    assert(!comment_gif::attachmentID("text id.comment_image_attachment"));
    assert(comment_gif::closeGap(128,128));
    assert(!comment_gif::closeGap(28,128));
    assert(!comment_gif::closeGap(128,0));
    assert(initialSlot(128,128) && initialSlot(0,128));
    assert(!initialSlot(128,282) && !initialSlot(0,0));
    assert(!initialSlot(128,127) && !initialSlot(0,NAN));
    assert(attachmentOnly(false,1,true,128));
    assert(attachmentOnly(false,1,true,150));
    assert(attachmentOnly(false,1,true,0));
    assert(!attachmentOnly(true,1,true,128));
    assert(!attachmentOnly(false,2,true,128));
    assert(!attachmentOnly(false,1,false,128));
    assert(!attachmentOnly(false,1,true,280));
    assert(!attachmentOnly(false,1,true,NAN));
}
"""
        with tempfile.TemporaryDirectory() as directory:
            binary = pathlib.Path(directory) / "gif"
            subprocess.run(["c++", "-std=c++17", "-Wall", "-Wextra", "-Werror",
                            "-x", "c++", "-", "-o", str(binary)],
                           cwd=pathlib.Path(__file__).resolve().parents[1],
                           check=True, input=source, text=True)
            subprocess.run([str(binary)], check=True)
