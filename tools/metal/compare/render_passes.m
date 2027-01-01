#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>
#include <errno.h>

typedef unsigned U;
typedef unsigned long long Seed;

static Seed state;
static U random32(void) {
    Seed x = (state += 0x9e3779b97f4a7c15ULL);
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
    return (U)((x ^ (x >> 31)) >> 32);
}
static U pick(U n) { return n ? random32() % n : 0; }
static U umin(U a, U b) { return a < b ? a : b; }
static U umax(U a, U b) { return a > b ? a : b; }

enum {
    FmtRGBA8, FmtBGRA8sRGB, FmtRGBA16F, FmtR32F, FmtRG32U,
    FmtRGB10A2, FmtR8, FmtRG11B10, FmtD32, FmtD32S8, FmtCount
};
enum { Type2D, Type2DArray, TypeCube, Type3D, Type2DMS, TypeCount };
enum { LoadDontCare, LoadLoad, LoadClear };
enum { StoreDontCare, StoreStore, StoreResolve, StoreStoreResolve };
enum { CmpNever, CmpLess, CmpEqual, CmpLessEqual, CmpGreater, CmpNotEqual, CmpGreaterEqual, CmpAlways };
enum { StKeep, StZero, StReplace, StIncClamp, StDecClamp, StInvert, StIncWrap, StDecWrap };
enum { DrawTri, DrawQuad };
enum {
    OpPass, OpBlitTT, OpBlitTB, OpBlitBT, OpCompTex, OpCompBuf, OpMips, OpNewCB
};
enum { KnownR = 1, KnownG = 2, KnownB = 4, KnownA = 8, KnownD = 16, KnownS = 32, KnownRGB = 7, KnownRGBA = 15 };

typedef struct {
    U format, type, width, height, slices, mips, samples, usage;
    U viewFormat;
    BOOL hasView;
} TexInfo;

typedef struct {
    float c[4];
    U u[2];
    float z;
    U s;
    U known;
} Pix;

typedef struct {
    TexInfo info;
    Pix *pix;
    U *off;
    U npix;
    U lastPass;
} Tex;

typedef struct {
    U length;
    uint8_t *bytes;
    uint8_t *known;
    U lastPass;
} Buf;

typedef struct {
    U tex, level, slice, load, store, resolveTex;
    float clear[4];
    float clearDepth;
    U clearStencil;
} Attach;

typedef struct {
    U kind, x0, y0, x1, y1, layer, inst;
    float color[4];
    U icolor[2];
    float z;
    U stencilRef;
} Draw;

typedef struct {
    U ncolor, arrayLength;
    Attach color[4];
    BOOL hasDepth, hasStencil;
    Attach depth, stencil;
    U vpX, vpY, vpW, vpH, scX, scY, scW, scH;
    U writeMask[4], blend;
    U depthCompare, depthWrite;
    U stencilCompare, stencilFail, depthFail, stencilPass;
    U stencilReadMask, stencilWriteMask, stencilRef;
    U ndraw;
    Draw draws[8];
    BOOL parallel;
    BOOL sample;
    U sampleTex, sampleLevel, sampleSlice;
    U passIndex;
} Pass;

typedef struct {
    U kind;
    Pass pass;
    U a, b, c, d, e, f;
    float color[4];
    U icolor[2];
    float z;
    U stencil;
} Op;

typedef struct {
    U ntex, nbuf, nops, npass;
    TexInfo tex[8];
    U bufLen[4];
    Op ops[80];
} Seq;

static const U fmtBytes[FmtCount] = {4,4,8,4,8,4,1,4,4,8};
static const char *fmtName[FmtCount] = {
    "RGBA8Unorm","BGRA8Unorm_sRGB","RGBA16Float","R32Float","RG32Uint",
    "RGB10A2Unorm","R8Unorm","RG11B10Float","Depth32Float","Depth32Float_Stencil8"
};

static BOOL fmtDepth(U f) { return f == FmtD32 || f == FmtD32S8; }
static BOOL fmtStencil(U f) { return f == FmtD32S8; }
static BOOL fmtUint(U f) { return f == FmtRG32U; }
__attribute__((unused)) static BOOL fmtSRGB(U f) { return f == FmtBGRA8sRGB; }
static BOOL fmtBlend(U f) { return !fmtDepth(f) && !fmtUint(f); }
static BOOL fmtFloatColor(U f) { return f == FmtRGBA16F || f == FmtR32F || f == FmtRG11B10; }
static U fmtChannels(U f) {
    switch (f) {
        case FmtR32F: case FmtR8: case FmtD32: return 1;
        case FmtRG32U: return 2;
        case FmtRG11B10: return 3;
        default: return 4;
    }
}
static U fmtKnownMask(U f) {
    if (f == FmtD32) return KnownD;
    if (f == FmtD32S8) return KnownD | KnownS;
    U n = fmtChannels(f), m = 0;
    for (U i = 0; i < n; i++) m |= 1u << i;
    return m;
}

static U mipW(const TexInfo *t, U m) { return umax(1, t->width >> m); }
static U mipH(const TexInfo *t, U m) { return umax(1, t->height >> m); }
static U mipS(const TexInfo *t, U m) { return t->type == Type3D ? umax(1, t->slices >> m) : t->slices; }

static U texIndex(const Tex *t, U level, U slice, U x, U y) {
    U ms = mipS(&t->info, level);
    if (level >= t->info.mips) level = t->info.mips - 1;
    if (slice >= ms) slice = ms - 1;
    if (x >= mipW(&t->info, level)) x = mipW(&t->info, level) - 1;
    if (y >= mipH(&t->info, level)) y = mipH(&t->info, level) - 1;
    return t->off[level] + (slice * mipH(&t->info, level) + y) * mipW(&t->info, level) + x;
}

static void texAlloc(Tex *t, TexInfo info) {
    t->info = info;
    t->lastPass = 0;
    U nlev = info.mips, total = 0;
    t->off = calloc(nlev, sizeof(U));
    for (U m = 0; m < nlev; m++) {
        t->off[m] = total;
        total += mipW(&info, m) * mipH(&info, m) * mipS(&info, m);
    }
    t->npix = total;
    t->pix = calloc(total, sizeof(Pix));
}

static void texFree(Tex *t) {
    free(t->pix); free(t->off);
    t->pix = NULL; t->off = NULL;
}

static Pix *texPix(Tex *t, U level, U slice, U x, U y) {
    return &t->pix[texIndex(t, level, slice, x, y)];
}

static void bufAlloc(Buf *b, U length) {
    b->length = length;
    b->bytes = calloc(length, 1);
    b->known = calloc(length, 1);
    b->lastPass = 0;
}
static void bufFree(Buf *b) {
    free(b->bytes); free(b->known);
    b->bytes = NULL; b->known = NULL;
}

static float clamp01(float x) { return x < 0 ? 0 : x > 1 ? 1 : x; }

static uint16_t toHalf(float f) {
    if (f == 0.f) return 0;
    if (f == 1.f) return 0x3c00;
    if (f == 2.f) return 0x4000;
    if (f == 0.5f) return 0x3800;
    if (f == 0.25f) return 0x3400;
    if (f == 0.75f) return 0x3a00;
    return 0;
}
static float fromHalf(uint16_t h) {
    U sign = h >> 15, exp = (h >> 10) & 31, mant = h & 1023;
    if (exp == 0 && mant == 0) return sign ? -0.f : 0.f;
    float v;
    if (exp == 0) v = (mant / 1024.f) * 0.00006103515625f;
    else if (exp == 31) v = mant ? NAN : INFINITY;
    else v = (1.f + mant / 1024.f) * powf(2.f, (float)exp - 15.f);
    return sign ? -v : v;
}
static U enc11(float f) {
    if (f <= 0.f) return 0;
    if (f == 1.f) return 15u << 6;
    if (f == 2.f) return 16u << 6;
    return 15u << 6;
}
static U enc10(float f) {
    if (f <= 0.f) return 0;
    if (f == 1.f) return 15u << 5;
    if (f == 2.f) return 16u << 5;
    return 15u << 5;
}
static float dec11(U v) {
    U exp = (v >> 6) & 31, mant = v & 63;
    if (exp == 0) return mant ? (mant / 64.f) * powf(2.f, -14.f) : 0.f;
    if (exp == 31) return INFINITY;
    return (1.f + mant / 64.f) * powf(2.f, (float)exp - 15.f);
}
static float dec10(U v) {
    U exp = (v >> 5) & 31, mant = v & 31;
    if (exp == 0) return mant ? (mant / 32.f) * powf(2.f, -14.f) : 0.f;
    if (exp == 31) return INFINITY;
    return (1.f + mant / 32.f) * powf(2.f, (float)exp - 15.f);
}

static void packPix(uint8_t *dst, U format, const Pix *p) {
    memset(dst, 0, fmtBytes[format]);
    switch (format) {
        case FmtRGBA8:
            for (U i = 0; i < 4; i++) dst[i] = (uint8_t)(clamp01(p->c[i]) * 255.f + 0.5f);
            break;
        case FmtBGRA8sRGB:
            dst[0] = (uint8_t)(clamp01(p->c[2]) * 255.f + 0.5f);
            dst[1] = (uint8_t)(clamp01(p->c[1]) * 255.f + 0.5f);
            dst[2] = (uint8_t)(clamp01(p->c[0]) * 255.f + 0.5f);
            dst[3] = (uint8_t)(clamp01(p->c[3]) * 255.f + 0.5f);
            break;
        case FmtRGBA16F:
            for (U i = 0; i < 4; i++) { uint16_t h = toHalf(p->c[i]); memcpy(dst + 2 * i, &h, 2); }
            break;
        case FmtR32F: memcpy(dst, &p->c[0], 4); break;
        case FmtRG32U: memcpy(dst, p->u, 8); break;
        case FmtRGB10A2: {
            U r = (U)(clamp01(p->c[0]) * 1023.f + 0.5f);
            U g = (U)(clamp01(p->c[1]) * 1023.f + 0.5f);
            U b = (U)(clamp01(p->c[2]) * 1023.f + 0.5f);
            U a = (U)(clamp01(p->c[3]) * 3.f + 0.5f);
            U v = r | (g << 10) | (b << 20) | (a << 30);
            memcpy(dst, &v, 4);
            break;
        }
        case FmtR8: dst[0] = (uint8_t)(clamp01(p->c[0]) * 255.f + 0.5f); break;
        case FmtRG11B10: {
            U v = enc11(p->c[0]) | (enc11(p->c[1]) << 11) | (enc10(p->c[2]) << 22);
            memcpy(dst, &v, 4);
            break;
        }
        case FmtD32: memcpy(dst, &p->z, 4); break;
        case FmtD32S8: memcpy(dst, &p->z, 4); dst[4] = (uint8_t)p->s; break;
        default: break;
    }
}

static void unpackPix(const uint8_t *src, U format, Pix *p) {
    memset(p, 0, sizeof *p);
    switch (format) {
        case FmtRGBA8:
            for (U i = 0; i < 4; i++) p->c[i] = src[i] / 255.f;
            p->known = KnownRGBA; break;
        case FmtBGRA8sRGB:
            p->c[0] = src[2] / 255.f; p->c[1] = src[1] / 255.f;
            p->c[2] = src[0] / 255.f; p->c[3] = src[3] / 255.f;
            p->known = KnownRGBA; break;
        case FmtRGBA16F:
            for (U i = 0; i < 4; i++) { uint16_t h; memcpy(&h, src + 2 * i, 2); p->c[i] = fromHalf(h); }
            p->known = KnownRGBA; break;
        case FmtR32F: memcpy(&p->c[0], src, 4); p->known = KnownR; break;
        case FmtRG32U: memcpy(p->u, src, 8); p->c[0] = (float)p->u[0]; p->c[1] = (float)p->u[1]; p->known = KnownR | KnownG; break;
        case FmtRGB10A2: {
            U v; memcpy(&v, src, 4);
            p->c[0] = (v & 1023) / 1023.f;
            p->c[1] = ((v >> 10) & 1023) / 1023.f;
            p->c[2] = ((v >> 20) & 1023) / 1023.f;
            p->c[3] = ((v >> 30) & 3) / 3.f;
            p->known = KnownRGBA; break;
        }
        case FmtR8: p->c[0] = src[0] / 255.f; p->known = KnownR; break;
        case FmtRG11B10: {
            U v; memcpy(&v, src, 4);
            p->c[0] = dec11(v & 2047);
            p->c[1] = dec11((v >> 11) & 2047);
            p->c[2] = dec10((v >> 22) & 1023);
            p->known = KnownRGB; break;
        }
        case FmtD32: memcpy(&p->z, src, 4); p->known = KnownD; break;
        case FmtD32S8: memcpy(&p->z, src, 4); p->s = src[4]; p->known = KnownD | KnownS; break;
        default: break;
    }
}

