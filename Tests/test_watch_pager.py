"""Watch diagnostics must never take over native paging or resize cards."""
import pathlib
import unittest

UI = pathlib.Path(__file__).resolve().parents[1] / "Tweak/Features/Interface"


class WatchRow(unittest.TestCase):
    def test_native_watch_layout(self):
        src = (UI / "WatchRowDiagnostics.inc").read_text()
        hooks = (UI / "ContentVisibilityHooks.mm").read_text()
        self.assertNotIn("WatchPageLayout", hooks)
        self.assertNotIn("ScheduleWatchPages", hooks)
        self.assertNotRegex(src, r"\.\w+\s*=(?!=)")
        for op in ("addObserver:", "addSubview:", "setContentOffset:", "layoutIfNeeded",
                   "setFrame:", "setBounds:", "setPagingEnabled:", "setNeedsLayout"):
            self.assertNotIn(op, src)

    def test_debug_scope(self):
        src = (UI / "WatchRowDiagnostics.inc").read_text()
        for check in ("WatchPageSurface(marker)", "WatchPageID(marker.accessibilityIdentifier)",
                      "views.count >= 64", "initial", "settled", "__weak UIView"):
            self.assertIn(check, src)
        self.assertGreaterEqual(src.count("!YTKACEDebugLogsEnabled()"), 2)
        self.assertEqual(src.count("dispatch_after("), 1)
        self.assertNotIn("accessibilityLabel", src)
        self.assertNotIn("attributedText", src)

    def test_home_measurement_lifetime(self):
        hooks = (UI / "ContentVisibilityHooks.mm").read_text()
        body = hooks.split("static void YTKACEHostCellLayout(", 1)[1].split("\n}", 1)[0]
        self.assertLess(body.index("YTKACEPrepareHomeCell"), body.index("OriginalContentHostCellLayout"))
        self.assertLess(body.index("OriginalContentHostCellLayout"), body.index("YTKACEHomeThumbnailCell"))
        source = (UI / "OverlayVisibilityHooks.mm").read_text()
        for key in ("ReleaseHomePadding(cell, YES)", "ForgetHomeExtent(owner)", "owner.feed != feed",
                    "node != ThumbnailCellNode(cell)", "owner.cut = size.height - target",
                    "EmptyHomeText(layer, textNode)", "cell.contentView.frame = frame"):
            self.assertIn(key, source)
