#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <errno.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef unsigned U;
typedef unsigned long long Seed;
typedef union { float f[4]; U u[4]; } Value;
typedef struct { uint8_t b[16]; BOOL known, encoded; } Pixel;

enum { R8, A8, R8U, RG8, R16F, R32U, R32F, RG32U, RGBA, SRGBA, BGRA, SBGRA,
       RGB10, RG11, RGBA16F, RGBA32F, Formats };
#define FORMAT(name, size) { #name, MTLPixelFormat##name, size }
static const struct { const char *name; MTLPixelFormat metal; U bytes; } fmt[Formats] = {
    FORMAT(R8Unorm,1), FORMAT(A8Unorm,1), FORMAT(R8Uint,1), FORMAT(RG8Unorm,2),
    FORMAT(R16Float,2), FORMAT(R32Uint,4), FORMAT(R32Float,4), FORMAT(RG32Uint,8),
    FORMAT(RGBA8Unorm,4), FORMAT(RGBA8Unorm_sRGB,4), FORMAT(BGRA8Unorm,4),
    FORMAT(BGRA8Unorm_sRGB,4), FORMAT(RGB10A2Unorm,4), FORMAT(RG11B10Float,4),
    FORMAT(RGBA16Float,8), FORMAT(RGBA32Float,16)
};
static BOOL integer(U f) { return f == R8U || f == R32U || f == RG32U; }
static BOOL srgb(U f) { return f == SRGBA || f == SBGRA; }
static U channel(U f, U i) {
    return (f == BGRA || f == SBGRA) && i < 3 ? 2-i : i;
}
static float encode(float x) {
    return x <= 0.0031308f ? 12.92f*x : 1.055f*powf(x, 1/2.4f)-0.055f;
}
static float decode(float x) {
    return x <= 0.04045f ? x/12.92f : powf((x+0.055f)/1.055f, 2.4f);
}
static U unorm(float x, U max) { return (U)lrintf(fminf(1, fmaxf(0,x))*max); }
static uint16_t halfBits(float x) {
    __fp16 h = x;
    uint16_t bits;
    memcpy(&bits, &h, 2);
    return bits;
}
static float halfValue(uint16_t bits) {
    __fp16 h;
    memcpy(&h, &bits, 2);
    return h;
}

static Pixel pack(U f, Value v) {
    Pixel p = {.known=YES, .encoded=srgb(f)};
    U bits;
    switch (f) {
        case A8: p.b[0] = unorm(v.f[3],255); break;
        case R8U: p.b[0] = v.u[0]; break;
        case R32U: case RG32U: case R32F: case RGBA32F:
            memcpy(p.b, &v, fmt[f].bytes); break;
        case R16F: case RGBA16F:
            for (U i=0; i<fmt[f].bytes/2; i++) {
                uint16_t h = halfBits(v.f[i]);
                memcpy(p.b+2*i, &h, 2);
            }
            break;
        case RGB10:
            bits = unorm(v.f[0],1023) | unorm(v.f[1],1023)<<10 |
                   unorm(v.f[2],1023)<<20 | unorm(v.f[3],3)<<30;
            memcpy(p.b, &bits, 4);
            break;
        case RG11:
            // Inputs are exact nonnegative binary fractions with at most five mantissa bits.
            bits = (halfBits(v.f[0])>>4) | (halfBits(v.f[1])>>4)<<11 |
                   (U)(halfBits(v.f[2])>>5)<<22;
            memcpy(p.b, &bits, 4);
            break;
        default:
            for (U i=0; i<fmt[f].bytes; i++) {
                float x = v.f[channel(f,i)];
                p.b[i] = unorm(srgb(f) && i<3 ? encode(x) : x,255);
            }
    }
    return p;
}

static Value unpack(U f, const uint8_t *b) {
    Value v = {0};
    if (integer(f)) v.u[3] = 1;
    else v.f[3] = 1;
    U bits;
    switch (f) {
        case A8: v.f[3] = b[0]/255.f; break;
        case R8U: v.u[0] = b[0]; break;
        case R32U: case RG32U: case R32F: case RGBA32F:
            memcpy(&v,b,fmt[f].bytes); break;
        case R16F: case RGBA16F:
            for (U i=0; i<fmt[f].bytes/2; i++) {
                uint16_t h;
                memcpy(&h,b+2*i,2);
                v.f[i] = halfValue(h);
            }
            break;
        case RGB10:
            memcpy(&bits,b,4);
            for (U i=0; i<3; i++) v.f[i] = ((bits>>(10*i))&1023)/1023.f;
            v.f[3] = (bits>>30)/3.f;
            break;
        case RG11:
            memcpy(&bits,b,4);
            v.f[0] = halfValue((bits&2047)<<4);
            v.f[1] = halfValue(((bits>>11)&2047)<<4);
            v.f[2] = halfValue((bits>>22)<<5);
            break;
        default:
            for (U i=0; i<fmt[f].bytes; i++) {
                float x = b[i]/255.f;
                v.f[channel(f,i)] = srgb(f) && i<3 ? decode(x) : x;
            }
    }
    return v;
}

static BOOL sameBytes(Pixel p, const uint8_t *got, U f) {
    for (U i=0; i<fmt[f].bytes; i++)
        if (abs(p.b[i]-got[i]) > (p.encoded && i<3)) return NO;
    return YES;
}

static Seed state;
static U random32(void) {
    Seed x = (state += 0x9e3779b97f4a7c15ULL);
    x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9ULL;
    x = (x ^ (x >> 27)) * 0x94d049bb133111ebULL;
    return (U)((x ^ (x >> 31)) >> 32);
}
static U pick(U n) { return n ? random32() % n : 0; }
static U umax(U a, U b) { return a > b ? a : b; }
enum { D2, Array, Cube, D3, Types };
enum { Read, Sample, Write, Update, Clear, Quad, Upload, Download, Copy, Fill, Kinds };
enum { MaxTex=6, MaxOps=40, Levels=4, Slices=6 };
typedef struct {
    U f, type, w, h, depth, levels;
    BOOL heap, reinterpret;
    MTLTextureUsage usage;
    Pixel *plane[Levels][Slices];
} Tex;
typedef struct {
    U t, f, type, base, levels, first, slices, level, slice;
    U outerLevel, outerSlice, swizzle;
    BOOL nested;
} View;
typedef struct {
    U kind;
    View v, dst;
    Value color;
    uint8_t fill;
    BOOL indirect, split;
} Op;
typedef struct { U count, n; Tex tex[MaxTex]; Op op[MaxOps]; } Seq;