static BOOL pixKnown(const Pix *p, U format) {
    U m = fmtKnownMask(format);
    return (p->known & m) == m;
}

static BOOL pixEqual(const Pix *a, const Pix *b, U format) {
    if (fmtDepth(format)) {
        if (a->z != b->z) return NO;
        if (fmtStencil(format) && a->s != b->s) return NO;
        return YES;
    }
    if (fmtUint(format)) return a->u[0] == b->u[0] && a->u[1] == b->u[1];
    for (U i = 0; i < fmtChannels(format); i++) if (a->c[i] != b->c[i]) return NO;
    return YES;
}

static void pixText(char *out, U n, const Pix *p, U format) {
    if (fmtDepth(format)) {
        if (fmtStencil(format)) snprintf(out, n, "z=%.9g s=%u", p->z, p->s);
        else snprintf(out, n, "z=%.9g", p->z);
    } else if (fmtUint(format)) snprintf(out, n, "%u,%u", p->u[0], p->u[1]);
    else snprintf(out, n, "%.9g,%.9g,%.9g,%.9g", p->c[0], p->c[1], p->c[2], p->c[3]);
}

static void setColor(Pix *p, U format, const float c[4], const U ic[2]) {
    memset(p->c, 0, sizeof p->c);
    p->u[0] = p->u[1] = 0;
    if (fmtUint(format)) {
        p->u[0] = ic[0]; p->u[1] = ic[1];
        p->c[0] = (float)ic[0]; p->c[1] = (float)ic[1];
    } else {
        U n = fmtChannels(format);
        for (U i = 0; i < n; i++) p->c[i] = c[i];
        if (n < 4) p->c[3] = 1;
    }
    p->known |= fmtKnownMask(format) & ~KnownD & ~KnownS;
}

static void clearAttachPix(Pix *p, U format, const Attach *a, BOOL depth, BOOL stencil) {
    if (stencil && !depth) {
        p->s = a->clearStencil & 255;
        p->known |= KnownS;
        return;
    }
    if (depth) {
        p->z = a->clearDepth;
        p->known |= KnownD;
        return;
    }
    if (a->load == LoadDontCare) {
        p->known &= ~(fmtKnownMask(format) & KnownRGBA);
        return;
    }
    if (a->load == LoadClear) {
        U ic[2] = {(U)a->clear[0], (U)a->clear[1]};
        setColor(p, format, a->clear, ic);
    }
}

static BOOL cmpFunc(U fn, float a, float b) {
    switch (fn) {
        case CmpNever: return NO;
        case CmpLess: return a < b;
        case CmpEqual: return a == b;
        case CmpLessEqual: return a <= b;
        case CmpGreater: return a > b;
        case CmpNotEqual: return a != b;
        case CmpGreaterEqual: return a >= b;
        default: return YES;
    }
}
static BOOL cmpFuncU(U fn, U a, U b) { return cmpFunc(fn, (float)a, (float)b); }

static U stenOp(U op, U cur, U ref) {
    switch (op) {
        case StKeep: return cur;
        case StZero: return 0;
        case StReplace: return ref;
        case StIncClamp: return cur < 255 ? cur + 1 : 255;
        case StDecClamp: return cur > 0 ? cur - 1 : 0;
        case StInvert: return (~cur) & 255;
        case StIncWrap: return (cur + 1) & 255;
        default: return (cur - 1) & 255;
    }
}

static BOOL covered(const Pass *p, const Draw *d, U x, U y) {
    if (x < p->scX || y < p->scY || x >= p->scX + p->scW || y >= p->scY + p->scH) return NO;
    if (x < p->vpX || y < p->vpY || x >= p->vpX + p->vpW || y >= p->vpY + p->vpH) return NO;
    if (d->kind == DrawTri) return YES;
    return x >= d->x0 && x < d->x1 && y >= d->y0 && y < d->y1;
}

static void blendWrite(Pix *dst, U format, const Draw *d, const Pass *p) {
    U n = fmtChannels(format);
    if (fmtUint(format)) {
        if (p->writeMask[0] & 1) { dst->u[0] = d->icolor[0]; dst->known |= KnownR; }
        if (n > 1 && (p->writeMask[0] & 2)) { dst->u[1] = d->icolor[1]; dst->known |= KnownG; }
        dst->c[0] = (float)dst->u[0]; dst->c[1] = (float)dst->u[1];
        return;
    }
    for (U i = 0; i < n; i++) {
        if (!(p->writeMask[0] & (1u << i))) continue;
        float src = d->color[i];
        if (p->blend && fmtBlend(format)) {
            if (!(dst->known & (1u << i))) { dst->known &= ~(1u << i); continue; }
            src = src + dst->c[i];
            if (!fmtFloatColor(format)) src = clamp01(src);
        }
        dst->c[i] = src;
        dst->known |= 1u << i;
    }
}

static void applyLoadStoreStart(Tex *texs, const Attach *a, BOOL depth, BOOL stencil) {
    Tex *t = &texs[a->tex];
    U w = mipW(&t->info, a->level), h = mipH(&t->info, a->level);
    for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
        Pix *p = texPix(t, a->level, a->slice, x, y);
        if (a->load == LoadDontCare) {
            if (stencil) p->known &= ~KnownS;
            else if (depth) p->known &= ~KnownD;
            else p->known &= ~(fmtKnownMask(t->info.format) & KnownRGBA);
        } else if (a->load == LoadClear) {
            clearAttachPix(p, t->info.format, a, depth, stencil);
        }
    }
}

static void resolveAttach(Tex *texs, const Attach *a, BOOL depth) {
    if ((a->store != StoreResolve && a->store != StoreStoreResolve) || a->resolveTex >= 8) return;
    Tex *t = &texs[a->tex];
    Tex *r = &texs[a->resolveTex];
    U w = mipW(&t->info, a->level), h = mipH(&t->info, a->level);
    U cw = umin(w, mipW(&r->info, 0)), ch = umin(h, mipH(&r->info, 0));
    for (U y = 0; y < ch; y++) for (U x = 0; x < cw; x++) {
        Pix *s = texPix(t, a->level, a->slice, x, y);
        Pix *d = texPix(r, 0, 0, x, y);
        if (depth) {
            if (s->known & KnownD) { d->z = s->z; d->known |= KnownD; }
            else d->known &= ~KnownD;
        } else {
            U m = fmtKnownMask(t->info.format) & KnownRGBA;
            for (U i = 0; i < 4; i++) if (m & (1u << i)) {
                if (s->known & (1u << i)) { d->c[i] = s->c[i]; d->known |= 1u << i; }
                else d->known &= ~(1u << i);
            }
            d->u[0] = s->u[0]; d->u[1] = s->u[1];
        }
    }
    r->lastPass = t->lastPass;
}

static void applyStoreEnd(Tex *texs, const Attach *a, BOOL depth, BOOL stencil) {
    resolveAttach(texs, a, depth);
    if (a->store != StoreDontCare && a->store != StoreResolve) return;
    Tex *t = &texs[a->tex];
    U w = mipW(&t->info, a->level), h = mipH(&t->info, a->level);
    for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
        Pix *p = texPix(t, a->level, a->slice, x, y);
        if (stencil) p->known &= ~KnownS;
        else if (depth) p->known &= ~KnownD;
        else p->known &= ~(fmtKnownMask(t->info.format) & KnownRGBA);
    }
}

static U passWidth(Tex *texs, const Pass *p) {
    if (p->ncolor) return mipW(&texs[p->color[0].tex].info, p->color[0].level);
    return mipW(&texs[p->depth.tex].info, p->depth.level);
}
static U passHeight(Tex *texs, const Pass *p) {
    if (p->ncolor) return mipH(&texs[p->color[0].tex].info, p->color[0].level);
    return mipH(&texs[p->depth.tex].info, p->depth.level);
}

static void modelPass(Tex *texs, Pass *p) {
    U layers = umax(1, p->arrayLength);
    for (U li = 0; li < layers; li++) {
        for (U i = 0; i < p->ncolor; i++) {
            Attach a = p->color[i];
            a.slice = p->color[i].slice + li;
            applyLoadStoreStart(texs, &a, NO, NO);
            texs[a.tex].lastPass = p->passIndex;
        }
        if (p->hasDepth) {
            Attach a = p->depth;
            a.slice = p->depth.slice + li;
            applyLoadStoreStart(texs, &a, YES, NO);
            texs[a.tex].lastPass = p->passIndex;
        }
        if (p->hasStencil) {
            Attach a = p->stencil;
            a.slice = p->stencil.slice + li;
            applyLoadStoreStart(texs, &a, NO, YES);
        }
    }

    U w = passWidth(texs, p), h = passHeight(texs, p);
    for (U di = 0; di < p->ndraw; di++) {
        Draw *d = &p->draws[di];
        U layer = p->arrayLength > 1 ? d->layer % p->arrayLength : 0;
        for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
            if (!covered(p, d, x, y)) continue;
            BOOL stenOK = YES, depthOK = YES, unknown = NO;
            Pix *sp = NULL, *dp = NULL;
            if (p->hasStencil) {
                sp = texPix(&texs[p->stencil.tex], p->stencil.level, p->stencil.slice + layer, x, y);
                if (!(sp->known & KnownS) && p->stencilCompare != CmpAlways && p->stencilCompare != CmpNever)
                    unknown = YES;
                else stenOK = cmpFuncU(p->stencilCompare, d->stencilRef & p->stencilReadMask, sp->s & p->stencilReadMask);
            }
            if (p->hasDepth) {
                dp = texPix(&texs[p->depth.tex], p->depth.level, p->depth.slice + layer, x, y);
                if (!(dp->known & KnownD) && p->depthCompare != CmpAlways && p->depthCompare != CmpNever)
                    unknown = YES;
                else depthOK = cmpFunc(p->depthCompare, d->z, dp->z);
            }
            if (unknown) {
                if (sp) sp->known &= ~KnownS;
                if (dp) dp->known &= ~KnownD;
                for (U ci = 0; ci < p->ncolor; ci++) {
                    Pix *cp = texPix(&texs[p->color[ci].tex], p->color[ci].level, p->color[ci].slice + layer, x, y);
                    cp->known &= ~(fmtKnownMask(texs[p->color[ci].tex].info.format) & KnownRGBA);
                }
                continue;
            }
            if (sp) {
                U chosen = !stenOK ? p->stencilFail : (!depthOK ? p->depthFail : p->stencilPass);
                if (sp->known & KnownS) {
                    U next = stenOp(chosen, sp->s, d->stencilRef);
                    sp->s = (sp->s & ~p->stencilWriteMask) | (next & p->stencilWriteMask);
                }
            }
            if (!stenOK || !depthOK) continue;
            if (dp && p->depthWrite) { dp->z = d->z; dp->known |= KnownD; }
            for (U ci = 0; ci < p->ncolor; ci++) {
                Tex *ct = &texs[p->color[ci].tex];
                Pix *cp = texPix(ct, p->color[ci].level, p->color[ci].slice + layer, x, y);
                Draw use = *d;
                if (p->sample) {
                    Tex *src = &texs[p->sampleTex];
                    U sx = umin(x, mipW(&src->info, p->sampleLevel) - 1);
                    U sy = umin(y, mipH(&src->info, p->sampleLevel) - 1);
                    Pix *rp = texPix(src, p->sampleLevel, p->sampleSlice, sx, sy);
                    U m = fmtKnownMask(src->info.format) & KnownRGBA;
                    if ((rp->known & m) != m) {
                        cp->known &= ~(fmtKnownMask(ct->info.format) & KnownRGBA);
                        continue;
                    }
                    for (U k = 0; k < 4; k++) use.color[k] = rp->c[k];
                    use.icolor[0] = rp->u[0]; use.icolor[1] = rp->u[1];
                }
                blendWrite(cp, ct->info.format, &use, p);
                ct->lastPass = p->passIndex;
            }
        }
    }

    for (U li = 0; li < layers; li++) {
        for (U i = 0; i < p->ncolor; i++) {
            Attach a = p->color[i];
            a.slice = p->color[i].slice + li;
            applyStoreEnd(texs, &a, NO, NO);
        }
        if (p->hasDepth) {
            Attach a = p->depth;
            a.slice = p->depth.slice + li;
            applyStoreEnd(texs, &a, YES, NO);
        }
        if (p->hasStencil) {
            Attach a = p->stencil;
            a.slice = p->stencil.slice + li;
            applyStoreEnd(texs, &a, NO, YES);
        }
    }
}

