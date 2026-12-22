#pragma once
#include <cmath>

namespace home_thumbnail {
inline double height(double width) { return width * 9.0 / 16.0; }

// Only a full-width, single video with a metadata row below its artwork.
// Insets are relative to the card, not the screen (which can have safe areas).
inline bool candidate(double feed, double card, double row, double x, double y,
                      double width, double media, bool portrait, bool duration,
                      bool excluded) {
    return portrait && duration && !excluded && std::isfinite(row) &&
           width >= 240 && width >= feed * 0.85 && std::abs(card - feed) <= 8 &&
           std::abs(card - width - 2 * x) <= 6 && x >= -2 && x <= 24 &&
           y >= -2 && y <= 24 && media >= width * 1.05 && media <= width * 1.82 &&
           row - y - media >= 28;
}

inline bool retryTap(bool portrait, bool background, bool inside, bool moving, bool enabled) {
    return portrait && background && inside && !moving && enabled;
}

// Allow pixel rounding, but require the metadata to move with the image.
inline bool settled(double width, double oldMedia, double oldRow, double media, double row) {
    return std::abs(media - height(width)) <= 2 && row - media >= 28 &&
           std::abs((oldRow - oldMedia) - (row - media)) <= 8;
}

// A parent can supply an exact 4:5 constraint. Texture gives this priority
// over the child's style. Only override the measured size we actually saw.
inline bool forcedPortrait(double width, double original, double maxWidth,
                           double minHeight, double maxHeight) {
    return width >= 240 && std::abs(width - maxWidth) <= 2 &&
           minHeight > height(width) + 2 && minHeight <= original + 2 &&
           maxHeight >= original - 2;
}
}