static U depth(const Tex *t, U l) { return t->type==D3 ? umax(1,t->depth>>l) : t->depth; }
static U level(View v) { return v.base+v.level; }
static U slice(View v) { return v.first+v.slice; }
static U width(const Tex *t, U l) { return umax(1,t->w>>l); }
static U height(const Tex *t, U l) { return umax(1,t->h>>l); }
static U area(const Tex *t, U l) { return width(t,l)*height(t,l); }
static Pixel *plane(Seq *s, View v) { return s->tex[v.t].plane[level(v)][slice(v)]; }
static void allocModel(Seq *s) {
    for (U i=0; i<s->count; i++) {
        Tex *t = &s->tex[i];
        for (U l=0; l<t->levels; l++) for (U z=0; z<depth(t,l); z++) {
            t->plane[l][z] = calloc(area(t,l), sizeof(Pixel));
            if (!t->plane[l][z]) { perror("calloc"); exit(2); }
        }
    }
}
static void freeModel(Seq *s) {
    for (U i=0; i<s->count; i++) for (U l=0; l<s->tex[i].levels; l++)
        for (U z=0; z<depth(&s->tex[i],l); z++) free(s->tex[i].plane[l][z]);
}

static U alternate(U f) {
    switch (f) {
        case R8: return R8U;
        case R8U: return R8;
        case RGBA: return SRGBA;
        case SRGBA: return RGBA;
        case BGRA: return SBGRA;
        case SBGRA: return BGRA;
        default: return f;
    }
}
static BOOL writable(U f) {
    return f==R8 || f==R8U || f==RG8 || f==R16F || f==R32U || f==R32F ||
           f==RG32U || f==RGBA || f==RGBA16F || f==RGBA32F ||
           f==A8 || f==SRGBA || f==BGRA || f==SBGRA || f==RGB10 || f==RG11;  // "All" in Apple's feature set tables
}
static BOOL readWrite(U f, U tier) {
    return (tier>=1 && (f==R32U || f==R32F)) ||
           (tier>=2 && (f==RGBA || f==RGBA16F || f==RGBA32F));
}
static BOOL renderable(U f) { return !integer(f) && f!=A8; }
static BOOL observes(U k) { return k==Read || k==Sample || k==Download; }
static BOOL needsData(U k) { return observes(k) || k==Update || k==Copy; }

static View makeView(const Tex *t, U i, U l, U z, U kind) {
    View v = {.t=i, .type=t->type, .f=t->f, .nested=pick(2)};
    if (t->reinterpret && kind!=Copy && pick(2)) v.f = alternate(t->f);
    v.base = kind==Update ? l : pick(l+1);
    v.level = l-v.base;
    v.levels = kind==Update ? 1 : v.level+1+pick(t->levels-l);
    v.slices = 1;
    v.slice = z;
    if (t->type==Cube || t->type==Array) {
        v.type = kind==Update || pick(2) ? D2 : Array;
        v.first = v.type==D2 ? z : pick(z+1);
        v.slice = z-v.first;
        v.slices = v.type==D2 ? 1 : v.slice+1+pick(t->depth-z);
    }
    if (v.nested) {
        v.outerLevel = pick(v.base+1);
        if (t->type==Array) v.outerSlice = pick(v.first+1);
    }
    if ((kind==Read || kind==Sample || kind==Download) && pick(3)==0)
        v.swizzle = 1+pick(2);
    return v;
}

static Value pattern(U f, U key) {
    static const float exact[] = {0,0.25f,0.75f,1};
    Value v;
    for (U c=0; c<4; c++) {
        if (integer(f)) v.u[c] = f==R8U ? key&255 : key;
        else v.f[c] = exact[key&3];
        key = (key>>2) ^ (key*1664525u + 1013904223u);
    }
    return v;
}

static void genSeq(Seq *s, Seed seed, U tier, BOOL tier2Args) {
    state = seed;
    *s = (Seq){.count=2+pick(5), .n=10+pick(31)};
    BOOL twins = pick(2);
    for (U i=0; i<s->count; i++) {
        Tex *t = &s->tex[i];
        t->f = pick(Formats);
        t->type = pick(Types);
        t->w = 8+pick(41);
        t->h = t->type==Cube ? t->w : 8+pick(41);
        t->depth = t->type==Cube ? 6 : t->type==D2 ? 1 : 2+pick(5);
        t->levels = 1+pick(Levels);
        t->reinterpret = alternate(t->f)!=t->f && (t->f!=RGBA || pick(2));
        if (i==1 && twins) *t = s->tex[0];
        t->heap = i==0 || (i>1 && pick(2));
        t->usage = MTLTextureUsageShaderRead;
    }
    // Each operation covers one entire plane. Revisit initialized planes across aliases.
    BOOL known[MaxTex]={0};
    U lastL[MaxTex]={0}, lastZ[MaxTex]={0};
    for (U j=0; j<s->n; j++) {
        Op *o = &s->op[j];
        U k = pick(Kinds), i = pick(s->count);
        if (k==Copy && twins) i = pick(2);
        else if (k==Copy) k = Download;
        Tex *t = &s->tex[i];
        if (k==Sample && integer(t->f)) k = Read;
        if (k==Clear || k==Quad) {
            if (!renderable(t->f) || t->type==D3 || t->f==R8) k = Upload;
        }
        if ((k==Write || k==Update) && !writable(t->f)) k = Upload;
        if (k==Update && (!readWrite(t->f,tier) || t->type==D3)) k = Write;
        if (needsData(k) && !known[i]) k = Upload;
        U l = lastL[i], z = lastZ[i];
        if (!needsData(k) && (!known[i] || pick(2))) {
            l = pick(t->levels);
            z = pick(depth(t,l));
        }
        View v = makeView(t,i,l,z,k);
        if (k==Sample && integer(v.f)) k = Read;
        if (k==Write || k==Update) t->usage |= MTLTextureUsageShaderWrite;
        if (k==Clear || k==Quad) t->usage |= MTLTextureUsageRenderTarget;
        if (v.f!=t->f || v.swizzle) t->usage |= MTLTextureUsagePixelFormatView;
        o->kind = k;
        o->v = v;
        o->indirect = k<=Update && (k<=Sample || tier2Args) && pick(2);
        o->split = j && pick(9)==0;
        U key = random32();
        if (k==Upload) o->color.u[0] = key;
        else o->color = pattern(v.f,key);
        if (k==Fill && (integer(v.f) || v.f==R8 || v.f==A8 || v.f==RG8 ||
                        v.f==RGBA || v.f==BGRA || srgb(v.f) || v.f==RGB10))
            o->fill = pick(256);
        if (k==Copy) {
            i ^= 1;
            z = pick(depth(&s->tex[i],l));
            o->dst = makeView(&s->tex[i],i,l,z,Copy);
            // Keep both ends the same texture type.
            if (o->dst.type!=v.type) {
                o->dst = v;
                o->dst.t = i;
                z = slice(v);
            }
        }
        known[i] = YES;
        lastL[i] = l;
        lastZ[i] = z;
    }
}

