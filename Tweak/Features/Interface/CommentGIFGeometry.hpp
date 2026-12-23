#pragma once
#include <string_view>
namespace comment_gif {
inline bool attachmentID(std::string_view value) {
    constexpr std::string_view token = "id.comment_image_attachment";
    return value.substr(0, token.size()) == token;
}
inline bool closeGap(double displacement, double gap) {
    return gap >= 1 && gap <= 220 && displacement >= gap - 2 && displacement <= gap + 2;
}
// Stop at a shared node, a whole comment, or a non-attachment sized wrapper.
// Only look through unmarked parents of the observed 128pt attachment.
inline bool initialSlot(double minHeight, double maxHeight) {
    return minHeight >= 0 && minHeight <= maxHeight &&
           maxHeight >= 127 && maxHeight <= 129;
}
inline bool attachmentOnly(bool cell, unsigned long children, bool ownsImage, double height) {
    return !cell && children == 1 && ownsImage && height >= 0 && height <= 220;
}
}
