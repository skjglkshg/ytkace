#pragma once
#include <cmath>
#include <string_view>

namespace feed_extras {
// Require the measured bottom slot, including its own 12pt inset. The
// separate 24pt margin below it belongs to the video, not the dropdown.
inline bool searchSlot(double width, double row, double x, double y,
                       double w, double h, double inset, double top, double innerW, double innerH) {
    return width >= 240 && y >= width*.50 + 28 && std::abs(x) <= 1 &&
           std::abs(w-width) <= 1 && std::abs(row-y-h-24) <= 2 &&
           std::abs(inset-12) <= 1 && std::abs(top-12) <= 1 &&
           std::abs(innerW-width+24) <= 2 && std::abs(innerH+12-h) <= 1 &&
           (std::abs(innerH-32) <= 1 || std::abs(innerH-40) <= 1);
}
// A thumbnail conversion can change the row height by hundreds of points.
// Keep the constraint only for the same measured slot within the same card.
inline bool retainSlot(bool enabled, bool sameFeed, bool samePath, bool sameSlot,
                       double width, double originalWidth) {
    return enabled && sameFeed && samePath && sameSlot && width >= 240 &&
           std::abs(width-originalWidth) < 1;
}
inline bool collapsed(double before, double after, double cut) {
    return (std::abs(cut-44)<=1 || std::abs(cut-52)<=1) && std::abs(before-after-cut)<.6;
}
inline bool begins(std::string_view s, std::string_view prefix) {
    return s.substr(0, prefix.size()) == prefix;
}
inline bool label(std::string_view s, std::string_view name) {
    if (!begins(s,name)) return false;
    s.remove_prefix(name.size());
    return s.empty() || s.front()==' ' || s.front()==',' || s.front()==':' ||
           begins(s,"　") || begins(s,"、") || begins(s,"：") || s.front()=='\n';
}
inline bool detail(std::string_view s, double height) {
    if (std::abs(height-32) <= 1)
        return label(s,"概要") || label(s,"説明") || label(s,"description") || label(s,"overview");
    if (!(std::abs(height-40) <= 1)) return false;
    if (label(s,"チャプター") || label(s,"チャプター数") || label(s,"chapters")) return true;
    auto digit = s.find_first_not_of("0123456789");
    if (!digit || digit==s.npos || digit>4) return false;
    s.remove_prefix(digit);
    while (!s.empty() && s.front()==' ') s.remove_prefix(1);
    return label(s,"個のチャプター") || label(s,"件のチャプター") ||
           label(s,"チャプター") || label(s,"chapters") || label(s,"chapter");
}
inline bool community(bool panel, bool item, bool action, bool touch, double width, double height) {
    return panel && item && action && touch && width >= 240 && std::abs(height-52) <= 1;
}
// Search rows are measured by Texture, including one- and two-line titles.
// Only a standalone community link consumes its entire list item.
inline bool standalone(double natural, double cut) {
    return std::abs(natural-52)<=1 && natural==cut;
}
inline bool blankPixels(const unsigned char *rgba, unsigned long count) {
    if (!rgba || !count) return false;
    for (unsigned long i=0; i<count; ++i)
        if (rgba[4*i+3]>2) return false;
    return true;
}
inline double extent(double width, double height, double expectedWidth, double natural, double cut) {
    return std::abs(width-expectedWidth)<=1 && std::abs(height-natural)<.6 &&
           standalone(natural,cut) ? 0 : height;
}
}