// 0..3 are components, 4 and 5 are zero and one.
static const U swiz[][4] = {{0,1,2,3},{2,1,0,3},{3,0,5,4}};
static Value shaderRead(Pixel p, View v) {
    Value src = unpack(v.f,p.b), result;
    for (U c=0; c<4; c++) {
        U a = swiz[v.swizzle][c];
        if (a<4) result.u[c] = src.u[a];
        else if (integer(v.f)) result.u[c] = a-4;
        else result.f[c] = a-4;
    }
    return result;
}
static BOOL sameRead(Pixel p, View v, Value got) {
    Value want = shaderRead(p,v);
    if (integer(v.f)) return !memcmp(&got,&want,sizeof got);
    BOOL exact = v.f==R16F || v.f==R32F || v.f==RG11 || v.f==RGBA16F || v.f==RGBA32F;
    for (U c=0; c<4; c++) {
        float a = got.f[c], b = want.f[c];
        if (!isfinite(a)) return NO;
        if (swiz[v.swizzle][c]<3 && (srgb(v.f) || p.encoded)) {
            if (srgb(v.f)) { a = encode(a); b = encode(b); }
            if (fabsf(a-b)*255 > 1.001f) return NO;
        } else if (exact ? a!=b : fabsf(a-b)>1e-6f) return NO;
    }
    return YES;
}
static Pixel uploadPixel(const Op *o, U x, U y) {
    return pack(o->v.f,pattern(o->v.f,o->color.u[0]+x+97*y));
}
static void modelOp(Seq *s, const Op *o) {
    View v = o->v;
    Tex *t = &s->tex[v.t];
    U w = width(t,level(v)), n = area(t,level(v));
    Pixel *p = plane(s,v);
    if (observes(o->kind)) return;
    if (o->kind==Copy) { memcpy(plane(s,o->dst),p,n*sizeof *p); return; }
    for (U j=0; j<n; j++) {
        U x = j%w, y = j/w;
        Value a = o->color;
        switch (o->kind) {
            case Upload: p[j] = uploadPixel(o,x,y); continue;
            case Fill:
                p[j] = (Pixel){.known=YES};
                memset(p[j].b,o->fill,fmt[v.f].bytes);
                continue;
            case Update:
                if (!p[j].known) continue;
                a = unpack(v.f,p[j].b);
                if (integer(v.f)) a.u[0] ^= 0x5a39c671u;
                else for (U c=0; c<4; c++) a.f[c] = 1-a.f[c];
                break;
            case Write:
                if ((x+y)&1) for (U c=0; c<4; c++) a.u[c] = o->color.u[3-c];
                break;
            case Quad: case Clear: break;
            default: abort();
        }
        p[j] = pack(v.f,a);
    }
}

static U fails;
static void expect(BOOL ok, const char *msg) {
    if (!ok) { printf("model fail: %s\n",msg); fails++; }
}
static void testFormats(void) {
    Value v = {.f={0.25f,0.5f,1,0.75f}};
    Pixel p = pack(A8,v);
    expect(p.b[0]==191, "A8 takes alpha");
    Value a = unpack(A8,p.b);
    expect(!a.f[0] && !a.f[1] && !a.f[2] && a.f[3]==191/255.f, "A8 read");
    p = pack(SBGRA,v);
    expect(!memcmp(p.b,(uint8_t[]){255,188,137,191},4), "sRGB BGRA bytes");
    expect(fabsf(unpack(SBGRA,p.b).f[1]-0.5028865f)<1e-6f, "sRGB decode");
    expect(sameBytes(p,(uint8_t[]){254,189,136,191},BGRA) &&
           !sameBytes(p,(uint8_t[]){253,188,137,191},BGRA) &&
           !sameBytes(p,(uint8_t[]){255,188,137,190},BGRA), "sRGB tolerance excludes alpha");
    for (U i=0; i<256; i++) expect(unorm(encode(decode(i/255.f)),255)==i, "sRGB roundtrip");
    p = pack(RGB10,v);
    U bits;
    memcpy(&bits,p.b,4);
    expect(bits==(256u | 512u<<10 | 1023u<<20 | 2u<<30), "10:10:10:2 fields");
    p = pack(RG11,v);
    memcpy(&bits,p.b,4);
    expect(bits==(13u<<6 | 14u<<17 | 15u<<27), "11:11:10 fields");
    for (U f=0; f<Formats; f++) {
        Value input = integer(f) ? (Value){.u={243,0xfedcba98,0,1}} : v;
        p = pack(f,input);
        Value out = unpack(f,p.b);
        expect(!memcmp(pack(f,out).b,p.b,fmt[f].bytes),fmt[f].name);
        if (integer(f)) expect(out.u[0]==243 && out.u[3]==1, "uint defaults");
    }
}

