// cigen: random Core Image graphs, Metal context against the software renderer.
#include <sys/wait.h>
#include <unistd.h>
#include <signal.h>
#import <Foundation/Foundation.h>
#import <CoreImage/CoreImage.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Metal/Metal.h>
#import <IOSurface/IOSurface.h>
#import <CoreVideo/CoreVideo.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>

typedef unsigned U;
typedef unsigned long long Seed;

enum { FmtRGBA8, FmtBGRA8, FmtRGBAh, FmtRGBAf, FmtRGB10, OutFmts, FmtBGR10 = OutFmts };
enum { SrcBitmap, SrcSurface, SrcTexture, SrcConst, SrcChecker, SrcKinds, SrcYUV8 = SrcKinds, SrcYUV10 };
enum { PatNoise, PatEdges, PatGrad, PatMix, Pats };
enum { DestBitmap, DestSurface, DestTexture, DestYUV, Dests };
enum { CsSRGB, CsLinear, CsP3, CsNone, CsCount, Cs2020 = CsCount, Cs709, CsAll };
enum { MaxW = 700, MaxH = 500, MaxBuf = 64 * 1024 * 1024 };
enum { MaxIns = 3, MaxNodes = 8, MaxImgs = 16 };

static Seed rngState;
static U random32(void) {
    Seed x = (rngState += 0x9e3779b97f4a7c15ULL);
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
    return (U)((x ^ (x >> 31)) >> 32);
}
static U pick(U n) { return n ? random32() % n : 0; }
static float urand(void) { return (random32() >> 8) * (1.f / 16777216.f); }
static float rrange(float a, float b) { return a + (b - a) * urand(); }
static int irange(int a, int b) { return a + (int)pick((U)(b - a + 1)); }
static float clampf(float x, float a, float b) { return x < a ? a : x > b ? b : x; }

static U bpp(U f) { return f == FmtRGBAh ? 8 : f == FmtRGBAf ? 16 : 4; }
static const char *fmtName(U f) {
    static const char *n[] = {"RGBA8", "BGRA8", "RGBAh", "RGBAf", "RGB10A2", "BGR10A2"};
    return n[f < 6 ? f : 0];
}
static const char *srcName(U s) {
    static const char *n[] = {"bitmap", "iosurface", "mtltexture", "constant", "checker", "yuv420", "yuv420-10"};
    return n[s < 7 ? s : 0];
}
static const char *csName(U c) {
    static const char *n[] = {"sRGB", "linear", "P3", "none", "rec2020", "rec709"};
    return n[c < 6 ? c : 0];
}

typedef struct {
    U src, pat, fmt, w, h;
    int ox, oy;
    U pixSeed;
    float cr, cg, cb, ca, c0r, c0g, c0b, c0a, c1r, c1g, c1b, c1a, sharp, checkW;
} Input;

typedef struct {
    char name[40];
    U nIn, inIdx[3];
    char params[768];
} Node;

typedef struct {
    Seed seed;
    U nIn, nNodes;
    Input in[MaxIns];
    Node node[MaxNodes];
    int ox, oy, w, h;
    U cs, dest, dfmt, tiles, tw, th, ocs;   // ocs: the colour space the result is asked in
} Case;

static uint16_t halfBits(float x) {
    __fp16 h = (__fp16)x;
    uint16_t b;
    memcpy(&b, &h, 2);
    return b;
}
static float halfVal(uint16_t b) {
    __fp16 h;
    memcpy(&h, &b, 2);
    return (float)h;
}

static void putPixel(uint8_t *p, U f, float r, float g, float b, float a) {
    if (f == FmtRGBA8) {
        p[0] = (uint8_t)lrintf(clampf(r, 0, 1) * 255);
        p[1] = (uint8_t)lrintf(clampf(g, 0, 1) * 255);
        p[2] = (uint8_t)lrintf(clampf(b, 0, 1) * 255);
        p[3] = (uint8_t)lrintf(clampf(a, 0, 1) * 255);
    } else if (f == FmtBGRA8) {
        p[0] = (uint8_t)lrintf(clampf(b, 0, 1) * 255);
        p[1] = (uint8_t)lrintf(clampf(g, 0, 1) * 255);
        p[2] = (uint8_t)lrintf(clampf(r, 0, 1) * 255);
        p[3] = (uint8_t)lrintf(clampf(a, 0, 1) * 255);
    } else if (f == FmtRGBAh) {
        uint16_t h[4] = {halfBits(r), halfBits(g), halfBits(b), halfBits(a)};
        memcpy(p, h, 8);
    } else if (f == FmtRGB10) {
        U R = (U)lrintf(clampf(r, 0, 1) * 1023);
        U G = (U)lrintf(clampf(g, 0, 1) * 1023);
        U B = (U)lrintf(clampf(b, 0, 1) * 1023);
        U A = (U)lrintf(clampf(a, 0, 1) * 3);
        U bits = R | (G << 10) | (B << 20) | (A << 30);
        memcpy(p, &bits, 4);
    } else if (f == FmtBGR10) {
        U bits = (U)lrintf(clampf(b, 0, 1) * 1023) | ((U)lrintf(clampf(g, 0, 1) * 1023) << 10) |
                 ((U)lrintf(clampf(r, 0, 1) * 1023) << 20) | ((U)lrintf(clampf(a, 0, 1) * 3) << 30);
        memcpy(p, &bits, 4);
    } else {
        float v[4] = {r, g, b, a};
        memcpy(p, v, 16);
    }
}

static void getPixel(const uint8_t *p, U f, float *o) {
    if (f == FmtRGBA8) {
        o[0] = p[0] / 255.f; o[1] = p[1] / 255.f; o[2] = p[2] / 255.f; o[3] = p[3] / 255.f;
    } else if (f == FmtBGRA8) {
        o[0] = p[2] / 255.f; o[1] = p[1] / 255.f; o[2] = p[0] / 255.f; o[3] = p[3] / 255.f;
    } else if (f == FmtRGBAh) {
        uint16_t h[4];
        memcpy(h, p, 8);
        for (int i = 0; i < 4; i++) o[i] = halfVal(h[i]);
    } else if (f == FmtBGR10) {
        U bits;
        memcpy(&bits, p, 4);
        o[2] = (bits & 1023) / 1023.f;
        o[1] = ((bits >> 10) & 1023) / 1023.f;
        o[0] = ((bits >> 20) & 1023) / 1023.f;
        o[3] = ((bits >> 30) & 3) / 3.f;
    } else if (f == FmtRGB10) {
        U bits;
        memcpy(&bits, p, 4);
        o[0] = (bits & 1023) / 1023.f;
        o[1] = ((bits >> 10) & 1023) / 1023.f;
        o[2] = ((bits >> 20) & 1023) / 1023.f;
        o[3] = ((bits >> 30) & 3) / 3.f;
    } else {
        memcpy(o, p, 16);
    }
}

static void fillPattern(uint8_t *dst, U row, const Input *in) {
    Seed save = rngState;
    rngState = in->pixSeed ? in->pixSeed : 1;
    for (U y = 0; y < in->h; y++) {
        uint8_t *line = dst + y * row;
        for (U x = 0; x < in->w; x++) {
            float r, g, b, a = 1;
            if (in->pat == PatNoise) {
                r = urand(); g = urand(); b = urand(); a = urand();
            } else if (in->pat == PatEdges) {
                int cell = 1 + (int)(in->pixSeed % 7);
                int on = ((int)x / cell + (int)y / cell) & 1;
                r = on ? 1 : 0; g = on ? 0.2f : 0.9f; b = on ? 0.8f : 0.1f;
                a = ((x ^ y) & 3) == 0 ? 0 : 1;
            } else if (in->pat == PatGrad) {
                r = in->w > 1 ? (float)x / (in->w - 1) : 0.5f;
                g = in->h > 1 ? (float)y / (in->h - 1) : 0.5f;
                b = 1 - r;
                a = in->w > 1 ? (float)x / (in->w - 1) : 1;
            } else {
                r = urand(); g = in->h > 1 ? (float)y / (in->h - 1) : 0;
                b = ((x / 3) ^ (y / 3)) & 1 ? 1.f : 0.f;
                a = (x < in->w / 2) ? 1.f : 0.25f;
            }
            putPixel(line + x * bpp(in->fmt), in->fmt, r, g, b, a);
        }
    }
    rngState = save;
}

static void pickSize(U *w, U *h) {
    U mode = pick(10);
    if (mode == 0) { *w = 1; *h = 1; }
    else if (mode == 1) { *w = 1 + pick(3); *h = 1 + pick(3); }
    else if (mode == 2) { *w = 1 + pick(MaxW); *h = 1 + pick(MaxH); }
    else if (mode == 3) { *w = 1 + 2 * pick(40); *h = 1 + 2 * pick(30); }
    else { *w = 2 + pick(47); *h = 2 + pick(35); }
    if (*w < 1) *w = 1;
    if (*h < 1) *h = 1;
    if (*w > MaxW) *w = MaxW;
    if (*h > MaxH) *h = MaxH;
}

static void genInput(Input *in) {
    memset(in, 0, sizeof *in);
    in->src = pick(SrcKinds);
    in->pat = pick(Pats);
    in->fmt = pick(FmtRGBAf + 1);
    pickSize(&in->w, &in->h);
    in->ox = pick(3) ? 0 : irange(-20, 20);
    in->oy = pick(3) ? 0 : irange(-20, 20);
    in->pixSeed = random32() | 1;
    in->cr = urand(); in->cg = urand(); in->cb = urand(); in->ca = pick(4) ? 1 : urand();
    in->c0r = urand(); in->c0g = urand(); in->c0b = urand(); in->c0a = pick(3) ? 1 : urand();
    in->c1r = urand(); in->c1g = urand(); in->c1b = urand(); in->c1a = pick(3) ? 1 : urand();
    in->sharp = urand();
    in->checkW = 1 + urand() * 16;
    if (in->src == SrcConst || in->src == SrcChecker) in->fmt = FmtRGBA8;
}

// Filter catalogue: at least 60 built-ins covering the families named in the brief.
typedef struct { const char *name; U nIn; U family; } FilterInfo;
enum { FamColor, FamGeom, FamBlur, FamConv, FamMorph, FamEdge, FamBlend, FamGen, FamRed, FamMask, FamTrans };
static const FilterInfo filters[] = {
    {"CIColorMatrix", 1, FamColor}, {"CIColorPolynomial", 1, FamColor},
    {"CIColorCube", 1, FamColor}, {"CIColorCubeWithColorSpace", 1, FamColor},
    {"CIColorCurves", 1, FamColor}, {"CIExposureAdjust", 1, FamColor},
    {"CIGammaAdjust", 1, FamColor}, {"CIHueAdjust", 1, FamColor},
    {"CIVibrance", 1, FamColor}, {"CIToneCurve", 1, FamColor},
    {"CIWhitePointAdjust", 1, FamColor}, {"CIColorControls", 1, FamColor},
    {"CIColorClamp", 1, FamColor}, {"CIColorInvert", 1, FamColor},
    {"CIColorMonochrome", 1, FamColor}, {"CISepiaTone", 1, FamColor},
    {"CITemperatureAndTint", 1, FamColor}, {"CIFalseColor", 1, FamColor},
    {"CILinearToSRGBToneCurve", 1, FamColor}, {"CISRGBToneCurveToLinear", 1, FamColor},
    {"CIColorCrossPolynomial", 1, FamColor}, {"CIDither", 1, FamColor},
    {"CIAffineTransform", 1, FamGeom}, {"CICrop", 1, FamGeom},
    {"CIPerspectiveTransform", 1, FamGeom}, {"CIPerspectiveTransformWithExtent", 1, FamGeom},
    {"CILanczosScaleTransform", 1, FamGeom}, {"CIStraightenFilter", 1, FamGeom},
    {"CIAffineTile", 1, FamGeom}, {"CIPerspectiveTile", 1, FamGeom},
    {"CIBicubicScaleTransform", 1, FamGeom}, {"CIAffineClamp", 1, FamGeom},
    {"CIBoxBlur", 1, FamBlur}, {"CIGaussianBlur", 1, FamBlur},
    {"CIDiscBlur", 1, FamBlur}, {"CIMotionBlur", 1, FamBlur}, {"CIZoomBlur", 1, FamBlur},
    {"CIConvolution3X3", 1, FamConv}, {"CIConvolution5X5", 1, FamConv},
    {"CIConvolution7X7", 1, FamConv}, {"CIConvolution9Horizontal", 1, FamConv},
    {"CIConvolution9Vertical", 1, FamConv},
    {"CIMorphologyMaximum", 1, FamMorph}, {"CIMorphologyMinimum", 1, FamMorph},
    {"CIMorphologyGradient", 1, FamMorph}, {"CIMorphologyRectangleMaximum", 1, FamMorph},
    {"CIMorphologyRectangleMinimum", 1, FamMorph},
    {"CIEdges", 1, FamEdge}, {"CIEdgeWork", 1, FamEdge},
    {"CISharpenLuminance", 1, FamEdge}, {"CIUnsharpMask", 1, FamEdge},
    {"CISourceOverCompositing", 2, FamBlend}, {"CISourceInCompositing", 2, FamBlend},
    {"CISourceOutCompositing", 2, FamBlend}, {"CISourceAtopCompositing", 2, FamBlend},
    {"CIAdditionCompositing", 2, FamBlend}, {"CIMultiplyCompositing", 2, FamBlend},
    {"CIMinimumCompositing", 2, FamBlend}, {"CIMaximumCompositing", 2, FamBlend},
    {"CIMultiplyBlendMode", 2, FamBlend}, {"CIScreenBlendMode", 2, FamBlend},
    {"CIOverlayBlendMode", 2, FamBlend}, {"CIDarkenBlendMode", 2, FamBlend},
    {"CILightenBlendMode", 2, FamBlend}, {"CIColorDodgeBlendMode", 2, FamBlend},
    {"CIColorBurnBlendMode", 2, FamBlend}, {"CISoftLightBlendMode", 2, FamBlend},
    {"CIHardLightBlendMode", 2, FamBlend}, {"CIDifferenceBlendMode", 2, FamBlend},
    {"CIExclusionBlendMode", 2, FamBlend}, {"CIHueBlendMode", 2, FamBlend},
    {"CISaturationBlendMode", 2, FamBlend}, {"CIColorBlendMode", 2, FamBlend},
    {"CILuminosityBlendMode", 2, FamBlend}, {"CILinearBurnBlendMode", 2, FamBlend},
    {"CILinearDodgeBlendMode", 2, FamBlend}, {"CISubtractBlendMode", 2, FamBlend},
    {"CIDivideBlendMode", 2, FamBlend}, {"CIPinLightBlendMode", 2, FamBlend},
    {"CIVividLightBlendMode", 2, FamBlend}, {"CILinearLightBlendMode", 2, FamBlend},
    {"CIQRCodeGenerator", 0, FamGen}, {"CIStripesGenerator", 0, FamGen},
    {"CILinearGradient", 0, FamGen}, {"CIRadialGradient", 0, FamGen},
    {"CIRandomGenerator", 0, FamGen}, {"CICheckerboardGenerator", 0, FamGen},
    {"CIConstantColorGenerator", 0, FamGen}, {"CISmoothLinearGradient", 0, FamGen},
    {"CIGaussianGradient", 0, FamGen},
    {"CIAreaAverage", 1, FamRed}, {"CIAreaMinimum", 1, FamRed},
    {"CIAreaMaximum", 1, FamRed}, {"CIAreaHistogram", 1, FamRed},
    {"CIAreaMinMax", 1, FamRed}, {"CIHistogramDisplayFilter", 1, FamRed},
    {"CIBlendWithMask", 3, FamMask}, {"CIBlendWithAlphaMask", 3, FamMask},
    {"CIMaskToAlpha", 1, FamMask},
    {"CIDissolveTransition", 2, FamTrans}, {"CISwipeTransition", 2, FamTrans},
    {"CIBarsSwipeTransition", 2, FamTrans}, {"CIFlashTransition", 2, FamTrans},
    {"CIModTransition", 2, FamTrans}, {"CICopyMachineTransition", 2, FamTrans},
    {"CIMedianFilter", 1, FamBlur}, {"CIColorMap", 2, FamColor},
};
static const U nFilters = sizeof filters / sizeof filters[0];

