#pragma once

namespace watch_inset {
inline bool paint(bool active, bool expanded, bool fullscreen, double w, double h,
                  double inset, double ownerWidth) {
    return active && expanded && !fullscreen && w >= 240 && h > w &&
           inset >= 20 && inset <= 100 && ownerWidth >= w - 1;
}
// An embedded layout from a previous rotation is not a valid handoff.
inline bool handoff(bool matchingLayout, bool embedded, bool local, bool portrait) {
    return matchingLayout && embedded && local && portrait;
}
}