static void copyPix(Pix *d, const Pix *s, U format) {
    *d = *s;
    d->known = s->known & fmtKnownMask(format);
}

static void modelBlitTT(Tex *a, U al, U as, Tex *b, U bl, U bs) {
    U w = umin(mipW(&a->info, al), mipW(&b->info, bl));
    U h = umin(mipH(&a->info, al), mipH(&b->info, bl));
    for (U y = 0; y < h; y++) for (U x = 0; x < w; x++)
        copyPix(texPix(b, bl, bs, x, y), texPix(a, al, as, x, y), b->info.format);
    b->lastPass = a->lastPass;
}

static U rowAlign = 256;
static U rowBytes(U format, U width) {
    U raw = width * fmtBytes[format];
    return (raw + rowAlign - 1) / rowAlign * rowAlign;
}

static void modelBlitTB(Tex *t, U level, U slice, Buf *b) {
    U w = mipW(&t->info, level), h = mipH(&t->info, level);
    U rb = rowBytes(t->info.format, w);
    U bpp = fmtBytes[t->info.format];
    for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
        U off = y * rb + x * bpp;
        if (off + bpp > b->length) continue;
        Pix *p = texPix(t, level, slice, x, y);
        U m = fmtKnownMask(t->info.format);
        BOOL known = (p->known & m) == m;
        memset(b->bytes + off, 0, bpp);
        if (known) packPix(b->bytes + off, t->info.format, p);
        memset(b->known + off, known ? 1 : 0, bpp);
    }
    b->lastPass = t->lastPass;
}

static void modelCompTex(Tex *t, U level, U slice, const float c[4], const U ic[2], float z, U sten) {
    U w = mipW(&t->info, level), h = mipH(&t->info, level);
    for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
        Pix *p = texPix(t, level, slice, x, y);
        if (fmtDepth(t->info.format)) {
            p->z = z; p->known |= KnownD;
            if (fmtStencil(t->info.format)) { p->s = sten; p->known |= KnownS; }
        } else setColor(p, t->info.format, c, ic);
    }
    t->lastPass = 0;
}

static void modelCompBuf(Buf *b, uint8_t v) {
    memset(b->bytes, v, b->length);
    memset(b->known, 1, b->length);
}

static BOOL levelConstant(Tex *t, U level, Pix *out) {
    U w = mipW(&t->info, level), h = mipH(&t->info, level), s = mipS(&t->info, level);
    Pix *first = texPix(t, level, 0, 0, 0);
    U m = fmtKnownMask(t->info.format);
    if ((first->known & m) != m) return NO;
    for (U z = 0; z < s; z++) for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
        Pix *p = texPix(t, level, z, x, y);
        if ((p->known & m) != m) return NO;
        if (fmtDepth(t->info.format)) {
            if (p->z != first->z || p->s != first->s) return NO;
        } else if (fmtUint(t->info.format)) {
            if (p->u[0] != first->u[0] || p->u[1] != first->u[1]) return NO;
        } else {
            for (U i = 0; i < fmtChannels(t->info.format); i++) if (p->c[i] != first->c[i]) return NO;
        }
    }
    *out = *first;
    return YES;
}

static void modelMips(Tex *t) {
    Pix c;
    if (!levelConstant(t, 0, &c)) return;
    for (U m = 1; m < t->info.mips; m++) {
        U w = mipW(&t->info, m), h = mipH(&t->info, m), s = mipS(&t->info, m);
        for (U z = 0; z < s; z++) for (U y = 0; y < h; y++) for (U x = 0; x < w; x++)
            *texPix(t, m, z, x, y) = c;
    }
}

static void modelBlitBT(Buf *b, Tex *t, U level, U slice) {
    U w = mipW(&t->info, level), h = mipH(&t->info, level);
    U rb = rowBytes(t->info.format, w), bpp = fmtBytes[t->info.format];
    for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
        U off = y * rb + x * bpp;
        Pix *p = texPix(t, level, slice, x, y);
        if (off + bpp > b->length) continue;
        BOOL known = YES;
        for (U i = 0; i < bpp; i++) if (!b->known[off + i]) known = NO;
        if (!known) { p->known = 0; continue; }
        unpackPix(b->bytes + off, t->info.format, p);
        if (fmtDepth(t->info.format) && !(p->z >= 0 && p->z <= 1)) p->known &= ~KnownD;   // Metal promises nothing for such a depth
    }
    t->lastPass = b->lastPass;
}

static BOOL sliceKnown(Tex *t, U level, U slice) {
    U w = mipW(&t->info, level), h = mipH(&t->info, level);
    for (U y = 0; y < h; y++) for (U x = 0; x < w; x++)
        if (!pixKnown(texPix(t, level, slice, x, y), t->info.format)) return NO;
    return YES;
}

static BOOL bufRegionKnown(Buf *b, U format, U w, U h) {
    U rb = rowBytes(format, w), bpp = fmtBytes[format];
    for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
        U off = y * rb + x * bpp;
        if (off + bpp > b->length) return NO;
        for (U i = 0; i < bpp; i++) if (!b->known[off + i]) return NO;
    }
    return YES;
}

static void modelExec(const Seq *seq, Tex *texs, Buf *bufs) {
    for (U i = 0; i < seq->ntex; i++) texAlloc(&texs[i], seq->tex[i]);
    for (U i = 0; i < seq->nbuf; i++) bufAlloc(&bufs[i], seq->bufLen[i]);
    for (U i = 0; i < seq->nops; i++) {
        const Op *o = &seq->ops[i];
        switch (o->kind) {
            case OpPass: {
                Pass p = o->pass;
                modelPass(texs, &p);
                break;
            }
            case OpBlitTT:
                if (sliceKnown(&texs[o->a], o->b, o->c))
                    modelBlitTT(&texs[o->a], o->b, o->c, &texs[o->d], o->e, o->f);
                break;
            case OpBlitTB:
                if (sliceKnown(&texs[o->a], o->b, o->c))
                    modelBlitTB(&texs[o->a], o->b, o->c, &bufs[o->d]);
                break;
            case OpBlitBT:
                if (bufRegionKnown(&bufs[o->a], texs[o->b].info.format, mipW(&texs[o->b].info, o->c), mipH(&texs[o->b].info, o->c)))
                    modelBlitBT(&bufs[o->a], &texs[o->b], o->c, o->d);
                break;
            case OpCompTex: modelCompTex(&texs[o->a], o->b, o->c, o->color, o->icolor, o->z, o->stencil); break;
            case OpCompBuf: modelCompBuf(&bufs[o->a], (uint8_t)o->b); break;
            case OpMips: modelMips(&texs[o->a]); break;
            default: break;
        }
    }
}

static void modelFree(const Seq *seq, Tex *texs, Buf *bufs) {
    for (U i = 0; i < seq->ntex; i++) texFree(&texs[i]);
    for (U i = 0; i < seq->nbuf; i++) bufFree(&bufs[i]);
}

/* ---------- sequence generation ---------- */

static U randSize(void) {
    U v = 1 + pick(200);
    if (v > 130 && pick(2)) v = 1 + pick(130);
    return v;
}

static void genTextures(Seq *s) {
    s->ntex = 3 + pick(6);
    s->nbuf = 1 + pick(3);
    for (U i = 0; i < s->nbuf; i++) s->bufLen[i] = 1u << 20;
    BOOL anyMS = NO, anyColor = NO;
    for (U i = 0; i < s->ntex; i++) {
        TexInfo *t = &s->tex[i];
        memset(t, 0, sizeof *t);
        t->type = pick(TypeCount);
        t->format = pick(FmtCount);
        if (fmtDepth(t->format) && (t->type == TypeCube || t->type == Type3D)) t->type = Type2D;
        if (t->type == Type2DMS) {
            t->samples = 4; t->mips = 1;
            if (fmtDepth(t->format) && pick(2)) t->format = FmtRGBA8;
        } else t->samples = 1;
        t->width = randSize();
        t->height = t->type == TypeCube ? t->width : (1 + pick(130));
        if (t->type == TypeCube && t->width > 130) t->width = t->height = 1 + pick(130);
        if (t->type == Type2DArray || t->type == Type3D) t->slices = 1 + pick(6);
        else if (t->type == TypeCube) t->slices = 6;
        else t->slices = 1;
        if (t->type == Type2DMS) t->mips = 1;
        else {
            t->mips = 1 + pick(4);
            while (t->mips > 1 && (1u << (t->mips - 1)) > umax(t->width, umax(t->height, t->slices))) t->mips--;
        }
        t->usage = 1; /* render target */
        if (!fmtDepth(t->format) && t->samples == 1) t->usage |= 4; /* shader read */
        if (pick(2)) {
            if (pick(2) && !fmtDepth(t->format) && t->samples == 1) t->usage |= 2; /* shader write */
            else t->usage |= 8; /* pixel format view */
        }
        if (!fmtDepth(t->format)) anyColor = YES;
        if (t->type == Type2DMS) anyMS = YES;
        t->hasView = NO;
        t->viewFormat = t->format;
    }
    if (!anyColor) s->tex[0].format = FmtRGBA8;
    if (anyMS) {
        /* ensure a resolve candidate: same format 2D single sample */
        for (U i = 0; i < s->ntex; i++) if (s->tex[i].type == Type2DMS) {
            U j = (i + 1) % s->ntex;
            s->tex[j].type = Type2D;
            s->tex[j].format = s->tex[i].format;
            s->tex[j].width = s->tex[i].width;
            s->tex[j].height = s->tex[i].height;
            s->tex[j].slices = 1;
            s->tex[j].mips = 1;
            s->tex[j].samples = 1;
            break;
        }
    }
}

static BOOL attachFits(const TexInfo *t, U samples, U w, U h, BOOL depth) {
    if (t->samples != samples) return NO;
    if (depth != fmtDepth(t->format)) return NO;
    for (U m = 0; m < t->mips; m++)
        if (mipW(t, m) == w && mipH(t, m) == h) return YES;
    return NO;
}

static U findLevel(const TexInfo *t, U w, U h) {
    for (U m = 0; m < t->mips; m++) if (mipW(t, m) == w && mipH(t, m) == h) return m;
    return 0;
}

static void fillClear(Attach *a, U format) {
    a->clear[0] = pick(2) ? 1.f : 0.f;
    a->clear[1] = pick(2) ? 1.f : 0.f;
    a->clear[2] = pick(2) ? 1.f : 0.f;
    a->clear[3] = pick(2) ? 1.f : 0.f;
    if (fmtUint(format)) {
        a->clear[0] = (float)pick(8);
        a->clear[1] = (float)pick(8);
        a->clear[2] = 0; a->clear[3] = 0;
    }
    if (fmtFloatColor(format) && pick(2)) {
        a->clear[0] = (float)pick(3);
        a->clear[1] = (float)pick(3);
        a->clear[2] = (float)pick(3);
        a->clear[3] = (float)pick(3);
    }
    a->clearDepth = (float)pick(5) * 0.25f;
    a->clearStencil = pick(256);
}