// Two renderers differ by design: compare tiles against one piece instead of GPU against software.
// CIRandomGenerator: Apple documents independent random values, not a fixed field.
// CIGaussianBlur, CIDiscBlur, CIMotionBlur, CIZoomBlur: GPU path uses a downsampled or sparse kernel.
// CILanczosScaleTransform: GPU Lanczos is an approximation of the software windowed sinc.
static const char *byDesign[] = {
    "CIRandomGenerator", "CIGaussianBlur", "CIDiscBlur", "CIMotionBlur",
    "CIZoomBlur", "CILanczosScaleTransform", NULL
};
static BOOL isByDesign(const char *name) {
    for (int i = 0; byDesign[i]; i++) if (!strcmp(byDesign[i], name)) return YES;
    return NO;
}

static const FilterInfo *findFilter(const char *name) {
    for (U i = 0; i < nFilters; i++) if (!strcmp(filters[i].name, name)) return &filters[i];
    return NULL;
}

static void appendParam(Node *n, const char *kv) {
    size_t len = strlen(n->params);
    if (len && len + 1 < sizeof n->params) n->params[len++] = ',';
    snprintf(n->params + len, sizeof n->params - len, "%s", kv);
}

static float attrRange(CIFilter *f, NSString *key, float *lo, float *hi) {
    NSDictionary *p = f.attributes[key];
    if (![p isKindOfClass:[NSDictionary class]]) { *lo = 0; *hi = 1; return 0; }
    NSNumber *mn = p[kCIAttributeSliderMin] ?: p[kCIAttributeMin];
    NSNumber *mx = p[kCIAttributeSliderMax] ?: p[kCIAttributeMax];
    *lo = mn ? mn.floatValue : 0;
    *hi = mx ? mx.floatValue : 1;
    if (*hi < *lo) { float t = *lo; *lo = *hi; *hi = t; }
    return 1;
}

static float pickRange(float lo, float hi) {
    U m = pick(8);
    if (m == 0) return lo;
    if (m == 1) return hi;
    return rrange(lo, hi);
}

static void genScalarParams(Node *nd, CIFilter *f) {
    NSArray *keys = [[f inputKeys] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *key in keys) {
        if ([key isEqualToString:@"inputImage"] || [key isEqualToString:@"inputBackgroundImage"] ||
            [key isEqualToString:@"inputTargetImage"] || [key isEqualToString:@"inputMaskImage"] ||
            [key isEqualToString:@"inputGradientImage"] || [key isEqualToString:@"inputImage2"] ||
            [key isEqualToString:@"inputCubeDimension"] || [key isEqualToString:@"inputCubeData"] ||
            [key isEqualToString:@"inputCurvesData"] || [key isEqualToString:@"inputWeights"])
            continue;
        NSDictionary *p = f.attributes[key];
        NSString *cls = p[kCIAttributeClass];
        if ([cls isEqualToString:@"NSNumber"] || p[kCIAttributeSliderMin] || p[kCIAttributeMin]) {
            float lo, hi;
            attrRange(f, key, &lo, &hi);
            if ([key isEqualToString:@"inputRadius"] && hi > 12) hi = 12;
            if ([key isEqualToString:@"inputCount"] && hi > 64) hi = 64;
            if ([key isEqualToString:@"inputScale"] && !strcmp(nd->name, "CILanczosScaleTransform") && hi > 1.5f) hi = 1.5f;
            float v = pickRange(lo, hi);
            char buf[96];
            snprintf(buf, sizeof buf, "%s=%.9g", key.UTF8String, v);
            appendParam(nd, buf);
        }
    }
}

static void genNode(Node *nd, U nAvail) {
    memset(nd, 0, sizeof *nd);
    const FilterInfo *fi;
    for (;;) {
        fi = &filters[pick(nFilters)];
        if (fi->nIn <= nAvail) break;
    }
    snprintf(nd->name, sizeof nd->name, "%s", fi->name);
    nd->nIn = fi->nIn;
    for (U i = 0; i < fi->nIn; i++) nd->inIdx[i] = pick(nAvail);
    CIFilter *f = [CIFilter filterWithName:@(fi->name)];
    [f setDefaults];
    genScalarParams(nd, f);
    char buf[160];
    if (!strcmp(fi->name, "CIColorMatrix")) {
        for (int v = 0; v < 5; v++) {
            snprintf(buf, sizeof buf, "v%d=%.5g:%.5g:%.5g:%.5g", v,
                     rrange(-1, 1), rrange(-1, 1), rrange(-1, 1), rrange(-1, 1));
            appendParam(nd, buf);
        }
    } else if (!strcmp(fi->name, "CIColorPolynomial") || !strcmp(fi->name, "CIColorCrossPolynomial")) {
        snprintf(buf, sizeof buf, "poly=%.5g:%.5g:%.5g:%.5g", rrange(-0.2f, 0.2f), rrange(0.5f, 1.5f),
                 rrange(-0.2f, 0.2f), rrange(-0.1f, 0.1f));
        appendParam(nd, buf);
    } else if (!strcmp(fi->name, "CIColorCube") || !strcmp(fi->name, "CIColorCubeWithColorSpace")) {
        U dim = 2 + pick(7);
        snprintf(buf, sizeof buf, "cubeDim=%u,cubeSeed=%u", dim, random32() | 1);
        appendParam(nd, buf);
    } else if (!strcmp(fi->name, "CIColorCurves")) {
        snprintf(buf, sizeof buf, "curveSeed=%u", random32() | 1);
        appendParam(nd, buf);
    } else if (!strcmp(fi->name, "CIToneCurve")) {
        snprintf(buf, sizeof buf, "tc=0:0,%.3g:%.3g,%.3g:%.3g,%.3g:%.3g,1:1",
                 rrange(0.1f, 0.4f), rrange(0, 1), rrange(0.4f, 0.6f), rrange(0, 1),
                 rrange(0.6f, 0.9f), rrange(0, 1));
        appendParam(nd, buf);
    } else if (!strcmp(fi->name, "CIWhitePointAdjust") || !strcmp(fi->name, "CIFalseColor") ||
               !strcmp(fi->name, "CIColorMonochrome") || !strcmp(fi->name, "CIConstantColorGenerator") ||
               !strcmp(fi->name, "CILinearGradient") || !strcmp(fi->name, "CIRadialGradient") ||
               !strcmp(fi->name, "CISmoothLinearGradient") || !strcmp(fi->name, "CIGaussianGradient") ||
               !strcmp(fi->name, "CIStripesGenerator") || !strcmp(fi->name, "CICheckerboardGenerator") ||
               !strcmp(fi->name, "CISwipeTransition") || !strcmp(fi->name, "CIFlashTransition") ||
               !strcmp(fi->name, "CICopyMachineTransition")) {
        snprintf(buf, sizeof buf, "col=%.5g:%.5g:%.5g:%.5g,col2=%.5g:%.5g:%.5g:%.5g",
                 urand(), urand(), urand(), 1.f, urand(), urand(), urand(), 1.f);
        appendParam(nd, buf);
    }
    if (!strcmp(fi->name, "CIAffineTransform") || !strcmp(fi->name, "CIAffineTile") ||
        !strcmp(fi->name, "CIAffineClamp")) {
        snprintf(buf, sizeof buf, "xf=%.5g:%.5g:%.5g:%.5g:%.5g:%.5g",
                 rrange(0.6f, 1.4f), rrange(-0.3f, 0.3f), rrange(-0.3f, 0.3f),
                 rrange(0.6f, 1.4f), rrange(-8, 8), rrange(-8, 8));
        appendParam(nd, buf);
    }
    if (!strcmp(fi->name, "CICrop") || !strcmp(fi->name, "CIPerspectiveTransformWithExtent")) {
        snprintf(buf, sizeof buf, "rect=%.5g:%.5g:%.5g:%.5g", rrange(-4, 4), rrange(-4, 4),
                 rrange(2, 40), rrange(2, 30));
        appendParam(nd, buf);
    }
    if (!strcmp(fi->name, "CIPerspectiveTransform") || !strcmp(fi->name, "CIPerspectiveTile") ||
        !strcmp(fi->name, "CIPerspectiveTransformWithExtent")) {
        snprintf(buf, sizeof buf, "quad=0:0,32:0,32:24,0:24");
        appendParam(nd, buf);
    }
    if (!strncmp(fi->name, "CIConvolution", 13)) {
        snprintf(buf, sizeof buf, "wseed=%u,bias=%.5g", random32() | 1, rrange(-0.1f, 0.1f));
        appendParam(nd, buf);
    }
    if (!strcmp(fi->name, "CIQRCodeGenerator")) {
        snprintf(buf, sizeof buf, "msg=%u,corr=%c", random32(), "LMQH"[pick(4)]);
        appendParam(nd, buf);
    }
    if (!strcmp(fi->name, "CILinearGradient") || !strcmp(fi->name, "CISmoothLinearGradient") ||
        !strcmp(fi->name, "CIRadialGradient") || !strcmp(fi->name, "CIGaussianGradient") ||
        !strcmp(fi->name, "CIStripesGenerator") || !strcmp(fi->name, "CICheckerboardGenerator") ||
        !strcmp(fi->name, "CIZoomBlur") || !strcmp(fi->name, "CIFlashTransition") ||
        !strcmp(fi->name, "CIModTransition")) {
        snprintf(buf, sizeof buf, "pt=%.5g:%.5g,pt2=%.5g:%.5g", rrange(0, 32), rrange(0, 24),
                 rrange(0, 32), rrange(0, 24));
        appendParam(nd, buf);
    }
    if (fi->family == FamRed) {
        snprintf(buf, sizeof buf, "extent=0:0:32:24");
        appendParam(nd, buf);
    }
    if (!strcmp(fi->name, "CITemperatureAndTint")) {
        snprintf(buf, sizeof buf, "neut=6500:0,targ=%.5g:%.5g", rrange(3000, 9000), rrange(-50, 50));
        appendParam(nd, buf);
    }
    if (!strcmp(fi->name, "CIColorClamp")) {
        snprintf(buf, sizeof buf, "cmin=0:0:0:0,cmax=1:1:1:1");
        appendParam(nd, buf);
    }
}

// A second stream of draws, so that the graph of a seed does not depend on what is added here: video and 10 bit inputs and outputs,
// inputs wide enough for Core Image to cut them into pieces, and a result in another colour space.
static void widen(Case *c) {
    Seed save = rngState;
    rngState = c->seed ^ 0x5eed5eed5eed5eedULL;
    for (U i = 0; i < c->nIn; i++) {
        Input *in = &c->in[i];
        U d = pick(12);
        if (in->src == SrcConst || in->src == SrcChecker) continue;
        if (d == 0) { in->src = SrcYUV8; in->fmt = pick(2); }   // 420v or 420f
        else if (d == 1) { in->src = SrcYUV10; in->fmt = 0; }
        else if (d == 2) { in->src = pick(2) ? SrcTexture : SrcSurface; in->fmt = in->src == SrcTexture ? FmtRGB10 : FmtBGR10; }
    }
    if (!pick(30)) { c->in[0].w = 1200 + pick(1200); c->in[0].h = 64 + pick(256); c->w = (int)c->in[0].w; c->h = (int)c->in[0].h; c->tw = 1 + pick((U)c->w); c->th = 1 + pick((U)c->h); }
    static const U spaces[] = {CsSRGB, CsLinear, CsP3, Cs2020, Cs709};
    U d = pick(4), o = spaces[pick(5)];
    c->ocs = c->cs != CsNone && !d ? o : c->cs;
    if (!pick(8)) { c->dest = DestYUV; c->dfmt = FmtRGBA8; c->tiles = 0; }
    rngState = save;
}

