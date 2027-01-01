// run: 1 120
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <err.h>
#include <assert.h>

enum { MaxSamples = 4096, MaxBytes = 4*1024*1024, MaxSamplers = 4 };
enum { Edge, MirrorEdge, Repeat, Mirror, Zero, Border };
enum { None, Nearest, Linear };
enum { Average, Minimum, Maximum };
enum { Direct, Argument, Constant };
enum { Sample, Gradient, Compare, Base, Gather, GatherCompare };
enum { UN, SN, SRGB, Half, Float, RGB10, Depth, Unsigned, Signed };
typedef struct { MTLPixelFormat id; const char *name; int bytes, channels, type; } Format;
#define F(name,b,c,t) {MTLPixelFormat##name,#name,b,c,t}
static const Format formats[]={
    F(RGBA8Unorm,4,4,UN), F(RGBA8Snorm,4,4,SN), F(RGBA8Unorm_sRGB,4,4,SRGB),
    F(R8Unorm,1,1,UN), F(RG16Float,4,2,Half), F(RGBA16Float,8,4,Half),
    F(RGBA32Float,16,4,Float), F(RGB10A2Unorm,4,4,RGB10), F(Depth32Float,4,1,Depth),
    F(RGBA8Uint,4,4,Unsigned), F(R32Sint,4,1,Signed)
};
#undef F
typedef struct { MTLTextureType id; const char *name; int dims, array, cube; } Shape;
#define T(type,name,d,a,c) {MTLTextureType##type,name,d,a,c}
static const Shape shapes[]={
    T(1D,"1d",1,0,0), T(1DArray,"1d_array",1,1,0), T(2D,"2d",2,0,0),
    T(2DArray,"2d_array",2,1,0), T(3D,"3d",3,0,0),
    T(Cube,"cube",2,0,1), T(CubeArray,"cube_array",2,1,1)
};
#undef T
#define N(a) (sizeof(a)/sizeof((a)[0]))
static Format fmt;
static Shape shape;
static int slices, bytes;
typedef struct {
    int addr[3], color, min, mag, mip, cmp, reduce, pixel, aniso;
    float lo, hi, bias;
} Sampler;
typedef struct { float p[4], lod, ref, floorLod, bias; } Probe;
_Static_assert(sizeof(Probe)==2*16, "shader reads two float4s");
typedef struct { double c[4]; } Value;
static Sampler sam[MaxSamplers];
static Probe points[MaxSamples];
static uint8_t data[MaxBytes];
static int base[7], size, levels, dims, layers, op, ns, count;
static int form, indexed, component, offset[3], useOffset, useClamp, useBias;
static int gathering(void) { return op==Gather || op==GatherCompare; }
static int comparing(void) { return op==Compare || op==GatherCompare; }
static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static int seq, model, broken, verbose;
static uint64_t seed, state;

static uint64_t random64(void) {
    state ^= state >> 12;
    state ^= state << 25;
    state ^= state >> 27;
    return state * 2685821657736338717ull;
}
static int pick(int n) { return random64()%n; }
static int bound(int x, int n) { return x<0 ? 0 : x>=n ? n-1 : x; }
static int width(int l) { return size >> l; }
static int volume(int w) { return w*(dims>=2?w:1)*(dims==3?w:1); }
static int integer(void) { return fmt.type>=Unsigned; }
static double srgb(double x) {
    return x<=.04045 ? x/12.92 : pow((x+.055)/1.055,2.4);
}
static Value texel(int l, int slice, const int *i) {
    int w = width(l);
    int index = slice*volume(w)+i[0]+w*(i[1]+w*i[2]);
    const uint8_t *b=data+base[l]+index*fmt.bytes;
    Value v={{0,0,0,1}};
    for (int c=0;c<fmt.channels;c++) {
        double x=0;
        switch (fmt.type) {
            case UN: case SRGB:
                x=b[c]/255.;
                if (fmt.type==SRGB && c<3) x=srgb(x);
                break;
            case SN: x=fmax(-1,(int8_t)b[c]/127.); break;
            case Half: { __fp16 h; memcpy(&h,b+2*c,2); x=h; break; }
            case Float: case Depth: { float f; memcpy(&f,b+4*c,4); x=f; break; }
            case RGB10: {
                uint32_t u; memcpy(&u,b,4);
                int mask=c==3?3:1023;
                x=((u>>(10*c))&mask)/(double)mask;
                break;
            }
            case Unsigned: x=b[c]; break;
            case Signed: { int32_t j; memcpy(&j,b,4); x=j; break; }
        }
        v.c[c]=x;
    }
    return v;
}
static Value combine(Value a, Value b, double f, int mode) {
    if (!f) return a;
    for (int c=0;c<4;c++)
        a.c[c] = mode==Minimum ? fmin(a.c[c],b.c[c]) :
            mode==Maximum ? fmax(a.c[c],b.c[c]) : (1-f)*a.c[c]+f*b.c[c];
    return a;
}