static void testViews(void) {
    Pixel red = pack(R8U,(Value){.u={128}});
    expect(sameRead(red,(View){.f=R8},(Value){.f={128/255.f,0,0,1}}),"R8Uint as R8Unorm");
    Pixel half = pack(R16F,(Value){.f={0.25f}});
    expect(!sameRead(half,(View){.f=R16F},(Value){.f={0.2500001f,0,0,1}}),"exact float read");
    Seq s = {.count=1, .tex={{.type=Array,.f=RGBA,.w=16,.h=8,.levels=3,.depth=4}}};
    allocModel(&s);
    View v = {.type=Array,.f=SRGBA,.base=1,.levels=2,.level=1,.first=1,.slices=3,.slice=2,
              .nested=YES,.outerLevel=1,.outerSlice=1};
    Op o = {.kind=Quad,.v=v,.color.f={0.25f,0.75f,1,0}};
    modelOp(&s,&o);
    Pixel *p = s.tex[0].plane[2][3];
    expect(p[7].known && !s.tex[0].plane[1][3][0].known && !s.tex[0].plane[2][2][0].known,
           "nested mip and slice alias");
    expect(!memcmp(p[0].b,(uint8_t[]){137,225,255,0},4),"sRGB attachment bytes");
    v.f = RGBA;
    v.swizzle = 2;
    expect(sameRead(p[0],v,(Value){.f={0,137/255.f,1,0}}),"linear swizzle and constants");
    expect(!sameRead(p[0],v,(Value){.f={0,139/255.f,1,0}}),"linear view rejects two steps");
    expect(!memcmp(p[0].b,(uint8_t[]){137,225,255,0},4),"swizzle preserves bytes");
    o.kind = Update;
    o.v.f = RGBA;
    modelOp(&s,&o);
    expect(!memcmp(p[0].b,(uint8_t[]){118,30,0,255},4),"read_write complement");
    freeModel(&s);
}

static BOOL validView(const Tex *t, View v) {
    if (v.base+v.levels>t->levels || v.level>=v.levels || v.outerLevel>v.base ||
        v.outerSlice>v.first || slice(v)>=depth(t,level(v))) return NO;
    if (v.f!=t->f && (v.f!=alternate(t->f) || fmt[t->f].bytes!=fmt[v.f].bytes ||
                      !(t->usage & MTLTextureUsagePixelFormatView))) return NO;
    if (t->type==D3) return v.type==D3 && v.first==0 && v.slices==1;
    return v.first+v.slices<=t->depth && v.slice<v.slices &&
           ((v.type==D2 && v.slices==1) || (v.type==Array && t->type!=D2));
}
static void testSequences(void) {
    U seen=0, formats=0, types=0, rw=0, bindings=0;
    U uploadReds=0;
    BOOL nested=NO, changed=NO, split=NO, cubeArray=NO;
    for (U seed=0; seed<256; seed++) {
        Seq s;
        U tier = seed%3;
        genSeq(&s,seed,tier,tier==2);
        expect(s.n>=10 && s.n<=40 && s.count>=2 && s.count<=6, "sequence limits");
        allocModel(&s);
        for (U j=0; j<s.n; j++) {
            Op *o = &s.op[j];
            View v = o->v;
            Tex *t = &s.tex[v.t];
            U k = o->kind, n = area(t,level(v));
            seen |= 1u<<k;
            formats |= 1u<<t->f;
            types |= 1u<<t->type;
            nested |= v.nested && (v.outerLevel || v.outerSlice);
            changed |= v.f!=t->f;
            cubeArray |= t->type==Cube && v.type==Array;
            split |= o->split;
            expect(validView(t,v), "view bounds and compatibility");
            expect(!v.swizzle || observes(k), "swizzle restricted to reads");
            expect(k!=Sample || !integer(v.f), "sample type");
            if (k<=Update) bindings |= 1u<<(2*k+o->indirect);
            if (k==Write || k==Update) {
                expect(writable(v.f) && (t->usage&MTLTextureUsageShaderWrite)!=0, "shader write format");
                expect(!o->indirect || tier==2,"writable arguments require tier 2");
            }
            if (k==Update) {
                rw |= 1u<<v.f;
                expect(readWrite(v.f,tier) && v.type==D2 && v.levels==1,"read_write limits");
            }
            if (k==Clear || k==Quad)
                expect(renderable(v.f) && (t->usage&MTLTextureUsageRenderTarget)!=0,"attachment format");
            if (k==Copy) {
                View d = o->dst;
                Tex *dst = &s.tex[d.t];
                expect(d.t!=v.t && validView(dst,d) && d.f==v.f && d.type==v.type &&
                       width(dst,level(d))==width(t,level(v)) && area(dst,level(d))==n,"copy endpoints");
            }
            Pixel *p = plane(&s,v);
            if (needsData(k)) for (U a=0; a<n; a++) {
                expect(p[a].known,"initialized source");
                if (k==Read || k==Sample) expect(sameRead(p[a],v,shaderRead(p[a],v)),"finite shader value");
            }
            modelOp(&s,o);
            if (k==Upload && v.f==RGBA) uploadReds |= 1u<<(p[0].b[0]>>6);
            Pixel *dst = plane(&s,k==Copy ? o->dst : v);
            for (U a=0; a<n; a++) expect(dst[a].known && (k!=Copy ||
                !memcmp(dst[a].b,p[a].b,fmt[v.f].bytes)), "complete plane");
        }
        freeModel(&s);
    }
    expect(formats==(1u<<Formats)-1 && types==(1u<<Types)-1,"all parent layouts");
    expect(uploadReds==15,"varied RGBA upload origins");
    expect(seen==(1u<<Kinds)-1 && bindings==255,"all operations and kernel bindings");
    expect(nested && changed && split && cubeArray,"view and command buffer variety");
    expect(rw==((1u<<R32U)|(1u<<R32F)|(1u<<RGBA)|(1u<<RGBA16F)|(1u<<RGBA32F)),"read_write formats");
}