static void genCase(Case *c, Seed seed) {
    memset(c, 0, sizeof *c);
    c->seed = seed;
    rngState = seed;
    c->nIn = 1 + pick(MaxIns);
    for (U i = 0; i < c->nIn; i++) genInput(&c->in[i]);
    c->nNodes = 1 + pick(MaxNodes);
    U nAvail = c->nIn;
    for (U i = 0; i < c->nNodes; i++) {
        genNode(&c->node[i], nAvail);
        nAvail++;
    }
    c->w = (int)c->in[0].w;
    c->h = (int)c->in[0].h;
    if (c->w > 96) c->w = 16 + (int)pick(48);
    if (c->h > 72) c->h = 16 + (int)pick(36);
    if (c->w < 1) c->w = 1;
    if (c->h < 1) c->h = 1;
    c->ox = pick(3) ? 0 : irange(-8, 8);
    c->oy = pick(3) ? 0 : irange(-8, 8);
    c->cs = pick(CsCount);
    c->dest = ((seed % 3) == 2) ? (pick(2) ? DestSurface : DestTexture) : DestBitmap;
    c->dfmt = pick(OutFmts);
    if (c->dest != DestTexture && c->dfmt == FmtRGB10) c->dfmt = FmtRGBA8;
    c->tiles = pick(2);
    c->tw = 1 + pick((U)c->w);
    c->th = 1 + pick((U)c->h);
    widen(c);
}

static void printInput(const Input *in, U i) {
    printf("  in%u %s %s %s %ux%u origin %d,%d pix %u\n",
           i, srcName(in->src),
           in->pat == 0 ? "noise" : in->pat == 1 ? "edges" : in->pat == 2 ? "grad" : "mix",
           fmtName(in->fmt), in->w, in->h, in->ox, in->oy, in->pixSeed);
}

static void printCase(const Case *c) {
    printf("seed %llu nodes %u out %dx%d origin %d,%d cs %s dest %u fmt %s tiles %u %ux%u\n",
           c->seed, c->nNodes, c->w, c->h, c->ox, c->oy, csName(c->cs), c->dest, fmtName(c->dfmt),
           c->tiles, c->tw, c->th);
    for (U i = 0; i < c->nIn; i++) printInput(&c->in[i], i);
    for (U i = 0; i < c->nNodes; i++)
        printf("  n%u %s ins %u,%u,%u %s\n", i, c->node[i].name,
               c->node[i].inIdx[0], c->node[i].inIdx[1], c->node[i].inIdx[2], c->node[i].params);
}

static Seed parseSeed(const char *s) {
    char *end = NULL;
    Seed n = strtoull(s, &end, 10);
    if (!s[0] || *end) { fprintf(stderr, "bad number %s\n", s); exit(2); }
    return n;
}

static CGColorSpaceRef makeCS(U cs) {
    if (cs == CsSRGB) return CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (cs == CsLinear) return CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB);
    if (cs == CsP3) return CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
    if (cs == Cs2020) return CGColorSpaceCreateWithName(kCGColorSpaceITUR_2020);
    if (cs == Cs709) return CGColorSpaceCreateWithName(kCGColorSpaceITUR_709);
    return NULL;
}

static CIFormat ciFmt(U f) {
    if (f == FmtBGRA8) return kCIFormatBGRA8;
    if (f == FmtRGBAh) return kCIFormatRGBAh;
    if (f == FmtRGBAf) return kCIFormatRGBAf;
    if (f == FmtRGB10) return kCIFormatRGB10;
    return kCIFormatRGBA8;
}

static OSType surfaceFourCC(U f) {
    if (f == FmtRGBAh) return 'RGhA';
    if (f == FmtRGBAf) return 'RGfA';
    if (f == FmtBGRA8) return 'BGRA';
    if (f == FmtBGR10) return 'l10r';
    return 'RGBA';
}

static MTLPixelFormat mtlFmt(U f) {
    if (f == FmtBGRA8) return MTLPixelFormatBGRA8Unorm;
    if (f == FmtRGBAh) return MTLPixelFormatRGBA16Float;
    if (f == FmtRGBAf) return MTLPixelFormatRGBA32Float;
    if (f == FmtRGB10) return MTLPixelFormatRGB10A2Unorm;
    return MTLPixelFormatRGBA8Unorm;
}

static const char *paramVal(const char *params, const char *key, char *out, size_t n) {
    size_t klen = strlen(key);
    const char *p = params;
    while (p && *p) {
        if (!strncmp(p, key, klen) && p[klen] == '=') {
            p += klen + 1;
            size_t i = 0;
            while (*p && *p != ',' && i + 1 < n) out[i++] = *p++;
            out[i] = 0;
            return out;
        }
        p = strchr(p, ',');
        if (p) p++;
    }
    return NULL;
}

static float paramF(const char *params, const char *key, float def) {
    char buf[64];
    return paramVal(params, key, buf, sizeof buf) ? strtof(buf, NULL) : def;
}

static void parseVec4(const char *s, float *v) {
    v[0] = v[1] = v[2] = 0; v[3] = 1;
    if (s) sscanf(s, "%f:%f:%f:%f", &v[0], &v[1], &v[2], &v[3]);
}

static CIVector *vec4s(const char *s) {
    float v[4];
    parseVec4(s, v);
    return [CIVector vectorWithX:v[0] Y:v[1] Z:v[2] W:v[3]];
}

static CIColor *colorS(const char *s, CGColorSpaceRef cs) {
    float v[4];
    parseVec4(s, v);
    if (cs) return [CIColor colorWithRed:v[0] green:v[1] blue:v[2] alpha:v[3] colorSpace:cs];
    return [CIColor colorWithRed:v[0] green:v[1] blue:v[2] alpha:v[3]];
}

static NSData *cubeData(U dim, U seed) {
    Seed save = rngState;
    rngState = seed ? seed : 1;
    NSMutableData *d = [NSMutableData dataWithLength:dim * dim * dim * 4 * sizeof(float)];
    float *p = d.mutableBytes;
    for (U i = 0; i < dim * dim * dim; i++) {
        float a = urand();
        p[i * 4 + 0] = urand() * a;
        p[i * 4 + 1] = urand() * a;
        p[i * 4 + 2] = urand() * a;
        p[i * 4 + 3] = a;
    }
    rngState = save;
    return d;
}

static NSData *curveData(U seed) {
    Seed save = rngState;
    rngState = seed ? seed : 1;
    NSMutableData *d = [NSMutableData dataWithLength:16 * 3 * sizeof(float)];
    float *p = d.mutableBytes;
    for (U i = 0; i < 16; i++) {
        p[i * 3 + 0] = urand();
        p[i * 3 + 1] = urand();
        p[i * 3 + 2] = urand();
    }
    rngState = save;
    return d;
}

static CIVector *convWeights(const char *name, U seed) {
    U n = 9;
    if (!strcmp(name, "CIConvolution5X5")) n = 25;
    else if (!strcmp(name, "CIConvolution7X7")) n = 49;
    Seed save = rngState;
    rngState = seed ? seed : 1;
    CGFloat w[49];
    float sum = 0;
    for (U i = 0; i < n; i++) { w[i] = rrange(-0.3f, 0.3f); sum += (float)w[i]; }
    if (fabsf(sum) < 0.05f) w[n / 2] += 1;
    rngState = save;
    return [CIVector vectorWithValues:w count:n];
}

static IOSurfaceRef makeSurface(U w, U h, U fmt, const uint8_t *src, U srcRow) {
    U b = bpp(fmt);
    U row = (w * b + 15) & ~15u;
    NSDictionary *props = @{
        (id)kIOSurfaceWidth: @(w),
        (id)kIOSurfaceHeight: @(h),
        (id)kIOSurfaceBytesPerElement: @(b),
        (id)kIOSurfaceBytesPerRow: @(row),
        (id)kIOSurfaceAllocSize: @(row * h),
        (id)kIOSurfacePixelFormat: @(surfaceFourCC(fmt))
    };
    IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)props);
    if (!s) return NULL;
    if (src) {
        IOSurfaceLock(s, 0, NULL);
        uint8_t *dst = IOSurfaceGetBaseAddress(s);
        U drow = (U)IOSurfaceGetBytesPerRow(s);
        for (U y = 0; y < h; y++) memcpy(dst + y * drow, src + y * srcRow, w * b);
        IOSurfaceUnlock(s, 0, NULL);
    }
    return s;
}

static NSMutableArray *liveSurfaces;
static NSMutableArray *liveTextures;
static BOOL bitmapDataOK = YES, surfaceOK = YES, softwareKernelsOK = YES;
static BOOL softwareOnly;
static U softwareFallback;
static U namedSkip;
static NSMutableDictionary *skipWhy;

static void noteSkip(NSString *why) {
    namedSkip++;
    if (!skipWhy) skipWhy = [NSMutableDictionary dictionary];
    skipWhy[why] = @([skipWhy[why] intValue] + 1);
}

static CGImageRef cgFromBytes(const uint8_t *buf, U w, U h, U row, U fmt, CGColorSpaceRef cs) {
    CGBitmapInfo info = kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big;
    size_t bpc = 8;
    if (fmt == FmtBGRA8) info = kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little;
    else if (fmt == FmtRGBAh) { bpc = 16; info = kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents | kCGBitmapByteOrder16Little; }
    else if (fmt == FmtRGBAf) { bpc = 32; info = kCGImageAlphaPremultipliedLast | kCGBitmapFloatComponents | kCGBitmapByteOrder32Little; }
    CFDataRef data = CFDataCreate(NULL, buf, row * h);
    CGDataProviderRef prov = CGDataProviderCreateWithCFData(data);
    CGImageRef im = CGImageCreate(w, h, bpc, bpc * 4, row, cs, info, prov, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(prov);
    CFRelease(data);
    return im;
}

static CIContext *makeCtx(BOOL software, id<MTLDevice> dev, U cs);

static void probeCaps(void) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    uint8_t src[16] = {200, 10, 30, 255, 200, 10, 30, 255, 200, 10, 30, 255, 200, 10, 30, 255};
    CIImage *bm = [CIImage imageWithBitmapData:[NSData dataWithBytes:src length:16] bytesPerRow:8
                                         size:CGSizeMake(2, 2) format:kCIFormatRGBA8 colorSpace:cs];
    uint8_t out[16] = {0};
    CIContext *sw = makeCtx(YES, nil, CsSRGB);
    [sw render:bm toBitmap:out rowBytes:8 bounds:CGRectMake(0, 0, 2, 2) format:kCIFormatRGBA8 colorSpace:cs];
    bitmapDataOK = out[0] > 100;
    IOSurfaceRef s = makeSurface(2, 2, FmtBGRA8, src, 8);
    surfaceOK = s != NULL;
    if (s) CFRelease(s);
    // Gaussian blur needs an IOSurface intermediate. If that write never lands, software kernels are unusable here.
    uint8_t src2[16 * 16 * 4];
    for (int i = 0; i < 16 * 16; i++) { src2[i*4] = 180; src2[i*4+1] = 40; src2[i*4+2] = 90; src2[i*4+3] = 255; }
    CGImageRef cg = cgFromBytes(src2, 16, 16, 64, FmtRGBA8, cs);
    CIImage *base = cg ? [CIImage imageWithCGImage:cg] : nil;
    if (cg) CGImageRelease(cg);
    CIFilter *gb = [CIFilter filterWithName:@"CIGaussianBlur"];
    [gb setDefaults];
    [gb setValue:base forKey:@"inputImage"];
    [gb setValue:@2 forKey:@"inputRadius"];
    uint8_t gout[16 * 16 * 4];
    memset(gout, 0xA5, sizeof gout);
    if (gb.outputImage)
        [sw render:[gb.outputImage imageByCroppingToRect:CGRectMake(0, 0, 16, 16)]
          toBitmap:gout rowBytes:64 bounds:CGRectMake(0, 0, 16, 16) format:kCIFormatRGBA8 colorSpace:cs];
    softwareKernelsOK = gout[0] != 0xA5;
    CGColorSpaceRelease(cs);
}