static BOOL genPass(Seq *s, Pass *p, U passIndex) {
    memset(p, 0, sizeof *p);
    p->passIndex = passIndex;
    p->arrayLength = 1;
    U samples = 1;
    U seedTex = pick(s->ntex);
    if (s->tex[seedTex].samples == 4) samples = 4;
    U w = 0, h = 0, level = 0;
    BOOL found = NO;
    for (U tries = 0; tries < s->ntex; tries++) {
        U ti = (seedTex + tries) % s->ntex;
        TexInfo *t = &s->tex[ti];
        if (fmtDepth(t->format) || t->samples != samples) continue;
        level = pick(t->mips);
        w = mipW(t, level); h = mipH(t, level);
        found = YES; seedTex = ti; break;
    }
    if (!found) {
        for (U ti = 0; ti < s->ntex; ti++) if (!fmtDepth(s->tex[ti].format)) {
            seedTex = ti; samples = s->tex[ti].samples;
            level = 0; w = s->tex[ti].width; h = s->tex[ti].height; found = YES; break;
        }
    }
    if (!found) return NO;

    U want = 1 + pick(4);
    p->ncolor = 0;
    U used[8] = {0};
    for (U ti = 0; ti < s->ntex && p->ncolor < want; ti++) {
        U id = (seedTex + ti) % s->ntex;
        TexInfo *t = &s->tex[id];
        if (used[id] || !attachFits(t, samples, w, h, NO)) continue;
        Attach *a = &p->color[p->ncolor++];
        a->tex = id; a->level = findLevel(t, w, h);
        a->slice = t->slices > 1 ? pick(mipS(t, a->level)) : 0;
        a->load = pick(3); a->store = pick(samples == 4 ? 4 : 2);
        if (samples != 4 && a->store >= StoreResolve) a->store = StoreStore;
        a->resolveTex = 8;
        if (a->store >= StoreResolve) {
            for (U r = 0; r < s->ntex; r++) {
                if (s->tex[r].samples == 1 && s->tex[r].type == Type2D && s->tex[r].format == t->format
                    && s->tex[r].width == t->width && s->tex[r].height == t->height && !used[r]) {
                    a->resolveTex = r; used[r] = 1; break;
                }
            }
            if (a->resolveTex == 8) a->store = StoreStore;
        }
        fillClear(a, t->format);
        used[id] = 1;
    }
    if (!p->ncolor) return NO;

    if (pick(2)) {
        for (U id = 0; id < s->ntex; id++) {
            TexInfo *t = &s->tex[id];
            if (used[id] || !attachFits(t, samples, w, h, YES)) continue;
            p->hasDepth = YES; p->depth.tex = id; p->depth.level = findLevel(t, w, h);
            p->depth.slice = t->slices > 1 ? pick(mipS(t, p->depth.level)) : 0;
            p->depth.load = pick(3); p->depth.store = pick(2);
            fillClear(&p->depth, t->format);
            used[id] = 1;
            if (fmtStencil(t->format)) {
                p->hasStencil = YES; p->stencil = p->depth;
                p->stencil.load = pick(3); p->stencil.store = pick(2);
            }
            break;
        }
    }

    TexInfo *t0 = &s->tex[p->color[0].tex];
    if (t0->slices > 1 && t0->type != Type3D && pick(3) == 0) {
        BOOL layered = YES;
        for (U i = 0; i < p->ncolor; i++)
            if (s->tex[p->color[i].tex].slices < 2) layered = NO;
        if (p->hasDepth && s->tex[p->depth.tex].slices < 2) layered = NO;
        if (layered) {
            p->arrayLength = 2;
            for (U i = 0; i < p->ncolor; i++) p->color[i].slice = 0;
            if (p->hasDepth) p->depth.slice = 0;
            if (p->hasStencil) p->stencil.slice = 0;
        }
    }

    p->vpX = pick(w); p->vpY = pick(h);
    p->vpW = 1 + pick(w - p->vpX); p->vpH = 1 + pick(h - p->vpY);
    p->scX = pick(w); p->scY = pick(h);
    p->scW = 1 + pick(w - p->scX); p->scH = 1 + pick(h - p->scY);
    if (pick(3) == 0) { p->vpX = 0; p->vpY = 0; p->vpW = w; p->vpH = h; }
    if (pick(3) == 0) { p->scX = 0; p->scY = 0; p->scW = w; p->scH = h; }

    U fmt = t0->format;
    p->writeMask[0] = 1 + pick(15);
    p->blend = fmtBlend(fmt) && pick(2);
    p->depthCompare = pick(8);
    p->depthWrite = pick(2);
    p->stencilCompare = pick(8);
    p->stencilFail = pick(8); p->depthFail = pick(8); p->stencilPass = pick(8);
    p->stencilReadMask = pick(256); p->stencilWriteMask = pick(256);
    p->stencilRef = pick(256);
    p->parallel = w >= 2 && pick(5) == 0;

    if (pick(3) == 0) p->ndraw = 0;
    else p->ndraw = 1 + pick(4);
    for (U i = 0; i < p->ndraw; i++) {
        Draw *d = &p->draws[i];
        d->kind = pick(2) ? DrawQuad : DrawTri;
        d->x0 = pick(w); d->y0 = pick(h);
        d->x1 = d->x0 + 1 + pick(w - d->x0);
        d->y1 = d->y0 + 1 + pick(h - d->y0);
        d->layer = p->arrayLength > 1 ? pick(p->arrayLength) : 0;
        d->inst = i;
        d->color[0] = pick(2) ? 1.f : 0.f;
        d->color[1] = pick(2) ? 1.f : 0.f;
        d->color[2] = pick(2) ? 1.f : 0.f;
        d->color[3] = pick(2) ? 1.f : 0.f;
        if (fmtFloatColor(fmt)) {
            d->color[0] = (float)pick(2);
            d->color[1] = (float)pick(2);
            d->color[2] = (float)pick(2);
            d->color[3] = (float)pick(2);
        }
        d->icolor[0] = pick(16); d->icolor[1] = pick(16);
        d->z = (float)pick(5) * 0.25f;
        d->stencilRef = pick(256);
        if (p->parallel && i > 0) {
            /* keep later draws in a disjoint half so parallel encoders stay defined */
            d->x0 = w / 2; d->x1 = w; d->kind = DrawQuad;
        }
        if (p->parallel && i == 0) {
            d->x0 = 0; d->x1 = umax(1, w / 2); d->kind = DrawQuad;
        }
    }

    if (pick(4) == 0) {
        for (U id = 0; id < s->ntex; id++) {
            if (used[id] || fmtDepth(s->tex[id].format) || s->tex[id].samples != 1) continue;
            if (s->tex[id].type == TypeCube || !(s->tex[id].usage & 4)) continue;
            if (s->tex[id].format != s->tex[p->color[0].tex].format) continue;
            BOOL sameFmt = YES;
            for (U ci = 0; ci < p->ncolor; ci++)
                if (s->tex[p->color[ci].tex].format != s->tex[id].format) sameFmt = NO;
            if (!sameFmt) continue;
            U slv = pick(s->tex[id].mips);
            if (mipW(&s->tex[id], slv) < w || mipH(&s->tex[id], slv) < h) continue;
            p->sample = YES; p->sampleTex = id;
            p->sampleLevel = slv;
            p->sampleSlice = pick(mipS(&s->tex[id], p->sampleLevel));
            break;
        }
    }
    return YES;
}

static void genSeq(Seq *s, Seed seed) {
    memset(s, 0, sizeof *s);
    state = seed;
    genTextures(s);
    U npass = 5 + pick(26);
    s->npass = 0;
    for (U i = 0; i < npass && s->nops < 78; i++) {
        if (i && pick(3) == 0 && s->nops < 76) {
            Op *o = &s->ops[s->nops++];
            memset(o, 0, sizeof *o);
            U k = pick(7);
            if (k == 0) {
                o->kind = OpBlitTT;
                o->a = pick(s->ntex); o->d = pick(s->ntex);
                if (o->a == o->d || s->tex[o->a].format != s->tex[o->d].format
                    || s->tex[o->a].type != s->tex[o->d].type
                    || s->tex[o->a].samples != 1 || s->tex[o->d].samples != 1
                    || s->tex[o->a].format == FmtD32S8) { s->nops--; }
                else {
                    o->b = pick(s->tex[o->a].mips); o->e = pick(s->tex[o->d].mips);
                    o->c = pick(mipS(&s->tex[o->a], o->b)); o->f = pick(mipS(&s->tex[o->d], o->e));
                }
            } else if (k == 1) {
                o->kind = OpBlitTB; o->a = pick(s->ntex); o->d = pick(s->nbuf);
                o->b = pick(s->tex[o->a].mips); o->c = pick(mipS(&s->tex[o->a], o->b));
                if (s->tex[o->a].samples != 1 || s->tex[o->a].format == FmtD32S8) s->nops--;
            } else if (k == 2) {
                o->kind = OpBlitBT; o->a = pick(s->nbuf); o->b = pick(s->ntex);
                o->c = pick(s->tex[o->b].mips); o->d = pick(mipS(&s->tex[o->b], o->c));
                if (s->tex[o->b].samples != 1 || s->tex[o->b].format == FmtD32S8) s->nops--;
            } else if (k == 3) {
                o->kind = OpCompTex; o->a = pick(s->ntex);
                o->b = pick(s->tex[o->a].mips); o->c = pick(mipS(&s->tex[o->a], o->b));
                o->color[0] = pick(2); o->color[1] = pick(2); o->color[2] = pick(2); o->color[3] = pick(2);
                o->icolor[0] = pick(8); o->icolor[1] = pick(8);
                o->z = 0.5f; o->stencil = pick(256);
                if (s->tex[o->a].samples != 1 || fmtDepth(s->tex[o->a].format)
                    || !(s->tex[o->a].usage & 2)
                    || (s->tex[o->a].type != Type2D && s->tex[o->a].type != Type2DArray)) s->nops--;
            } else if (k == 4) {
                o->kind = OpCompBuf; o->a = pick(s->nbuf); o->b = pick(256);
            } else if (k == 5) {
                o->kind = OpMips; o->a = pick(s->ntex);
                if (s->tex[o->a].mips < 2 || fmtDepth(s->tex[o->a].format) || s->tex[o->a].samples != 1) s->nops--;
            } else {
                o->kind = OpNewCB;
            }
        }
        Op *o = &s->ops[s->nops];
        memset(o, 0, sizeof *o);
        o->kind = OpPass;
        if (!genPass(s, &o->pass, s->npass + 1)) continue;
        s->nops++;
        s->npass++;
    }
}

static void printSeq(const Seq *s, Seed seed) {
    printf("seed %llu: %u textures, %u buffers, %u ops, %u passes\n",
           seed, s->ntex, s->nbuf, s->nops, s->npass);
    for (U i = 0; i < s->ntex; i++) {
        const TexInfo *t = &s->tex[i];
        printf("  tex %u: type %u %ux%u slices %u mips %u samples %u %s\n",
               i, t->type, t->width, t->height, t->slices, t->mips, t->samples, fmtName[t->format]);
    }
    for (U i = 0; i < s->nops; i++) {
        const Op *o = &s->ops[i];
        if (o->kind == OpPass)
            printf("  pass %u: colors %u draws %u array %u sample %d\n",
                   o->pass.passIndex, o->pass.ncolor, o->pass.ndraw, o->pass.arrayLength, o->pass.sample);
        else printf("  op %u kind %u\n", i, o->kind);
    }
}

/* ---------- self test ---------- */

static int modelFails;

static void expect(BOOL ok, const char *msg) {
    if (!ok) { printf("model fail: %s\n", msg); modelFails++; }
}

static TexInfo info2D(U format, U w, U h) {
    TexInfo t;
    memset(&t, 0, sizeof t);
    t.format = format; t.type = Type2D; t.width = w; t.height = h;
    t.slices = 1; t.mips = 1; t.samples = 1; t.usage = 1;
    return t;
}

static Pass blankPass(U tex, U w, U h) {
    Pass p;
    memset(&p, 0, sizeof p);
    p.ncolor = 1; p.arrayLength = 1; p.passIndex = 1;
    p.color[0].tex = tex; p.color[0].level = 0; p.color[0].slice = 0;
    p.color[0].load = LoadClear; p.color[0].store = StoreStore;
    p.color[0].clear[0] = 0; p.color[0].clear[1] = 0; p.color[0].clear[2] = 0; p.color[0].clear[3] = 1;
    p.vpW = w; p.vpH = h; p.scW = w; p.scH = h;
    p.writeMask[0] = 15;
    p.depthCompare = CmpAlways;
    p.stencilCompare = CmpAlways;
    p.stencilPass = StKeep; p.stencilFail = StKeep; p.depthFail = StKeep;
    p.stencilReadMask = 255; p.stencilWriteMask = 255;
    return p;
}

