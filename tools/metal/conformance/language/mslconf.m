#import "common.h"

// One full group. Slots 1,2 are device inputs, 3,4 are constant inputs.
// The CPU sees the same bytes, but never reads GPU results to form an answer.
enum { Lanes=256, Words=1280 };
typedef void (^Reference)(uint i, uint *o, const uint *a, const uint *b,
                          const uint *c, const uint *d);
typedef struct {
    NSString *name, *source;
    unsigned stride;
    enum { Standard, Indirect, InPlace, FeatureOn, FeatureOff } fixture;
    Reference reference;
} Case;

static NSString *diagnostic(NSError *err) {
    NSString *msg=err.localizedDescription ?: @"no diagnostic";
    return [msg substringToIndex:MIN(msg.length,150u)];
}

// Tier 2 argument buffers use the native 64-bit pointer layout. The same
// 31 records form a list in storage order and a complete tree in heap order.
static void bindGraph(Compute e,Buf __strong *inputs) {
    typedef struct { uint64_t data,next,left,right; } Node;
    _Static_assert(sizeof(Node)==32,"MSL node stride");
    Buf nodes=buffer(31*sizeof(Node));
    uint64_t base=nodes.gpuAddress, root[5]={0,0,0,0,base};
    REQUIRE(base,@"refused missing node GPU address");
    for(uint j=0;j<4;j++){
        root[j]=inputs[j].gpuAddress;
        REQUIRE(root[j],@"refused missing GPU address %u",j);
        [e useResource:inputs[j] usage:MTLResourceUsageRead];
    }
    Node *v=nodes.contents;
    for(uint j=0;j<31;j++){
        v[j]=(Node){root[j%4]+4*j,
            j<30?base+sizeof(Node)*(j+1):0,
            j<15?base+sizeof(Node)*(2*j+1):0,
            j<15?base+sizeof(Node)*(2*j+2):0};
    }
    [e useResource:nodes usage:MTLResourceUsageRead];
    [e setBuffer:bytes(root,sizeof root) offset:0 atIndex:1];
}

static void runCase(const Case *t) {
    NSError *err=nil;
    Lib lib=[gpu newLibraryWithSource:[@"#include <metal_stdlib>\nusing namespace metal;\n"
        stringByAppendingString:t->source] options:nil error:&err];
    REQUIRE(lib,@"refused %@",diagnostic(err));
    id<MTLFunction> k;
    if(t->fixture==FeatureOn || t->fixture==FeatureOff){
        MTLFunctionConstantValues *values=[MTLFunctionConstantValues new];
        bool enabled=t->fixture==FeatureOn;
        [values setConstantValue:&enabled type:MTLDataTypeBool atIndex:0];
        k=[lib newFunctionWithName:@"k" constantValues:values error:&err];
    }else k=[lib newFunctionWithName:@"k"];
    REQUIRE(k,@"refused %@",diagnostic(err));
    CP ps=[gpu newComputePipelineStateWithFunction:k error:&err];
    REQUIRE(ps,@"refused %@",diagnostic(err));
    REQUIRE(ps.maxTotalThreadsPerThreadgroup>=Lanes,@"refused group of %d",Lanes);

    uint data[4][Words];
    Buf inputs[4];
    for(uint j=0;j<4;j++) {
        for(uint i=0;i<Words;i++)
            data[j][i]=0x735a2d91u+0x9e3779b9u*((Words+17u)*j+i);
        inputs[j]=bytes(data[j],sizeof data[j]);
    }
    size_t n=Lanes*t->stride;
    uint want[(n+3)/4];
    memset(want,0,sizeof want);
    for(uint i=0;i<Lanes;i++) t->reference(i,want,data[0],data[1],data[2],data[3]);
    // Keep the owner of the raw contents pointer alive beyond command completion.
    __attribute__((objc_precise_lifetime)) Buf result=buffer(n);
    // Even a missing store of zero must fail.
    uint8_t *actual=result.contents, *expected=(uint8_t *)want;
    if(t->fixture==InPlace) memcpy(actual,data[0],n);
    else for(size_t j=0;j<n;j++) actual[j]=~expected[j];

    Compute e=[cb computeCommandEncoder];
    REQUIRE(e,@"no compute encoder");
    [e setComputePipelineState:ps];
    [e setBuffer:result offset:0 atIndex:0];
    if(t->fixture==Indirect) bindGraph(e,inputs);
    else for(uint j=0;j<4;j++){
        if(j==1 && t->fixture==FeatureOff) continue;
        [e setBuffer:inputs[j] offset:0 atIndex:j+1];
    }
    [e dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(Lanes,1,1)];
    [e endEncoding];
    finish();
    for(size_t j=0;j<n;j++) if(actual[j]!=expected[j])
        equal((int)(j/t->stride),(int)(j%t->stride),actual[j],expected[j]);
}