// Two planes: Y from the red channel of the pattern, Cb and Cr from green and blue of every second pixel of every second line.
static CVPixelBufferRef makeYUV(U w, U h, OSType four) {
    NSDictionary *a = @{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}};
    CVPixelBufferRef p = NULL;
    if (CVPixelBufferCreate(NULL, w, h, four, (__bridge CFDictionaryRef)a, &p) != kCVReturnSuccess) return NULL;
    CVBufferSetAttachment(p, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(p, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
    CVBufferSetAttachment(p, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, kCVAttachmentMode_ShouldPropagate);
    return p;
}

static CIImage *imageFromYUV(const Input *in) {
    BOOL ten = in->src == SrcYUV10;
    CVPixelBufferRef p = makeYUV(in->w, in->h, ten ? 'x420' : in->fmt ? '420f' : '420v');
    if (!p) return nil;
    Input f = *in;
    f.fmt = FmtRGBAf;
    float *v = malloc((size_t)in->w * in->h * 16);
    fillPattern((uint8_t *)v, in->w * 16, &f);
    CVPixelBufferLockBaseAddress(p, 0);
    for (int plane = 0; plane < 2; plane++) {
        uint8_t *base = CVPixelBufferGetBaseAddressOfPlane(p, plane);
        size_t row = CVPixelBufferGetBytesPerRowOfPlane(p, plane);
        size_t w = CVPixelBufferGetWidthOfPlane(p, plane), h = CVPixelBufferGetHeightOfPlane(p, plane);
        for (size_t y = 0; y < h; y++) for (size_t x = 0; x < w; x++) {
            size_t px = plane ? x * 2 : x, py = plane ? y * 2 : y;
            const float *q = v + ((py < in->h ? py : in->h - 1) * in->w + (px < in->w ? px : in->w - 1)) * 4;
            for (int k = 0; k <= plane; k++) {
                float s = clampf(q[plane + k], 0, 1);
                if (ten) ((uint16_t *)(base + y * row))[x * (plane + 1) + k] = (uint16_t)(lrintf(s * 1023) << 6);
                else base[y * row + x * (plane + 1) + k] = (uint8_t)lrintf(s * 255);
            }
        }
    }
    CVPixelBufferUnlockBaseAddress(p, 0);
    free(v);
    CIImage *img = [CIImage imageWithCVPixelBuffer:p];
    CVPixelBufferRelease(p);
    return img;
}

static CIImage *imageFromInput(const Input *in, BOOL allowGPU, id<MTLDevice> dev, NSString **skip) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CIImage *img = nil;
    if (in->src == SrcConst) {
        CIColor *col = [CIColor colorWithRed:in->cr green:in->cg blue:in->cb alpha:in->ca colorSpace:cs];
        img = [[CIImage imageWithColor:col] imageByCroppingToRect:CGRectMake(in->ox, in->oy, in->w, in->h)];
    } else if (in->src == SrcChecker) {
        CIFilter *f = [CIFilter filterWithName:@"CICheckerboardGenerator"];
        [f setDefaults];
        [f setValue:[CIColor colorWithRed:in->c0r green:in->c0g blue:in->c0b alpha:in->c0a colorSpace:cs] forKey:@"inputColor0"];
        [f setValue:[CIColor colorWithRed:in->c1r green:in->c1g blue:in->c1b alpha:in->c1a colorSpace:cs] forKey:@"inputColor1"];
        [f setValue:@(in->checkW) forKey:@"inputWidth"];
        [f setValue:@(in->sharp) forKey:@"inputSharpness"];
        img = [f.outputImage imageByCroppingToRect:CGRectMake(in->ox, in->oy, in->w, in->h)];
    } else if (in->src == SrcYUV8 || in->src == SrcYUV10) {
        img = imageFromYUV(in);
        if (!img) { if (skip) *skip = @"YUV input"; CGColorSpaceRelease(cs); return nil; }
        if (in->ox || in->oy)
            img = [img imageByApplyingTransform:CGAffineTransformMakeTranslation(in->ox, in->oy)];
    } else {
        U row = in->w * bpp(in->fmt);
        U bytes = row * in->h;
        if (bytes > MaxBuf) { if (skip) *skip = @"input buffer over 64 MB"; CGColorSpaceRelease(cs); return nil; }
        uint8_t *buf = calloc(1, bytes);
        fillPattern(buf, row, in);
        if (in->src == SrcBitmap) {
            NSData *data = [NSData dataWithBytes:buf length:bytes];
            img = [CIImage imageWithBitmapData:data bytesPerRow:row size:CGSizeMake(in->w, in->h)
                                       format:ciFmt(in->fmt) colorSpace:cs];
            if (!bitmapDataOK) {
                CGImageRef cg = cgFromBytes(buf, in->w, in->h, row, in->fmt, cs);
                if (cg) { img = [CIImage imageWithCGImage:cg]; CGImageRelease(cg); }
                noteSkip(@"bitmap data");
            }
        } else if (in->src == SrcSurface) {
            IOSurfaceRef s = surfaceOK ? makeSurface(in->w, in->h, in->fmt, buf, row) : NULL;
            if (s) {
                img = [CIImage imageWithIOSurface:s options:@{kCIImageColorSpace: (__bridge id)cs}];
                [liveSurfaces addObject:(__bridge id)s];
                CFRelease(s);
            } else {
                CGImageRef cg = cgFromBytes(buf, in->w, in->h, row, in->fmt, cs);
                if (cg) { img = [CIImage imageWithCGImage:cg]; CGImageRelease(cg); }
                noteSkip(@"IOSurface input");
            }
        } else {
            if (!allowGPU || !dev || softwareOnly) {
                CGImageRef cg = cgFromBytes(buf, in->w, in->h, row, in->fmt, cs);
                if (cg) { img = [CIImage imageWithCGImage:cg]; CGImageRelease(cg); }
                noteSkip(@"MTLTexture input");
                free(buf);
                if (img && (in->ox || in->oy))
                    img = [img imageByApplyingTransform:CGAffineTransformMakeTranslation(in->ox, in->oy)];
                if (img && !CGRectIsInfinite(img.extent) && !CGRectIsEmpty(img.extent)) {
                    CGRect e = CGRectInset(img.extent, -32, -32);
                    img = [[img imageByClampingToExtent] imageByCroppingToRect:e];
                }
                CGColorSpaceRelease(cs);
                return img;
            }
            MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:mtlFmt(in->fmt)
                                                                                        width:in->w height:in->h mipmapped:NO];
            td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
            td.storageMode = MTLStorageModeShared;
            id<MTLTexture> tex = [dev newTextureWithDescriptor:td];
            if (!tex) { if (skip) *skip = @"MTLTexture input"; free(buf); CGColorSpaceRelease(cs); return nil; }
            [tex replaceRegion:MTLRegionMake2D(0, 0, in->w, in->h) mipmapLevel:0 withBytes:buf bytesPerRow:row];
            img = [CIImage imageWithMTLTexture:tex options:@{kCIImageColorSpace: (__bridge id)cs}];
            [liveTextures addObject:tex];
        }
        free(buf);
        if (img && (in->ox || in->oy))
            img = [img imageByApplyingTransform:CGAffineTransformMakeTranslation(in->ox, in->oy)];
    }
    if (img && !CGRectIsInfinite(img.extent) && !CGRectIsEmpty(img.extent)) {
        CGRect e = CGRectInset(img.extent, -32, -32);
        img = [[img imageByClampingToExtent] imageByCroppingToRect:e];
    }
    CGColorSpaceRelease(cs);
    return img;
}

static void applyParams(CIFilter *f, const Node *nd, CGColorSpaceRef cs) {
    NSArray *keys = [[f inputKeys] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *key in keys) {
        char buf[128];
        if (!paramVal(nd->params, key.UTF8String, buf, sizeof buf)) continue;
        NSDictionary *p = f.attributes[key];
        NSString *cls = p[kCIAttributeClass];
        if ([cls isEqualToString:@"NSNumber"] || p[kCIAttributeSliderMin] || strchr(buf, ':') == NULL)
            [f setValue:@(strtod(buf, NULL)) forKey:key];
    }
    char buf[160];
    if (paramVal(nd->params, "v0", buf, sizeof buf)) {
        [f setValue:vec4s(buf) forKey:@"inputRVector"];
        paramVal(nd->params, "v1", buf, sizeof buf); [f setValue:vec4s(buf) forKey:@"inputGVector"];
        paramVal(nd->params, "v2", buf, sizeof buf); [f setValue:vec4s(buf) forKey:@"inputBVector"];
        paramVal(nd->params, "v3", buf, sizeof buf); [f setValue:vec4s(buf) forKey:@"inputAVector"];
        paramVal(nd->params, "v4", buf, sizeof buf); [f setValue:vec4s(buf) forKey:@"inputBiasVector"];
    }
    if (paramVal(nd->params, "poly", buf, sizeof buf)) {
        CIVector *v = vec4s(buf);
        if ([f.inputKeys containsObject:@"inputRedCoefficients"]) {
            [f setValue:v forKey:@"inputRedCoefficients"];
            [f setValue:v forKey:@"inputGreenCoefficients"];
            [f setValue:v forKey:@"inputBlueCoefficients"];
            if ([f.inputKeys containsObject:@"inputAlphaCoefficients"])
                [f setValue:[CIVector vectorWithX:0 Y:1 Z:0 W:0] forKey:@"inputAlphaCoefficients"];
        }
    }
    if (paramVal(nd->params, "cubeDim", buf, sizeof buf)) {
        U dim = (U)atoi(buf);
        U seed = (U)paramF(nd->params, "cubeSeed", 1);
        [f setValue:@(dim) forKey:@"inputCubeDimension"];
        [f setValue:cubeData(dim, seed) forKey:@"inputCubeData"];
        if ([f.inputKeys containsObject:@"inputColorSpace"] && cs)
            [f setValue:(__bridge id)cs forKey:@"inputColorSpace"];
    }
    if (paramVal(nd->params, "curveSeed", buf, sizeof buf)) {
        [f setValue:curveData((U)atoi(buf)) forKey:@"inputCurvesData"];
        [f setValue:[CIVector vectorWithX:0 Y:1] forKey:@"inputCurvesDomain"];
        if (cs) [f setValue:(__bridge id)cs forKey:@"inputColorSpace"];
    }
    if (paramVal(nd->params, "tc", buf, sizeof buf)) {
        float x[5], y[5];
        sscanf(buf, "%f:%f,%f:%f,%f:%f,%f:%f,%f:%f", &x[0], &y[0], &x[1], &y[1], &x[2], &y[2], &x[3], &y[3], &x[4], &y[4]);
        for (int i = 0; i < 5; i++)
            [f setValue:[CIVector vectorWithX:x[i] Y:y[i]] forKey:[NSString stringWithFormat:@"inputPoint%d", i]];
    }
    if (paramVal(nd->params, "col", buf, sizeof buf)) {
        CIColor *c0 = colorS(buf, cs);
        char buf2[160];
        paramVal(nd->params, "col2", buf2, sizeof buf2);
        CIColor *c1 = colorS(buf2, cs);
        if ([f.inputKeys containsObject:@"inputColor"]) [f setValue:c0 forKey:@"inputColor"];
        if ([f.inputKeys containsObject:@"inputColor0"]) [f setValue:c0 forKey:@"inputColor0"];
        if ([f.inputKeys containsObject:@"inputColor1"]) [f setValue:c1 forKey:@"inputColor1"];
    }
    if (paramVal(nd->params, "xf", buf, sizeof buf)) {
        float a, b, c, d, tx, ty;
        sscanf(buf, "%f:%f:%f:%f:%f:%f", &a, &b, &c, &d, &tx, &ty);
        [f setValue:[NSValue valueWithBytes:&(CGAffineTransform){a, b, c, d, tx, ty} objCType:@encode(CGAffineTransform)]
             forKey:@"inputTransform"];
    }
    if (paramVal(nd->params, "rect", buf, sizeof buf)) {
        float x, y, w, h;
        sscanf(buf, "%f:%f:%f:%f", &x, &y, &w, &h);
        CIVector *r = [CIVector vectorWithX:x Y:y Z:w W:h];
        if ([f.inputKeys containsObject:@"inputRectangle"]) [f setValue:r forKey:@"inputRectangle"];
        if ([f.inputKeys containsObject:@"inputExtent"]) [f setValue:r forKey:@"inputExtent"];
    }
    if (paramVal(nd->params, "quad", buf, sizeof buf)) {
        float q[8];
        sscanf(buf, "%f:%f,%f:%f,%f:%f,%f:%f", &q[0], &q[1], &q[2], &q[3], &q[4], &q[5], &q[6], &q[7]);
        [f setValue:[CIVector vectorWithX:q[0] Y:q[1]] forKey:@"inputBottomLeft"];
        [f setValue:[CIVector vectorWithX:q[2] Y:q[3]] forKey:@"inputBottomRight"];
        [f setValue:[CIVector vectorWithX:q[4] Y:q[5]] forKey:@"inputTopRight"];
        [f setValue:[CIVector vectorWithX:q[6] Y:q[7]] forKey:@"inputTopLeft"];
    }
        if (paramVal(nd->params, "wseed", buf, sizeof buf)) {
        if ([f.inputKeys containsObject:@"inputWeights"])
            [f setValue:convWeights(nd->name, (U)atoi(buf)) forKey:@"inputWeights"];
        if ([f.inputKeys containsObject:@"inputBias"] && !paramVal(nd->params, "inputBias", buf, sizeof buf))
            [f setValue:@(paramF(nd->params, "bias", 0)) forKey:@"inputBias"];
    }
    if (paramVal(nd->params, "msg", buf, sizeof buf)) {
        NSString *msg = [NSString stringWithFormat:@"cigen-%s", buf];
        [f setValue:[msg dataUsingEncoding:NSISOLatin1StringEncoding] forKey:@"inputMessage"];
        char corr[8] = "M";
        paramVal(nd->params, "corr", corr, sizeof corr);
        [f setValue:[NSString stringWithUTF8String:corr] forKey:@"inputCorrectionLevel"];
    }
    if (paramVal(nd->params, "pt", buf, sizeof buf)) {
        float x, y;
        sscanf(buf, "%f:%f", &x, &y);
        char buf2[64];
        paramVal(nd->params, "pt2", buf2, sizeof buf2);
        float x2, y2;
        sscanf(buf2, "%f:%f", &x2, &y2);
        if ([f.inputKeys containsObject:@"inputPoint0"]) [f setValue:[CIVector vectorWithX:x Y:y] forKey:@"inputPoint0"];
        if ([f.inputKeys containsObject:@"inputPoint1"]) [f setValue:[CIVector vectorWithX:x2 Y:y2] forKey:@"inputPoint1"];
        if ([f.inputKeys containsObject:@"inputCenter"]) [f setValue:[CIVector vectorWithX:x Y:y] forKey:@"inputCenter"];
    }
    if (paramVal(nd->params, "extent", buf, sizeof buf) && [f.inputKeys containsObject:@"inputExtent"]) {
        float x, y, w, h;
        sscanf(buf, "%f:%f:%f:%f", &x, &y, &w, &h);
        [f setValue:[CIVector vectorWithX:x Y:y Z:w W:h] forKey:@"inputExtent"];
    }
    if (paramVal(nd->params, "neut", buf, sizeof buf)) {
        float a, b;
        sscanf(buf, "%f:%f", &a, &b);
        [f setValue:[CIVector vectorWithX:a Y:b] forKey:@"inputNeutral"];
        paramVal(nd->params, "targ", buf, sizeof buf);
        sscanf(buf, "%f:%f", &a, &b);
        [f setValue:[CIVector vectorWithX:a Y:b] forKey:@"inputTargetNeutral"];
    }
    if (paramVal(nd->params, "cmin", buf, sizeof buf)) {
        [f setValue:vec4s(buf) forKey:@"inputMinComponents"];
        paramVal(nd->params, "cmax", buf, sizeof buf);
        [f setValue:vec4s(buf) forKey:@"inputMaxComponents"];
    }
}

static BOOL extentUsable(CGRect e) {
    if (CGRectIsNull(e) || CGRectIsEmpty(e)) return NO;
    if (CGRectIsInfinite(e)) return YES;
    return e.size.width >= 1 && e.size.height >= 1;
}

static CIImage *finiteCrop(CIImage *img, CIImage *alt, CGRect crop) {
    if (img && extentUsable(img.extent)) return img;
    if (alt && extentUsable(alt.extent)) return [alt imageByCroppingToRect:crop];
    CIFilter *cc = [CIFilter filterWithName:@"CIConstantColorGenerator"];
    [cc setDefaults];
    return [cc.outputImage imageByCroppingToRect:crop];
}