static int runModelTest(void) {
    modelFails = 0;
    Tex texs[8];
    Buf bufs[4];
    memset(texs, 0, sizeof texs);
    memset(bufs, 0, sizeof bufs);

    /* clear then known */
    Seq s; memset(&s, 0, sizeof s);
    s.ntex = 1; s.tex[0] = info2D(FmtRGBA8, 8, 6);
    s.nops = 1; s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 8, 6);
    modelExec(&s, texs, bufs);
    expect((texPix(&texs[0], 0, 0, 3, 2)->known & KnownRGBA) == KnownRGBA, "clear known");
    expect(texPix(&texs[0], 0, 0, 3, 2)->c[3] == 1.f, "clear alpha");
    modelFree(&s, texs, bufs);

    /* don't care store */
    memset(&s, 0, sizeof s);
    s.ntex = 1; s.tex[0] = info2D(FmtRGBA8, 4, 4);
    s.nops = 1; s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 4, 4);
    s.ops[0].pass.color[0].store = StoreDontCare;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[0], 0, 0, 0, 0)->known == 0, "dontcare store unknown");
    modelFree(&s, texs, bufs);

    /* don't care load, partial quad */
    memset(&s, 0, sizeof s);
    s.ntex = 1; s.tex[0] = info2D(FmtRGBA8, 8, 8);
    s.nops = 1; s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 8, 8);
    s.ops[0].pass.color[0].load = LoadDontCare;
    s.ops[0].pass.ndraw = 1;
    s.ops[0].pass.draws[0].kind = DrawQuad;
    s.ops[0].pass.draws[0].x0 = 2; s.ops[0].pass.draws[0].y0 = 2;
    s.ops[0].pass.draws[0].x1 = 5; s.ops[0].pass.draws[0].y1 = 5;
    s.ops[0].pass.draws[0].color[0] = 1; s.ops[0].pass.draws[0].color[1] = 0;
    s.ops[0].pass.draws[0].color[2] = 0; s.ops[0].pass.draws[0].color[3] = 1;
    modelExec(&s, texs, bufs);
    expect((texPix(&texs[0], 0, 0, 3, 3)->known & KnownRGBA) == KnownRGBA, "quad written");
    expect(texPix(&texs[0], 0, 0, 3, 3)->c[0] == 1.f, "quad red");
    expect(texPix(&texs[0], 0, 0, 0, 0)->known == 0, "outside quad unknown");
    expect(texPix(&texs[0], 0, 0, 5, 5)->known == 0, "quad edge exclusive");
    modelFree(&s, texs, bufs);

    /* scissor */
    memset(&s, 0, sizeof s);
    s.ntex = 1; s.tex[0] = info2D(FmtRGBA8, 8, 8);
    s.nops = 1; s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 8, 8);
    s.ops[0].pass.scX = 0; s.ops[0].pass.scY = 0; s.ops[0].pass.scW = 2; s.ops[0].pass.scH = 2;
    s.ops[0].pass.ndraw = 1; s.ops[0].pass.draws[0].kind = DrawTri;
    s.ops[0].pass.draws[0].color[0] = 1; s.ops[0].pass.draws[0].color[3] = 1;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[0], 0, 0, 1, 1)->c[0] == 1.f, "scissor inside");
    expect(texPix(&texs[0], 0, 0, 3, 3)->c[0] == 0.f, "scissor outside keeps clear");
    modelFree(&s, texs, bufs);

    /* write mask */
    memset(&s, 0, sizeof s);
    s.ntex = 1; s.tex[0] = info2D(FmtRGBA8, 4, 4);
    s.nops = 1; s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 4, 4);
    s.ops[0].pass.writeMask[0] = KnownR;
    s.ops[0].pass.ndraw = 1; s.ops[0].pass.draws[0].kind = DrawTri;
    s.ops[0].pass.draws[0].color[0] = 1; s.ops[0].pass.draws[0].color[1] = 1;
    s.ops[0].pass.draws[0].color[2] = 1; s.ops[0].pass.draws[0].color[3] = 0;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[0], 0, 0, 0, 0)->c[0] == 1.f, "mask red written");
    expect(texPix(&texs[0], 0, 0, 0, 0)->c[1] == 0.f, "mask green kept");
    modelFree(&s, texs, bufs);

    /* blend one one */
    memset(&s, 0, sizeof s);
    s.ntex = 1; s.tex[0] = info2D(FmtRGBA8, 4, 4);
    s.nops = 1; s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 4, 4);
    s.ops[0].pass.color[0].clear[0] = 1;
    s.ops[0].pass.blend = 1;
    s.ops[0].pass.ndraw = 1; s.ops[0].pass.draws[0].kind = DrawTri;
    s.ops[0].pass.draws[0].color[0] = 1; s.ops[0].pass.draws[0].color[3] = 1;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[0], 0, 0, 0, 0)->c[0] == 1.f, "unorm blend saturates");
    modelFree(&s, texs, bufs);

    memset(&s, 0, sizeof s);
    s.ntex = 1; s.tex[0] = info2D(FmtR32F, 4, 4);
    s.nops = 1; s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 4, 4);
    s.ops[0].pass.color[0].clear[0] = 1;
    s.ops[0].pass.blend = 1;
    s.ops[0].pass.ndraw = 1; s.ops[0].pass.draws[0].kind = DrawTri;
    s.ops[0].pass.draws[0].color[0] = 1;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[0], 0, 0, 0, 0)->c[0] == 2.f, "float blend adds");
    modelFree(&s, texs, bufs);

    /* depth less */
    memset(&s, 0, sizeof s);
    s.ntex = 2; s.tex[0] = info2D(FmtRGBA8, 4, 4); s.tex[1] = info2D(FmtD32, 4, 4);
    s.nops = 1; s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 4, 4);
    s.ops[0].pass.hasDepth = YES;
    s.ops[0].pass.depth.tex = 1; s.ops[0].pass.depth.load = LoadClear; s.ops[0].pass.depth.store = StoreStore;
    s.ops[0].pass.depth.clearDepth = 0.5f;
    s.ops[0].pass.depthCompare = CmpLess; s.ops[0].pass.depthWrite = 1;
    s.ops[0].pass.ndraw = 2;
    s.ops[0].pass.draws[0].kind = DrawTri; s.ops[0].pass.draws[0].z = 0.75f;
    s.ops[0].pass.draws[0].color[0] = 1;
    s.ops[0].pass.draws[1].kind = DrawTri; s.ops[0].pass.draws[1].z = 0.25f;
    s.ops[0].pass.draws[1].color[1] = 1; s.ops[0].pass.draws[1].color[3] = 1;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[0], 0, 0, 1, 1)->c[0] == 0.f, "farther depth rejected");
    expect(texPix(&texs[0], 0, 0, 1, 1)->c[1] == 1.f, "nearer depth accepted");
    expect(texPix(&texs[1], 0, 0, 1, 1)->z == 0.25f, "depth written");
    modelFree(&s, texs, bufs);

    /* stencil don't care load leaves stencil unknown, depth stays */
    memset(&s, 0, sizeof s);
    s.ntex = 2; s.tex[0] = info2D(FmtRGBA8, 4, 4); s.tex[1] = info2D(FmtD32S8, 4, 4);
    s.nops = 2;
    s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 4, 4);
    s.ops[0].pass.hasDepth = YES; s.ops[0].pass.hasStencil = YES;
    s.ops[0].pass.depth.tex = 1; s.ops[0].pass.depth.load = LoadClear; s.ops[0].pass.depth.store = StoreStore;
    s.ops[0].pass.depth.clearDepth = 0.5f; s.ops[0].pass.depth.clearStencil = 3;
    s.ops[0].pass.stencil = s.ops[0].pass.depth;
    s.ops[1].kind = OpPass; s.ops[1].pass = blankPass(0, 4, 4);
    s.ops[1].pass.passIndex = 2;
    s.ops[1].pass.color[0].load = LoadLoad;
    s.ops[1].pass.hasDepth = YES; s.ops[1].pass.hasStencil = YES;
    s.ops[1].pass.depth.tex = 1; s.ops[1].pass.depth.load = LoadLoad; s.ops[1].pass.depth.store = StoreStore;
    s.ops[1].pass.stencil = s.ops[1].pass.depth;
    s.ops[1].pass.stencil.load = LoadDontCare; s.ops[1].pass.stencil.store = StoreStore;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[1], 0, 0, 0, 0)->z == 0.5f, "depth kept after stencil dontcare");
    expect((texPix(&texs[1], 0, 0, 0, 0)->known & KnownS) == 0, "stencil dontcare unknown");
    modelFree(&s, texs, bufs);

    /* stencil replace */
    memset(&s, 0, sizeof s);
    s.ntex = 2; s.tex[0] = info2D(FmtRGBA8, 4, 4); s.tex[1] = info2D(FmtD32S8, 4, 4);
    s.nops = 1; s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 4, 4);
    s.ops[0].pass.hasDepth = YES; s.ops[0].pass.hasStencil = YES;
    s.ops[0].pass.depth.tex = 1; s.ops[0].pass.depth.load = LoadClear; s.ops[0].pass.depth.store = StoreStore;
    s.ops[0].pass.depth.clearDepth = 1; s.ops[0].pass.depth.clearStencil = 0;
    s.ops[0].pass.stencil = s.ops[0].pass.depth;
    s.ops[0].pass.depthCompare = CmpAlways; s.ops[0].pass.depthWrite = 0;
    s.ops[0].pass.stencilCompare = CmpAlways;
    s.ops[0].pass.stencilPass = StReplace; s.ops[0].pass.stencilWriteMask = 255;
    s.ops[0].pass.ndraw = 1; s.ops[0].pass.draws[0].kind = DrawTri;
    s.ops[0].pass.draws[0].stencilRef = 7; s.ops[0].pass.draws[0].color[2] = 1;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[1], 0, 0, 0, 0)->s == 7, "stencil replace");
    modelFree(&s, texs, bufs);

    /* blit copy */
    memset(&s, 0, sizeof s);
    s.ntex = 2; s.tex[0] = info2D(FmtRGBA8, 4, 4); s.tex[1] = info2D(FmtRGBA8, 4, 4);
    s.nops = 2;
    s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 4, 4);
    s.ops[0].pass.color[0].clear[1] = 1;
    s.ops[1].kind = OpBlitTT; s.ops[1].a = 0; s.ops[1].d = 1;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[1], 0, 0, 2, 2)->c[1] == 1.f, "blit copy");
    modelFree(&s, texs, bufs);

    /* mips on constant */
    memset(&s, 0, sizeof s);
    s.ntex = 1; s.tex[0] = info2D(FmtRGBA8, 8, 8); s.tex[0].mips = 3;
    s.nops = 2;
    s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 8, 8);
    s.ops[0].pass.color[0].clear[2] = 1;
    s.ops[1].kind = OpMips; s.ops[1].a = 0;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[0], 2, 0, 1, 1)->c[2] == 1.f, "mips constant");
    modelFree(&s, texs, bufs);

    /* load preserves */
    memset(&s, 0, sizeof s);
    s.ntex = 1; s.tex[0] = info2D(FmtRGBA8, 4, 4);
    s.nops = 2;
    s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 4, 4);
    s.ops[0].pass.color[0].clear[0] = 1;
    s.ops[1].kind = OpPass; s.ops[1].pass = blankPass(0, 4, 4);
    s.ops[1].pass.passIndex = 2;
    s.ops[1].pass.color[0].load = LoadLoad;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[0], 0, 0, 0, 0)->c[0] == 1.f, "load preserves");
    modelFree(&s, texs, bufs);

    /* MSAA resolve */
    memset(&s, 0, sizeof s);
    s.ntex = 2;
    s.tex[0] = info2D(FmtRGBA8, 4, 4); s.tex[0].type = Type2DMS; s.tex[0].samples = 4;
    s.tex[1] = info2D(FmtRGBA8, 4, 4);
    s.nops = 1; s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 4, 4);
    s.ops[0].pass.color[0].store = StoreResolve; s.ops[0].pass.color[0].resolveTex = 1;
    s.ops[0].pass.color[0].clear[0] = 1; s.ops[0].pass.ndraw = 1;
    s.ops[0].pass.draws[0].kind = DrawTri;
    s.ops[0].pass.draws[0].color[1] = 1; s.ops[0].pass.draws[0].color[3] = 1;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[1], 0, 0, 1, 1)->c[1] == 1.f, "resolve colour");
    expect(texPix(&texs[0], 0, 0, 1, 1)->known == 0, "msaa unknown after resolve");
    modelFree(&s, texs, bufs);

    /* layered */
    memset(&s, 0, sizeof s);
    s.ntex = 1; s.tex[0] = info2D(FmtRGBA8, 4, 4); s.tex[0].type = Type2DArray; s.tex[0].slices = 3;
    s.nops = 1; s.ops[0].kind = OpPass; s.ops[0].pass = blankPass(0, 4, 4);
    s.ops[0].pass.arrayLength = 3;
    s.ops[0].pass.ndraw = 1; s.ops[0].pass.draws[0].kind = DrawTri;
    s.ops[0].pass.draws[0].layer = 2; s.ops[0].pass.draws[0].color[0] = 1;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[0], 0, 2, 0, 0)->c[0] == 1.f, "layer 2 written");
    expect(texPix(&texs[0], 0, 0, 0, 0)->c[0] == 0.f, "layer 0 stays clear");
    modelFree(&s, texs, bufs);

    /* compute write */
    memset(&s, 0, sizeof s);
    s.ntex = 1; s.tex[0] = info2D(FmtRGBA8, 4, 4);
    s.nops = 1; s.ops[0].kind = OpCompTex; s.ops[0].a = 0;
    s.ops[0].color[0] = 1; s.ops[0].color[3] = 1;
    modelExec(&s, texs, bufs);
    expect(texPix(&texs[0], 0, 0, 3, 3)->c[0] == 1.f, "compute write");
    modelFree(&s, texs, bufs);

    /* random sequences stay inside the model */
    for (U i = 0; i < 20; i++) {
        Seq rs;
        genSeq(&rs, 1000 + i);
        expect(rs.ntex >= 3 && rs.ntex <= 8, "texture count");
        expect(rs.npass >= 1, "has passes");
        Tex rt[8]; Buf rb[4];
        memset(rt, 0, sizeof rt); memset(rb, 0, sizeof rb);
        modelExec(&rs, rt, rb);
        modelFree(&rs, rt, rb);
    }

    if (modelFails) {
        printf("model failed %d\n", modelFails);
        return 1;
    }
    printf("model ok\n");
    return 0;
}