// Signed, one-based component indices for +X, -X, +Y, -Y, +Z, -Z.
static const int uv[6][2]={{-3,-2},{3,-2},{1,3},{1,-3},{1,-2},{-1,-2}};
static int project(Probe *p, int layer, float shift) {
    int axis=fabs(p->p[1])>fabs(p->p[0]);
    if (fabs(p->p[2])>fabs(p->p[axis])) axis=2;
    int face=2*axis+(p->p[axis]<0);
    float major=fabsf(p->p[axis]), xy[2];
    for (int d=0;d<2;d++) {
        int k=uv[face][d];
        xy[d]=.5f+.5f*p->p[abs(k)-1]*(k<0?-1:1)/major;
    }
    // Anisotropic cube gradients step along V on X/Y faces and U on Z faces.
    xy[axis==2 ? 0 : 1]+=shift;
    memcpy(p->p,xy,sizeof xy);
    return layer*6+face;
}
// Seamless cube filtering rotates an overhanging edge into the adjacent face.
static Value cubeTexel(int l, int slice, int *i) {
    int w=width(l), face=slice%6;
    for (int d=0;d<2;d++) if (i[d]<0 || i[d]>=w) {
        int axis=uv[face][d], along=uv[face][1-d];
        int next=2*(abs(axis)-1)+((axis<0)^(i[d]<0));
        int xyz[3]={0};
        // shortcut: use the neighboring edge row, revisit for wider cross-face footprints.
        xyz[face/2]=face%2 ? 0 : w-1;
        int t=bound(i[1-d],w);
        xyz[abs(along)-1]=along<0 ? w-1-t : t;
        for (int k=0;k<2;k++) {
            int a=uv[next][k], v=xyz[abs(a)-1];
            i[k]=a<0 ? w-1-v : v;
        }
        slice+=next-face;
        break;
    }
    assert(slice>=0 && slice<slices && i[0]>=0 && i[0]<w && i[1]>=0 && i[1]<w);
    return texel(l,slice,i);
}
static double detail(Sampler s, Probe p) {
    if (op!=Gradient) return p.lod;
    // Explicit gradients already include the operation bias and ignore sampler bias.
    double lod=p.lod+p.bias;
    if (useClamp) lod=fmax(lod,p.floorLod);
    return fmin(s.hi,fmax(s.lo,lod));
}
// Enumerate the Cartesian product of mip levels and texels.
static Value weighted(Sampler s, Probe p, float shift, Value *peak) {
    double lod = detail(s,p);
    int linear = gathering() || (lod>0 ? s.min : s.mag);
    lod = s.mip ? fmin(levels-1,fmax(0,lod)) : 0;
    if (s.mip==Nearest) lod = floor(lod+.5);
    int slice = bound(floor(p.p[3]+.5),layers), first = 1;
    if (shape.cube) slice=project(&p,slice,shift);
    Value sum = {0};
    for (int l=floor(lod);l<=ceil(lod);l++) {
        int w = width(l);
        for (int mask=0;mask<(linear?1<<dims:1);mask++) {
            double wt = 1-fabs(lod-l);
            int i[3] = {0}, outside = 0;
            for (int d=0;d<dims;d++) {
                double t = p.p[d]*(s.pixel?1:w) - .5*linear;
                int high = (mask>>d)&1, j = floor(t)+high+offset[d];
                if (linear) wt *= high ? t-floor(t) : 1-(t-floor(t));
                if (!shape.cube && (j<0 || j>=w)) switch (s.addr[d]) {
                    case Edge: j = bound(j,w); break;
                    case MirrorEdge: j = bound(j<0?-1-j:j,w); break;
                    case Repeat: j = (j%w+w)%w; break;
                    case Mirror: j = (j%(2*w)+2*w)%(2*w); if (j>=w) j=2*w-1-j; break;
                    default: outside = 1; break;
                }
                i[d] = j;
            }
            if (!wt && !gathering()) continue;
            // Border taps also supply zero for missing RGB and one for missing alpha.
            Value v = {{0,0,0,1}};
            if (shape.cube) v=cubeTexel(l,slice,i);
            else if (!outside) v=texel(l,slice,i);
            else for (int c=0;c<fmt.channels;c++) v.c[c] = s.color==2 || (s.color==1 && c==3);
            if (comparing()) {
                double x = v.c[0], r = p.ref;
                int test[] = {0,r<x,r==x,r<=x,r>x,r!=x,r>=x,1};
                for (int c=0;c<4;c++) v.c[c] = test[s.cmp];
            }
            if (gathering()) {
                const int lane[]={3,2,0,1};
                sum.c[lane[mask]]=v.c[component];
                continue;
            }
            for (int c=0;c<4;c++) {
                double x = v.c[c];
                peak->c[c]=fmax(peak->c[c],fabs(x));
                if (!s.reduce) sum.c[c] += x*wt;
                else if (first || (s.reduce==Minimum ? x<sum.c[c] : x>sum.c[c])) sum.c[c] = x;
            }
            first = 0;
        }
    }
    if (fmt.type==Depth && !gathering()) for (int c=1;c<4;c++) sum.c[c]=sum.c[0];
    return sum;
}