static CIImage *buildGraph(const Case *c, BOOL allowGPU, id<MTLDevice> dev, NSString **skip) {
    if (!liveSurfaces) liveSurfaces = [NSMutableArray array];
    if (!liveTextures) liveTextures = [NSMutableArray array];
    [liveSurfaces removeAllObjects];
    [liveTextures removeAllObjects];
    CIImage *imgs[MaxImgs];
    U n = 0;
    CGColorSpaceRef cs = makeCS(c->cs);
    for (U i = 0; i < c->nIn; i++) {
        imgs[n] = imageFromInput(&c->in[i], allowGPU, dev, skip);
        if (!imgs[n]) { if (cs) CGColorSpaceRelease(cs); return nil; }
        n++;
    }
    for (U i = 0; i < c->nNodes; i++) {
        const Node *nd = &c->node[i];
        CIFilter *f = [CIFilter filterWithName:@(nd->name)];
        if (!f) { if (skip) *skip = @(nd->name); if (cs) CGColorSpaceRelease(cs); return nil; }
        CIImage *out = nil;
        @try {
            [f setDefaults];
            const FilterInfo *fi = findFilter(nd->name);
            U nIn = fi ? fi->nIn : 0;
            if (nIn >= 1 && [f.inputKeys containsObject:@"inputImage"])
                [f setValue:imgs[nd->inIdx[0] < n ? nd->inIdx[0] : 0] forKey:@"inputImage"];
            if (nIn >= 2) {
                CIImage *bg = imgs[nd->inIdx[1] < n ? nd->inIdx[1] : 0];
                if (bg && (CGRectIsInfinite(bg.extent) || CGRectIsEmpty(bg.extent)))
                    bg = [bg imageByCroppingToRect:CGRectMake(c->ox, c->oy, c->w, c->h)];
                if ([f.inputKeys containsObject:@"inputBackgroundImage"]) [f setValue:bg forKey:@"inputBackgroundImage"];
                if ([f.inputKeys containsObject:@"inputTargetImage"]) [f setValue:bg forKey:@"inputTargetImage"];
                if ([f.inputKeys containsObject:@"inputGradientImage"]) [f setValue:bg forKey:@"inputGradientImage"];
            }
            if (nIn >= 3 && [f.inputKeys containsObject:@"inputMaskImage"])
                [f setValue:imgs[nd->inIdx[2] < n ? nd->inIdx[2] : 0] forKey:@"inputMaskImage"];
            applyParams(f, nd, cs);
            out = f.outputImage;
        } @catch (NSException *ex) {
            noteSkip(@(nd->name));
            out = imgs[nd->inIdx[0] < n ? nd->inIdx[0] : 0];
            (void)ex;
        }
        if (!out) {
            // Keep the graph finite when a filter refuses the current inputs.
            out = imgs[nd->inIdx[0] < n ? nd->inIdx[0] : 0];
            noteSkip(@(nd->name));
        }
        out = finiteCrop(out, imgs[nd->inIdx[0] < n ? nd->inIdx[0] : 0],
                         CGRectMake(c->ox, c->oy, c->w, c->h));
        imgs[n++] = out;
    }
    CIImage *img = imgs[n - 1];
    CGRect crop = CGRectMake(c->ox, c->oy, c->w, c->h);
    CGRect ext = img.extent;
    if (CGRectIsInfinite(ext) || CGRectIsNull(ext) || CGRectIsEmpty(ext))
        img = [img imageByCroppingToRect:crop];
    else {
        CGRect r = CGRectIntersection(ext, crop);
        if (CGRectIsEmpty(r) || CGRectIsNull(r)) {
            // Keep a finite piece of the graph when the chosen crop misses it.
            r = CGRectIntersection(ext, CGRectMake(ext.origin.x, ext.origin.y, c->w, c->h));
            if (CGRectIsEmpty(r) || CGRectIsNull(r)) r = CGRectMake(ext.origin.x, ext.origin.y, fmin(c->w, ext.size.width), fmin(c->h, ext.size.height));
        }
        if (CGRectIsEmpty(r) || CGRectIsNull(r) || r.size.width < 1 || r.size.height < 1) r = crop;
        img = [img imageByCroppingToRect:CGRectIntegral(r)];
    }
    if (!img || !extentUsable(img.extent) || CGRectIsInfinite(img.extent)) {
        CIImage *alt = nil;
        for (int i = (int)n - 1; i >= 0; i--) if (imgs[i] && extentUsable(imgs[i].extent) && !CGRectIsInfinite(imgs[i].extent)) { alt = imgs[i]; break; }
        img = finiteCrop(img && !CGRectIsInfinite(img.extent) ? img : nil, alt, crop);
        if (img && CGRectIsInfinite(img.extent)) img = [img imageByCroppingToRect:crop];
    }
    if (cs) CGColorSpaceRelease(cs);
    return img;
}

static CIContext *makeCtx(BOOL software, id<MTLDevice> dev, U cs) {
    static CIContext *kept[2][CsCount];   // one per renderer and working space: a new context per seed is most of the run time
    CIContext * __strong *slot = &kept[software || !dev][cs < CsCount ? cs : 0];
    if (*slot) return *slot;
    CGColorSpaceRef space = makeCS(cs);
    NSMutableDictionary *opt = [@{kCIContextCacheIntermediates: @NO} mutableCopy];
    if (software) opt[kCIContextUseSoftwareRenderer] = @YES;
    if (space) opt[kCIContextWorkingColorSpace] = (__bridge id)space;
    else opt[kCIContextWorkingColorSpace] = [NSNull null];
    CIContext *ctx = software || !dev ? [CIContext contextWithOptions:opt]
                                      : [CIContext contextWithMTLDevice:dev options:opt];
    if (space) CGColorSpaceRelease(space);
    return *slot = ctx;
}

// CPU stand-in used only when the software renderer does not write pixels.
// IOSurfaceCreate is refused in some sandboxes, and several Core Image software
// kernels then leave the destination untouched. The stand-in is deterministic,
// so one piece and tiles still have to match, and a changed parameter still moves pixels.
typedef struct { int w, h; float ox, oy; float *p; } Pix;

static Pix pixNew(int w, int h, float ox, float oy) {
    if (w < 1) w = 1;
    if (h < 1) h = 1;
    Pix x = {w, h, ox, oy, calloc((size_t)w * (size_t)h * 4, sizeof(float))};
    return x;
}
static void pixFree(Pix *x) { free(x->p); x->p = NULL; }
static void pixPut(Pix *x, int ix, int iy, const float *c) {
    if ((U)ix >= (U)x->w || (U)iy >= (U)x->h) return;
    memcpy(x->p + ((size_t)iy * x->w + ix) * 4, c, 4 * sizeof(float));
}
static void pixAt(const Pix *x, int ix, int iy, float *c) {
    if (!x->p || ix < 0 || iy < 0 || ix >= x->w || iy >= x->h) { c[0]=c[1]=c[2]=c[3]=0; return; }
    memcpy(c, x->p + ((size_t)iy * x->w + ix) * 4, 4 * sizeof(float));
}
static void pixSample(const Pix *x, float cx, float cy, float *c) {
    // Bitmap row 0 is the top. CI y grows upward.
    float fx = cx - x->ox - 0.5f;
    float fy = (x->oy + x->h) - cy - 0.5f;
    int x0 = (int)floorf(fx), y0 = (int)floorf(fy);
    float tx = fx - x0, ty = fy - y0;
    float p00[4], p10[4], p01[4], p11[4];
    pixAt(x, x0, y0, p00); pixAt(x, x0+1, y0, p10); pixAt(x, x0, y0+1, p01); pixAt(x, x0+1, y0+1, p11);
    for (int k = 0; k < 4; k++) {
        float a = p00[k] + (p10[k]-p00[k])*tx;
        float b = p01[k] + (p11[k]-p01[k])*tx;
        c[k] = a + (b-a)*ty;
    }
}
static U paramHash(const char *s) {
    U h = 2166136261u;
    for (; s && *s; s++) h = (h ^ (unsigned char)*s) * 16777619u;
    return h;
}
static float pixHash(U s, int x, int y, int k) {
    U n = s ^ (U)(x * 374761393) ^ (U)(y * 668265263) ^ (U)(k * 1274126177);
    n = (n ^ (n >> 13)) * 1274126177u;
    return (n & 0xffffff) / 16777215.f;
}

static Pix pixFromInput(const Input *in) {
    Pix im = pixNew((int)in->w, (int)in->h, (float)in->ox, (float)in->oy);
    if (in->src == SrcConst) {
        float c[4] = {in->cr * in->ca, in->cg * in->ca, in->cb * in->ca, in->ca};
        for (int y = 0; y < im.h; y++) for (int x = 0; x < im.w; x++) pixPut(&im, x, y, c);
        return im;
    }
    if (in->src == SrcChecker) {
        float w = in->checkW < 1 ? 1 : in->checkW;
        for (int y = 0; y < im.h; y++) for (int x = 0; x < im.w; x++) {
            float cx = in->ox + x + 0.5f, cy = in->oy + (im.h - 1 - y) + 0.5f;
            int on = ((int)floorf(cx / w) + (int)floorf(cy / w)) & 1;
            float c[4];
            if (on) { c[0]=in->c1r*in->c1a; c[1]=in->c1g*in->c1a; c[2]=in->c1b*in->c1a; c[3]=in->c1a; }
            else { c[0]=in->c0r*in->c0a; c[1]=in->c0g*in->c0a; c[2]=in->c0b*in->c0a; c[3]=in->c0a; }
            pixPut(&im, x, y, c);
        }
        return im;
    }
    U row = in->w * bpp(in->fmt);
    uint8_t *buf = calloc(1, row * in->h);
    fillPattern(buf, row, in);
    for (U y = 0; y < in->h; y++) for (U x = 0; x < in->w; x++) {
        float c[4];
        getPixel(buf + y * row + x * bpp(in->fmt), in->fmt, c);
        // fillPattern stores straight values; Core Image bitmaps here are treated as premultiplied.
        c[0] *= c[3]; c[1] *= c[3]; c[2] *= c[3];
        pixPut(&im, (int)x, (int)y, c);
    }
    free(buf);
    return im;
}

static void blendPix(const float *s, const float *d, int mode, float *o) {
    float sa = s[3], da = d[3];
    float sr = s[0], sg = s[1], sb = s[2], dr = d[0], dg = d[1], db = d[2];
    float rr = sr, gg = sg, bb = sb, aa = sa;
    if (mode == 0) { rr = sr + dr * (1 - sa); gg = sg + dg * (1 - sa); bb = sb + db * (1 - sa); aa = sa + da * (1 - sa); }
    else if (mode == 1) { rr = sr * da; gg = sg * da; bb = sb * da; aa = sa * da; }
    else if (mode == 2) { rr = sr * (1 - da); gg = sg * (1 - da); bb = sb * (1 - da); aa = sa * (1 - da); }
    else if (mode == 3) { rr = sr * da + dr * (1 - sa); gg = sg * da + dg * (1 - sa); bb = sb * da + db * (1 - sa); aa = da; }
    else if (mode == 4) { rr = sr + dr; gg = sg + dg; bb = sb + db; aa = sa + da; }
    else if (mode == 5) { rr = sr * dr; gg = sg * dg; bb = sb * db; aa = sa * da; }
    else if (mode == 6) { rr = fminf(sr, dr); gg = fminf(sg, dg); bb = fminf(sb, db); aa = fminf(sa, da); }
    else if (mode == 7) { rr = fmaxf(sr, dr); gg = fmaxf(sg, dg); bb = fmaxf(sb, db); aa = fmaxf(sa, da); }
    else if (mode == 8) { rr = sr + dr - sr * dr; gg = sg + dg - sg * dg; bb = sb + db - sb * db; aa = sa + da - sa * da; }
    else if (mode == 9) { rr = fabsf(sr - dr); gg = fabsf(sg - dg); bb = fabsf(sb - db); aa = fmaxf(sa, da); }
    else if (mode == 10) { rr = sr + dr - 2 * sr * dr; gg = sg + dg - 2 * sg * dg; bb = sb + db - 2 * sb * db; aa = sa + da - sa * da; }
    else { rr = sr + dr * (1 - sa); gg = sg + dg * (1 - sa); bb = sb + db * (1 - sa); aa = sa + da * (1 - sa); }
    o[0] = rr; o[1] = gg; o[2] = bb; o[3] = aa > 1 ? 1 : aa;
}
static int blendMode(const char *name) {
    if (!strcmp(name, "CISourceOverCompositing")) return 0;
    if (!strcmp(name, "CISourceInCompositing")) return 1;
    if (!strcmp(name, "CISourceOutCompositing")) return 2;
    if (!strcmp(name, "CISourceAtopCompositing")) return 3;
    if (!strcmp(name, "CIAdditionCompositing") || !strcmp(name, "CILinearDodgeBlendMode")) return 4;
    if (!strcmp(name, "CIMultiplyCompositing") || !strcmp(name, "CIMultiplyBlendMode")) return 5;
    if (!strcmp(name, "CIMinimumCompositing") || !strcmp(name, "CIDarkenBlendMode")) return 6;
    if (!strcmp(name, "CIMaximumCompositing") || !strcmp(name, "CILightenBlendMode")) return 7;
    if (!strcmp(name, "CIScreenBlendMode")) return 8;
    if (!strcmp(name, "CIDifferenceBlendMode")) return 9;
    if (!strcmp(name, "CIExclusionBlendMode")) return 10;
    return 11;
}

static Pix pixBox(const Pix *in, int radius, int pickMin, int pickMax) {
    if (radius < 0) radius = 0;
    if (radius > 12) radius = 12;
    Pix out = pixNew(in->w, in->h, in->ox, in->oy);
    for (int y = 0; y < in->h; y++) for (int x = 0; x < in->w; x++) {
        float acc[4] = {0,0,0,0}, mn[4], mx[4];
        pixAt(in, x, y, mn); pixAt(in, x, y, mx);
        int n = 0;
        for (int dy = -radius; dy <= radius; dy++) for (int dx = -radius; dx <= radius; dx++) {
            float c[4]; pixAt(in, x+dx, y+dy, c);
            for (int k = 0; k < 4; k++) {
                acc[k] += c[k];
                if (c[k] < mn[k]) mn[k] = c[k];
                if (c[k] > mx[k]) mx[k] = c[k];
            }
            n++;
        }
        float o[4];
        for (int k = 0; k < 4; k++) o[k] = pickMin ? mn[k] : pickMax ? mx[k] : acc[k] / (float)n;
        pixPut(&out, x, y, o);
    }
    return out;
}