/* ---------- Metal side ---------- */

static id<MTLDevice> dev;
static id<MTLCommandQueue> queue;
static NSMutableDictionary *pipeCache;
static BOOL verbose;

static MTLPixelFormat mtlFormat(U f) {
    switch (f) {
        case FmtRGBA8: return MTLPixelFormatRGBA8Unorm;
        case FmtBGRA8sRGB: return MTLPixelFormatBGRA8Unorm_sRGB;
        case FmtRGBA16F: return MTLPixelFormatRGBA16Float;
        case FmtR32F: return MTLPixelFormatR32Float;
        case FmtRG32U: return MTLPixelFormatRG32Uint;
        case FmtRGB10A2: return MTLPixelFormatRGB10A2Unorm;
        case FmtR8: return MTLPixelFormatR8Unorm;
        case FmtRG11B10: return MTLPixelFormatRG11B10Float;
        case FmtD32: return MTLPixelFormatDepth32Float;
        default: return MTLPixelFormatDepth32Float_Stencil8;
    }
}
static MTLTextureType mtlType(U t) {
    switch (t) {
        case Type2DArray: return MTLTextureType2DArray;
        case TypeCube: return MTLTextureTypeCube;
        case Type3D: return MTLTextureType3D;
        case Type2DMS: return MTLTextureType2DMultisample;
        default: return MTLTextureType2D;
    }
}
static MTLLoadAction mtlLoad(U a) {
    return a == LoadClear ? MTLLoadActionClear : a == LoadLoad ? MTLLoadActionLoad : MTLLoadActionDontCare;
}
static MTLStoreAction mtlStore(U a) {
    if (a == StoreDontCare) return MTLStoreActionDontCare;
    if (a == StoreResolve) return MTLStoreActionMultisampleResolve;
    if (a == StoreStoreResolve) return MTLStoreActionStoreAndMultisampleResolve;
    return MTLStoreActionStore;
}
static MTLCompareFunction mtlCmp(U c) {
    switch (c) {
        case CmpNever: return MTLCompareFunctionNever;
        case CmpLess: return MTLCompareFunctionLess;
        case CmpEqual: return MTLCompareFunctionEqual;
        case CmpLessEqual: return MTLCompareFunctionLessEqual;
        case CmpGreater: return MTLCompareFunctionGreater;
        case CmpNotEqual: return MTLCompareFunctionNotEqual;
        case CmpGreaterEqual: return MTLCompareFunctionGreaterEqual;
        default: return MTLCompareFunctionAlways;
    }
}
static MTLStencilOperation mtlSten(U o) {
    switch (o) {
        case StZero: return MTLStencilOperationZero;
        case StReplace: return MTLStencilOperationReplace;
        case StIncClamp: return MTLStencilOperationIncrementClamp;
        case StDecClamp: return MTLStencilOperationDecrementClamp;
        case StInvert: return MTLStencilOperationInvert;
        case StIncWrap: return MTLStencilOperationIncrementWrap;
        case StDecWrap: return MTLStencilOperationDecrementWrap;
        default: return MTLStencilOperationKeep;
    }
}
static MTLColorWriteMask mtlMask(U m) {
    MTLColorWriteMask o = MTLColorWriteMaskNone;
    if (m & 1) o |= MTLColorWriteMaskRed;
    if (m & 2) o |= MTLColorWriteMaskGreen;
    if (m & 4) o |= MTLColorWriteMaskBlue;
    if (m & 8) o |= MTLColorWriteMaskAlpha;
    return o;
}

typedef struct {
    float color[4];
    U icolor[4];
    float z;
    U stencilRef, layer, kind;
    float x0, y0, x1, y1, w, h; U sampleSlice, sampleLevel;
} DrawGPU;

static NSString *why = @"";
static NSString *passShader(const Seq *s, const Pass *p) {
    NSMutableString *src = [NSMutableString stringWithString:
        @"#include <metal_stdlib>\nusing namespace metal;\n"
         "struct DrawGPU { float4 color; uint4 icolor; float z; uint stencilRef; uint layer; uint kind;"
         " float x0,y0,x1,y1,w,h; uint sampleSlice,sampleLevel; };\n"
         "struct VOut { float4 pos [[position]]; LAYER };\n"
         "vertex VOut vs(uint vid [[vertex_id]], constant DrawGPU &d [[buffer(0)]]) {\n"
         "  float2 ndc;\n"
         "  if (d.kind==0) { float2 t[3]={float2(-1,-1),float2(3,-1),float2(-1,3)}; ndc=t[vid]; }\n"
         "  else { float2 q[6]={float2(d.x0,d.y0),float2(d.x1,d.y0),float2(d.x0,d.y1),"
         "float2(d.x1,d.y0),float2(d.x1,d.y1),float2(d.x0,d.y1)}; float2 pix=q[vid];"
         " ndc=float2(pix.x/float(d.w)*2-1, 1-pix.y/float(d.h)*2); }\n"
         "  VOut o; o.pos=float4(ndc,d.z,1); SETLAYER return o;\n}\n"];
    [src appendString:@"struct FOut {\n"];
    for (U i = 0; i < p->ncolor; i++) {
        U f = s->tex[p->color[i].tex].format;
        [src appendFormat:@"  %s c%u [[color(%u)]];\n", fmtUint(f) ? "uint4" : "float4", i, i];
    }
    if (p->hasDepth) [src appendString:@"  float z [[depth(any)]];\n"];
    [src appendString:@"};\n"];
    [src appendString:@"fragment FOut fs(VOut in [[stage_in]], constant DrawGPU &d [[buffer(0)]]"];
    if (p->sample) {
        U ty = s->tex[p->sampleTex].type;
        U f = s->tex[p->sampleTex].format;
        const char *acc = fmtUint(f) ? "uint" : "float";
        if (ty == Type2DArray) [src appendFormat:@", texture2d_array<%s> src [[texture(0)]]", acc];
        else if (ty == Type3D) [src appendFormat:@", texture3d<%s> src [[texture(0)]]", acc];
        else [src appendFormat:@", texture2d<%s> src [[texture(0)]]", acc];
    }
    [src appendString:@") {\n  FOut o;\n"];
    if (p->sample) {
        U ty = s->tex[p->sampleTex].type;
        [src appendString:@"  uint2 sp=uint2(in.pos.xy);\n"];
        U sf = s->tex[p->sampleTex].format;
        U ch = fmtChannels(sf);
        const char *rt = fmtUint(sf) ? (ch == 1 ? "uint" : ch == 2 ? "uint2" : "uint4")
                                     : (ch == 1 ? "float" : ch == 2 ? "float2" : ch == 3 ? "float3" : "float4");
        const char *vt = fmtUint(sf) ? "uint4" : "float4", *sw = ch == 1 ? ".x" : ch == 2 ? ".xy" : ch == 3 ? ".xyz" : "";
        if (ty == Type2DArray) [src appendFormat:@"  %s r=src.read(sp, d.sampleSlice, d.sampleLevel)%s;\n", rt, sw];
        else if (ty == Type3D) [src appendFormat:@"  %s r=src.read(uint3(sp, d.sampleSlice), d.sampleLevel)%s;\n", rt, sw];
        else [src appendFormat:@"  %s r=src.read(sp, d.sampleLevel)%s;\n", rt, sw];
        [src appendFormat:@"  %s v=%s(0);\n", vt, vt];
        if (ch == 1) [src appendString:@"  v.x=r;\n"];
        else if (ch == 2) [src appendString:@"  v.xy=r;\n"];
        else if (ch == 3) [src appendString:@"  v.xyz=r;\n"];
        else [src appendString:@"  v=r;\n"];
        if (!fmtUint(sf) && ch < 4) [src appendString:@"  v.w=1;\n"];
        for (U i = 0; i < p->ncolor; i++) {
            U f = s->tex[p->color[i].tex].format;
            if (fmtUint(f)) [src appendFormat:@"  o.c%u=v;\n", i];
            else [src appendFormat:@"  o.c%u=v;\n", i];
        }
    } else {
        for (U i = 0; i < p->ncolor; i++) {
            U f = s->tex[p->color[i].tex].format;
            if (fmtUint(f)) [src appendFormat:@"  o.c%u=d.icolor;\n", i];
            else [src appendFormat:@"  o.c%u=d.color;\n", i];
        }
    }
    if (p->hasDepth) [src appendString:@"  o.z=d.z;\n"];
    [src appendString:@"  return o;\n}\n"];
    const BOOL layered = p->arrayLength > 1;
    [src replaceOccurrencesOfString:@"SETLAYER" withString:layered ? @"o.layer=d.layer;" : @"" options:0 range:NSMakeRange(0, src.length)];
    [src replaceOccurrencesOfString:@"LAYER" withString:layered ? @"uint layer [[render_target_array_index]];" : @"" options:0 range:NSMakeRange(0, src.length)];
    return src;
}

static id<MTLRenderPipelineState> passPipeline(const Seq *s, const Pass *p) {
    NSMutableString *key = [NSMutableString stringWithFormat:@"p%u-%u-%u-%u-%u-%d-%d",
                            p->ncolor, p->blend, p->writeMask[0], p->hasDepth, p->arrayLength > 1, p->sample, p->hasStencil];
    for (U i = 0; i < p->ncolor; i++)
        [key appendFormat:@"-%u-%u", s->tex[p->color[i].tex].format, s->tex[p->color[i].tex].samples];
    if (p->hasDepth) [key appendFormat:@"-d%u", s->tex[p->depth.tex].format];
    if (p->sample) [key appendFormat:@"-s%u-%u", s->tex[p->sampleTex].format, s->tex[p->sampleTex].type];
    if (pipeCache[key]) return pipeCache[key];
    NSError *err = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:passShader(s, p) options:nil error:&err];
    if (!lib) { why = err.localizedDescription; return nil; }
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [lib newFunctionWithName:@"vs"];
    d.fragmentFunction = [lib newFunctionWithName:@"fs"];
    d.rasterSampleCount = s->tex[p->color[0].tex].samples;
    if (p->arrayLength > 1) d.inputPrimitiveTopology = MTLPrimitiveTopologyClassTriangle;
    for (U i = 0; i < p->ncolor; i++) {
        U f = s->tex[p->color[i].tex].format;
        d.colorAttachments[i].pixelFormat = mtlFormat(f);
        d.colorAttachments[i].writeMask = mtlMask(p->writeMask[0]);
        if (p->blend && fmtBlend(f)) {
            d.colorAttachments[i].blendingEnabled = YES;
            d.colorAttachments[i].sourceRGBBlendFactor = MTLBlendFactorOne;
            d.colorAttachments[i].destinationRGBBlendFactor = MTLBlendFactorOne;
            d.colorAttachments[i].sourceAlphaBlendFactor = MTLBlendFactorOne;
            d.colorAttachments[i].destinationAlphaBlendFactor = MTLBlendFactorOne;
            d.colorAttachments[i].rgbBlendOperation = MTLBlendOperationAdd;
            d.colorAttachments[i].alphaBlendOperation = MTLBlendOperationAdd;
        }
    }
    if (p->hasDepth) {
        d.depthAttachmentPixelFormat = mtlFormat(s->tex[p->depth.tex].format);
        if (p->hasStencil) d.stencilAttachmentPixelFormat = mtlFormat(s->tex[p->stencil.tex].format);
    }
    id<MTLRenderPipelineState> ps = [dev newRenderPipelineStateWithDescriptor:d error:&err];
    if (ps) pipeCache[key] = ps; else why = err.localizedDescription;
    return ps;
}

