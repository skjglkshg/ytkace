#pragma once

namespace shorts_backdrop {
// All coordinates are local to the black strip or dock.
inline bool intersectsDot(double width, double x, double y, double w, double h) {
    return width >= 240 && w >= 5 && w <= 36 && h >= w-1 && h <= w+1 &&
           x + w > 0 && x < width && y < 1 && y + h > 0;
}

// Keep the native tab bar inside the bottom slot. A full-screen action host
// or a detached/preloaded reel must never become a full-screen tap target.
inline double tabSlot(double width, double height, double bottomInset, double boxTop) {
    if (!(width >= 240 && height > width && bottomInset >= 0 && bottomInset <= 80)) return 0;
    const double reserved = height - boxTop;
    if (reserved >= 54 && reserved <= 128) return reserved;
    return 49 + bottomInset;
}

// The glass tab slot paints its own background. When the seek bar is
// slightly higher than the slot, retain just the intervening black strip.
inline double stripHeight(double start, double bottom, double slotTop, bool ownsSlot) {
    if (ownsSlot && slotTop < bottom) bottom = slotTop;
    return bottom > start ? bottom - start : 0;
}

// Coordinates are relative to the window. Prefer the pager's lower edge,
// since a floating bar may be narrower and inset from the sides and bottom.
inline double stableEdge(double measured, double previous, bool moving) {
    return moving && previous > 0 ? previous : measured;
}
// A transition can expose another page's scrubber 51pt above the edge.
// Only account for the visible line thickness, not its entire touch area.
// The floating bar reserves either 49pt or 64pt above the safe area.
// Keep the larger clearance for both entry paths, without stacking insets.
inline double bottomEdge(double width, double height, double safe, double raw) {
    if (!(width >= 240 && height > width && safe >= 0 && safe <= 80)) return raw;
    double extra = height - raw - safe;
    return extra >= 47 && extra <= 65 ? height - safe - 64 : raw;
}
// Only correct a measured overlap within the native floating tab slot.
inline double lift(double raw, double edge, double line) {
    if (!(raw > edge && raw - edge <= 20 && line > edge && line <= raw + 1)) return 0;
    return line - edge;
}
// Predict the channel inset from the dock before a scrubber exists.
// A swiping page's line is in motion and cannot be a layout anchor.
inline double dockLift(bool dock, double raw, double aligned) {
    double shift = raw - aligned;
    return dock && aligned > 0 && shift >= 1 && shift <= 20 ? shift : 0;
}
// The slot is laid out before the pager and the async title. During the
// transition its window position is animated, so use local heights first.
inline double controlBottom(double screen, double slot, double page, double pager) {
    if (!(screen > 0 && slot >= 54 && slot <= 128 && slot < screen)) return 0;
    const double dock = screen - slot;
    if (page >= dock - 2 && page <= dock + 2) return page;
    if (pager >= dock - 2 && pager <= dock + 2) return pager;
    return dock;
}
// Prepare an incoming page once when it is mostly visible, then once
// at rest. The outgoing page and intermediate scroll ticks do no work.
inline int arrivalPhase(double top, double height, double pager, bool dock) {
    if (!dock || !(pager >= 240 && height >= pager - 6 && height <= pager + 6)) return 0;
    const double distance = top < 0 ? -top : top;
    return distance <= 1 ? 2 : (distance <= pager * .35 ? 1 : 0);
}
inline bool sameCenter(double x, double y, double px, double py) {
    return x >= px - .5 && x <= px + .5 && y >= py - .5 && y <= py + .5;
}
inline double nativeY(double y, double placed, double original) {
    return sameCenter(0, y, 0, placed) ? original : y;
}
// A title can change width without YouTube resetting its vertical
// position. Only reuse the lift in its own coordinate system. The
// dock may also settle by one point (83 -> 82) after the first layout.
inline double controlOrigin(double y, double placed, double original, bool sameParent) {
    if (!sameParent || !(y >= placed - 1 && y <= placed + 1)) return y;
    if (sameCenter(0, y, 0, placed)) return nativeY(y, placed, original);
    return original + (y - placed);
}
inline bool keepUnvisited(bool capped, bool visited, bool inScope, bool liftedParent) {
    return capped && !visited && inScope && !liftedParent;
}
// The channel dock is the only path that shortens the bottom controls.
// Ignore a preloaded scrubber or a native line that failed to move.
inline double controlsLift(bool dock, double raw, double edge, double measured) {
    double shift = raw - edge;
    return dock && shift >= 1 && shift <= 20 && measured >= edge - 3 &&
           measured <= edge + 1 ? shift : 0;
}
inline double trackInset(double edge, double track) {
    return track > 0 && edge >= track && edge - track <= 6 ? edge - track : 0;
}
inline bool validTrack(double width, double edge, double trackWidth, double bottom) {
    // A preloaded page must never move the floor into the middle of a Short.
    return width > 0 && trackWidth >= width * .65 &&
           bottom >= edge - 60 && bottom <= edge + 6;
}

inline double height(double width, double screen, double barTop,
                     double videoWidth, double videoBottom) {
    if (!(width > 0 && screen > 0)) return 0;
    double edge = barTop;
    if (videoWidth >= width * 0.85 && videoBottom > screen * 0.60 && videoBottom < screen)
        edge = videoBottom;
    double strip = screen - edge;
    return strip > 0 && strip < screen * 0.40 ? strip : 0;
}
}