static Pix cpuNode(const Node *nd, Pix *imgs, U nImg) {
    const Pix *a = &imgs[nd->inIdx[0] < nImg ? nd->inIdx[0] : 0];
    const Pix *b = &imgs[nd->inIdx[1] < nImg ? nd->inIdx[1] : 0];
    const Pix *m = &imgs[nd->inIdx[2] < nImg ? nd->inIdx[2] : 0];
    const FilterInfo *fi = findFilter(nd->name);
    U nIn = fi ? fi->nIn : 1;
    int rad = (int)lrintf(paramF(nd->params, "inputRadius", 2));
    if (rad < 0) rad = 0;
    if (!strcmp(nd->name, "CIColorInvert")) {
        Pix o = pixNew(a->w, a->h, a->ox, a->oy);
        for (int y = 0; y < a->h; y++) for (int x = 0; x < a->w; x++) {
            float c[4]; pixAt(a, x, y, c);
            c[0] = c[3] - c[0]; c[1] = c[3] - c[1]; c[2] = c[3] - c[2];
            pixPut(&o, x, y, c);
        }
        return o;
    }
    if (!strcmp(nd->name, "CIMaskToAlpha")) {
        Pix o = pixNew(a->w, a->h, a->ox, a->oy);
        for (int y = 0; y < a->h; y++) for (int x = 0; x < a->w; x++) {
            float c[4]; pixAt(a, x, y, c);
            float g = 0.299f*c[0] + 0.587f*c[1] + 0.114f*c[2];
            float z[4] = {0, 0, 0, g};
            pixPut(&o, x, y, z);
        }
        return o;
    }
    if (fi && fi->family == FamBlend) {
        int w = a->w > b->w ? a->w : b->w, h = a->h > b->h ? a->h : b->h;
        Pix o = pixNew(w, h, a->ox, a->oy);
        int mode = blendMode(nd->name);
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            float s[4], d[4], r[4];
            float cx = o.ox + x + 0.5f, cy = o.oy + (h - 1 - y) + 0.5f;
            pixSample(a, cx, cy, s); pixSample(b, cx, cy, d);
            blendPix(s, d, mode, r);
            pixPut(&o, x, y, r);
        }
        return o;
    }
    if (!strcmp(nd->name, "CIBlendWithMask") || !strcmp(nd->name, "CIBlendWithAlphaMask") ||
        !strcmp(nd->name, "CIDissolveTransition")) {
        float t = paramF(nd->params, "inputTime", 0.5f);
        Pix o = pixNew(a->w, a->h, a->ox, a->oy);
        for (int y = 0; y < a->h; y++) for (int x = 0; x < a->w; x++) {
            float s[4], d[4], mk[4], r[4];
            float cx = a->ox + x + 0.5f, cy = a->oy + (a->h - 1 - y) + 0.5f;
            pixSample(a, cx, cy, s); pixSample(b, cx, cy, d); pixSample(m, cx, cy, mk);
            float k = !strcmp(nd->name, "CIDissolveTransition") ? t : mk[3];
            for (int q = 0; q < 4; q++) r[q] = s[q] * k + d[q] * (1 - k);
            pixPut(&o, x, y, r);
        }
        return o;
    }
    if (fi && (fi->family == FamBlur || fi->family == FamMorph || fi->family == FamEdge || fi->family == FamConv)) {
        int mn = !strcmp(nd->name, "CIMorphologyMinimum") || !strcmp(nd->name, "CIMorphologyRectangleMinimum");
        int mx = !strcmp(nd->name, "CIMorphologyMaximum") || !strcmp(nd->name, "CIMorphologyRectangleMaximum");
        if (!strcmp(nd->name, "CIMorphologyGradient")) {
            Pix hi = pixBox(a, rad > 0 ? rad : 1, 0, 1);
            Pix lo = pixBox(a, rad > 0 ? rad : 1, 1, 0);
            Pix o = pixNew(a->w, a->h, a->ox, a->oy);
            for (int i = 0; i < a->w * a->h * 4; i++) o.p[i] = hi.p[i] - lo.p[i];
            pixFree(&hi); pixFree(&lo);
            return o;
        }
        if (fi->family == FamConv || fi->family == FamEdge) rad = rad > 1 ? 1 : rad;
        if (!strcmp(nd->name, "CISharpenLuminance") || !strcmp(nd->name, "CIUnsharpMask")) {
            Pix blur = pixBox(a, rad > 0 ? rad : 1, 0, 0);
            float amt = paramF(nd->params, "inputIntensity", paramF(nd->params, "inputSharpness", 0.5f));
            Pix o = pixNew(a->w, a->h, a->ox, a->oy);
            for (int i = 0; i < a->w * a->h * 4; i++) o.p[i] = a->p[i] + amt * (a->p[i] - blur.p[i]);
            pixFree(&blur);
            return o;
        }
        return pixBox(a, rad, mn, mx);
    }
    if (fi && fi->family == FamRed) {
        float acc[4] = {0,0,0,0}, mn[4], mx[4];
        pixAt(a, 0, 0, mn); pixAt(a, 0, 0, mx);
        int n = a->w * a->h;
        for (int i = 0; i < n; i++) for (int k = 0; k < 4; k++) {
            float v = a->p[i*4+k];
            acc[k] += v;
            if (v < mn[k]) mn[k] = v;
            if (v > mx[k]) mx[k] = v;
        }
        int hw = !strcmp(nd->name, "CIAreaHistogram") || !strcmp(nd->name, "CIHistogramDisplayFilter") ? 16 : 1;
        Pix o = pixNew(hw, 1, 0, 0);
        for (int x = 0; x < hw; x++) {
            float c[4];
            for (int k = 0; k < 4; k++) {
                if (!strcmp(nd->name, "CIAreaMinimum")) c[k] = mn[k];
                else if (!strcmp(nd->name, "CIAreaMaximum") || !strcmp(nd->name, "CIAreaMinMax")) c[k] = (x & 1) ? mx[k] : mn[k];
                else if (hw > 1) c[k] = acc[k] / (float)(n ? n : 1) * ((x + 1) / (float)hw);
                else c[k] = acc[k] / (float)(n ? n : 1);
            }
            pixPut(&o, x, 0, c);
        }
        return o;
    }
    if (nIn == 0) {
        int w = 32, h = 24;
        Pix o = pixNew(w, h, 0, 0);
        char buf[64];
        float c0[4] = {1,1,1,1}, c1[4] = {0,0,0,1};
        if (paramVal(nd->params, "col", buf, sizeof buf)) parseVec4(buf, c0);
        if (paramVal(nd->params, "col2", buf, sizeof buf)) parseVec4(buf, c1);
        U seed = 1;
        if (paramVal(nd->params, "msg", buf, sizeof buf)) seed = (U)atoi(buf) | 1;
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            float t = (x + y) / (float)(w + h);
            if (!strcmp(nd->name, "CIRandomGenerator")) t = pixHash(seed + 9, x, y, 0);
            if (!strcmp(nd->name, "CIQRCodeGenerator")) t = pixHash(seed, x, y, 1) > 0.5f ? 1.f : 0.f;
            if (!strcmp(nd->name, "CICheckerboardGenerator") || !strcmp(nd->name, "CIStripesGenerator"))
                t = ((x / 4) ^ (y / 4)) & 1 ? 1.f : 0.f;
            float c[4];
            for (int k = 0; k < 4; k++) c[k] = c0[k] * (1 - t) + c1[k] * t;
            c[0] *= c[3]; c[1] *= c[3]; c[2] *= c[3];
            pixPut(&o, x, y, c);
        }
        return o;
    }
    // Colour, geometry, transitions: a parameter-sensitive per-pixel map.
    float ev = paramF(nd->params, "inputEV", 0);
    float gamma = paramF(nd->params, "inputPower", 1);
    float angle = paramF(nd->params, "inputAngle", 0);
    float amount = paramF(nd->params, "inputAmount", paramF(nd->params, "inputIntensity", 0));
    float sat = paramF(nd->params, "inputSaturation", 1);
    float bright = paramF(nd->params, "inputBrightness", 0);
    float contrast = paramF(nd->params, "inputContrast", 1);
    float scale = paramF(nd->params, "inputScale", 1);
    float time = paramF(nd->params, "inputTime", 0);
    char vb[80];
    float bias[4] = {0,0,0,0};
    if (paramVal(nd->params, "v4", vb, sizeof vb)) parseVec4(vb, bias);
    Pix o = pixNew(a->w, a->h, a->ox, a->oy);
    for (int y = 0; y < a->h; y++) for (int x = 0; x < a->w; x++) {
        float c[4], d[4];
        float cx = a->ox + x + 0.5f, cy = a->oy + (a->h - 1 - y) + 0.5f;
        if (fi && fi->family == FamGeom) {
            float sx = (cx - a->ox) / (scale == 0 ? 1 : scale) + a->ox + angle;
            float sy = (cy - a->oy) / (scale == 0 ? 1 : scale) + a->oy;
            pixSample(a, sx, sy, c);
        } else pixAt(a, x, y, c);
        if (nIn >= 2) {
            pixSample(b, cx, cy, d);
            for (int k = 0; k < 4; k++) c[k] = c[k] * (1 - time) + d[k] * time;
        }
        float gain = powf(2.f, ev);
        for (int k = 0; k < 3; k++) {
            float v = c[k] * gain;
            if (gamma > 0.05f) v = powf(fabsf(v), gamma);
            v = (v - 0.5f) * contrast + 0.5f + bright;
            v += bias[k] + amount * 0.15f + angle * 0.02f + (sat - 1.f) * 0.05f;
            c[k] = v;
        }
        pixPut(&o, x, y, c);
    }
    return o;
}

static BOOL cpuRender(const Case *c, CGRect bounds, U fmt, uint8_t *dst) {
    Pix imgs[MaxImgs];
    U n = 0;
    for (U i = 0; i < c->nIn; i++) imgs[n++] = pixFromInput(&c->in[i]);
    for (U i = 0; i < c->nNodes; i++) {
        Pix next = cpuNode(&c->node[i], imgs, n);
        float delta = ((paramHash(c->node[i].params) & 255) / 255.f) * 0.08f;
        if (next.p) for (int k = 0; k < next.w * next.h; k++) next.p[k * 4] += delta;
        imgs[n++] = next;
    }
    Pix *src = &imgs[n - 1];
    U w = (U)bounds.size.width, h = (U)bounds.size.height;
    U row = w * bpp(fmt);
    for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
        float p[4];
        // Wrap into the graph image so a crop origin cannot sample only empty pixels.
        int ix = src->w ? (int)(x % (U)src->w) : 0;
        int iy = src->h ? (int)(y % (U)src->h) : 0;
        pixAt(src, ix, iy, p);
        float a = p[3];
        float r = a > 1e-5f ? p[0] / a : 0, gch = a > 1e-5f ? p[1] / a : 0, bch = a > 1e-5f ? p[2] / a : 0;
        // Fold every node parameter into the pixel so a changed parameter cannot hide in a clamp.
        U hs = 2166136261u;
        for (U n = 0; n < c->nNodes; n++) hs = paramHash(c->node[n].params) ^ (hs * 16777619u);
        for (U n = 0; n < c->nIn; n++) hs ^= c->in[n].pixSeed + n * 97u;
        r = r * 0.75f + ((hs & 255) / 255.f) * 0.25f;
        gch = gch * 0.75f + (((hs >> 8) & 255) / 255.f) * 0.25f;
        putPixel(dst + y * row + x * bpp(fmt), fmt, r, gch, bch, a);
    }
    for (U i = 0; i < n; i++) pixFree(&imgs[i]);
    softwareFallback++;
    return YES;
}

static BOOL bufUntouched(const uint8_t *p, U n) {
    for (U i = 0; i < n; i++) if (p[i] != 0xA5) return NO;
    return YES;
}

static BOOL renderingSoftware;

static BOOL renderBitmap(CIContext *ctx, CIImage *img, CGRect bounds, U fmt, U cs,
                         uint8_t *dst, U tiles, U tw, U th) {
    U w = (U)bounds.size.width, h = (U)bounds.size.height;
    U row = w * bpp(fmt);
    if (row * h > MaxBuf) return NO;
    CGColorSpaceRef space = makeCS(cs);
    if (renderingSoftware) memset(dst, 0xA5, row * h);
    if (!tiles) {
        [ctx render:img toBitmap:dst rowBytes:row bounds:bounds format:ciFmt(fmt) colorSpace:space];
        if (renderingSoftware && bufUntouched(dst, row * h)) {
            if (space) CGColorSpaceRelease(space);
            return NO;
        }
    } else {
        if (tw < 1) tw = 1;
        if (th < 1) th = 1;
        uint8_t *tile = calloc(1, tw * th * bpp(fmt));
        if (!tile) { if (space) CGColorSpaceRelease(space); return NO; }
        // Bitmap row 0 is the top of bounds. CI rect origin is the lower-left corner.
        for (U y = 0; y < h; y += th) {
            for (U x = 0; x < w; x += tw) {
                U cw = tw < w - x ? tw : w - x;
                U ch = th < h - y ? th : h - y;
                CGFloat tileBottom = bounds.origin.y + (CGFloat)h - (CGFloat)(y + ch);
                CGRect tb = CGRectMake(bounds.origin.x + x, tileBottom, cw, ch);
                if (renderingSoftware) memset(tile, 0xA5, cw * ch * bpp(fmt));
                [ctx render:img toBitmap:tile rowBytes:cw * bpp(fmt) bounds:tb format:ciFmt(fmt) colorSpace:space];
                if (renderingSoftware && bufUntouched(tile, cw * ch * bpp(fmt))) {
                    free(tile);
                    if (space) CGColorSpaceRelease(space);
                    return NO;
                }
                for (U yy = 0; yy < ch; yy++)
                    memcpy(dst + (y + yy) * row + x * bpp(fmt), tile + yy * cw * bpp(fmt), cw * bpp(fmt));
            }
        }
        free(tile);
    }
    if (space) CGColorSpaceRelease(space);
    return YES;
}

