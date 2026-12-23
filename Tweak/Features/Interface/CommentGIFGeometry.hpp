#pragma once
namespace comment_gif {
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
