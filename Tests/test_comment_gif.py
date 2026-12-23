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