static id<MTLDepthStencilState> depthState(const Pass *p) {
    MTLDepthStencilDescriptor *d = [MTLDepthStencilDescriptor new];
    d.depthCompareFunction = p->hasDepth ? mtlCmp(p->depthCompare) : MTLCompareFunctionAlways;
    d.depthWriteEnabled = p->hasDepth && p->depthWrite;
    if (p->hasStencil) {
        MTLStencilDescriptor *s = [MTLStencilDescriptor new];
        s.stencilCompareFunction = mtlCmp(p->stencilCompare);
        s.stencilFailureOperation = mtlSten(p->stencilFail);
        s.depthFailureOperation = mtlSten(p->depthFail);
        s.depthStencilPassOperation = mtlSten(p->stencilPass);
        s.readMask = p->stencilReadMask;
        s.writeMask = p->stencilWriteMask;
        d.frontFaceStencil = s;
        d.backFaceStencil = s;
    }
    return [dev newDepthStencilStateWithDescriptor:d];
}

static void fillAttach(MTLRenderPassAttachmentDescriptor *a, id<MTLTexture> tex, const Seq *s, const Attach *at, BOOL depth) {
    a.texture = tex;
    a.level = at->level;
    if (s->tex[at->tex].type == Type3D) a.depthPlane = at->slice;
    else a.slice = at->slice;
    a.loadAction = mtlLoad(at->load);
    a.storeAction = mtlStore(at->store);
    if (depth) {
        if ([a isKindOfClass:[MTLRenderPassDepthAttachmentDescriptor class]])
            ((MTLRenderPassDepthAttachmentDescriptor *)a).clearDepth = at->clearDepth;
        if ([a isKindOfClass:[MTLRenderPassStencilAttachmentDescriptor class]])
            ((MTLRenderPassStencilAttachmentDescriptor *)a).clearStencil = at->clearStencil;
    } else {
        MTLRenderPassColorAttachmentDescriptor *c = (MTLRenderPassColorAttachmentDescriptor *)a;
        c.clearColor = MTLClearColorMake(at->clear[0], at->clear[1], at->clear[2], at->clear[3]);
    }
}

static BOOL encodeDraws(id<MTLRenderCommandEncoder> e, const Seq *s, const Pass *p, id<MTLTexture> sampleTex, U first, U last) {
    id<MTLRenderPipelineState> ps = passPipeline(s, p);
    if (!ps) return NO;
    [e setRenderPipelineState:ps];
    id<MTLDepthStencilState> ds = depthState(p);
    if (!ds) return NO;
    [e setDepthStencilState:ds];
    if (p->hasStencil) [e setStencilReferenceValue:p->stencilRef];
    MTLViewport vp = { (double)p->vpX, (double)p->vpY, (double)p->vpW, (double)p->vpH, 0.0, 1.0 };
    [e setViewport:vp];
    [e setScissorRect:(MTLScissorRect){ p->scX, p->scY, p->scW, p->scH }];
    if (p->sample) [e setFragmentTexture:sampleTex atIndex:0];
    for (U i = first; i < last; i++) {
        const Draw *d = &p->draws[i];
        DrawGPU g;
        memset(&g, 0, sizeof g);
        memcpy(g.color, d->color, sizeof g.color);
        g.icolor[0] = d->icolor[0]; g.icolor[1] = d->icolor[1];
        g.z = d->z; g.stencilRef = d->stencilRef; g.layer = d->layer;
        g.kind = d->kind == DrawTri ? 0 : 1;
        // the viewport maps -1..1, not the target
        g.x0 = (float)d->x0 - p->vpX; g.y0 = (float)d->y0 - p->vpY; g.x1 = (float)d->x1 - p->vpX; g.y1 = (float)d->y1 - p->vpY;
        g.w = p->vpW; g.h = p->vpH; g.sampleSlice = p->sampleSlice; g.sampleLevel = p->sampleLevel;
        [e setVertexBytes:&g length:sizeof g atIndex:0];
        [e setFragmentBytes:&g length:sizeof g atIndex:0];
        if (p->hasStencil) [e setStencilReferenceValue:d->stencilRef];
        [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:d->kind == DrawTri ? 3 : 6];
    }
    return YES;
}

static id<MTLTexture> makeTex(const TexInfo *t) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor new];
    d.textureType = mtlType(t->type);
    d.pixelFormat = mtlFormat(t->format);
    d.width = t->width; d.height = t->height;
    d.mipmapLevelCount = t->mips;
    d.sampleCount = t->samples;
    d.storageMode = MTLStorageModePrivate;
    MTLTextureUsage u = MTLTextureUsageRenderTarget;
    if (t->usage & 4) u |= MTLTextureUsageShaderRead;
    if (t->usage & 2) u |= MTLTextureUsageShaderWrite;
    if (t->usage & 8) u |= MTLTextureUsagePixelFormatView;
    d.usage = u;
    if (t->type == Type3D) d.depth = t->slices;
    else if (t->type == Type2DArray) d.arrayLength = t->slices;
    return [dev newTextureWithDescriptor:d];
}

static id<MTLComputePipelineState> computePipe(U format, U type) {
    NSString *key = [NSString stringWithFormat:@"c%u-%u", format, type];
    if (pipeCache[key]) return pipeCache[key];
    BOOL iu = fmtUint(format);
    NSString *tex = type == Type2DArray ? @"texture2d_array" : @"texture2d";
    NSString *val = iu ? @"uint4" : @"float4";
    NSString *acc = iu ? @"uint" : @"float";
    NSString *src = [NSString stringWithFormat:
        @"#include <metal_stdlib>\nusing namespace metal;\n"
         "kernel void cw(%@<%@,access::write> t [[texture(0)]], constant %@ &c [[buffer(0)]], constant uint &slice [[buffer(1)]],"
         " uint2 p [[thread_position_in_grid]]) {\n"
         "  if (p.x>=t.get_width()||p.y>=t.get_height()) return;\n"
         "  %@ v = c;\n"
         "  %@\n}\n",
         tex, acc, val, val,
         type == Type2DArray ? @"t.write(v,p,slice);" : @"t.write(v,p);"];
    NSError *err = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:src options:nil error:&err];
    if (!lib) return nil;
    id<MTLComputePipelineState> ps = [dev newComputePipelineStateWithFunction:[lib newFunctionWithName:@"cw"] error:&err];
    if (ps) pipeCache[key] = ps;
    return ps;
}

static BOOL finishCB(id<MTLCommandBuffer> cb) {
    [cb commit];
    [cb waitUntilCompleted];
    return cb.status == MTLCommandBufferStatusCompleted && cb.error == nil;
}

static U alignedRow(U format, U width) {
    return rowBytes(format, width);
}

static BOOL readSlice(id<MTLTexture> tex, const TexInfo *info, U level, U slice, uint8_t *dst, U dstRow) {
    U w = mipW(info, level), h = mipH(info, level);
    U rb = alignedRow(info->format, w);
    U bytes = rb * h;
    if (bytes > (16u << 20)) return NO;
    id<MTLBuffer> buf = [dev newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    if (!buf) return NO;
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
    BOOL volume = info->type == Type3D;
    MTLOrigin origin = MTLOriginMake(0, 0, volume ? slice : 0);
    MTLSize size = MTLSizeMake(w, h, 1);
    U srcSlice = volume ? 0 : slice;
    if (info->format == FmtD32S8) {
        id<MTLBuffer> db = [dev newBufferWithLength:alignedRow(FmtD32, w) * h options:MTLResourceStorageModeShared];
        id<MTLBuffer> sb = [dev newBufferWithLength:alignedRow(FmtR8, w) * h options:MTLResourceStorageModeShared];
        U dr = alignedRow(FmtD32, w), sr = alignedRow(FmtR8, w);
        [blit copyFromTexture:tex sourceSlice:srcSlice sourceLevel:level sourceOrigin:origin sourceSize:size
                     toBuffer:db destinationOffset:0 destinationBytesPerRow:dr destinationBytesPerImage:dr * h options:MTLBlitOptionDepthFromDepthStencil];
        [blit copyFromTexture:tex sourceSlice:srcSlice sourceLevel:level sourceOrigin:origin sourceSize:size
                     toBuffer:sb destinationOffset:0 destinationBytesPerRow:sr destinationBytesPerImage:sr * h options:MTLBlitOptionStencilFromDepthStencil];
        [blit endEncoding];
        if (!finishCB(cb)) return NO;
        for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
            memcpy(dst + y * dstRow + x * 8, (uint8_t *)db.contents + y * dr + x * 4, 4);
            dst[y * dstRow + x * 8 + 4] = ((uint8_t *)sb.contents)[y * sr + x];
        }
        return YES;
    }
    [blit copyFromTexture:tex sourceSlice:srcSlice sourceLevel:level sourceOrigin:origin sourceSize:size
                 toBuffer:buf destinationOffset:0 destinationBytesPerRow:rb destinationBytesPerImage:rb * h];
    [blit endEncoding];
    if (!finishCB(cb)) return NO;
    for (U y = 0; y < h; y++)
        memcpy(dst + y * dstRow, (uint8_t *)buf.contents + y * rb, w * fmtBytes[info->format]);
    return YES;
}

static id<MTLTexture> resolveMSAA(id<MTLTexture> src, const TexInfo *info) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:mtlFormat(info->format)
                                                                               width:info->width height:info->height mipmapped:NO];
    d.storageMode = MTLStorageModePrivate;
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    id<MTLTexture> dst = [dev newTextureWithDescriptor:d];
    if (!dst) return nil;
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    if (fmtDepth(info->format)) {
        p.depthAttachment.texture = src;
        p.depthAttachment.loadAction = MTLLoadActionLoad;
        p.depthAttachment.storeAction = MTLStoreActionMultisampleResolve;
        p.depthAttachment.resolveTexture = dst;
        if (fmtStencil(info->format)) {
            p.stencilAttachment.texture = src;
            p.stencilAttachment.loadAction = MTLLoadActionLoad;
            p.stencilAttachment.storeAction = MTLStoreActionMultisampleResolve;
            p.stencilAttachment.resolveTexture = dst;
        }
    } else {
        p.colorAttachments[0].texture = src;
        p.colorAttachments[0].loadAction = MTLLoadActionLoad;
        p.colorAttachments[0].storeAction = MTLStoreActionMultisampleResolve;
        p.colorAttachments[0].resolveTexture = dst;
    }
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    if (!e) return nil;
    [e endEncoding];
    if (!finishCB(cb)) return nil;
    return dst;
}