#define INPUTS "device const uint *a [[buffer(1)]],device const uint *b [[buffer(2)]]," \
               "constant uint *c [[buffer(3)]],constant uint *d [[buffer(4)]],"
#define INDEX "uint i [[thread_position_in_grid]])"
#define KERNEL "kernel void k(device uint *o [[buffer(0)]]," INPUTS INDEX
#define ENTRY(label,source,size,kind,...) { @label, @source, size, kind, \
    ^(uint i,uint *o,const uint *a,const uint *b,const uint *c,const uint *d){ \
        (void)a; (void)b; (void)c; (void)d; __VA_ARGS__ } }
#define ROW(label,source,size,...) ENTRY(label,source,size,Standard,__VA_ARGS__)
#define TEST(label,source,...) ROW(label,source,4,__VA_ARGS__)

// Stringize before the host preprocessor strips MSL address spaces.
#define SHARED_BODY(label,...) TEST(label,KERNEL "{" #__VA_ARGS__ "}",__VA_ARGS__)
#define device
#define constant const
#define nullptr NULL
static const Case suite[]={
    // A. Buffer selection and addressing
    SHARED_BODY("a-ifelse",
        device const uint *p[2];
        if((c[0]+i)&1u){p[0]=a; p[1]=b;} else {p[0]=b; p[1]=a;}
        o[i]=p[(i>>1)&1u][i];),
    SHARED_BODY("a-switch",
        struct Range {constant uint *base; uint first;};
        struct Range r;
        switch(a[i]&3u){
            case 0:r.base=c; r.first=7; break;
            case 1:r.base=d; r.first=33; break;
            case 2:r.base=c; r.first=64; break;
            default:r.base=d; r.first=2;
        }
        o[i]=r.base[r.first+i];),
    SHARED_BODY("a-loop",
        device const uint *p=a;
        for(uint j=0;j<(c[i]&15u);j++) p=(p[i+j]&16u)?b+j:a+2*j;
        o[i]=p[i];),
    SHARED_BODY("a-nested",
        constant uint *p=c;
        for(uint y=0;y<5;y++) for(uint x=0;x<7;x++){
            uint v=p[i+x+y];
            if(v&8u) continue;
            if(v&16u) break;
            p=(v&32u)?c+x:d+y;
        }
        o[i]=p[i];),
    SHARED_BODY("a-early",
        device const uint *p=b+i;
        if(c[i]&4u){o[i]=p[19]; return;}
        p=a+(i^63u); o[i]=*p;),
    SHARED_BODY("a-ternary",
        constant uint *p[3]={d+17,c+31,(a[i]&8u)?d+3:c+5};
        o[i]=p[b[i]%3u][i];),
    SHARED_BODY("a-swap",
        struct Pair {device const uint *x,*y;};
        struct Pair r={a+i,b+255-i};
        if(c[i]&16u){device const uint *tmp=r.x; r.x=r.y; r.y=tmp;}
        o[i]=*r.x+31u*(*r.y);),
    SHARED_BODY("a-cursor",
        constant uint *p=(a[i]&2u)?c+i:d+i;
        uint v=0;
        for(uint j=0;j<1+(b[i]&31u);j++) v=v*33u+*p++;
        o[i]=v;),
    SHARED_BODY("a-compare",
        device const uint *p=(i&1u)?a+i:b+i;
        device const uint *q=(c[i]&4u)?a+i:b+i;
        o[i]=(p==q)?p[1]:q[23];),
    SHARED_BODY("a-null",
        constant uint *p[2]={nullptr,d+i};
        if(a[i]&8u) p[0]=c+i; else p[1]=nullptr;
        constant uint *q=p[(i>>2)&1u];
        o[i]=q?*q:b[i];),
    TEST("a-byte-offset",KERNEL "{device const uint *p[3]={a,b,a+32};"
        "device const uchar *q=(device const uchar *)p[c[i]%3];"
        "q+=4*i+(d[i]&3u); o[i]=uint(q[0])|(uint(q[4])<<8);}",
        const uint *p[]={a,b,a+32};
        const uint8_t *q=(const uint8_t *)p[c[i]%3]+4*i+(d[i]&3u);
        o[i]=q[0]|(q[4]<<8);),

    // B. Both address spaces expose the same eight-element windows.
#define BARRIER "threadgroup_barrier(mem_flags::mem_threadgroup);"
#define PRIVATE_WINDOW "uint x[8],y[8]; for(uint j=0;j<8;j++){x[j]=a[i+j]; y[j]=b[i+j];}" \
                       "typedef thread uint *Ptr;"
#define TILE_WINDOW "threadgroup uint s[512],t[512];" \
                    "s[i]=a[i]; t[i]=b[i]; s[i+256]=a[i+256]; t[i+256]=b[i+256];" BARRIER \
                    "typedef threadgroup const uint *Ptr; Ptr x=s+i,y=t+i;"
#define WINDOWS(label,...) \
    TEST("b-thread-" label,KERNEL "{" PRIVATE_WINDOW #__VA_ARGS__ "}", \
         typedef const uint *Ptr; Ptr x=a+i,y=b+i; __VA_ARGS__), \
    TEST("b-tile-" label,KERNEL "{" TILE_WINDOW #__VA_ARGS__ "}", \
         typedef const uint *Ptr; Ptr x=a+i,y=b+i; __VA_ARGS__)
    WINDOWS("ifelse",
        Ptr p[2];
        if(c[i]&8u){p[0]=x+1;p[1]=y+2;} else {p[0]=y+3;p[1]=x+4;}
        o[i]=p[(i>>1)&1u][i%4];),
    WINDOWS("switch",
        struct Sample {Ptr p; uint slot;};
        struct Sample z;
        switch(i%3){
            case 0:z.p=x; z.slot=6; break;
            case 1:z.p=y; z.slot=5; break;
            default:z.p=x+1; z.slot=2;
        }
        o[i]=z.p[z.slot];),
    WINDOWS("loop",
        Ptr p=x;
        for(uint j=0;j<(i&7u);j++) p=(p[j]&32u)?x:y;
        o[i]=p[7];),
    WINDOWS("nested",
        Ptr p=y;
        for(uint v=0;v<3;v++) for(uint u=0;u<4;u++){
            if(p[u]&8u) continue;
            if(p[u]&16u) break;
            p=(p[u]&64u)?x+v:y+u;
        }
        o[i]=p[i%5];),
    WINDOWS("early",
        Ptr p=x+(i&3u);
        if(*p&32u){o[i]=p[4];return;}
        p=y+(*p&7u); o[i]=*p;),
    WINDOWS("ternary",
        Ptr p=(i&1u)?&x[2]:&y[3];
        o[i]=p[d[i]&3u];),
    WINDOWS("swap",
        Ptr p=x+1,q=y+2;
        if(c[i]&4u){Ptr tmp=p;p=q;q=tmp;}
        o[i]=p[1]^q[3];),
    WINDOWS("cursor",
        Ptr p=(i&8u)?x:y;
        uint sum=0;
        for(uint j=0;j<=(i%6);j++){sum=7u*sum+*p; ++p;}
        o[i]=sum+*p;),
    WINDOWS("compare",
        Ptr p=(i&1u)?x+2:y+1;
        Ptr q=(c[i]&8u)?y+1:x+2;
        o[i]=p==q?p[4]:q[1];),
    WINDOWS("null",
        Ptr p=(c[i]&4u)?x+i%8:nullptr;
        o[i]=p?*p:y[6];),
    TEST("b-thread-member", "struct V{uint lo,hi;};" KERNEL
        "{V v[2]={{a[i],b[i]},{c[i],d[i]}}; thread uint *p=&v[i&1u].hi;"
        "if(i&4u) p=&v[(i+1)&1u].lo; *p+=i; o[i]=v[0].lo+3*v[0].hi+7*v[1].lo+11*v[1].hi;}",
        o[i]=a[i]+3*b[i]+7*c[i]+11*d[i]+i*((i&4)?((i&1)?1:7):((i&1)?11:3));),
    TEST("b-tile-member","struct Pair{uint key,value;};" KERNEL
        "{threadgroup Pair v[256]; v[i].key=a[i]; v[i].value=b[i];" BARRIER
        "threadgroup uint *p=(i&2u)?&v[i^37u].key:&v[255-i].value; o[i]=*p;}",
        o[i]=(i&2)?a[i^37]:b[255-i];),
#undef WINDOWS
#undef PRIVATE_WINDOW
#undef TILE_WINDOW


    // C. Preserve call boundaries even when the optimizer sees both sides.
#define NI "__attribute__((noinline)) "
#define SPAN "struct Span{device const uint *p; uint n;};"
    TEST("c-pass",NI "uint tap(device const uint *p,uint j){return p[j]+3*p[j+1];}"
        KERNEL "{o[i]=tap((i&1u)?a:b,i);}",
        const uint *p=(i&1)?a:b; o[i]=p[i]+3*p[i+1];),
    TEST("c-return",NI "device const uint *row(device const uint *p,device const uint *q,uint j)"
        "{if(j&2u)return p+13; return q+j;}" KERNEL "{o[i]=row(a,b,i)[i];}",
        o[i]=(i&2)?a[13+i]:b[2*i];),
    TEST("c-constant-ref",NI "constant uint &pick(constant uint &x,constant uint &y,uint j)"
        "{return (j&8u)?x:y;}" KERNEL "{o[i]=pick(c[i],d[i^31u],a[i]);}",
        o[i]=(a[i]&8)?c[i]:d[i^31];),
    TEST("c-out-ref",NI "void split(uint v,thread uint &lo,thread uint &hi){lo=v&65535u;hi=v>>16;}"
        KERNEL "{uint x=0,y=0;split(a[i],x,y);o[i]=(x<<16)|y;}",
        o[i]=(a[i]<<16)|(a[i]>>16);),
    TEST("c-value","struct Pixel{uint r,g,b;};" NI
        "Pixel grade(Pixel p,uint scale){p.g+=p.r*scale;p.b^=p.g;return p;}"
        KERNEL "{Pixel p={a[i],b[i],c[i]};Pixel q=grade(p,i);o[i]=q.b+p.g;}",
        o[i]=(c[i]^(b[i]+a[i]*i))+b[i];),
    TEST("c-span-ref",SPAN NI "uint readAt(thread const Span &s,uint j){return s.p[j%s.n];}"
        KERNEL "{Span s;if(i&1u){s.p=a+i;s.n=37;}else{s.p=b+i;s.n=23;}o[i]=readAt(s,c[i]);}",
        o[i]=(i&1)?a[i+c[i]%37]:b[i+c[i]%23];),
    TEST("c-span-value",SPAN NI "Span advanceSpan(Span s,uint step){s.p+=step;s.n-=step;return s;}"
        KERNEL "{Span s={a+i,64};Span r=advanceSpan(s,i&31u);o[i]=r.p[d[i]%r.n]^s.p[2];}",
        uint j=i&31; o[i]=a[i+j+d[i]%(64-j)]^a[i+2];),
    TEST("c-pointer-array","struct Table{device const uint *p[3];};" NI
        "void replaceAt(thread Table &t,uint j,device const uint *v){t.p[j]=v;}"
        KERNEL "{Table t={{a,b,a+7}};replaceAt(t,i%3,b+13);o[i]=t.p[(i>>2)%3][i];}",
        const uint *p[]={a,b,a+7}; p[i%3]=b+13; o[i]=p[(i>>2)%3][i];),
    TEST("c-weights","struct Filter{uint taps[5];};" NI
        "uint sampleAt(Filter f,uint j){return f.taps[j]*5u+f.taps[(j+2)%5];}"
        KERNEL "{Filter f={{a[i],b[i],c[i],d[i],a[i+1]}};o[i]=sampleAt(f,i%5);}",
        uint v[]={a[i],b[i],c[i],d[i],a[i+1]}; o[i]=5*v[i%5]+v[(i+2)%5];),
    TEST("c-tile-ref",NI "void update(threadgroup uint &v,uint j){v=v*3u+j;}"
        KERNEL "{threadgroup uint v[256];v[i]=a[i];update(v[i],b[i]);" BARRIER "o[i]=v[i^17u];}",
        uint j=i^17; o[i]=a[j]*3+b[j];),
    TEST("c-template","template<int N> " NI
        "uint fold(device const uint *p){return *p+17u*fold<N-1>(p+1);}"
        "template<> " NI "uint fold<1>(device const uint *p){return *p;}"
        KERNEL "{o[i]=fold<6>(((i&4u)?a:b)+i);}",
        const uint *p=(i&4)?a:b; uint v=0;
        for(int j=5;j>=0;j--) v=p[i+j]+17*v;
        o[i]=v;),
#undef SPAN
#undef NI


    // D. Index-based CPU walks are independent of GPU address construction.
#define ARG_KERNEL "kernel void k(device uint *o [[buffer(0)]],constant Args &g [[buffer(1)]]," INDEX
#define INDIRECT(label,src,...) ENTRY("d-" label,src,4,Indirect, \
    const uint *p[]={a,b,c,d}; (void)p; __VA_ARGS__)