static NSString *kernelSource(const Op *o) {
    View v = o->v;
    BOOL array = v.type==Array, volume = v.type==D3;
    NSString *scalar = integer(v.f) ? @"uint" : @"float";
    NSString *type = volume ? @"texture3d" : array ? @"texture2d_array" : @"texture2d";
    const char *access[] = {"read","sample","write","read_write"};
    NSString *texture = [NSString stringWithFormat:@"%@<%@, access::%s>",type,scalar,access[o->kind]];
    NSMutableString *s = [NSMutableString stringWithString:@"#include <metal_stdlib>\nusing namespace metal;\n"];
    if (o->indirect) [s appendFormat:@"struct Args { %@ t [[id(0)]]; };\n",texture];
    [s appendString:@"kernel void run(uint2 p [[thread_position_in_grid]], "];
    if (o->indirect) [s appendString:@"constant Args &args [[buffer(0)]], "];
    else [s appendFormat:@"%@ t [[texture(0)]], ",texture];
    if (o->kind==Write) [s appendFormat:@"constant %@4 &color [[buffer(2)]], ",scalar];
    if (o->kind<=Sample) [s appendFormat:@"device %@4 *output [[buffer(3)]], ",scalar];
    [s appendString:@"constant uint4 &m [[buffer(1)]]) {\n"
                     " if (p.x>=m.x || p.y>=m.y) return;\n"];
    NSString *t = o->indirect ? @"args.t" : @"t";
    NSString *coord = volume ? @"uint3(p,m.z),m.w" : array ? @"p,m.z,m.w" : @"p,m.w";
    switch (o->kind) {
        case Read:
            [s appendFormat:@" output[p.y*m.x+p.x]=%@.read(%@);\n",t,coord];
            break;
        case Sample:
            [s appendString:@" constexpr sampler sm(coord::normalized, address::clamp_to_edge, "
                             "filter::nearest, mip_filter::nearest);\n"
                             " float2 uv=(float2(p)+0.5f)/float2(m.xy);\n"];
            if (volume) [s appendFormat:@" float z=(float(m.z)+0.5f)/float(%@.get_depth(m.w));\n",t];
            [s appendFormat:@" output[p.y*m.x+p.x]=%@.sample(sm,%@,level(float(m.w)));\n",
                t,volume ? @"float3(uv,z)" : array ? @"uv,m.z" : @"uv"];
            break;
        case Write:
            [s appendFormat:@" %@.write(((p.x+p.y)&1u) ? color.wzyx : color,%@);\n",t,coord];
            break;
        case Update:
            [s appendFormat:@" %@4 a=%@.read(p);\n",scalar,t];
            [s appendString:integer(v.f) ? @" a.x ^= 0x5a39c671u;\n" : @" a=1.0f-a;\n"];
            [s appendFormat:@" %@.write(a,p);\n",t];
            break;
        default: abort();
    }
    [s appendString:@"}\n"];
    return s;
}

static NSString *const quadSource =
    @"#include <metal_stdlib>\nusing namespace metal;\n"
     "struct Vertex { float4 pos [[position]]; };\n"
     "vertex Vertex corner(uint i [[vertex_id]]) {\n"
     " float2 xy=float2(i&1u,i>>1u)*2.0f-1.0f;\n"
     " return Vertex{float4(xy,0.0f,1.0f)};\n"
     "}\n"
     "fragment float4 paint(constant float4 &color [[buffer(0)]]) { return color; }\n";

static void testSources(void) {
    for (U k=Read; k<=Update; k++) for (int indirect=0; indirect<2; indirect++) {
        Op o = {.kind=k,.v={.f=k==Sample ? RGBA : R32U,.type=k==Update ? D2 : Array},
                .indirect=indirect};
        NSString *s = kernelSource(&o);
        expect([s containsString:@"[[texture(0)]]"]==!indirect &&
               [s containsString:@"args.t."]==indirect, "kernel texture binding");
        expect([s containsString:@"output["]==(k<=Sample) &&
               [s containsString:@".write("]==(k>=Write), "kernel direction");
        if (k==Sample) expect([s containsString:@"uv,m.z,level(float(m.w))"],"array explicit LOD");
    }
    Op o = {.kind=Sample,.v.type=D3};
    expect([kernelSource(&o) containsString:@"get_depth(m.w)"],"volume mip depth");
    expect([quadSource containsString:@"*2.0f-1.0f"],"quad NDC");
}

static int runModelTest(void) {
    testFormats();
    testViews();
    testSequences();
    testSources();
    if (fails) { printf("model failed %u\n",fails); return 1; }
    puts("model ok");
    return 0;
}

// Metal execution
static id<MTLDevice> dev;
static id<MTLCommandQueue> queue;
static NSMutableDictionary *pipelines, *arguments;
static Seed currentSeed, checks, wrong;
static U currentOp;
static BOOL verbose;
static NSUInteger budget;
static const MTLTextureType types[] = {MTLTextureType2D, MTLTextureType2DArray,
                                      MTLTextureTypeCube, MTLTextureType3D};
static const char *typeName[] = {"2D","2DArray","Cube","3D"};
static const char *kindName[] = {"read","sample","write","read_write","clear","quad",
                                 "upload","download","copy","fill","final"};

static void require(BOOL ok, const char *what, NSError *error) {
    if (ok) return;
    fprintf(stderr,"seed %llu op %u: %s failed%s%s\n",currentSeed,currentOp,what,
            error ? ": " : "", error ? error.description.UTF8String : "");
    exit(2);
}
static void charge(NSUInteger bytes) {
    require(bytes<budget,"sequence memory limit",nil);
    budget -= bytes;
}
static id<MTLBuffer> buffer(NSUInteger length) {
    require(length && length<16*1024*1024,"buffer length",nil);
    id<MTLBuffer> b = [dev newBufferWithLength:length options:MTLResourceStorageModeShared];
    require(b!=nil,"newBuffer",nil);
    charge(MAX(b.allocatedSize,length));
    return b;
}
static void finish(id<MTLCommandBuffer> cb) {
    [cb commit];
    [cb waitUntilCompleted];
    require(cb.status==MTLCommandBufferStatusCompleted,"command buffer",cb.error);
}

