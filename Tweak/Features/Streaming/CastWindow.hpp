#pragma once

unsigned YTKACEManualCastWindow(void);

namespace cast_window {
// Grace for an in-view sheet without an exposed presentation controller.
// Always bound the lifetime even when a third-party presenter is retained.
inline bool keep(bool attached, bool seen, bool visible, double elapsed) {
    return attached && elapsed >= 0 && elapsed < 120 && (seen ? visible : elapsed < 8);
}
}