#define TABLE "struct Args{device const uint *p[4];};" ARG_KERNEL
#define GRAPH "struct Node{device const uint *data; device const Node *next,*left,*right;};" \
              "struct Args{device const uint *p[4];device const Node *root;};" ARG_KERNEL
    INDIRECT("fields","struct Args{device const uint *x,*y,*z,*w;};" ARG_KERNEL
        "{o[i]=(i&1u)?g.y[i]+g.z[i^17u]:g.w[i]-g.x[255-i];}",
        o[i]=(i&1)?b[i]+c[i^17]:d[i]-a[255-i];),
    INDIRECT("array",TABLE "{o[i]=g.p[(i>>2)&3u][i];}",
        o[i]=p[(i>>2)&3][i];),
    INDIRECT("gather",TABLE "{uint k=g.p[1][i];o[i]=g.p[k>>30][k&511u];}",
        o[i]=p[b[i]>>30][b[i]&511];),
    INDIRECT("local",TABLE "{device const uint *q[2];"
        "if(i&1u){q[0]=g.p[2]+7;q[1]=g.p[3]+2;}else{q[0]=g.p[1]+9;q[1]=g.p[0]+6;}"
        "o[i]=q[(i>>1)&1u][i];}",
        const uint *v[]={b+9,c+7,a+6,d+2}; o[i]=v[i%4][i];),
    INDIRECT("two-level",GRAPH "{o[i]=g.root[i%31].data[i];}",
        uint j=i%31; o[i]=p[j%4][i+j];),
    INDIRECT("three-level",GRAPH "{device const Node *n=g.root+i%15;"
        "o[i]=((i&4u)?n->left:n->right)->data[i];}",
        uint j=2*(i%15)+((i&4)?1:2); o[i]=p[j%4][i+j];),
    INDIRECT("list",GRAPH "{device const Node *n=g.root+i%31;uint v=0;"
        "for(uint j=0;j<31 && n!=nullptr;j++){v=33u*v+n->data[i];n=n->next;}o[i]=v;}",
        uint v=0; for(uint j=i%31;j<31;j++) v=33*v+p[j%4][i+j]; o[i]=v;),
    INDIRECT("tree",GRAPH "{device const Node *n=g.root;uint v=0;"
        "for(uint h=0;h<5 && n!=nullptr;h++){v=17u*v+n->data[i];n=(i&(1u<<h))?n->right:n->left;}"
        "o[i]=v;}",
        uint v=0,j=0;
        for(uint h=0;h<5;h++){v=17*v+p[j%4][i+j];j=2*j+1+((i>>h)&1);}
        o[i]=v;),
    INDIRECT("leaf",GRAPH "{device const Node *n=g.root+i%31;"
        "o[i]=n->right?n->right->data[i]:n->data[255-i];}",
        uint j=i%31,k=j<15?2*j+2:j; o[i]=p[k%4][k+(j<15?i:255-i)];),
    INDIRECT("node-bytes",GRAPH "{device const uchar *q=(device const uchar *)g.root[i%31].data;"
        "o[i]=uint(q[4*i+1])+(uint(q[4*i+3])<<8);}",
        uint j=i%31,v=p[j%4][j+i]; o[i]=((v>>8)&255)|((v>>24)<<8);),