// Resolve both endpoints on each axis before fetching, then collapse x, y, z, mip.
static int address(int j, int w, int mode) {
    if (j>=0 && j<w) return j;
    switch (mode) {
        case Edge: return bound(j,w);
        case MirrorEdge: return bound(abs(2*j+1)/2,w);
        case Repeat: return broken==1 ? bound(j,w) : j&(w-1);
        case Mirror: return (j&(broken==6 ? 0 : w) ? ~j : j)&(w-1);
        case Zero: return -1;
        default: return -2;
    }
}
static Value separable(Sampler s, Probe p, float shift) {
    double lod = p.lod;
    if (op==Gradient) {
        lod += p.bias;
        if (useClamp && lod<p.floorLod) lod=p.floorLod;
        if (broken!=3) {
            if (lod<s.lo) lod=s.lo;
            if (lod>s.hi) lod=s.hi;
        }
    }
    int linear = gathering() || (lod<=0 ? s.mag : s.min);
    int slice = bound(broken==7 ? (int)p.p[3] : (int)round(p.p[3]),layers);
    if (shape.cube) slice=project(&p,slice,shift);
    if (!s.mip || lod<0) lod=0;
    if (lod>levels-1) lod=levels-1;
    if (s.mip==Nearest || (broken==5 && s.mip==Linear)) lod=round(lod);
    int low = (int)lod, mode = broken==8 ? Average : s.reduce;
    Value mip[2];
    for (int m=0;m<=!!(lod-low);m++) {
        int l=low+m, w=width(l), axis[3][2] = {0};
        double f[3] = {0};
        for (int d=0;d<dims;d++) {
            double x = p.p[d];
            if (!s.pixel) x *= w;
            if (linear) x -= .5;
            int a = floor(x);
            f[d] = x-a;
            for (int b=0;b<=linear;b++) axis[d][b] = shape.cube ? a+b : address(a+offset[d]+b,w,s.addr[d]);
        }
        int n = linear ? 1<<dims : 1;
        Value v[8];
        for (int k=0;k<n;k++) {
            int i[] = {axis[0][k&1],axis[1][k>>1&1],axis[2][k>>2]};
            int a = MIN(i[0],MIN(i[1],i[2]));
            if (shape.cube) v[k]=cubeTexel(l,slice,i);
            else if (a>=0) v[k] = texel(l,slice,i);
            else {
                int color = (s.color+(broken==2 && a==-2))%3;
                double rgb = color==2;
                v[k] = (Value){{rgb,rgb && fmt.channels>=2,rgb && fmt.channels>=3,color!=0 || fmt.channels<4}};
            }
            if (comparing()) {
                int relation = p.ref<v[k].c[0]?1:p.ref==v[k].c[0]?2:4;
                double t = !!((s.cmp^(broken==4))&relation);
                v[k] = (Value){{t,t,t,t}};
            }
        }
        if (gathering()) return (Value){{v[2].c[component],v[3].c[component],v[1].c[component],v[0].c[component]}};
        for (int d=0;n>1;d++) {
            n /= 2;
            for (int k=0;k<n;k++) v[k] = combine(v[2*k],v[2*k+1],f[d],mode);
        }
        mip[m] = v[0];
    }
    Value result=lod==low ? mip[0] : combine(mip[0],mip[1],lod-low,mode);
    if (fmt.type==Depth && !gathering()) for (int c=1;c<4;c++) result.c[c]=result.c[0];
    return result;
}

static int usesBorder(Sampler s) {
    return s.addr[0]==Border || s.addr[1]==Border || s.addr[2]==Border;
}
static Value sample(Sampler s, Probe p, Value *peak) {
    // Bound clamp_to_zero uses the descriptor border color, omitted by constexpr.
    if (form==Constant && !usesBorder(s)) s.color=0;
    int taps=1;
    float step=0;
    if (shape.cube && op==Gradient) {
        // Cube gradients average taps even with a min/max reduction sampler.
        s.reduce=Average;
        // Doubling the cube tap count halves each tap's footprint before LOD clamping.
        while (taps<s.aniso && p.lod+p.bias>0) {
            taps*=2;
            p.lod--;
        }
        step=exp2f(fminf(s.hi,p.lod+p.bias))/size;
    }
    Value sum={0};
    for (int k=0;k<taps;k++) {
        float shift=(k+.5f-taps*.5f)*step;
        Value v=peak ? weighted(s,p,shift,peak) : separable(s,p,shift);
        for (int c=0;c<4;c++) sum.c[c]+=v.c[c]/taps;
    }
    return sum;
}

