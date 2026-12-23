#pragma once
namespace comment_gif {
// Stop at a shared node, a whole comment, or a non-attachment sized wrapper.
inline bool attachmentOnly(bool cell, unsigned long children, bool ownsImage, double height) {
    return !cell && children == 1 && ownsImage && height >= 0 && height <= 220;
}
}