#undef INDIRECT
#undef ARG_KERNEL
#undef TABLE
#undef GRAPH


    // E. The records below have no padding. Check every byte of each store.
#define RECORD_IO "kernel void k(device R *o [[buffer(0)]],device const R *a [[buffer(1)]]," \
                  "constant R *c [[buffer(3)]]," INDEX
#define COPY_RECORD(n,fields) ROW("e-copy-" #n,"struct R{" fields "};" \
        "static_assert(sizeof(R)==" #n ",\"stride\");" RECORD_IO \
        "{threadgroup R tile[256];R tmp=c[i];if(i&2u)tmp=a[i];" \
        "tile[i]=tmp;" BARRIER "R item=tile[i^37u];o[i]=item;}",n, \
        uint j=i^37; memcpy((uint8_t *)o+n*i,(const uint8_t *)((j&2)?a:c)+n*j,n);)
    COPY_RECORD(3,"uchar v[3];"),
    COPY_RECORD(5,"uchar v[3];uchar x,y;"),
    COPY_RECORD(6,"ushort u,v,w;"),
    COPY_RECORD(7,"uchar tag;uchar v[5];uchar tail;"),
    COPY_RECORD(12,"uint key;ushort u,v;uchar color[4];"),
    COPY_RECORD(20,"uint key;uchar v[5];uchar rgb[3];uint x,y;"),
    ROW("e-clear-7","struct R{uchar data[7];};" RECORD_IO
        "{R r={};if(i&1u) r=c[i];r.data[i%7]=a[i].data[2];o[i]=r;}",7,
        uint8_t *r=(uint8_t *)o+7*i;
        if(i&1) memcpy(r,(const uint8_t *)c+7*i,7);
        r[i%7]=((const uint8_t *)a)[7*i+2];),
    ROW("e-packed-float3","struct R{uint tag;packed_float3 p;uint tail;};"
        "kernel void k(device R *o [[buffer(0)]]," INPUTS INDEX
        "{R r;r.tag=a[i];r.p=packed_float3(float(i)+0.5f,float(2*i),-float(i+1));"
        "r.tail=d[i];o[i]=r;}",20,
        float v[]={i+0.5f,2*i,-(float)(i+1)};
        o[5*i]=a[i]; memcpy(o+5*i+1,v,12); o[5*i+4]=d[i];),
    ROW("e-packed-odd","struct __attribute__((packed)) R{uchar id0;ushort n;ulong value;uchar id1;};"
        "static_assert(sizeof(R)==12,\"stride\");"
        "kernel void k(device uint *o [[buffer(0)]],device const R *a [[buffer(1)]]," INDEX
        "{R r=a[i];o[3*i]=uint(r.id0)|(uint(r.n)<<8)|(uint(r.id1)<<24);"
        "o[3*i+1]=uint(r.value);o[3*i+2]=uint(r.value>>32);}",12,
        const uint8_t *v=(const uint8_t *)a+12*i;
        memcpy(o+3*i,v,3); ((uint8_t *)o)[12*i+3]=v[11]; memcpy(o+3*i+1,v+3,8);),
    TEST("e-union",KERNEL "{uchar4 v=as_type<uchar4>(a[i]);"
        "ushort2 u=as_type<ushort2>(v.zxwy);o[i]=uint(u.x)+(uint(u.y)<<16);}",
        uint v=a[i]; o[i]=((v>>16)&255)|((v&255)<<8)|((v>>8)&0xff0000u)|((v&0xff00u)<<16);),
    TEST("e-bool","struct R{bool enable;uchar tag;bool active;uchar level;};" KERNEL
        "{threadgroup R tile[256];R r={(i&1u)!=0,uchar(a[i]),(b[i]&8u)!=0,uchar(d[i]>>16)};"
        "tile[i]=r;" BARRIER "R q=tile[i^13u];o[i]=uint(q.enable)|(uint(q.tag)<<8)|"
        "(uint(q.active)<<16)|(uint(q.level)<<24);}",
        uint j=i^13;
        o[i]=(j&1)|((a[j]&255)<<8)|(((b[j]>>3)&1)<<16)|((d[j]&0xff0000u)<<8);),
    ENTRY("e-byte-store","kernel void k(device uchar *o [[buffer(0)]]," INPUTS INDEX
        "{uint j=4*i+(i&3u);o[j]^=uchar(0xa7);}",4,InPlace,
        o[i]=a[i]^(0xa7u<<(8*(i&3)));),
    ENTRY("e-short-store","kernel void k(device ushort *o [[buffer(0)]]," INPUTS INDEX
        "{uint j=2*i+((i>>2)&1u);o[j]^=ushort(0x7d13);}",4,InPlace,
        o[i]=a[i]^(0x7d13u<<(16*((i>>2)&1)));),
