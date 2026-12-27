#pragma once
#include <cmath>
#include <string_view>

namespace home_thumbnail {
inline bool validID(std::string_view idText) {
    if (idText.size() != 11) return false;
    for (char c : idText)
        if (!(('0' <= c && c <= '9') || ('A' <= c && c <= 'Z') ||
              ('a' <= c && c <= 'z') || c == '-' || c == '_')) return false;
    return true;
}

// Accept only complete thumbnail paths. A card's serialized model may
// contain more than one URL, so the caller must reject conflicting IDs.
inline bool collectID(std::string_view bytes, std::string_view &result) {
    constexpr std::string_view marker = ".ytimg.com/vi";
    for (auto at = bytes.find(marker); at != bytes.npos; at = bytes.find(marker)) {
        bytes.remove_prefix(at + marker.size());
        if (bytes.substr(0, 5) == "_webp") bytes.remove_prefix(5);
        if (bytes.size() < 13 || bytes[0] != '/' || bytes[12] != '/') continue;
        auto key = bytes.substr(1, 11);
        if (!validID(key)) continue;
        if (!result.empty() && result != key) return false;
        result = key;
    }
    return true;
}

// Texture may bind the video ID after the first layout. Include rows
// returning through the upper edge, but never mutate a batch in flight.
inline bool reserve(double age, double top, double viewport, bool updating, bool ready = false) {
    return !updating && viewport > 0 && top > -viewport && top < 2 * viewport &&
           age >= 0 && (age <= .35 || ready || top >= viewport - 2);
}
inline unsigned retryDelay(unsigned attempt) {
    return attempt == 0 ? 0 : attempt < 5 ? 16 : attempt < 12 ? 50 : 180;
}
// Only a still-unpresented cell or a preloaded row below the viewport
// can change height. A cell above the viewport also moves the reading
// position, even though the cell itself is offscreen.
inline bool searchCanSize(double top, double viewport, bool presented, bool updating) {
    return !updating && std::isfinite(top) && std::isfinite(viewport) && viewport > 0 &&
           top >= 0 && top < 2 * viewport && (!presented || top >= viewport);
}
// Permit just the first binding while Texture attaches the ID. A result
// already moving out through the top must not change the reading position.
inline bool firstSearchPass(double top, double viewport, double age, bool updating,
                            bool moving, bool confirmed) {
    return confirmed && !updating && viewport > 0 && top >= 0 && top < viewport &&
           age >= 0 && age <= .12 && (!moving || top >= viewport * .80);
}

// A row prepared above the viewport can take several scroll callbacks
// to arrive. Never shrink a departing row or resize during a batch.
inline bool readyForTail(double top, double height, bool moving, bool updating) {
    return !updating && (top >= 0 || (!moving && top + height > 0));
}
inline bool stripTouches(int depth, bool node, unsigned long children, unsigned long touches) {
    return touches == 0 || (depth == 0 && !node && children == 1 && touches == 1);
}
inline bool emptyStrip(double width, double height, double feed, double before, double after) {
    return width >= 240 && std::abs(width-feed) <= 1 && std::abs(height-8) <= .4 &&
           std::abs(before) <= 1 && std::abs(after) <= 1;
}

// Preloaded cells may already have frames. Keep the whole group below
// the viewport even after up to eight 8 -> 1 changes.
inline bool stripBelowViewport(double top, double bottom, bool updating) {
    return !updating && std::isfinite(top) && std::isfinite(bottom) && top >= bottom + 8 * 7;
}

struct Spacing {
    bool padding, separators;
    bool any() const { return padding || separators; }
    bool enabled(bool strip) const { return strip ? separators : padding; }
};

// Only replay a verified separator on its own node. Texture can ask for
// the same row again with either the original or the already reduced size.
inline double stripHeight(double width, double natural, double currentWidth, double current) {
    return width >= 240 && std::abs(currentWidth-width) < 1 && std::abs(natural-8) <= .4 &&
           std::abs(current-natural) < .5 ? 1 : current;
}

// The old cell normally releases immediately. If the two overlap, cover
// the 180 ms same-ID cooldown without spinning until the next scroll.
inline unsigned rebindAttempt(unsigned tries, bool cached) {
    if (!cached || tries >= 4) return 0;
    return tries == 0 ? 1 : tries < 3 ? 5 : 12;
}
enum class Work { wait, inspect, resize };
inline Work work(double delta, bool tracking, bool dragging, bool decelerating,
                 bool updating, bool prepared) {
    if (!std::isfinite(delta)) return Work::wait;
    if (std::abs(delta) > 0.5 || dragging || decelerating || tracking || updating) return prepared ? Work::wait : Work::inspect;
    return Work::resize;
}

inline double height(double width) { return width * 9.0 / 16.0; }

// A tall layer need not contain a tall bitmap. Only remeasure when
// the decoded image itself is wide; a render target or URL is not proof.
inline bool landscapeSource(double pixelsWide, double pixelsHigh) {
    return std::isfinite(pixelsWide) && std::isfinite(pixelsHigh) &&
           pixelsWide >= 160 && pixelsHigh > 0 &&
           std::abs(pixelsHigh - height(pixelsWide)) <= pixelsWide * 0.015;
}

inline bool usableDownload(double width, double pixelsHigh, bool high) {
    return landscapeSource(width, pixelsHigh) && width >= (high ? 640 : 320) && width <= 2560;
}

// Confirm that the image, unlike its outer frame, is still portrait.
inline bool narrowArtwork(double width, double row, double x, double y, double w, double h) {
    return width >= 240 && row >= height(width) + 28 && row <= height(width) + 200 &&
        x >= -2 && x + w <= width + 2 && y >= -2 && y <= 24 &&
        w >= width * .30 && w <= width * .58 && std::abs(h - height(width)) <= 3 && h > w;
}

inline bool sameCard(double width, double row, double newWidth, double newHeight) {
    return width >= 240 && row >= height(width) + 52 &&
        std::abs(width - newWidth) <= 1 && std::abs(row - newHeight) <= 1;
}
// Metadata follows a one- or two-line title under the thumbnail. Do
// not treat the title itself, a small badge or a carousel as a byline.
inline bool bylineBox(double width, double x, double top, double w, double h) {
    return width >= 240 && x >= 0 && x < width * .32 && top >= 26 && top <= 82 &&
           w >= width * .46 && x + w <= width + 2 && h >= 24 && h <= 48;
}
inline bool inspectDetails(bool compact, bool blocked, bool shorten) {
    return shorten || (compact && !blocked);
}
// Allow a collapsed accessory or an empty line to leave a larger tail.
// The caller must measure the last visible content, including controls.
inline bool trimPadding(double width, double row, double bottom, double metaEnd) {
    double tail = row - metaEnd;
    return width >= 240 && std::abs(bottom - height(width)) <= 3 &&
           metaEnd >= bottom + 28 && row - bottom <= 200 && tail >= 20 && tail <= 72;
}

inline double trimmedRow(double width, double row, double bottom, double metaEnd, bool tight = false) {
    if (!trimPadding(width, row, bottom, metaEnd)) return row;
    return metaEnd + (tight && row - metaEnd <= 64 ? 8 : 16);
}

inline bool validCut(double cut) { return cut >= 4 && cut <= 56; }

// A cached measurement can only map the original size to the target once.
inline double listHeight(double width, double original, double currentWidth, double currentHeight,
                         double cut = 8) {
    return validCut(cut) && sameCard(width, original, currentWidth, currentHeight)
        ? currentHeight - cut : currentHeight;
}
inline bool compactExtent(double width, double original, double currentWidth, double currentHeight,
                          double cut = 8) {
    return validCut(cut) && sameCard(width, original, currentWidth, currentHeight + cut);
}
inline bool rendererFits(double width, double original, double x, double y, double w, double h,
                         double cut = 8) {
    return std::abs(x) <= 1 && std::abs(y) <= 1 &&
        (sameCard(width, original, w, h) || compactExtent(width, original, w, h, cut));
}
inline bool safePadding(double natural, double current, double end, double thumb,
                        double originalThumb, bool clipped, double cut = 8, bool tight = false) {
    if (!validCut(cut) || !(end > thumb && current - end >= (tight ? 7 : 15) && !clipped)) return false;
    return std::abs(natural - current - cut) > 1 || std::abs(thumb - originalThumb) < 2;
}

// Do not re-use a search measurement solely because the numeric index matches.
inline bool canTransfer(bool sameFeed, bool samePath, bool sameVideo, double from, double to) {
    return sameFeed && samePath && sameVideo && from >= 240 && std::abs(from-to) < 1;
}

// Cells may be recreated while a player is open. A matching index alone
// is never enough to copy an image into the returning card.
inline bool canRestore(bool samePath, bool visible, std::string_view tapped, std::string_view current) {
    return samePath && visible && validID(tapped) && tapped == current;
}

// A preview can replace its image while the collection commits a new
// size. Retry transient gaps, but never transfer a thumbnail across IDs.
enum class Check { accept, retry, revert };
inline Check check(bool mismatch, bool sameSlot, bool geometry, bool artwork, unsigned pass) {
    if (mismatch) return Check::revert;
    if (sameSlot && geometry && artwork) return Check::accept;
    return pass < 5 ? Check::retry : Check::revert;
}

inline bool fillsRow(double rowWidth, double imageWidth, double imageHeight) {
    return rowWidth >= 240 && std::abs(imageWidth - rowWidth) <= 2 &&
           std::abs(imageHeight - height(rowWidth)) <= 2;
}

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