static U skipped;
// a sequence that this device cannot run is counted and named, never dropped in silence
#define SKIP do { static BOOL said; if (!said) { said = YES; printf("not run: line %d %s\n", __LINE__, why.UTF8String); } skipped++; modelFree(seq, mt, mb); return 0; } while (0)
static int runMetalSeq(Seed seed, Seq *seq, U *checks, U *wrong) {
    Tex mt[8]; Buf mb[4];
    memset(mt, 0, sizeof mt); memset(mb, 0, sizeof mb);
    for (U i = 0; i < seq->ntex; i++) texAlloc(&mt[i], seq->tex[i]);
    for (U i = 0; i < seq->nbuf; i++) bufAlloc(&mb[i], seq->bufLen[i]);

    if (seq->tex[0].samples == 4 && ![dev supportsTextureSampleCount:4]) {
        SKIP;
    }
    id<MTLTexture> tex[8] = {nil};
    id<MTLTexture> view[8] = {nil};
    id<MTLBuffer> buf[4] = {nil};
    for (U i = 0; i < seq->ntex; i++) {
        tex[i] = makeTex(&seq->tex[i]);
        if (!tex[i]) SKIP;
        if (seq->tex[i].usage & 8)
            view[i] = [tex[i] newTextureViewWithPixelFormat:mtlFormat(seq->tex[i].format)];
    }
    for (U i = 0; i < seq->nbuf; i++) {
        buf[i] = [dev newBufferWithLength:seq->bufLen[i] options:MTLResourceStorageModeShared];
        if (!buf[i]) SKIP;
    }

    id<MTLCommandBuffer> cb = [queue commandBuffer];
    if (!cb) SKIP;

    for (U i = 0; i < seq->nops; i++) {
        Op *o = &seq->ops[i];
        if (verbose) printf("seed %llu: op %u kind %u\n", seed, i, o->kind);
        if (o->kind == OpNewCB) {
            if (!finishCB(cb)) { modelFree(seq, mt, mb); return -1; }
            cb = [queue commandBuffer];
            continue;
        }
        if (o->kind == OpPass) {
            Pass p = o->pass;
            modelPass(mt, &p);
            MTLRenderPassDescriptor *rp = [MTLRenderPassDescriptor renderPassDescriptor];
            rp.renderTargetArrayLength = umax(1, p.arrayLength);
            for (U c = 0; c < p.ncolor; c++) {
                id<MTLTexture> t = (seq->tex[p.color[c].tex].usage & 8) && view[p.color[c].tex] ? view[p.color[c].tex] : tex[p.color[c].tex];
                fillAttach(rp.colorAttachments[c], t, seq, &p.color[c], NO);
                if (p.color[c].store >= StoreResolve && p.color[c].resolveTex < 8)
                    rp.colorAttachments[c].resolveTexture = tex[p.color[c].resolveTex];
            }
            if (p.hasDepth) {
                fillAttach(rp.depthAttachment, tex[p.depth.tex], seq, &p.depth, YES);
                rp.depthAttachment.clearDepth = p.depth.clearDepth;
            }
            if (p.hasStencil) {
                fillAttach(rp.stencilAttachment, tex[p.stencil.tex], seq, &p.stencil, YES);
                rp.stencilAttachment.clearStencil = p.stencil.clearStencil;
            }
            BOOL ok = YES;
            if (p.parallel && p.ndraw > 1) {
                id<MTLParallelRenderCommandEncoder> par = [cb parallelRenderCommandEncoderWithDescriptor:rp];
                if (!par) ok = NO;
                else {
                    U mid = p.ndraw / 2;
                    id<MTLRenderCommandEncoder> e0 = [par renderCommandEncoder];
                    id<MTLRenderCommandEncoder> e1 = [par renderCommandEncoder];
                    ok = e0 && e1 && encodeDraws(e0, seq, &p, tex[p.sampleTex], 0, mid) && encodeDraws(e1, seq, &p, tex[p.sampleTex], mid, p.ndraw);
                    [e0 endEncoding]; [e1 endEncoding]; [par endEncoding];
                }
            } else {
                id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:rp];
                if (!e) ok = NO;
                else {
                    if (p.ndraw) ok = encodeDraws(e, seq, &p, tex[p.sampleTex], 0, p.ndraw);
                    [e endEncoding];
                }
            }
            if (!ok) SKIP;
            continue;
        }
        if (o->kind == OpBlitTT) {
            if (!sliceKnown(&mt[o->a], o->b, o->c)) continue;
            modelBlitTT(&mt[o->a], o->b, o->c, &mt[o->d], o->e, o->f);
            id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            U w = umin(mipW(&seq->tex[o->a], o->b), mipW(&seq->tex[o->d], o->e));
            U h = umin(mipH(&seq->tex[o->a], o->b), mipH(&seq->tex[o->d], o->e));
            BOOL v0 = seq->tex[o->a].type == Type3D, v1 = seq->tex[o->d].type == Type3D;
            [e copyFromTexture:tex[o->a] sourceSlice:v0 ? 0 : o->c sourceLevel:o->b
                  sourceOrigin:MTLOriginMake(0, 0, v0 ? o->c : 0) sourceSize:MTLSizeMake(w, h, 1)
                     toTexture:tex[o->d] destinationSlice:v1 ? 0 : o->f destinationLevel:o->e
             destinationOrigin:MTLOriginMake(0, 0, v1 ? o->f : 0)];
            [e endEncoding];
            continue;
        }
        if (o->kind == OpBlitTB) {
            if (!sliceKnown(&mt[o->a], o->b, o->c)) continue;
            modelBlitTB(&mt[o->a], o->b, o->c, &mb[o->d]);
            U w = mipW(&seq->tex[o->a], o->b), h = mipH(&seq->tex[o->a], o->b);
            U rb = rowBytes(seq->tex[o->a].format, w);
            BOOL vol = seq->tex[o->a].type == Type3D;
            id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            [e copyFromTexture:tex[o->a] sourceSlice:vol ? 0 : o->c sourceLevel:o->b
                  sourceOrigin:MTLOriginMake(0, 0, vol ? o->c : 0) sourceSize:MTLSizeMake(w, h, 1)
                      toBuffer:buf[o->d] destinationOffset:0 destinationBytesPerRow:rb destinationBytesPerImage:rb * h];
            [e endEncoding];
            continue;
        }
        if (o->kind == OpBlitBT) {
            U w = mipW(&seq->tex[o->b], o->c), h = mipH(&seq->tex[o->b], o->c);
            if (!bufRegionKnown(&mb[o->a], seq->tex[o->b].format, w, h)) continue;
            modelBlitBT(&mb[o->a], &mt[o->b], o->c, o->d);
            U rb = rowBytes(seq->tex[o->b].format, w);
            BOOL vol = seq->tex[o->b].type == Type3D;
            id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            [e copyFromBuffer:buf[o->a] sourceOffset:0 sourceBytesPerRow:rb sourceBytesPerImage:rb * h
                   sourceSize:MTLSizeMake(w, h, 1) toTexture:tex[o->b]
             destinationSlice:vol ? 0 : o->d destinationLevel:o->c destinationOrigin:MTLOriginMake(0, 0, vol ? o->d : 0)];
            [e endEncoding];
            continue;
        }
        if (o->kind == OpCompTex) {
            modelCompTex(&mt[o->a], o->b, o->c, o->color, o->icolor, o->z, o->stencil);
            id<MTLTexture> tw = [tex[o->a] newTextureViewWithPixelFormat:mtlFormat(seq->tex[o->a].format)
                                                            textureType:mtlType(seq->tex[o->a].type)
                                                                 levels:NSMakeRange(o->b, 1)
                                                                 slices:NSMakeRange(seq->tex[o->a].type == Type2DArray ? o->c : 0, seq->tex[o->a].type == Type2DArray ? 1 : seq->tex[o->a].slices)];
            if (!tw) SKIP;
            id<MTLComputePipelineState> ps = computePipe(seq->tex[o->a].format, seq->tex[o->a].type == Type2DArray ? Type2DArray : Type2D);
            if (!ps) SKIP;
            id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
            [e setComputePipelineState:ps];
            [e setTexture:tw atIndex:0];
            if (fmtUint(seq->tex[o->a].format)) {
                U c[4] = { o->icolor[0], o->icolor[1], 0, 1 };
                [e setBytes:c length:sizeof c atIndex:0];
            } else [e setBytes:o->color length:16 atIndex:0];
            U sl = 0;
            [e setBytes:&sl length:4 atIndex:1];
            U w = mipW(&seq->tex[o->a], o->b), h = mipH(&seq->tex[o->a], o->b);
            [e dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
            [e endEncoding];
            continue;
        }
        if (o->kind == OpCompBuf) {
            modelCompBuf(&mb[o->a], (uint8_t)o->b);
            id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            [e fillBuffer:buf[o->a] range:NSMakeRange(0, seq->bufLen[o->a]) value:(uint8_t)o->b];
            [e endEncoding];
            continue;
        }
        if (o->kind == OpMips) {
            Pix c;
            if (!levelConstant(&mt[o->a], 0, &c)) continue;
            modelMips(&mt[o->a]);
            id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            [e generateMipmapsForTexture:tex[o->a]];
            [e endEncoding];
        }
    }
    if (!finishCB(cb)) { modelFree(seq, mt, mb); return -1; }

    U printed = 0;
    for (U ti = 0; ti < seq->ntex; ti++) {
        TexInfo info = seq->tex[ti];
        id<MTLTexture> src = tex[ti];
        TexInfo readInfo = info;
        if (info.samples == 4) {
            src = resolveMSAA(tex[ti], &info);
            if (!src) SKIP;
            readInfo.samples = 1; readInfo.type = Type2D; readInfo.mips = 1; readInfo.slices = 1;
        }
        for (U lv = 0; lv < info.mips; lv++) {
            U slices = mipS(&info, lv);
            for (U sl = 0; sl < slices; sl++) {
                U w = mipW(&info, lv), h = mipH(&info, lv);
                U bpp = fmtBytes[info.format];
                U row = w * bpp;
                uint8_t *got = malloc(row * h);
                if (!got || !readSlice(src, &readInfo, info.samples == 4 ? 0 : lv, info.samples == 4 ? 0 : sl, got, row)) {
                    free(got); SKIP;
                }
                for (U y = 0; y < h; y++) for (U x = 0; x < w; x++) {
                    Pix *want = texPix(&mt[ti], lv, sl, x, y);
                    if (!pixKnown(want, info.format)) continue;
                    (*checks)++;
                    Pix g;
                    unpackPix(got + y * row + x * bpp, info.format, &g);
                    if (pixEqual(&g, want, info.format)) continue;
                    (*wrong)++;
                    if (printed < 3) {
                        char gs[96], ws[96];
                        pixText(gs, sizeof gs, &g, info.format);
                        pixText(ws, sizeof ws, want, info.format);
                        printf("seed %llu: texture %u level %u slice %u pixel (%u,%u) got %s want %s last written by pass %u\n",
                               seed, ti, lv, sl, x, y, gs, ws, mt[ti].lastPass);
                        printed++;
                    }
                }
                free(got);
            }
        }
    }
    modelFree(seq, mt, mb);
    return 1;
}

static Seed number(const char *s) {
    char *end;
    errno = 0;
    Seed n = strtoull(s, &end, 10);
    if (errno || *s < '0' || *s > '9' || *end) { fprintf(stderr, "invalid number\n"); exit(2); }
    return n;
}

int main(int argc, char **argv) { @autoreleasepool {
    setbuf(stdout, NULL);   // an abort must not take the lines before it along
    if (argc >= 2 && strcmp(argv[1], "model") == 0) return runModelTest();
    Seed first = argc >= 3 ? number(argv[1]) : 1, count = argc >= 3 ? number(argv[2]) : 40;   // run.sh gives no arguments
    verbose = argc >= 4 && strcmp(argv[3], "v") == 0;
    dev = MTLCreateSystemDefaultDevice();
    queue = [dev newCommandQueue];
    if (!dev || !queue) { fprintf(stderr, "no Metal device\n"); return 2; }
    pipeCache = [NSMutableDictionary dictionary];
    for (U f = 0; f < FmtCount; f++) {
        const MTLPixelFormat m = mtlFormat(f);
        if (m >= MTLPixelFormatDepth16Unorm && m <= MTLPixelFormatX24_Stencil8) continue;   // Metal stops the program for these
        U a = (U)[dev minimumLinearTextureAlignmentForPixelFormat:m];
        if (a > rowAlign) rowAlign = a;
    }
    if (rowAlign < 256) rowAlign = 256;
    U checks = 0, wrong = 0;
    for (Seed i = 0; i < count; i++) {
        Seq seq;
        genSeq(&seq, first + i);
        if (verbose) printSeq(&seq, first + i);
        int r = runMetalSeq(first + i, &seq, &checks, &wrong);
        if (r < 0) { fprintf(stderr, "command buffer failed\n"); return 1; }
    }
    printf("TOTAL %llu seeds, %u checks, %u wrong%s\n", count, checks, wrong, skipped ? [NSString stringWithFormat:@", %u seeds not run", skipped].UTF8String : "");
    return wrong || !checks;
} }