#undef COPY_RECORD
#undef RECORD_IO


    // F. All lanes reach every barrier, including both sides of a tile update.
    TEST("f-scan",KERNEL "{threadgroup uint s[256];s[i]=a[i];" BARRIER
        "for(uint step=1;step<256;step*=2){uint v=s[i]+(i>=step?s[i-step]:0u);"
        BARRIER "s[i]=v;" BARRIER "}o[i]=s[i];}",
        uint v=0; for(uint j=0;j<=i;j++) v+=a[j]; o[i]=v;),
#define RELAXED "memory_order_relaxed"
    TEST("f-histogram",KERNEL "{threadgroup atomic_uint bins[256];"
        "atomic_store_explicit(bins+i,b[i]," RELAXED ");" BARRIER
        "for(uint j=0;j<4;j++) atomic_fetch_add_explicit(bins+((a[i]>>(8*j))&255u),1u,"
        RELAXED ");" BARRIER "o[i]=atomic_load_explicit(bins+i," RELAXED ");}",
        uint v=b[i];
        for(uint j=0;j<256;j++) for(uint k=0;k<32;k+=8) v+=((a[j]>>k)&255)==i;
        o[i]=v;),
    TEST("f-sort-256",KERNEL "{threadgroup uint s[256];s[i]=a[i];" BARRIER
        "for(uint span=2;span<=256;span*=2)for(uint step=span/2;step;step/=2){"
        "uint x=s[i],y=s[i^step];bool low=((i&span)==0)==((i&step)==0);"
        BARRIER "s[i]=low?min(x,y):max(x,y);" BARRIER "}o[i]=s[i];}",
        uint rank=0; for(uint j=0;j<256;j++) rank+=a[j]<a[i]; o[rank]=a[i];),
    TEST("f-rotate",KERNEL "{threadgroup uint s[256];s[i]=a[i];" BARRIER
        "for(uint j=1;j<=9;j++){uint x=s[(i+j)&255u];" BARRIER
        "s[i]=x+17u*j;" BARRIER "}o[i]=s[i];}",
        o[i]=a[(i+45)&255]+17*45;),
    TEST("f-struct","struct Entry{uint key;uint payload[3];};" KERNEL
        "{threadgroup Entry t[256];Entry v={a[i],{b[i],c[i],d[i]}};t[i]=v;" BARRIER
        "Entry q=t[255-i];o[i]=q.key^q.payload[i%3];}",
        const uint *p[]={b,c,d};o[i]=a[255-i]^p[i%3][255-i];),

    // A permutation gives each atomic a single updater so even the old value is exact.
