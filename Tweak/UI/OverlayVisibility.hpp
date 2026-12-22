#pragma once
namespace overlay_visibility {
// A delayed close may outlive the animation which scheduled it.
struct Fade {
    unsigned revision = 0;
    bool visible = true;
    bool cleared = false;
    bool change(bool show) {
        if (revision && visible == show) return false;
        ++revision;
        visible = show;
        if (visible) cleared = false;
        return true;
    }
    bool finish(unsigned pending) {
        if (visible || revision != pending || cleared) return false;
        cleared = true;
        return true;
    }
};
}