static MTLSamplerDescriptor *descriptor(Sampler s) {
    MTLSamplerDescriptor *d=[MTLSamplerDescriptor new];
    d.supportArgumentBuffers=form==Argument;
    d.minFilter=s.min; d.magFilter=s.mag; d.mipFilter=s.mip;
    d.sAddressMode=s.addr[0]; d.tAddressMode=s.addr[1]; d.rAddressMode=s.addr[2];
    d.borderColor=s.color; d.normalizedCoordinates=!s.pixel;
    d.maxAnisotropy=s.aniso; d.compareFunction=s.cmp;
    d.lodMinClamp=s.lo; d.lodMaxClamp=s.hi;
    d.lodBias=s.bias; d.reductionMode=s.reduce;
    return d;
}
static Sampler sampler(void) {
    Sampler s={.aniso=1,.hi=FLT_MAX};
    s.pixel=op==Base && !shape.array && !shape.cube && dims<=2 && pick(2);
    s.min=!integer() && pick(2);
    s.mag=s.pixel || integer() ? s.min : pick(2);
    s.mip=op==Sample || op==Gradient ? pick(integer()?2:3) : None;
    if (fmt.type==Float && device && !device.supports32BitFloatFiltering) {
        s.min=s.mag=0;
        if (s.mip==Linear) s.mip=Nearest;
    }
    if (shape.cube && size==1) { s.min=s.mag=0; s.mip=None; }
    if (shape.cube && s.mip==Linear) s.min=s.mag=1;
    if (!s.mip && op!=Base) s.min=s.mag;
    if (gathering()) s.min=s.mag=0;
    if (comparing()) s.cmp=pick(8);
    if (!s.pixel && !shape.cube) {
        s.color=pick(3);
        int outside=0;
        for (int d=0;d<dims;d++) {
            int a=pick(6);
            if (form==Constant && a==1) a=0;   // the shading language has no mirror_clamp_to_edge
            if (a>=Zero) outside=outside ?: a;
            s.addr[d]=a>=Zero ? outside : a;
        }
    }
    if (op==Gradient && s.mip) {
        int n=levels-(shape.cube && (s.min || s.mag));
        if (pick(2)) s.lo=pick(n);
        s.hi=s.lo+pick(n-(int)s.lo);
        if (form!=Constant && pick(2)) s.bias=(pick(2)?1:-1)*(pick(2)+.25f);
        if (s.min && s.mag && pick(2)) s.aniso=2<<pick(4);
    }
    if (form!=Constant && fmt.type!=Depth && s.min && s.mag && s.mip==Linear && s.aniso==1) s.reduce=pick(3);
    return s;
}
static Probe probe(Sampler s) {
    Probe p={0};
    p.p[3]=layers>1 ? pick(layers+2)-1+pick(4)*.25f : 0;
    if (p.p[3]-floor(p.p[3])==.5) p.p[3]+=.25;
    if (op==Sample) p.lod=pick(levels+2)-1+(pick(2)?.25f:0);
    if (op==Sample && shape.cube && (s.min || s.mag)) p.lod=fminf(p.lod,levels-2);
    if (op==Gradient) {
        p.lod=pick(levels+2)-1;
        if (useBias) p.bias=pick(2)?1:-1;
        if (useClamp) p.floorLod=fmin(s.hi,pick(levels)+.25);
    }
    p.ref=pick(1<<24)*0x1p-24f;
    // Keep the original biased grid so logged seeds reproduce the same probes.
    Probe grid=p;
    grid.lod+=s.bias;
    double lod=detail(s,grid);
    assert(fabs(lod-floor(lod)-.5)>=1./256);
    int linear=lod>0 ? s.min : s.mag;
    int l=s.mip ? bound(s.mip==Linear ? ceil(lod) : round(lod),levels) : 0;
    int w=width(l);
    for (int d=0;d<dims;d++) {
        // Snap on the coarsest contributing level, so both grids are exact.
        int fraction=pick(2) ? 128 : 1+pick(255);
        if (gathering() && fraction==128) fraction++;
        if (!linear && s.mip==Linear && fraction==128 && lod!=floor(lod)) fraction++;
        float x=pick(3*w)-w+fraction/256.f;
        if (shape.cube) {
            int margin=linear;
            assert(w>=2*margin);
            x=w==2*margin ? 1 : margin+pick(w-2*margin)+fraction/256.f;
        }
        if (!linear) {
            assert(fabs(x-round(x))>=1./512);
            if (s.mip==Linear && l>0 && lod!=floor(lod))
                assert(fabs(2*x-round(2*x))>=1./512);
        }
        p.p[d]=s.pixel ? x : x/w;
    }
    if (shape.cube) {
        float u=2*p.p[0]-1, v=2*p.p[1]-1;
        float dir[][3]={{1,-v,-u},{-1,-v,u},{u,1,v},{u,-1,-v},{u,-v,1},{-u,-v,-1}};
        int face=pick(6);
        memcpy(p.p,dir[face],sizeof dir[face]);
        Probe test=p;
        assert(project(&test,0,0)==face && test.p[0]==(u+1)/2 && test.p[1]==(v+1)/2);
    }
    if (comparing() && pick(2)) {
        Probe q=p;
        int layer=bound(round(p.p[3]),layers);
        if (shape.cube) layer=project(&q,layer,0);
        int i[]={bound(floor(q.p[0]*size)+offset[0],size),bound(floor(q.p[1]*size)+offset[1],size),0};
        p.ref=texel(0,layer,i).c[0];
    }
    return p;
}
static void fill(void) {
    if (fmt.type==Depth) {
        for (int i=0;i<bytes;i+=4) {
            float x=pick((1<<24)+1)*0x1p-24f;
            memcpy(data+i,&x,4);
        }
    } else if (fmt.type==Half || fmt.type==Float) {
        // Choose a sign and normal magnitude up to the encoding of 1000.
        int half=fmt.type==Half, stride=half?2:4;
        int lo=half?0x1400:0x30000000, hi=half?0x63d0:0x447a0000;
        for (int i=0;i<bytes;i+=stride) {
            uint32_t x=lo+pick(hi-lo+1);
            if (pick(2)) x|=half?0x8000u:0x80000000u;
            memcpy(data+i,&x,stride);
        }
    } else {
        for (int i=0;i<bytes;i+=8) {
            uint64_t x=random64();
            memcpy(data+i,&x,MIN(8,bytes-i));
        }
    }
}
static void generate(void) {
    state=seed+0x9e3779b97f4a7c15ull*(seq+1);
    if (!state) state=1;
    fmt=formats[pick(N(formats))];
    do shape=shapes[pick(N(shapes))]; while (fmt.type==Depth && shape.dims!=2);
    dims=shape.dims; layers=shape.array?2+pick(3):1;
    slices=layers*(shape.cube?6:1);
    int exponent=pick(7);
    do {
        size=1<<exponent; levels=dims==1?1:exponent+1;
        bytes=0;
        for (int l=0;l<levels;l++) {
            base[l]=bytes;
            bytes+=volume(width(l))*slices*fmt.bytes;
        }
        exponent--;
    } while (bytes>MaxBytes);
    ns=2+pick(MaxSamplers-1); count=16*ns;
    if (dims==1) op=Base;
    else if (fmt.type==Depth && pick(2)) op=!shape.cube && pick(2) ? GatherCompare : Compare;
    else if (dims==2 && !shape.cube && fmt.type!=Depth && !pick(3)) op=Gather;
    else op=(int[]){Base,Sample,Gradient,Gradient}[pick(4)];
    useBias=op==Gradient && pick(2);
    useClamp=op==Gradient && pick(2);
    component=op==Gather ? pick(fmt.channels) : 0;
    useOffset=!shape.cube && (op==Sample || gathering()) && pick(2);
    for (int d=0;d<3;d++) offset[d]=useOffset && d<dims ? pick(16)-8 : 0;
    form=pick(3); indexed=form!=Constant && pick(2);
    for (int j=0;j<ns;j++) {
        sam[j]=sampler();
        MTLSamplerDescriptor *d=descriptor(sam[j]);
        assert(d.maxAnisotropy>=1 && d.lodMinClamp<=d.lodMaxClamp);
    }
    assert(bytes<=MaxBytes && count<=MaxSamples && count%16==0);
    fill();
    for (int i=0;i<count;i++) points[i]=probe(sam[i%ns]);
}
static void describe(void) {
    printf("seed=%llu seq=%d %s %s size=%d levels=%d layers=%d op=%d\n",seed,seq,shape.name,fmt.name,size,levels,layers,op);
    printf("form=%d indexed=%d offset=%d,%d,%d component=%d samples=%d bytes=%d\n",
        form,indexed,offset[0],offset[1],offset[2],component,count,bytes);
    for (int j=0;j<ns;j++) {
        Sampler s=sam[j];
        printf("s%d addr=%d,%d,%d color=%d min/mag/mip=%d/%d/%d cmp=%d reduce=%d pixel=%d aniso=%d lod=[%g,%g] bias=%g\n",
            j,s.addr[0],s.addr[1],s.addr[2],s.color,s.min,s.mag,s.mip,s.cmp,s.reduce,s.pixel,s.aniso,s.lo,s.hi,s.bias);
    }
    for (int l=0;l<levels;l++) {
        printf("mip=%d width=%d hex=",l,width(l));
        int end=l+1<levels ? base[l+1] : bytes;
        for (int i=base[l];i<end;i++) printf("%02x",data[i]);
        putchar('\n');
    }
}
static NSString *constantSampler(Sampler s, int j) {
    static const char *addr[]={"clamp_to_edge","mirror_clamp_to_edge","repeat","mirrored_repeat","clamp_to_zero","clamp_to_border"};
    static const char *filter[]={"nearest","linear"}, *mip[]={"none","nearest","linear"};
    static const char *cmp[]={"never","less","equal","less_equal","greater","not_equal","greater_equal","always"};
    static const char *color[]={"transparent_black","opaque_black","opaque_white"};
    NSMutableString *a=[NSMutableString stringWithFormat:
        @"constexpr sampler s%d(coord::%s, min_filter::%s, mag_filter::%s, mip_filter::%s, "
         "s_address::%s, t_address::%s, r_address::%s, compare_func::%s",
        j,s.pixel?"pixel":"normalized",filter[s.min],filter[s.mag],mip[s.mip],
        addr[s.addr[0]],addr[s.addr[1]],addr[s.addr[2]],cmp[s.cmp]];
    if (usesBorder(s)) [a appendFormat:@", border_color::%s",color[s.color]];   // the compiler refuses it otherwise
    if (s.aniso>1) [a appendFormat:@", max_anisotropy(%d)",s.aniso];
    if (s.hi<FLT_MAX) [a appendFormat:@", lod_clamp(%.2ff, %.2ff)",s.lo,s.hi];
    [a appendString:@");\n"];
    return a;
}
static NSString *sampleCall(NSString *name) {
    const char *coord=shape.cube || dims==3?"p.xyz":dims==2?"p.xy":"p.x";
    const char *method=gathering() ? (comparing()?"gather_compare":"gather") : (comparing()?"sample_compare":"sample");
    NSMutableString *a=[NSMutableString stringWithFormat:@"t.%s(%@, %s",method,name,coord];
    if (layers>1) [a appendFormat:@", uint(clamp(round(p.w),0.0f,%d.0f))",layers-1];
    if (comparing()) [a appendString:@", q.y"];
    if (op==Compare) [a appendString:@", level(0.0f)"];
    if (op==Sample) [a appendString:@", level(q.x)"];
    if (op==Gradient && shape.cube) [a appendString:@", gradientcube(dx,dy)"];
    else if (op==Gradient && dims==3) [a appendString:@", gradient3d(float3(g,0,0),float3(0,g,0))"];
    else if (op==Gradient) [a appendString:@", gradient2d(float2(g,0),float2(0,g))"];
    if (useClamp) [a appendString:@", min_lod_clamp(q.z)"];
    if (useOffset && dims==3) [a appendFormat:@", int3(%d,%d,%d)",offset[0],offset[1],offset[2]];
    else if (useOffset || op==Gather) [a appendFormat:@", int2(%d,%d)",offset[0],offset[1]];
    if (op==Gather) [a appendFormat:@", component::%c","xyzw"[component]];
    [a appendString:@")"];
    return integer() ? [NSString stringWithFormat:@"as_type<uint4>(%@)",a] : [NSString stringWithFormat:@"float4(%@)",a];
}
static NSString *shader(void) {
    NSMutableString *src=[NSMutableString stringWithString:@"#include <metal_stdlib>\nusing namespace metal;\n"];
    NSMutableString *args=[NSMutableString string];
    if (form==Constant) {
        for (int j=0;j<ns;j++) [src appendString:constantSampler(sam[j],j)];
    } else {
        const char *attr=form==Direct?"sampler":"id";
        NSString *sep=form==Direct?@", " : @"; ";
        if (indexed) [args appendFormat:@"array<sampler,%d> s [[%s(0)]]",ns,attr];
        else for (int j=0;j<ns;j++) [args appendFormat:@"%@sampler s%d [[%s(%d)]]",j?sep:@"",j,attr,j];
        if (form==Argument) {
            [src appendFormat:@"struct Args { %@; };\n",args];
            [args setString:@"constant Args &a [[buffer(2)]]"];
        }
        [args appendString:@", "];
    }
    [src appendFormat:@"kernel void test(%s%s<%s> t [[texture(0)]], %@"
        "device const float4 *in [[buffer(0)]], device %s4 *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {\n"
        "float4 p=in[i*2], q=in[i*2+1]; uint j=i%%%du;\n",
        fmt.type==Depth?"depth":"texture",shape.name,fmt.type==Signed?"int":integer()?"uint":"float",args,integer()?"uint":"float",ns];
    // A compute sample has one LOD option. Scale its gradients to apply the bias.
    if (op==Gradient) [src appendFormat:@"float g=exp2(q.x%s)/%d.0f;\n",useBias?"+q.w":"",size];
    if (op==Gradient && shape.cube)
        [src appendString:@"float3 dx=abs(p.x)==1.0f ? float3(0,2*g,0) : float3(2*g,0,0);\n"
            "float3 dy=abs(p.z)==1.0f ? float3(0,2*g,0) : float3(0,0,2*g);\n"];
    NSString *prefix=form==Argument?@"a.s":@"s";
    if (indexed) [src appendFormat:@"out[i]=%@;\n",sampleCall([prefix stringByAppendingString:@"[j]"])];
    else {
        [src appendString:@"switch(j) {\n"];
        for (int j=0;j<ns;j++)
            [src appendFormat:@"case %d: out[i]=%@; break;\n",j,sampleCall([prefix stringByAppendingFormat:@"%d",j])];
        [src appendString:@"}\n"];
    }
    [src appendString:@"}"];
    assert(![src containsString:@"\\"]);
    return src;
}
static int pitch(int w) { return (w*fmt.bytes+255)&~255; }
static id<MTLTexture> upload(id<MTLCommandBuffer> cb) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor new];
    d.pixelFormat=fmt.id; d.textureType=shape.id;
    d.width=size; d.height=dims>=2?size:1; d.depth=dims==3?size:1;
    d.arrayLength=layers; d.mipmapLevelCount=levels;
    d.usage=MTLTextureUsageShaderRead;
    d.storageMode=MTLStorageModePrivate;
    id<MTLTexture> t=[device newTextureWithDescriptor:d];
    int padded=0;
    for (int l=0;l<levels;l++) {
        int w=width(l);
        padded+=pitch(w)*(volume(w)/w)*slices;
    }
    id<MTLBuffer> buf=[device newBufferWithLength:padded options:MTLResourceStorageModeShared];
    if (!t || !buf) return nil;
    id<MTLBlitCommandEncoder> b=[cb blitCommandEncoder];
    if (!b) return nil;
    int off=0;
    for (int l=0;l<levels;l++) {
        int w=width(l), h=dims>=2?w:1, depth=dims==3?w:1, row=pitch(w);
        for (int j=0;j<slices;j++) {
            for (int y=0;y<h*depth;y++)
                memcpy((uint8_t *)buf.contents+off+y*row,data+base[l]+(j*h*depth+y)*w*fmt.bytes,w*fmt.bytes);
            [b copyFromBuffer:buf sourceOffset:off sourceBytesPerRow:row sourceBytesPerImage:row*h
                sourceSize:MTLSizeMake(w,h,depth) toTexture:t destinationSlice:j destinationLevel:l
                destinationOrigin:MTLOriginMake(0,0,0)];
            off+=row*h*depth;
        }
    }
    [b endEncoding];
    return t;
}
static int failure(const char *where, NSError *error) {
    NSString *msg=[error.localizedDescription componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet].firstObject;
    printf("SEQ=%d ./smpgen %llu 1 # %s %s\n",seq,seed,where,msg.UTF8String ?: "");
    if (verbose && error) NSLog(@"%@",error);
    return 1;
}
static int check(const void *got);
static int dispatch(NSString *src) {
    NSError *error=nil;
    id<MTLLibrary> lib=[device newLibraryWithSource:src options:nil error:&error];
    if (!lib) return failure("compile",error);
    id<MTLFunction> f=[lib newFunctionWithName:@"test"];
    if (!f) return failure("function",nil);
    id<MTLComputePipelineState> pipe=[device newComputePipelineStateWithFunction:f error:&error];
    if (!pipe) return failure("pipeline",error);
    id<MTLCommandBuffer> cb=[queue commandBuffer];
    id<MTLTexture> t=upload(cb);
    id<MTLBuffer> in=[device newBufferWithBytes:points length:count*sizeof(Probe) options:MTLResourceStorageModeShared];
    id<MTLBuffer> out=[device newBufferWithLength:16*count options:MTLResourceStorageModeShared];
    if (!t || !in || !out) return failure("resources",nil);
    memset(out.contents,0xff,16*count);
    id<MTLArgumentEncoder> enc=nil;
    id<MTLBuffer> args=nil;
    if (form==Argument) {
        enc=[f newArgumentEncoderWithBufferIndex:2];
        if (!enc) return failure("argument encoder",nil);
        args=[device newBufferWithLength:enc.encodedLength options:MTLResourceStorageModeShared];
        if (!args) return failure("argument buffer",nil);
        [enc setArgumentBuffer:args offset:0];
    }
    id<MTLSamplerState> states[MaxSamplers] __attribute__((objc_precise_lifetime));
    if (form!=Constant) for (int j=0;j<ns;j++) {
        states[j]=[device newSamplerStateWithDescriptor:descriptor(sam[j])];
        if (!states[j]) return failure("sampler",nil);
        [enc setSamplerState:states[j] atIndex:j];
    }
    id<MTLComputeCommandEncoder> e=[cb computeCommandEncoder];
    if (!e) return failure("encoder",nil);
    [e setComputePipelineState:pipe];
    [e setTexture:t atIndex:0];
    [e setBuffer:in offset:0 atIndex:0];
    [e setBuffer:out offset:0 atIndex:1];
    if (args) [e setBuffer:args offset:0 atIndex:2];
    if (form==Direct) for (int j=0;j<ns;j++) [e setSamplerState:states[j] atIndex:j];
    [e dispatchThreadgroups:MTLSizeMake(count/16,1,1) threadsPerThreadgroup:MTLSizeMake(16,1,1)];
    [e endEncoding];
    [cb commit]; [cb waitUntilCompleted];
    if (cb.status!=MTLCommandBufferStatusCompleted) return failure("command",cb.error);
    return check(out.contents);
}
static double tolerance(double x, double peak, int c, Sampler s, Probe p) {
    if (integer()) return 0;
    double lod=detail(s,p);
    int filtered=(lod>0?s.min:s.mag) || (s.mip==Linear && lod!=floor(lod) && lod>0 && lod<levels-1);
    if (model) return filtered ? 1e-10 : 0;
    // A nearest or gathered sRGB channel can vary by half an encoded byte step.
    if (fmt.type==SRGB && (gathering()?component:c)<3 && x>0 && x<1) {
        double u=x<=.0031308 ? 12.92*x : 1.055*pow(x,1/2.4)-.055;
        return fmax(filtered ? 1./255 : 0,srgb(u+.5/255)-x);
    }
    if (!filtered) return 0;
    // With 8-bit weights, cancellation makes the largest contributing magnitude the error scale.
    if (fmt.type==Half || fmt.type==Float) return peak/256;
    // Filtered depth comparisons can round coverage to UNorm8.
    if (fmt.type==Depth) return comparing() ? .5/255 : fabs(x)/256;
    return (fmt.type==SN?2.:1.)/255;
}
static int accepts(double x, double y, double peak, int c, Sampler s, Probe p) {
    return isfinite(x) && isfinite(y) && fabs(x-y)<=tolerance(x,peak,c,s,p);
}
static int check(const void *got) {
    int bad=0;
    for (int i=0;i<count;i++) {
        Probe p=points[i];
        Sampler s=sam[i%ns];
        Value peak={0}, a=sample(s,p,&peak), b={0};
        if (!got) b=sample(s,p,NULL);
        else {
            for (int c=0;c<4;c++) {
                int j=i*4+c;
                if (fmt.type==Signed) b.c[c]=((const int32_t *)got)[j];
                else if (fmt.type==Unsigned) b.c[c]=((const uint32_t *)got)[j];
                else {
                    b.c[c]=((const float *)got)[j];
                    a.c[c]=(float)a.c[c];
                }
            }
        }
        if (verbose) printf("%d s%d (%.9g,%.9g,%.9g,%.9g) lod=%g ref=%.9g floor=%g bias=%g -> %.12g %.12g %.12g %.12g\n",
            i,i%ns,p.p[0],p.p[1],p.p[2],p.p[3],p.lod,p.ref,p.floorLod,p.bias,a.c[0],a.c[1],a.c[2],a.c[3]);
        for (int c=0;c<4;c++) if (!accepts(a.c[c],b.c[c],peak.c[c],c,s,p)) {
            if (bad<8) {
                printf("SEQ=%d ./smpgen ",seq);
                if (broken) printf("-broken %d ",broken);
                else if (model) printf("-model ");
                printf("%llu 1 # i=%d s=%d c=%d expected=%.12g got=%.12g\n",seed,i,i%ns,c,a.c[c],b.c[c]);
            }
            bad++;
        }
    }
    return bad!=0;
}
static int replay(const char *path) {
    FILE *file=fopen(path,"r");
    if (!file) err(2,"%s",path);
    char *line=NULL;
    size_t cap=0;
    int total=0, explained=0;
    while (getline(&line,&cap,file)>=0) @autoreleasepool {
        if (strncmp(line,"SEQ=",4)) continue;
        uint64_t logged;
        int start=0, i, j, c;
        double got;
        char extra;
        sscanf(line,"SEQ=%d ./smpgen %llu 1 # %n",&seq,&logged,&start);
        if (!start || seq<0 || seq==INT_MAX || logged!=seed) errx(2,"invalid case or seed: %s",line);
        total++;
        if (!strncmp(line+start,"pipeline ",9)) {
            printf("UNEXPLAINED %s",line);
            continue;
        }
        generate();
        if (sscanf(line+start,"i=%d s=%d c=%d expected=%*lf got=%lf %c",&i,&j,&c,&got,&extra)!=4 ||
            i<0 || i>=count || j!=i%ns || c<0 || c>=4) errx(2,"invalid probe: %s",line);
        Sampler s=sam[j];
        Probe p=points[i];
        Value peak={0};
        double x=sample(s,p,&peak).c[c];
        if (!integer()) { x=(float)x; got=(float)got; }
        int ok=accepts(x,got,peak.c[c],c,s,p);
        explained+=ok;
        printf("%s SEQ=%d i=%d s=%d c=%d expected=%.12g got=%.12g\n",
            ok?"EXPLAINED":"UNEXPLAINED",seq,i,j,c,x,got);
    }
    if (ferror(file)) err(2,"%s",path);
    free(line);
    fclose(file);
    printf("EXPLAINED %d of %d\n",explained,total);
    return explained!=total;
}
static uint64_t number(const char *s, uint64_t max) {
    char *end;
    errno=0;
    uint64_t v=strtoull(s,&end,0);
    if (*s<'0' || *s>'9' || *end || errno || v>max) errx(2,"invalid number: %s",s);
    return v;
}
int main(int argc, char **argv) { @autoreleasepool {
    int i=1;
    if (argc==4 && !strcmp(argv[1],"-check")) {
        seed=number(argv[2],UINT64_MAX);
        return replay(argv[3]);
    }
    if (argc>i && !strcmp(argv[i],"-model")) { model=1; i++; }
    else if (argc>i+1 && !strcmp(argv[i],"-broken")) {
        broken=number(argv[i+1],8);
        if (!broken) errx(2,"-broken expects 1..8");
        model=1; i+=2;
    }
    if (argc!=i+2) errx(2,"usage: smpgen [-model | -broken k] seed count | smpgen -check seed logfile");
    seed=number(argv[i],UINT64_MAX);
    int n=number(argv[i+1],INT_MAX);
    if (!n) errx(2,"positive count required");
    verbose=getenv("SEQ")!=NULL;
    int first=verbose ? number(getenv("SEQ"),INT_MAX-1) : 0;
    if (verbose) n=1;
    if (!model) {
        device=MTLCreateSystemDefaultDevice();
        queue=[device newCommandQueue];
        if (!queue) errx(2,"no Metal queue");
    }
    int bad=0;
    for (seq=first;seq<first+n;seq++) @autoreleasepool {
        generate();
        NSString *src=shader();
        if (verbose) { describe(); puts(src.UTF8String); }
        bad+=model ? check(NULL) : dispatch(src);
    }
    printf("DONE %d cases, %d bad\n",n,bad);
    return bad!=0;
} }