#define ATOMIC_BODY "{threadgroup atomic_uint t[256];atomic_store_explicit(t+i,a[i]," RELAXED ");" \
                    BARRIER "uint j=i^91u;"
#define ATOMIC_TEST(name,op,value) ROW("f-" name,KERNEL ATOMIC_BODY \
        "o[2*i]=" #op "(t+j,b[i]," RELAXED ");" BARRIER \
        "o[2*i+1]=atomic_load_explicit(t+j," RELAXED ");}",8, \
        uint x=a[i^91],y=b[i];o[2*i]=x;o[2*i+1]=(value);)
    ATOMIC_TEST("add",atomic_fetch_add_explicit,x+y),
    ATOMIC_TEST("sub",atomic_fetch_sub_explicit,x-y),
    ATOMIC_TEST("min",atomic_fetch_min_explicit,MIN(x,y)),
    ATOMIC_TEST("max",atomic_fetch_max_explicit,MAX(x,y)),
    ATOMIC_TEST("and",atomic_fetch_and_explicit,x&y),
    ATOMIC_TEST("or",atomic_fetch_or_explicit,x|y),
    ATOMIC_TEST("xor",atomic_fetch_xor_explicit,x^y),
    ATOMIC_TEST("exchange",atomic_exchange_explicit,y),
    ROW("f-compare-exchange",KERNEL ATOMIC_BODY
        "uint old=a[j]^(i&1u);bool ok;"
        "do{ok=atomic_compare_exchange_weak_explicit(t+j,&old,b[i]," RELAXED "," RELAXED ");}"
        "while(!ok && (i&1u)==0 && old==a[j]);"
        "o[3*i]=old;o[3*i+1]=uint(ok);o[3*i+2]=atomic_load_explicit(t+j," RELAXED ");}",12,
        uint x=a[i^91];o[3*i]=x;o[3*i+1]=!(i&1);o[3*i+2]=(i&1)?x:b[i];),