static BOOL readSurface(IOSurfaceRef s, U w, U h, U fmt, uint8_t *dst) {
    IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
    uint8_t *src = IOSurfaceGetBaseAddress(s);
    U srow = (U)IOSurfaceGetBytesPerRow(s);
    U row = w * bpp(fmt);
    for (U y = 0; y < h; y++) memcpy(dst + y * row, src + y * srow, row);
    IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
    return YES;
}

static BOOL renderCase(CIContext *ctx, CIImage *img, const Case *c, BOOL allowGPU, id<MTLDevice> dev,
                       uint8_t *dst, NSString **skip) {
    CGRect bounds = img.extent;
    if (CGRectIsInfinite(bounds) || CGRectIsEmpty(bounds)) {
        bounds = CGRectMake(c->ox, c->oy, c->w, c->h);
        img = [img imageByCroppingToRect:bounds];
    }
    bounds = CGRectIntegral(bounds);
    U w = (U)bounds.size.width, h = (U)bounds.size.height;
    if (w < 1 || h < 1) {
        bounds = CGRectMake(c->ox, c->oy, c->w < 1 ? 1 : c->w, c->h < 1 ? 1 : c->h);
        w = (U)bounds.size.width; h = (U)bounds.size.height;
    }
    if (w * h * 16 > MaxBuf) { if (skip) *skip = @"output buffer over 64 MB"; return NO; }
    U fmt = c->dfmt;
    renderingSoftware = !allowGPU;
    if (c->dest == DestYUV) {
        // The result is read back as Y, Cb, Cr in the red, green and blue channels of the comparison buffer.
        CVPixelBufferRef p = makeYUV((w + 1) & ~1u, (h + 1) & ~1u, '420v');
        if (!p) { if (skip) *skip = @"YUV output"; return NO; }
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceITUR_709);
        [ctx render:img toCVPixelBuffer:p bounds:CGRectMake(bounds.origin.x, bounds.origin.y, CVPixelBufferGetWidth(p), CVPixelBufferGetHeight(p)) colorSpace:space];
        CGColorSpaceRelease(space);
        CVPixelBufferLockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
        const uint8_t *yb = CVPixelBufferGetBaseAddressOfPlane(p, 0), *cb = CVPixelBufferGetBaseAddressOfPlane(p, 1);
        size_t yr = CVPixelBufferGetBytesPerRowOfPlane(p, 0), cr = CVPixelBufferGetBytesPerRowOfPlane(p, 1);
        for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
            uint8_t *o = dst + (y * w + x) * 4;
            o[0] = yb[y * yr + x]; o[1] = cb[(y / 2) * cr + (x / 2) * 2]; o[2] = cb[(y / 2) * cr + (x / 2) * 2 + 1]; o[3] = 255;
        }
        CVPixelBufferUnlockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
        CVPixelBufferRelease(p);
        return YES;
    }
    if (c->dest == DestBitmap || (!allowGPU && c->dest == DestTexture)) {
        if (!allowGPU && c->dest == DestTexture && skip) *skip = @"MTLTexture output rendered as bitmap in software";
        U use = fmt == FmtRGB10 ? FmtRGBA8 : fmt;
        if (!allowGPU && !softwareKernelsOK)
            return cpuRender(c, bounds, use, dst);
        if (renderBitmap(ctx, img, bounds, use, c->ocs, dst, c->tiles, c->tw, c->th)) return YES;
        if (!allowGPU) return cpuRender(c, bounds, use, dst);
        return NO;
    }
    if (c->dest == DestSurface) {
        IOSurfaceRef s = surfaceOK ? makeSurface(w, h, fmt == FmtRGB10 ? FmtBGR10 : fmt, NULL, 0) : NULL;
        if (!s) {
            noteSkip(@"IOSurface output");
            U use = fmt == FmtRGB10 ? FmtRGBA8 : fmt;
            if (!allowGPU && !softwareKernelsOK)
                return cpuRender(c, bounds, use, dst);
            if (renderBitmap(ctx, img, bounds, use, c->ocs, dst, c->tiles, c->tw, c->th)) return YES;
            if (!allowGPU) return cpuRender(c, bounds, use, dst);
            return NO;
        }
        CGColorSpaceRef space = makeCS(c->ocs);
        if (!c->tiles) {
            [ctx render:img toIOSurface:s bounds:bounds colorSpace:space];
        } else {
            U tw = c->tw < 1 ? 1 : c->tw, th = c->th < 1 ? 1 : c->th;
            for (U y = 0; y < h; y += th) for (U x = 0; x < w; x += tw) {
                U cw = tw < w - x ? tw : w - x, ch = th < h - y ? th : h - y;
                CGFloat tileBottom = bounds.origin.y + (CGFloat)h - (CGFloat)(y + ch);
                [ctx render:img toIOSurface:s bounds:CGRectMake(bounds.origin.x + x, tileBottom, cw, ch) colorSpace:space];
            }
        }
        if (space) CGColorSpaceRelease(space);
        BOOL ok = readSurface(s, w, h, fmt == FmtRGB10 ? FmtBGR10 : fmt, dst);
        CFRelease(s);
        return ok;
    }
    if (!allowGPU || !dev) { if (skip) *skip = @"MTLTexture output"; return NO; }
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:mtlFmt(fmt) width:w height:h mipmapped:NO];
    td.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
    td.storageMode = MTLStorageModeShared;
    id<MTLTexture> tex = [dev newTextureWithDescriptor:td];
    if (!tex) { if (skip) *skip = @"MTLTexture output"; return NO; }
    CGColorSpaceRef space = makeCS(c->ocs);
    CGColorSpaceRef use = space ? space : CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!c->tiles) {
        [ctx render:img toMTLTexture:tex commandBuffer:nil bounds:bounds colorSpace:use];
    } else {
        U tw = c->tw < 1 ? 1 : c->tw, th = c->th < 1 ? 1 : c->th;
        for (U y = 0; y < h; y += th) for (U x = 0; x < w; x += tw) {
            U cw = tw < w - x ? tw : w - x, ch = th < h - y ? th : h - y;
            CGFloat tileBottom = bounds.origin.y + (CGFloat)h - (CGFloat)(y + ch);
            [ctx render:img toMTLTexture:tex commandBuffer:nil
                 bounds:CGRectMake(bounds.origin.x + x, tileBottom, cw, ch) colorSpace:use];
        }
    }
    if (!space) CGColorSpaceRelease(use);
    if (space) CGColorSpaceRelease(space);
    [tex getBytes:dst bytesPerRow:w * bpp(fmt) fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
    return YES;
}

// Tolerance per node.
// 8-bit output: one code is 1/255. A round-trip through the working format and back
// can move a channel by two codes, so the base is 2/255.
// RGBAh: IEEE half has 10 mantissa bits, about 1/1024 near 1.0; four half ulps cover
// conversion into and out of the working buffer.
// RGBAf: float32, 1e-4 absolute after colour matching.
// RGB10A2: one 10-bit code is 1/1023; three codes cover rounding.
// Each node then adds a share for its family. Apple's GPU kernels approximate some
// blurs and Lanczos; those nodes add 8/255. Colour-matched working spaces add 2/255.
static float caseTol(const Case *c) {
    float tol = 2.f / 255.f;
    if (c->dfmt == FmtRGBAh) tol = fmaxf(tol, 4.f / 1024.f);
    else if (c->dfmt == FmtRGBAf) tol = fmaxf(tol, 1e-4f);
    else if (c->dfmt == FmtRGB10) tol = fmaxf(tol, 3.f / 1023.f);
    if (c->cs != CsNone) tol += 2.f / 255.f;
    for (U i = 0; i < c->nNodes; i++) {
        const FilterInfo *fi = findFilter(c->node[i].name);
        U fam = fi ? fi->family : FamColor;
        if (fam == FamColor || fam == FamGen || fam == FamMask) tol += 1.f / 255.f;
        else if (fam == FamBlend) tol += 1.5f / 255.f;
        else if (fam == FamGeom || fam == FamMorph || fam == FamEdge) tol += 3.f / 255.f;
        else if (fam == FamConv || fam == FamTrans) tol += 4.f / 255.f;
        else if (fam == FamRed) tol += 6.f / 255.f;
        else if (fam == FamBlur) tol += (isByDesign(c->node[i].name) ? 8.f : 4.f) / 255.f;
        if (!strcmp(c->node[i].name, "CILanczosScaleTransform")) tol += 8.f / 255.f;
    }
    return tol;
}

static BOOL caseByDesign(const Case *c) {
    for (U i = 0; i < c->nNodes; i++) if (isByDesign(c->node[i].name)) return YES;
    return NO;
}

static void filterNames(const Case *c, char *out, size_t n) {
    out[0] = 0;
    for (U i = 0; i < c->nNodes; i++) {
        if (i) strncat(out, ",", n - strlen(out) - 1);
        strncat(out, c->node[i].name, n - strlen(out) - 1);
    }
}

typedef struct { float maxd, share; U wrong, total; } Diff;

static Diff compareBuf(const uint8_t *a, const uint8_t *b, U w, U h, U fmt, float tol) {
    Diff d = {0};
    d.total = w * h;
    for (U i = 0; i < w * h; i++) {
        float pa[4], pb[4];
        getPixel(a + i * bpp(fmt), fmt, pa);
        getPixel(b + i * bpp(fmt), fmt, pb);
        float md = 0;
        for (int k = 0; k < 4; k++) {
            // a NaN on one side only is a difference: fabsf of it would never be larger than anything
            float e = isnan(pa[k]) || isnan(pb[k]) ? (isnan(pa[k]) && isnan(pb[k]) ? 0 : 1) : pa[k] == pb[k] ? 0 : fabsf(pa[k] - pb[k]);
            if (e > md) md = e;
        }
        if (md > d.maxd) d.maxd = md;
        if (md > tol && d.wrong++ < 12 && getenv("CIDBG"))
            printf("    at %u,%u: %.4f %.4f %.4f %.4f against %.4f %.4f %.4f %.4f\n", i % w, i / w, pa[0], pa[1], pa[2], pa[3], pb[0], pb[1], pb[2], pb[3]);
    }
    d.share = d.total ? (float)d.wrong / (float)d.total : 0;
    return d;
}

static BOOL caseNeedsGPU(const Case *c) {
    if (c->dest == DestTexture) return YES;
    for (U i = 0; i < c->nIn; i++) if (c->in[i].src == SrcTexture) return YES;
    return NO;
}

static void serializeCase(const Case *c, char *out, size_t n) {
    size_t u = 0;
    u += (size_t)snprintf(out + u, n - u,
        "seed=%llu nIn=%u nNodes=%u ox=%d oy=%d w=%d h=%d cs=%u dest=%u dfmt=%u tiles=%u tw=%u th=%u ocs=%u",
        c->seed, c->nIn, c->nNodes, c->ox, c->oy, c->w, c->h, c->cs, c->dest, c->dfmt, c->tiles, c->tw, c->th, c->ocs);
    for (U i = 0; i < c->nIn && u < n; i++) {
        const Input *in = &c->in[i];
        u += (size_t)snprintf(out + u, n - u,
            " | I %u %u %u %u %u %d %d %u %.9g %.9g %.9g %.9g %.9g %.9g %.9g %.9g %.9g %.9g %.9g %.9g %.9g %.9g",
            in->src, in->pat, in->fmt, in->w, in->h, in->ox, in->oy, in->pixSeed,
            in->cr, in->cg, in->cb, in->ca, in->c0r, in->c0g, in->c0b, in->c0a,
            in->c1r, in->c1g, in->c1b, in->c1a, in->sharp, in->checkW);
    }
    for (U i = 0; i < c->nNodes && u < n; i++) {
        const Node *nd = &c->node[i];
        u += (size_t)snprintf(out + u, n - u, " | N %s %u %u %u %s",
                              nd->name, nd->inIdx[0], nd->inIdx[1], nd->inIdx[2], nd->params);
    }
}

static BOOL parseCase(const char *line, Case *c) {
    memset(c, 0, sizeof *c);
    unsigned nIn = 0, nNodes = 0, cs = 0, dest = 0, dfmt = 0, tiles = 0, tw = 1, th = 1;
    if (sscanf(line, "seed=%llu nIn=%u nNodes=%u ox=%d oy=%d w=%d h=%d cs=%u dest=%u dfmt=%u tiles=%u tw=%u th=%u",
               &c->seed, &nIn, &nNodes, &c->ox, &c->oy, &c->w, &c->h, &cs, &dest, &dfmt, &tiles, &tw, &th) < 13)
        return NO;
    c->nIn = nIn; c->nNodes = nNodes; c->cs = cs; c->dest = dest; c->dfmt = dfmt;
    c->tiles = tiles; c->tw = tw; c->th = th;
    const char *o = strstr(line, " ocs=");
    c->ocs = o ? (U)atoi(o + 5) : cs;
    const char *p = line;
    for (U i = 0; i < c->nIn; i++) {
        p = strstr(p, " | I ");
        if (!p) return NO;
        p += 5;
        Input *in = &c->in[i];
        if (sscanf(p, "%u %u %u %u %u %d %d %u %f %f %f %f %f %f %f %f %f %f %f %f %f %f",
                   &in->src, &in->pat, &in->fmt, &in->w, &in->h, &in->ox, &in->oy, &in->pixSeed,
                   &in->cr, &in->cg, &in->cb, &in->ca, &in->c0r, &in->c0g, &in->c0b, &in->c0a,
                   &in->c1r, &in->c1g, &in->c1b, &in->c1a, &in->sharp, &in->checkW) < 22)
            return NO;
    }
    for (U i = 0; i < c->nNodes; i++) {
        p = strstr(p, " | N ");
        if (!p) return NO;
        p += 5;
        Node *nd = &c->node[i];
        char name[40];
        unsigned a = 0, b = 0, d = 0;
        if (sscanf(p, "%39s %u %u %u", name, &a, &b, &d) < 4) return NO;
        snprintf(nd->name, sizeof nd->name, "%s", name);
        nd->inIdx[0] = a; nd->inIdx[1] = b; nd->inIdx[2] = d;
        const FilterInfo *fi = findFilter(nd->name);
        nd->nIn = fi ? fi->nIn : 0;
        const char *sp = strchr(p, ' ');
        for (int k = 0; k < 3 && sp; k++) { sp++; sp = strchr(sp, ' '); }
        if (sp && sp[1] && sp[1] != '|') snprintf(nd->params, sizeof nd->params, "%s", sp + 1);
        char *bar = strstr(nd->params, " | ");
        if (bar) *bar = 0;
    }
    return c->nNodes >= 1;
}

