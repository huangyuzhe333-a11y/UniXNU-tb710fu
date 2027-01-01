// SPDX-License-Identifier: BSD-2-Clause-Patent
// Independent scalar oracle for the TB710FU bilinear + luma sharpening path.
// Use the historical gamma table, not the driver's plans, taps or packed arithmetic.
static void scalarBayer(const uint8_t *raw, int width, int height, int stride, bool rear, uint8_t *out) {
    constexpr int W = kTbCamOutWidth, H = kTbCamOutHeight;
    const int mode = (gCam.orientMask >> (rear ? 0 : 2)) & 3;
    const int code = (gCam.orientMask >> (rear ? 4 : 6)) & 3;
    const int rows = (width * 9 / 16 < height ? width * 9 / 16 : height) & ~1;
    const int top = ((height - rows) / 2) & ~1;
    const unsigned gain[] = {gCam.awbRGain*gCam.ispGain/256, gCam.ispGain, gCam.awbBGain*gCam.ispGain/256};
    const int redX = (code & 1) ^ 1, redY = code >> 1;
    const int greenX = redX ^ redY ^ 1;
    auto clamp = [](int x, int limit) { return x < 0 ? 0 : (x > limit ? limit : x); };
    expected = {0,0,0,0,255,0};
    for (int y = 0; y < H; ++y) {
        const int sy = (2*((mode & 2) ? H-1-y : y)+1) * rows * 128 / H;
        for (int x = 0; x < W; x += 2) {
            int sums[3] = {};
            uint8_t *p = out + 2*(y*W+x);
            for (int k = 0; k < 2; ++k) {
                const int sx = (2*((mode & 1) ? W-1-x-k : x+k)+1) * width * 128 / W;
                auto sample = [&](int px, int py) {
                    const int u = clamp(sx - 256*px, (width/2-1)*512);
                    const int v = clamp(sy - 256*py, (rows/2-1)*512);
                    int sum = 0;
                    for (int i=0; i<2; ++i) for (int j=0; j<2; ++j) {
                        const int weight = (i ? u%512 : 512-u%512)*(j ? v%512 : 512-v%512);
                        if (!weight) continue;
                        const int col = 2*(u/512+i)+px, row = top+2*(v/512+j)+py;
                        sum += weight*raw[row*stride + col/4*5 + col%4];
                    }
                    return sum / 262144;
                };
                int rgb[] = {sample(redX,redY), (sample(greenX,0)+sample(1-greenX,1))/2,
                             sample(1-redX,1-redY)};
                for (int n=0; n<3; ++n) {
                    const int level = clamp(rgb[n]-16,255);
                    if (!(y%16) && !((x+k)%32)) {
                        if (!n) { ++expected.count; expected.sumR += level; }
                        if (n==1) expected.sumG += level;
                        if (n==2) expected.sumB += level;
                    }
                    rgb[n] = kGammaLut[clamp(level*gain[n]/256,255)];
                    sums[n] += rgb[n];
                }
                const unsigned luma = (77*rgb[0]+150*rgb[1]+29*rgb[2])/256;
                p[2*k] = uint8_t(luma);
                if (!(y%16) && !((x+k)%32)) {
                    if (luma < expected.yMin) expected.yMin = luma;
                    if (luma > expected.yMax) expected.yMax = luma;
                }
            }
            const int r=sums[0]/2, g=sums[1]/2, b=sums[2]/2;
            p[1]=uint8_t((32768-43*r-85*g+128*b)/256);
            p[3]=uint8_t((32768+128*r-107*g-21*b)/256);
        }
    }
    // In-place with raster-order feedback from left and upper neighbours.
    for (int y=0; y<H; ++y) for (int x=0; x<W; ++x) {
        auto at = [&](int i,int j) { return int(out[2*(clamp(j,H-1)*W+clamp(i,W-1))]); };
        int center=at(x,y), delta=center-(at(x-1,y)+at(x+1,y)+at(x,y-1)+at(x,y+1)+2)/4;
        out[2*(y*W+x)]=uint8_t(clamp(center+((3*delta+768)/8-96),255));
    }
}