#undef ATOMIC_TEST
#undef ATOMIC_BODY
#undef RELAXED


    // G. Divergent loop exits, back edges and merges.
    SHARED_BODY("g-multiple-exits",
        uint j=0,v=b[i];
        while(j<29){
            uint q=a[i+j];
            if((q&31u)==7u) break;
            v+=q;
            if((v>>28)==3u){v^=c[i];break;}
            if(j++==(d[i]&15u)){v+=17u;break;}
        }
        o[i]=v^j;),
    SHARED_BODY("g-fallthrough",
        uint v=a[i];
        for(uint j=0;j<13;j++){
            switch((b[i+j]>>8)&3u){
                case 0:v+=c[i+j];
                case 1:v^=d[i];break;
                case 2:continue;
                default:v-=j;
            }
            v*=33u;
        }
        o[i]=v;),
    SHARED_BODY("g-variable-count",
        uint v=c[i];
        for(uint j=0;j<i;j++) v=(v^a[j])*16777619u;
        o[i]=v;),
    SHARED_BODY("g-live-out",
        uint best=a[i],pos=0,j=1;
        for(;j<1+(b[i]&31u);j++){
            if(a[i+j]<best){best=a[i+j];pos=j;}
            if(best<0x09000000u) break;
        }
        o[i]=c[i+pos]+best*j;),
    SHARED_BODY("g-nested",
        uint v=d[i];
        for(uint layer=0;layer<3;layer++) for(uint y=0;y<4;y++){
            if((v>>y)&1u) continue;
            for(uint x=0;x<5;x++){
                uint q=a[i+20*layer+5*y+x];
                if(q&64u){
                    for(uint k=0;k<3;k++){
                        if(v&2u){v^=q+k;break;}
                        v=5u*v+b[x+k];
                    }
                }else v+=q;
            }
        }
        o[i]=v;),
    SHARED_BODY("g-return",
        uint v=c[i];
        for(uint y=0;y<4;y++) for(uint x=0;x<7;x++){
            uint q=a[i+7*y+x];
            if((q>>26)==(i&63u)){o[i]=v^q;return;}
            v+=q*13u;
        }
        o[i]=v+b[i];),
    SHARED_BODY("g-do-continue",
        uint v=a[i],j=0;
        do{
            uint q=b[i+j++];
            if(q&32u) continue;
            v=(v^q)+j;
        }while(j<(c[i]&31u));
        o[i]=v+j;),
    SHARED_BODY("g-search",
        uint lo=0,hi=256,key=a[i]&65535u;
        while(lo<hi){
            uint mid=(lo+hi)/2;
            if(mid*mid<key) lo=mid+1; else hi=mid;
        }
        o[i]=b[lo]+lo;),
    SHARED_BODY("g-recurrence",
        uint u=a[i],v=b[i];
        for(uint k=0;k<(d[i]&63u);k++){
            uint next=u+v;
            u=(next&16u)?v:u^c[k];v=next;
        }
        o[i]=u+3u*v;),
    SHARED_BODY("g-short-circuit",
        uint pos=i,v=d[i];
        for(uint k=0;k<17;k++){
            if((a[i+k]&4u) && (b[++pos]&8u)) v+=c[pos];
            else if((v&16u) || (d[++pos]&1u)) v^=a[pos];
        }
        o[i]=v+b[pos];),


    // H. Function specialization changes both control flow and the bound resources.
    TEST("h-palette","struct Color{uint rgb;ushort gain,bias;};"
        "constant Color palette[5]={{17,3,91},{29,7,53},{43,11,31},{67,13,19},{89,23,5}};"
        KERNEL "{constant Color &p=palette[a[i]%5];o[i]=p.rgb+p.gain*b[i]+p.bias*i;}",
        const uint rgb[]={17,29,43,67,89},gain[]={3,7,11,13,23},bias[]={91,53,31,19,5};
        uint j=a[i]%5;o[i]=rgb[j]+gain[j]*b[i]+bias[j]*i;),
    TEST("h-lookup","constant uchar lut[8]={211,17,93,28,161,45,137,61};"
        KERNEL "{uint j=lut[c[i]&7u];o[i]=a[i+j]^uint(lut[(j>>3)&7u]);}",
        const uint lut[]={211,17,93,28,161,45,137,61};
        uint j=lut[c[i]&7];o[i]=a[i+j]^lut[(j>>3)&7];),