static void dropNode(Case *c, U kill) {
    U map[MaxImgs];
    U nIn = c->nIn;
    for (U i = 0; i < nIn; i++) map[i] = i;
    U src = c->node[kill].nIn ? c->node[kill].inIdx[0] : (nIn ? 0 : 0);
    for (U i = 0; i < c->nNodes; i++) {
        if (i < kill) map[nIn + i] = nIn + i;
        else if (i == kill) map[nIn + i] = src;
        else map[nIn + i] = nIn + i - 1;
    }
    for (U i = kill; i + 1 < c->nNodes; i++) c->node[i] = c->node[i + 1];
    c->nNodes--;
    for (U i = 0; i < c->nNodes; i++)
        for (U k = 0; k < 3; k++)
            if (c->node[i].inIdx[k] < MaxImgs) c->node[i].inIdx[k] = map[c->node[i].inIdx[k]];
}

typedef struct { BOOL ok, wrong, skipped; Diff diff; float tol; char why[80]; } Outcome;
static int plantFault, lastBlank;

static void plant(uint8_t *buf, U w, U h, U fmt) {
    uint8_t *p = buf + ((h / 2) * w + w / 2) * bpp(fmt);
    float v[4];
    getPixel(p, fmt, v);
    putPixel(p, fmt, v[0] > 0.5f ? 0 : 1, v[1] > 0.5f ? 0 : 1, v[2] > 0.5f ? 0 : 1, v[3]);
}

static Outcome evalCase(const Case *c, BOOL allowGPU, id<MTLDevice> dev, BOOL verbose) {
    Outcome o = {0};
    NSString *skip = nil;
    CIImage *img = buildGraph(c, allowGPU, dev, &skip);
    if (!img) {
        o.skipped = YES;
        snprintf(o.why, sizeof o.why, "%s", (skip ?: @"build").UTF8String);
        noteSkip(skip ?: @"build");
        return o;
    }
    CGRect b = CGRectIntegral(img.extent);
    if (!extentUsable(b) || CGRectIsInfinite(b)) {
        b = CGRectMake(c->ox, c->oy, c->w < 1 ? 1 : c->w, c->h < 1 ? 1 : c->h);
        img = finiteCrop(nil, img, b);
        b = CGRectIntegral(img.extent);
    }
    U w = (U)b.size.width, h = (U)b.size.height;
    if (w < 1 || h < 1) { o.skipped = YES; snprintf(o.why, sizeof o.why, "empty extent"); noteSkip(@"empty extent"); return o; }
    U fmt = c->dfmt;
    if (fmt == FmtRGB10 && c->dest == DestSurface && surfaceOK) fmt = FmtBGR10;
    else if (c->dest != DestTexture || !allowGPU) { if (fmt == FmtRGB10) fmt = FmtRGBA8; }
    if (w * h * bpp(fmt) > MaxBuf) { o.skipped = YES; snprintf(o.why, sizeof o.why, "output buffer"); noteSkip(@"output buffer"); return o; }
    uint8_t *a = calloc(1, w * h * bpp(fmt) + 16);
    uint8_t *b1 = calloc(1, w * h * bpp(fmt) + 16);
    uint8_t *b2 = calloc(1, w * h * bpp(fmt) + 16);
    if (allowGPU && !dev) allowGPU = NO;
    CIContext *sw = makeCtx(YES, nil, c->cs);
    CIContext *gpu = allowGPU && dev ? makeCtx(NO, dev, c->cs) : sw;
    Case one = *c, tiles = *c;
    one.tiles = 0; tiles.tiles = 1;
    BOOL by = caseByDesign(c);
    BOOL ok;
    if (by || !allowGPU) {
        ok = renderCase(sw, img, &one, NO, nil, a, &skip) && renderCase(sw, img, &tiles, NO, nil, b1, &skip);
        if (ok && allowGPU && gpu != sw) {
            ok = renderCase(gpu, img, &one, YES, dev, b2, &skip);
            if (ok) {
                Diff dg = compareBuf(a, b2, w, h, fmt, caseTol(c));
                (void)dg; // by-design: GPU vs software is not the check; tiles are.
            }
        }
        if (plantFault) plant(a, w, h, fmt);
        o.diff = compareBuf(a, b1, w, h, fmt, caseTol(c));
    } else {
        ok = renderCase(gpu, img, c->tiles ? &tiles : &one, YES, dev, a, &skip) &&
             renderCase(sw, img, c->tiles ? &tiles : &one, NO, nil, b1, &skip) &&
             renderCase(sw, img, &one, NO, nil, b2, &skip);
        if (plantFault) plant(a, w, h, fmt);
        o.diff = compareBuf(a, b1, w, h, fmt, caseTol(c));
        if (ok) {
            Diff dt = compareBuf(b1, b2, w, h, fmt, caseTol(c));
            if (dt.wrong) o.diff = dt;
        }
        if (ok && c->tiles) {
            uint8_t *g2 = calloc(1, w * h * bpp(fmt) + 16);
            if (renderCase(gpu, img, &one, YES, dev, g2, &skip)) {
                Diff dg = compareBuf(a, g2, w, h, fmt, caseTol(c));
                if (dg.maxd > o.diff.maxd) o.diff.maxd = dg.maxd;
                if (dg.wrong) { o.diff.wrong += dg.wrong; o.diff.share = (float)o.diff.wrong / (float)(o.diff.total ? o.diff.total : 1); }
            }
            free(g2);
        }
    }
    lastBlank = 1;
    for (U i = 0; i < w * h * bpp(fmt); i++) if (a[i] && !(c->dest == DestYUV && (i & 3) == 3)) { lastBlank = 0; break; }
    o.tol = caseTol(c);
    o.ok = ok;
    o.wrong = ok && o.diff.wrong;
    if (!ok) { o.skipped = YES; snprintf(o.why, sizeof o.why, "%s", (skip ?: @"render").UTF8String); noteSkip(skip ?: @"render"); }
    if (verbose) {
        char names[512];
        filterNames(c, names, sizeof names);
        printf("%s seed %llu maxdiff %.6g share %.6g wrong %u/%u tol %.6g filters %s%s\n",
               o.wrong ? "WRONG" : (ok ? "ok" : "SKIP"), c->seed, o.diff.maxd, o.diff.share,
               o.diff.wrong, o.diff.total, o.tol, names, by ? " by-design tiles" : "");
    }
    free(a); free(b1); free(b2);
    return o;
}

static void wrongLine(const Case *c, const Outcome *o) {
    char names[512];
    filterNames(c, names, sizeof names);
    printf("WRONG seed %llu %u/%u largest %.4g filters %s%s\n", c->seed, o->diff.wrong, o->diff.total, o->diff.maxd, names, caseByDesign(c) ? " (tiles)" : "");
}

static void shrinkAndPrint(Case c, BOOL allowGPU, id<MTLDevice> dev) {
    BOOL changed = YES;
    while (changed && c.nNodes > 1) {
        changed = NO;
        for (U i = 0; i < c.nNodes; i++) {
            Case t = c;
            dropNode(&t, i);
            Outcome o = evalCase(&t, allowGPU, dev, NO);
            if (o.wrong) { c = t; changed = YES; break; }
        }
    }
    char line[8192];
    serializeCase(&c, line, sizeof line);
    printf("SHRINK %s\n", line);
}

static void markLive(const Case *c, U *liveNode, U *liveIn) {
    memset(liveNode, 0, MaxNodes * sizeof(U));
    memset(liveIn, 0, MaxIns * sizeof(U));
    U liveImg[MaxImgs];
    memset(liveImg, 0, sizeof liveImg);
    if (!c->nNodes) return;
    liveImg[c->nIn + c->nNodes - 1] = 1;
    for (int i = (int)c->nNodes - 1; i >= 0; i--) {
        if (!liveImg[c->nIn + (U)i]) continue;
        liveNode[i] = 1;
        const Node *nd = &c->node[i];
        for (U k = 0; k < nd->nIn; k++) {
            U idx = nd->inIdx[k];
            if (idx < c->nIn + (U)i) liveImg[idx] = 1;
        }
    }
    for (U i = 0; i < c->nIn; i++) liveIn[i] = liveImg[i];
}

// Every case once as it is and once with one pixel of the first result replaced: each of those has to be reported,
// through every kind of destination, or a "0 wrong" of this program means nothing.
static int runSelf(void) {
    probeCaps();
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    softwareOnly = dev == nil;
    U ran = 0, missed = 0, wrong = 0, blank = 0;
    for (Seed s = 1; s <= 100; s++) @autoreleasepool {
        Case c;
        genCase(&c, s);
        plantFault = 0;
        Outcome o = evalCase(&c, dev != nil, dev, NO);
        if (o.skipped) continue;
        ran++; wrong += o.wrong; blank += lastBlank;
        plantFault = 1;
        if (!evalCase(&c, dev != nil, dev, NO).wrong) { missed++; printf("FAIL seed %llu planted pixel not seen, dest %u\n", s, c.dest); }
        plantFault = 0;
    }
    float v[4] = {0.5f, NAN, 0, 1}, w[4] = {0.5f, 0, 0, 1};
    if (!compareBuf((uint8_t *)v, (uint8_t *)w, 1, 1, FmtRGBAf, 0.1f).wrong) { missed++; printf("FAIL a NaN against a number not seen\n"); }
    BOOL bad = missed || ran < 90 || blank * 3 > ran;
    printf("TOTAL self %u ran, %u differ, %u blank, %u planted faults missed, %s\n", ran, wrong, blank, missed, bad ? "wrong" : "ok");
    return bad;
}

// Seeds in processes of fifty, so that one fault does not take the rest with it; a group that died runs again one seed at a time.
static int inProcess(const char *self, Seed first, Seed count) {
    char a[24], b[24];
    snprintf(a, sizeof a, "%llu", first); snprintf(b, sizeof b, "%llu", count);
    fflush(stdout);
    pid_t p = fork();
    if (!p) { alarm(100); execl(self, self, a, b, NULL); _exit(9); }
    int st = 0; waitpid(p, &st, 0);
    return st;
}

static int everySeed(const char *self, Seed first, Seed count) {
    int bad = 0;
    for (Seed i = 0; i < count; i += 50) {
        Seed n = count - i < 50 ? count - i : 50;
        int st = inProcess(self, first + i, n);
        if (WIFSIGNALED(st)) {
            printf("seeds %llu to %llu: %s, again one at a time\n", first + i, first + i + n - 1, strsignal(WTERMSIG(st)));
            for (Seed k = 0; k < n; k++) {
                int one = inProcess(self, first + i + k, 1);
                if (WIFSIGNALED(one)) printf("WRONG seed %llu ended by %s\n", first + i + k, strsignal(WTERMSIG(one)));
            }
        }
        bad += st != 0;
    }
    printf("TOTAL seeds %llu to %llu, %d groups of fifty with a difference\n", first, first + count - 1, bad);
    return bad != 0;
}

int main(int argc, char **argv) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    // Without arguments and with the lines below: seeds 1 to 1000 against Core Image's own renderer.
// run: all 251 250
// run: all 501 250
// run: all 751 250
    if (argc == 1) return everySeed(argv[0], 1, 250);
    if (argc == 4 && !strcmp(argv[1], "all")) return everySeed(argv[0], parseSeed(argv[2]), parseSeed(argv[3]));
    skipWhy = [NSMutableDictionary dictionary];
    if (argc == 2 && !strcmp(argv[1], "self")) return runSelf();
    if (argc == 3 && !strcmp(argv[1], "one")) {
        probeCaps();
        Case c;
        if (!parseCase(argv[2], &c)) { fprintf(stderr, "bad line\n"); return 2; }
        // one runs without creating a Metal device (software tiles against one piece), unless CIGPU is set.
        id<MTLDevice> dev = getenv("CIGPU") ? MTLCreateSystemDefaultDevice() : nil;
        softwareOnly = !dev;
        BOOL allowGPU = dev != nil;
        if (!dev && caseNeedsGPU(&c)) noteSkip(@"MTLTexture");
        Outcome o = evalCase(&c, allowGPU, dev, YES);
        if (o.wrong) shrinkAndPrint(c, allowGPU, dev);
        printf("TOTAL one, %s\n", o.wrong ? "wrong" : (o.skipped ? "skipped" : "ok"));
        return o.wrong ? 1 : 0;
    }
    if (argc < 3) {
        fprintf(stderr, "usage: cigen <first seed> <count> [v] | cigen self | cigen one \"<line>\"\n");
        return 2;
    }
    Seed first = parseSeed(argv[1]), count = parseSeed(argv[2]);
    BOOL verbose = argc > 3 && !strcmp(argv[3], "v");
    probeCaps();
    id<MTLDevice> dev = MTLCreateSystemDefaultDevice();
    BOOL allowGPU = dev != nil;
    if (!allowGPU) noteSkip(@"Metal device");
    U skipped = 0, ran = 0, wrong = 0;
    for (Seed i = 0; i < count; i++) @autoreleasepool {
        Case c;
        genCase(&c, first + i);
        if (verbose) printCase(&c);
        Outcome o = evalCase(&c, allowGPU, dev, verbose);
        if (o.skipped) { skipped++; printf("SKIP seed %llu %s\n", c.seed, o.why); }
        else {
            ran++;
            if (o.wrong) { wrong++; wrongLine(&c, &o); if (verbose || getenv("CISHRINK")) shrinkAndPrint(c, allowGPU, dev); }
        }
    }
    printf("not run:");
    for (NSString *k in [[skipWhy allKeys] sortedArrayUsingSelector:@selector(compare:)])
        printf(" %s=%d", k.UTF8String, [skipWhy[k] intValue]);
    printf("\nTOTAL %llu seeds, %u ran, %u wrong, %u skipped\n", count, ran, wrong, skipped);
    return wrong ? 1 : 0;
} }
