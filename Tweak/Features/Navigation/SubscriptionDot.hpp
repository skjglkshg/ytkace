#pragma once
namespace subscription_dot {
// Accept a red centre surrounded on all four sides by a green rim.
// Never change solid dots, multicolour badges or the red centre.
inline bool green(const unsigned char *p) {
    return p[3] >= 24 && p[1] > p[0]+12 && p[1] > p[2]+12;
}
inline int clean(unsigned char *rgba, int n) {
    if (!rgba || n < 8 || n > 96) return 0;
    int core=0, red=0, rim=0, sides=0;
    for (int y=0; y<n; ++y) for (int x=0; x<n; ++x) {
        auto p=rgba+4*(y*n+x);
        int dx=2*x+1-n, dy=2*y+1-n;
        if (4*(dx*dx+dy*dy) < n*n) {
            ++core;
            if (p[3]>=48 && p[0]>p[1]+32 && p[0]>p[2]+32) ++red;
        } else if (green(p)) {
            ++rim;
            sides |= (dx>n/2 ? 1 : dx < -n/2 ? 2 : 0) | (dy>n/2 ? 4 : dy < -n/2 ? 8 : 0);
        }
    }
    if (red*10 < core*9 || sides!=15 || rim<n*n/10) return 0;
    for (int i=0; i<n*n; ++i) {
        auto p=rgba+i*4;
        if (green(p)) p[0]=p[1]=p[2]=p[3]=0;
    }
    return rim;
}
}