#define OPTIONAL "constant bool enabled [[function_constant(0)]];" \
        "kernel void k(device uint *o [[buffer(0)]],device const uint *a [[buffer(1)]]," \
        "device const uint *b [[buffer(2),function_constant(enabled)]]," INDEX \
        "{uint v=a[i];if(enabled)v+=b[i^23u]*3u;o[i]=v;}"
    ENTRY("h-enabled",OPTIONAL,4,FeatureOn,o[i]=a[i]+3*b[i^23];),
    ENTRY("h-disabled",OPTIONAL,4,FeatureOff,o[i]=a[i];),
#undef OPTIONAL

    // Each column starts five units after its predecessor. All products and
    // sums fit in the exact integer range of float, even after reassociation.
#define V2(n) "float2(" #n "," #n "+1)"
#define V3(n) "float3(" #n "," #n "+1," #n "+2)"
#define V4(n) "float4(" #n "," #n "+1," #n "+2," #n "+3)"
#define COLS2(v) v(1) "," v(6)
#define COLS3(v) COLS2(v) "," v(11)
#define COLS4(v) COLS3(v) "," v(16)
#define MATRIX(cols,rows) ROW("h-matrix-" #cols "x" #rows, \
        "constant float" #cols "x" #rows " m=float" #cols "x" #rows "(" COLS##cols(V##rows) ");" \
        KERNEL "{float" #cols " v;for(uint j=0;j<" #cols ";j++)v[j]=float(a[i+j]&1023u);" \
        "float" #rows " y=m*v;for(uint r=0;r<" #rows ";r++)o[i*" #rows "+r]=uint(y[r]);}", \
        4*rows,for(uint r=0;r<rows;r++) for(uint j=0;j<cols;j++) \
            o[i*rows+r]+=(1+5*j+r)*(a[i+j]&1023);)
    MATRIX(2,2), MATRIX(2,3), MATRIX(2,4),
    MATRIX(3,2), MATRIX(3,3), MATRIX(3,4),
    MATRIX(4,2), MATRIX(4,3), MATRIX(4,4),
#undef MATRIX
#undef COLS2
#undef COLS3
#undef COLS4
#undef V2
#undef V3
#undef V4

    // Compare each operation independently, including both halves of 64-bit results.
#define INTEGER(bits,type,host,mslX,mslY,cpuX,cpuY) ROW("h-u" #bits, \
        "typedef " #type " T;kernel void k(device T *o [[buffer(0)]]," INPUTS INDEX \
        "{T x=" mslX ",y=" mslY ";uint s=i%" #bits ";T divisor=T((y>>(" #bits "/2))|1u);" \
        "o[7*i]=T(x<<s);o[7*i+1]=T(x>>s);o[7*i+2]=T(x/divisor);" \
        "o[7*i+3]=popcount(x);o[7*i+4]=clz(T(x|1u));o[7*i+5]=mulhi(x,y);" \
        "o[7*i+6]=addsat(x,y);}",7*sizeof(host), \
        uint64_t x=(host)(cpuX),y=(host)(cpuY),limit=(host)-1;uint s=i%bits; \
        host values[]={(host)(x<<s),(host)(x>>s),(host)(x/((y>>(bits/2))|1)), \
            (host)__builtin_popcountll(x),(host)(__builtin_clzll(x|1)-(64-bits)), \
            (host)(((__uint128_t)x*y)>>bits),(host)(x>limit-y?limit:x+y)}; \
        memcpy((uint8_t *)o+i*sizeof values,values,sizeof values);)
    INTEGER(8,uchar,uint8_t,"uchar(a[i])","uchar(b[i]>>8)",a[i],b[i]>>8),
    INTEGER(16,ushort,uint16_t,"ushort(a[i])","ushort(b[i]>>16)",a[i],b[i]>>16),
    INTEGER(64,ulong,uint64_t,"(ulong(a[i])<<32)|ulong(c[i])","(ulong(b[i])<<32)|ulong(d[i])",
            ((uint64_t)a[i]<<32)|c[i],((uint64_t)b[i]<<32)|d[i]),
#undef INTEGER

};
#undef device
#undef constant
#undef nullptr

static void cases(void) {
    _Static_assert(sizeof suite/sizeof *suite>=80,"incomplete conformance suite");
    for(size_t i=0;i<sizeof suite/sizeof *suite;i++)
        test(suite[i].name,^{runCase(&suite[i]);});
}