static void makeParents(Seq *s, id<MTLTexture> __strong *parents) {
    MTLTextureDescriptor *desc[MaxTex];
    NSUInteger size = 0;
    for (U i=0; i<s->count; i++) {
        Tex *t = &s->tex[i];
        MTLTextureDescriptor *d = [MTLTextureDescriptor new];
        d.textureType = types[t->type];
        d.pixelFormat = fmt[t->f].metal;
        d.width = t->w;
        d.height = t->h;
        d.depth = t->type==D3 ? t->depth : 1;
        d.arrayLength = t->type==Array ? t->depth : 1;
        d.mipmapLevelCount = t->levels;
        d.storageMode = MTLStorageModePrivate;
        d.hazardTrackingMode = MTLHazardTrackingModeTracked;
        d.usage = t->usage;
        desc[i] = d;
        if (t->heap) {
            MTLSizeAndAlign a = [dev heapTextureSizeAndAlignWithDescriptor:d];
            require(a.size && a.align && a.size<budget && a.align<budget,"heap texture size",nil);
            size += a.size+a.align-1;
        }
        if (verbose) printf("texture %u %s %s %ux%ux%u mips %u heap %d usage %lu\n",
            i,typeName[t->type],fmt[t->f].name,t->w,t->h,t->depth,t->levels,t->heap,(unsigned long)t->usage);
    }
    MTLHeapDescriptor *hd = [MTLHeapDescriptor new];
    hd.storageMode = MTLStorageModePrivate;
    hd.hazardTrackingMode = MTLHazardTrackingModeTracked;
    hd.size = (size+4095)&~(NSUInteger)4095;
    require(hd.size<budget,"heap limit",nil);
    id<MTLHeap> heap = [dev newHeapWithDescriptor:hd];
    require(heap!=nil,"heap",nil);
    charge(heap.size);
    for (U i=0; i<s->count; i++) {
        parents[i] = s->tex[i].heap ? [heap newTextureWithDescriptor:desc[i]]
                                   : [dev newTextureWithDescriptor:desc[i]];
        require(parents[i]!=nil,"parent texture",nil);
        if (!s->tex[i].heap) charge(parents[i].allocatedSize);
    }
}

static id<MTLTexture> textureView(id<MTLTexture> t, View v) {
    if (v.nested) {
        MTLTextureType outer = t.textureType==MTLTextureTypeCube ? MTLTextureType2DArray : t.textureType;
        U count = t.textureType==MTLTextureTypeCube ? 6 : (U)t.arrayLength;
        t = [t newTextureViewWithPixelFormat:t.pixelFormat textureType:outer
                                      levels:NSMakeRange(v.outerLevel,t.mipmapLevelCount-v.outerLevel)
                                      slices:NSMakeRange(v.outerSlice,count-v.outerSlice)];
        require(t!=nil,"outer view",nil);
    }
    NSRange levels = NSMakeRange(v.base-v.outerLevel,v.levels);
    NSRange slices = NSMakeRange(v.first-v.outerSlice,v.slices);
    if (v.swizzle) {
        const MTLTextureSwizzle channels[] = {MTLTextureSwizzleRed,MTLTextureSwizzleGreen,
            MTLTextureSwizzleBlue,MTLTextureSwizzleAlpha,MTLTextureSwizzleZero,MTLTextureSwizzleOne};
        const U *a = swiz[v.swizzle];
        MTLTextureSwizzleChannels c = MTLTextureSwizzleChannelsMake(channels[a[0]],channels[a[1]],
                                                                    channels[a[2]],channels[a[3]]);
        t = [t newTextureViewWithPixelFormat:fmt[v.f].metal textureType:types[v.type]
                                      levels:levels slices:slices swizzle:c];
    } else {
        t = [t newTextureViewWithPixelFormat:fmt[v.f].metal textureType:types[v.type]
                                      levels:levels slices:slices];
    }
    require(t!=nil,"texture view",nil);
    return t;
}

static id<MTLLibrary> library(NSString *source) {
    NSError *err = nil;
    id<MTLLibrary> lib = [dev newLibraryWithSource:source options:nil error:&err];
    if (!lib) fprintf(stderr,"%s\n",source.UTF8String);
    require(lib!=nil,"MSL compilation",err);
    return lib;
}
static void compute(id<MTLCommandBuffer> cb, const Op *o, id<MTLTexture> t,
                    id<MTLBuffer> out, U w, U h) {
    NSString *key = kernelSource(o);
    id<MTLComputePipelineState> ps = pipelines[key];
    if (!ps) {
        NSError *err = nil;
        id<MTLFunction> fn = [library(key) newFunctionWithName:@"run"];
        require(fn!=nil,"kernel function",nil);
        ps = [dev newComputePipelineStateWithFunction:fn error:&err];
        require(ps!=nil,"compute pipeline",err);
        pipelines[key] = ps;
        if (o->indirect) arguments[key] = [fn newArgumentEncoderWithBufferIndex:0];
    }
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    require(e!=nil,"compute encoder",nil);
    [e setComputePipelineState:ps];
    if (o->indirect) {
        id<MTLArgumentEncoder> a = arguments[key];
        require(a!=nil,"argument encoder",nil);
        id<MTLBuffer> args = buffer(a.encodedLength);
        [a setArgumentBuffer:args offset:0];
        [a setTexture:t atIndex:0];
        [e setBuffer:args offset:0 atIndex:0];
        MTLResourceUsage usage = o->kind==Write ? MTLResourceUsageWrite : MTLResourceUsageRead;
        if (o->kind==Update) usage |= MTLResourceUsageWrite;
        [e useResource:t usage:usage];
    } else [e setTexture:t atIndex:0];
    U m[] = {w,h,o->v.slice,o->v.level};
    [e setBytes:m length:sizeof m atIndex:1];
    if (o->kind==Write) [e setBytes:&o->color length:sizeof(Value) atIndex:2];
    if (out) [e setBuffer:out offset:0 atIndex:3];
    [e dispatchThreadgroups:MTLSizeMake((w+7)/8,(h+7)/8,1) threadsPerThreadgroup:MTLSizeMake(8,8,1)];
    [e endEncoding];
}

static id<MTLRenderPipelineState> quadPipeline(U f) {
    id<MTLRenderPipelineState> ps = pipelines[@(f)];
    if (ps) return ps;
    id<MTLLibrary> lib = library(quadSource);
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    d.vertexFunction = [lib newFunctionWithName:@"corner"];
    d.fragmentFunction = [lib newFunctionWithName:@"paint"];
    d.colorAttachments[0].pixelFormat = fmt[f].metal;
    NSError *err = nil;
    ps = [dev newRenderPipelineStateWithDescriptor:d error:&err];
    require(ps!=nil,"quad pipeline",err);
    pipelines[@(f)] = ps;
    return ps;
}
static void render(id<MTLCommandBuffer> cb, const Op *o, id<MTLTexture> t, U w, U h) {
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    MTLRenderPassColorAttachmentDescriptor *a = pass.colorAttachments[0];
    a.texture = t;
    a.level = o->v.level;
    a.slice = o->v.slice;
    a.loadAction = o->kind==Clear ? MTLLoadActionClear : MTLLoadActionDontCare;
    a.storeAction = MTLStoreActionStore;
    const float *c = o->color.f;
    a.clearColor = MTLClearColorMake(c[0],c[1],c[2],c[3]);
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:pass];
    require(e!=nil,"render encoder",nil);
    if (o->kind==Quad) {
        [e setRenderPipelineState:quadPipeline(o->v.f)];
        [e setViewport:(MTLViewport){0,0,w,h,0,1}];
        [e setFragmentBytes:c length:sizeof(Value) atIndex:0];
        [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
    }
    [e endEncoding];
}
static U rowBytes(U w, U f) { return (w*fmt[f].bytes+255)&~255u; }
static U blitSlice(View v) { return v.type==D3 ? 0 : v.slice; }
static MTLOrigin origin(View v) { return MTLOriginMake(0,0,v.type==D3 ? v.slice : 0); }
static void blit(id<MTLCommandBuffer> cb, const Op *o, id<MTLTexture> t,
                 id<MTLTexture> dst, id<MTLBuffer> out, U w, U h) {
    View v = o->v;
    U row = rowBytes(w,v.f);
    MTLSize size = MTLSizeMake(w,h,1);
    id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    require(e!=nil,"blit encoder",nil);
    if (o->kind==Copy) {
        View d = o->dst;
        [e copyFromTexture:t sourceSlice:blitSlice(v) sourceLevel:v.level sourceOrigin:origin(v)
                sourceSize:size toTexture:dst destinationSlice:blitSlice(d) destinationLevel:d.level
         destinationOrigin:origin(d)];
    } else if (out) {
        [e copyFromTexture:t sourceSlice:blitSlice(v) sourceLevel:v.level sourceOrigin:origin(v)
                sourceSize:size toBuffer:out destinationOffset:0 destinationBytesPerRow:row
            destinationBytesPerImage:row*h];
    } else {
        id<MTLBuffer> b = buffer(row*h);
        if (o->kind==Fill) [e fillBuffer:b range:NSMakeRange(0,row*h) value:o->fill];
        else {
            U bytes = fmt[v.f].bytes;
            for (U y=0; y<h; y++) for (U x=0; x<w; x++)
                memcpy((uint8_t *)b.contents+y*row+x*bytes,uploadPixel(o,x,y).b,bytes);
        }
        [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:row sourceBytesPerImage:row*h
               sourceSize:size toTexture:t destinationSlice:blitSlice(v) destinationLevel:v.level
        destinationOrigin:origin(v)];
    }
    [e endEncoding];
}

static void printBytes(const uint8_t *p, U n) {
    for (U j=0; j<n; j++) printf("%02x",p[j]);
}
static void printValue(Value a, U f) {
    if (integer(f)) printf("(%u,%u,%u,%u)",a.u[0],a.u[1],a.u[2],a.u[3]);
    else printf("(%.9g,%.9g,%.9g,%.9g)",a.f[0],a.f[1],a.f[2],a.f[3]);
}
static BOOL watching;
static U watch[5];
static void watchTexel(const Seq *s) {
    U i=watch[0], l=watch[1], z=watch[2], x=watch[3], y=watch[4];
    printf("seed %llu before op %u WATCH %u %u %u %u %u ",currentSeed,currentOp,i,l,z,x,y);
    if (i>=s->count) { puts("out of range"); return; }
    const Tex *t = &s->tex[i];
    if (l>=t->levels || z>=depth(t,l) || x>=width(t,l) || y>=height(t,l)) {
        puts("out of range");
        return;
    }
    Pixel p = t->plane[l][z][y*width(t,l)+x];
    if (!p.known) { puts("unknown"); return; }
    printBytes(p.b,fmt[t->f].bytes);
    printf(" ");
    printValue(unpack(t->f,p.b),t->f);
    puts("");
}
static void printView(View v) {
    printf(" t%u %s %s levels[%u+%u] slices[%u+%u] local(%u,%u) swizzle %u",
           v.t,typeName[v.type],fmt[v.f].name,v.base,v.levels,v.first,v.slices,v.level,v.slice,v.swizzle);
    if (v.nested) printf(" outer(%u,%u)",v.outerLevel,v.outerSlice);
}

typedef struct {
    View v;
    U j, kind, w, h;
    NSData *want;
    id<MTLBuffer> got;
} Result;

static void compare(const Result *r) {
    View v = r->v;
    BOOL shader = r->kind<=Sample;
    const Pixel *p = r->want.bytes;
    const uint8_t *b = r->got.contents;
    U bytes = fmt[v.f].bytes, row = rowBytes(r->w,v.f);
    for (U y=0; y<r->h; y++) for (U x=0; x<r->w; x++) {
        U j = y*r->w+x;
        if (!p[j].known) continue;
        checks++;
        const uint8_t *raw = b + (shader ? j*sizeof(Value) : y*row+x*bytes);
        Value value;
        if (shader) {
            memcpy(&value,raw,sizeof value);
            if (sameRead(p[j],v,value)) continue;
        } else if (sameBytes(p[j],raw,v.f)) continue;
        wrong++;
        printf("seed %llu op %u %s texture %u level %u slice %u pixel (%u,%u) %s got ",
               currentSeed,r->j,kindName[r->kind],v.t,level(v),slice(v),x,y,fmt[v.f].name);
        if (shader) printValue(value,v.f);
        else printBytes(raw,bytes);
        printf(" want ");
        if (shader) printValue(shaderRead(p[j],v),v.f);
        else printBytes(p[j].b,bytes);
        puts("");
    }
}

static void runMetalSeq(Seq *s) {
    id<MTLTexture> tex[MaxTex];
    Result results[MaxOps+MaxTex*Levels*Slices] = {0};
    U n = 0;
    currentOp = 0;
    budget = 64*1024*1024;
    allocModel(s);
    for (U i=0; i<s->count; i++) for (U l=0; l<s->tex[i].levels; l++)
        charge(area(&s->tex[i],l)*depth(&s->tex[i],l)*sizeof(Pixel));
    makeParents(s,tex);
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    for (U j=0; j<s->n; j++) {
        const Op *o = &s->op[j];
        View v = o->v;
        if (o->split) { finish(cb); cb = [queue commandBuffer]; }
        currentOp = j;
        if (watching) watchTexel(s);
        if (verbose) {
            printf("seed %llu op %u %s%s%s",currentSeed,j,o->split ? "newCB " : "",
                   kindName[o->kind],o->indirect ? " argument" : "");
            printView(v);
            if (o->kind==Copy) { printf(" ->"); printView(o->dst); }
            puts("");
        }
        const Tex *parent = &s->tex[v.t];
        U w = width(parent,level(v)), h = height(parent,level(v));
        id<MTLTexture> t = textureView(tex[v.t],v);
        id<MTLBuffer> out = nil;
        if (observes(o->kind)) {
            out = buffer((o->kind<=Sample ? w*sizeof(Value) : rowBytes(w,v.f))*h);
            charge(w*h*sizeof(Pixel));
            NSData *snapshot = [NSData dataWithBytes:plane(s,v) length:w*h*sizeof(Pixel)];
            results[n++] = (Result){v,j,o->kind,w,h,snapshot,out};
        }
        if (o->kind<=Update) compute(cb,o,t,out,w,h);
        else if (o->kind<=Quad) render(cb,o,t,w,h);
        else {
            id<MTLTexture> dst = o->kind==Copy ? textureView(tex[o->dst.t],o->dst) : nil;
            blit(cb,o,t,dst,out,w,h);
        }
        modelOp(s,o);
    }
    // Compare through the original parents as well, independently of view readback.
    for (U i=0; i<s->count; i++) {
        Tex *t = &s->tex[i];
        for (U l=0; l<t->levels; l++) for (U z=0; z<depth(t,l); z++) {
            Pixel *p = t->plane[l][z];
            if (!p[0].known) continue; // All generated writes cover whole planes.
            U w = width(t,l), h = height(t,l);
            View v = {.t=i,.f=t->f,.type=t->type,.level=l,.slice=z};
            Op o = {.kind=Download,.v=v};
            id<MTLBuffer> out = buffer(rowBytes(w,t->f)*h);
            blit(cb,&o,tex[i],nil,out,w,h);
            NSData *expected = [NSData dataWithBytesNoCopy:p length:w*h*sizeof(Pixel) freeWhenDone:NO];
            results[n++] = (Result){v,s->n-1,Kinds,w,h,expected,out};
        }
    }
    finish(cb);
    for (U j=0; j<n; j++) compare(&results[j]);
    freeModel(s);
}

static Seed number(const char *s) {
    char *end;
    errno = 0;
    Seed n = strtoull(s,&end,10);
    if (errno || *s<'0' || *s>'9' || *end) { fprintf(stderr,"invalid number: %s\n",s); exit(2); }
    return n;
}
static void parseWatch(const char *s) {
    if (!s) return;
    for (U j=0; j<5; j++) {
        s += strspn(s," \t");
        char *end;
        errno = 0;
        Seed x = strtoull(s,&end,10);
        if (errno || *s<'0' || *s>'9' || x>UINT_MAX) { fprintf(stderr,"invalid WATCH\n"); exit(2); }
        watch[j] = (U)x;
        s = end;
    }
    if (s[strspn(s," \t")]) { fprintf(stderr,"invalid WATCH\n"); exit(2); }
    watching = YES;
}

int main(int argc, char **argv) { @autoreleasepool {
    if (argc==2 && !strcmp(argv[1],"model")) return runModelTest();
    if (argc>4 || (argc==4 && strcmp(argv[3],"v"))) {
        fprintf(stderr,"usage: viewgen model | viewgen [first seed] [count] [v]\n");
        return 2;
    }
    Seed first = argc>1 ? number(argv[1]) : 1;
    Seed count = argc>2 ? number(argv[2]) : 40;
    if (count && first>ULLONG_MAX-(count-1)) { fprintf(stderr,"seed range overflow\n"); return 2; }
    verbose = argc==4;
    Seed stop = getenv("STOP") ? number(getenv("STOP")) : MaxOps;
    parseWatch(getenv("WATCH"));
    dev = MTLCreateSystemDefaultDevice();
    queue = [dev newCommandQueue];
    require(dev && queue,"Metal device or queue",nil);
    require([dev supportsFamily:MTLGPUFamilyMac2],"Mac2 support",nil);
    pipelines = [NSMutableDictionary dictionary];
    arguments = [NSMutableDictionary dictionary];
    U tier = dev.readWriteTextureSupport==MTLReadWriteTextureTier2 ? 2 :
             dev.readWriteTextureSupport==MTLReadWriteTextureTier1 ? 1 : 0;
    BOOL tier2Args = dev.argumentBuffersSupport==MTLArgumentBuffersTier2;
    for (Seed i=0; i<count; i++) @autoreleasepool {
        currentSeed = first+i;
        Seq s;
        genSeq(&s,currentSeed,tier,tier2Args);
        if (stop<s.n) s.n = (U)stop+1;
        runMetalSeq(&s);
    }
    printf("TOTAL %llu seeds, %llu checks, %llu wrong\n",count,checks,wrong);
    return wrong ? 1 : 0;
} }
