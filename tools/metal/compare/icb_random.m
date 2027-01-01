// run: 1 120
// run: 2 120
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <err.h>

enum { MaxCmd = 256, Slots = 64*64, Rows = 64, Stride = 256, Runs = 5, Probe = 56,
       MaxBytes = 16*1024*1024 };
typedef uint32_t U;
typedef struct { U a,b,c,d; } Value;
#define CMD_FIELDS int row, frag, pipe, n, instances, baseInstance, start, width, indexRow, baseVertex, group, memory, barrier;
typedef struct { CMD_FIELDS } Cmd;
enum { Empty, Single, Twice, Reset };
typedef struct { Cmd first, last; int mode; } Entry;
typedef struct { int start, count; } Run;
static Entry table[MaxCmd], source[MaxCmd], edited[MaxCmd];
static Run copyFrom, clearRange, optimize;
static int copyTo;
static Run runs[Runs];
static Cmd parent;
static U data[Rows][64], indices[Rows][64];
static Value expected[Slots], actual[Slots];
static int seq, model, broken, verbose, compute, count, inheritBuf, inheritPipe;
static int gpuFill, gpuRange;
static uint64_t seed, state;
static MTLIndirectCommandBufferDescriptor *desc;
_Static_assert(sizeof(Value)==16 && sizeof(Entry)==27*4 && sizeof data[0]==Stride, "MSL layout");
_Static_assert(sizeof data<=MaxBytes && sizeof indices<=MaxBytes && sizeof table<=MaxBytes &&
               sizeof actual<=MaxBytes && Stride+sizeof(MTLIndirectCommandBufferExecutionRange)<=MaxBytes,
               "buffer limit");
#define CHECK(test) do { if (!(test)) errx(2,"SEQ=%d seed=%llu check: %s",seq,seed,#test); } while (0)

static int pick(int n) {
    state ^= state >> 12;
    state ^= state << 25;
    state ^= state >> 27;
    return (state * 2685821657736338717ull) % n;
}

static void descriptor(void) {
    desc = [MTLIndirectCommandBufferDescriptor new];
    desc.inheritBuffers = inheritBuf;
    desc.inheritPipelineState = inheritPipe;
    if (compute) {
        desc.commandTypes = pick(2) ? MTLIndirectCommandTypeConcurrentDispatch :
                                      MTLIndirectCommandTypeConcurrentDispatchThreads;
        desc.maxKernelBufferBindCount = inheritBuf ? 0 : 2+pick(3);
    } else {
        desc.commandTypes = (MTLIndirectCommandType[]){MTLIndirectCommandTypeDraw,
            MTLIndirectCommandTypeDrawIndexed,MTLIndirectCommandTypeDraw|MTLIndirectCommandTypeDrawIndexed}[pick(3)];
        desc.maxVertexBufferBindCount = inheritBuf ? 0 : 1+pick(3);
        desc.maxFragmentBufferBindCount = inheritBuf ? 0 : 1+pick(3);
    }
    if (verbose) printf("types=%lu maxV=%lu maxF=%lu maxK=%lu\n",desc.commandTypes,
                        desc.maxVertexBufferBindCount,desc.maxFragmentBufferBindCount,
                        desc.maxKernelBufferBindCount);
}

static Cmd command(void) {
    Cmd c = {0};
    c.row = pick(Rows);
    c.frag = pick(Rows);
    c.pipe = pick(2);
    c.instances = 1;
    if (compute) {
        c.group = 1+pick(8);
        c.n = c.group*(1+pick(6));
        c.memory = 32+16*pick(5);
        c.barrier = 1;
    } else {
        c.n = 1+pick(4);
        c.instances = 1+pick(2);
        c.baseInstance = pick(24);
        c.start = pick(48);
        if (desc.commandTypes==MTLIndirectCommandTypeDrawIndexed ||
            (desc.commandTypes & MTLIndirectCommandTypeDrawIndexed && pick(2))) {
            c.width = pick(2) ? 4 : 2;
            c.indexRow = pick(Rows);
            c.baseVertex = (pick(2)?1:-1)*(1+pick(6));
        }
    }
    return c;
}

static void printCmd(Cmd c) {
    printf(" row=%d frag=%d pipe=%d n=%d",c.row,c.frag,c.pipe,c.n);
    if (compute) printf(" group=%d memory=%d barrier=%d",c.group,c.memory,c.barrier);
    else printf(" instances=%d baseI=%d start=%d width=%d indexRow=%d baseV=%d",
                c.instances,c.baseInstance,c.start,c.width,c.indexRow,c.baseVertex);
}

static void generate(void) {
    state = seed ^ (0x9e3779b97f4a7c15ull*(seq+1));
    if (!state) state = 1;
    compute = pick(2);
    count = 1+pick(MaxCmd);
    inheritBuf = pick(2);
    inheritPipe = pick(2);
    gpuFill = pick(2);
    descriptor();
    for (int r=0; r<Rows; r++) {
        data[r][0] = r%48;
        for (int j=1; j<64; j++) data[r][j] = pick(INT_MAX);
        // The two halves store separate, non-repeating index lists.
        for (int j=0; j<4; j++) {
            U v = 8+8*j+pick(8);
            memcpy((char *)indices[r]+2*j,&v,2);
            indices[r][32+j] = 8+8*j+pick(8);
        }
    }
    parent = command();
    if (verbose) {
        printf("seed=%llu SEQ=%d %s count=%d gpuFill=%d inheritBuf=%d inheritPipe=%d stride=%d parent",
               seed,seq,compute?"compute":"render",count,gpuFill,inheritBuf,inheritPipe,Stride);
        printCmd(parent); puts("");
        for (int r=0; r<Rows; r++) {
            printf("row %d data",r);
            for (int j=0; j<64; j++) printf(" %x",data[r][j]);
            if (!compute) {
                printf(" indices16");
                for (int j=0; j<4; j++) printf(" %u",(indices[r][j/2]>>(16*(j%2)))&65535);
                printf(" indices32");
                for (int j=0; j<4; j++) printf(" %u",indices[r][32+j]);
            }
            puts("");
        }
    }
    copyFrom.count = pick(2) ? 1+pick(count) : 0;
    copyFrom.start = pick(count-copyFrom.count+1);
    copyTo = pick(count-copyFrom.count+1);
    clearRange.start = pick(count);
    clearRange.count = pick(2) ? 1+pick(count-clearRange.start) : 0;
    optimize.start = pick(count);
    optimize.count = pick(2) ? 1+pick(count-optimize.start) : 0;
    int writers[Rows] = {0};
    int buffers = copyFrom.count ? 2 : 1;
    for (int b=0; b<buffers; b++) for (int i=0; i<count; i++) {
        Entry *e = b ? &source[i] : &table[i];
        int choice = pick(8);
        e->mode = choice<3 ? (int[]){Empty,Twice,Reset}[choice] : Single;
        e->first = command();
        e->last = command();
        if (compute) {
            e->first.barrier = pick(2);
            if (e->mode==Reset) e->last.barrier = 0;
            if (e->mode==Single || e->mode==Twice) writers[data[e->last.row][0]]++;
        }
    }
    for (int b=0; b<buffers; b++) for (int i=0; i<count; i++) {
        Entry *e = b ? &source[i] : &table[i];
        // A unique row cannot conflict even after copying into the other ICB.
        if (compute && !inheritBuf && writers[data[e->last.row][0]]==1) e->last.barrier = 0;
        if (verbose) {
            printf("%s[%d] %s",b?"src":"dst",i,((const char *[]){"empty","single","twice","reset"})[e->mode]);
            if (e->mode==Twice) { printCmd(e->first); printf(" ->"); }
            if (e->mode) printCmd(e->last);
            puts("");
        }
    }
    if (verbose) printf("copy %d+%d to %d reset %d+%d optimize %d+%d\n",copyFrom.start,
                        copyFrom.count,copyTo,clearRange.start,clearRange.count,optimize.start,optimize.count);
    int start = pick(count);
    runs[0] = (Run){0,pick(2)?count:1+pick(count)};
    runs[1] = (Run){start,0};
    runs[2] = (Run){start,1+pick(MIN(64,count-start))};
    runs[3] = runs[2];
    start = pick(count);
    runs[4] = (Run){start,1+pick(MIN(64,count-start))};
    gpuRange = pick(2);
    if (verbose) for (int i=0; i<Runs; i++)
        printf("probe %d then %s start=%d count=%d\n",Probe+i,
               i<Runs-1?"direct":gpuRange?"GPU range":"CPU range",runs[i].start,runs[i].count);
    if (verbose) printf("probe %d\n",Probe+Runs);
}

static int vertex(Cmd c, int j) {
    if (!c.width) return c.start+j;
    U v = 0;
    int width = broken==4 && c.baseVertex>0 ? 2 : c.width;
    CHECK((U)c.indexRow<Rows && (width==2 || width==4) && (j+1)*width<=Stride/2);
    memcpy(&v,(char *)indices[c.indexRow]+(c.width==4?128:0)+width*j,width);
    return (int)v+c.baseVertex;
}

static int points, threads;

static void checkCmd(Cmd c) {
    CHECK((U)c.pipe<2 && (U)c.row<Rows && (U)c.frag<Rows && c.n>0 && c.n<64);
    if (compute) {
        CHECK(c.group>0 && c.n%c.group==0 && c.group*4<=c.memory && c.memory%16==0);
        CHECK(c.instances==1 && data[c.row][0]<Probe);
    } else {
        CHECK(c.baseInstance>=0 && c.instances>0 && c.baseInstance+c.instances<64);
        for (int j=0; j<c.n; j++) CHECK((U)vertex(c,j)<63);
    }
}

static void checkRange(Run r) {
    CHECK((U)r.start<=count && (U)r.count<=count-r.start);
}

static void writeCmd(Cmd c) {
    checkCmd(c);
    if (compute) threads += c.n;
    else points += c.n*c.instances;
    U *in = data[c.row];
    for (int i=0; i<c.instances; i++) for (int j=0; j<c.n; j++) {
        if (compute) {
            int slot = (c.n>=Probe?c.n:in[0])*64+j;
            expected[slot] = (Value){in[j+1],j,j/c.group,(c.pipe<<24)|(c.group<<16)|c.n};
        } else {
            int v = vertex(c,j), inst = c.baseInstance+i;
            expected[inst*64+v] = (Value){in[v+1],data[c.frag][inst+1],v+(inst<<8),1+c.pipe};
        }
    }
}

static void forward(void) {
    CHECK(count>0 && count<=MaxCmd);
    checkRange(copyFrom);
    checkRange((Run){copyTo,copyFrom.count});
    checkRange(clearRange);
    checkRange(optimize);
    int buffers = copyFrom.count ? 2 : 1;
    points = 0;
    threads = gpuFill*buffers*count+gpuRange;
    for (int b=0; b<buffers; b++) for (int i=0; i<count; i++) {
        Entry e = b ? source[i] : table[i];
        if (e.mode==Twice) checkCmd(e.first);
        if (e.mode) checkCmd(e.last);
    }
    memcpy(edited,table,count*sizeof(Entry));
    memcpy(edited+copyTo,source+copyFrom.start,copyFrom.count*sizeof(Entry));
    memset(edited+clearRange.start,0,clearRange.count*sizeof(Entry));
    memset(expected,0,sizeof expected);
    for (int r=0; r<=Runs; r++) {
        Cmd probe = parent;
        probe.width = 0;
        probe.start = 0;
        probe.instances = probe.group = 1;
        probe.baseInstance = Probe+r;
        probe.n = compute ? Probe+r : 1;
        writeCmd(probe);
        if (r==Runs) break;
        Run run = runs[r];
        checkRange(run);
        int ordered[Rows] = {0};
        int swap = -2;
        if (broken==8 && compute && r==Runs-1) {
            for (int j=run.count-2; j>=0; j--) {
                Entry *a = edited+run.start+j, *b = a+1;
                if (a->mode==Empty || a->mode==Reset || b->mode==Empty || b->mode==Reset) continue;
                if (inheritBuf || data[a->last.row][0]==data[b->last.row][0]) {
                    swap = j;
                    break;
                }
            }
        }
        for (int j=0; j<run.count; j++) {
            int i = run.start+j;
            if (broken==6) i = j;
            if (j==swap) i++;
            if (j==swap+1) i--;
            Entry e = edited[i];
            if (e.mode==Empty || (e.mode==Reset && broken!=5)) continue;
            Cmd c = e.last;
            if (inheritBuf || broken==7) { c.row = parent.row; c.frag = parent.frag; }
            if (inheritPipe) c.pipe = parent.pipe;
            if (broken==1) c.row = (c.row+1)%Rows;
            if (broken==2) c.baseInstance++;
            if (broken==3 && c.width) c.baseVertex = 0;
            if (compute && !broken) {
                U row = data[c.row][0];
                CHECK(!ordered[row] || (ordered[row]==1 && c.barrier));
                ordered[row] = c.barrier ? 1 : -1;
            }
            writeCmd(c);
        }
    }
    CHECK(points<=4096 && threads<=65536);
    if (verbose) printf("%d points %d threads\n",points,threads);
}

static Value backwards(int slot) {
    int x = slot%64, y = slot/64;
    if (y>=Probe && y<=Probe+Runs) {
        if (compute && x<y) return (Value){data[parent.row][1+x],x,x,parent.pipe*16777216+65536+y};
        if (!compute && !x) return (Value){data[parent.row][1],data[parent.frag][1+y],256*y,parent.pipe+1};
        return (Value){0};
    }
    for (int r=Runs-1; r>=0; r--) {
        Run run = runs[r];
        for (int i=run.start+run.count-1; i>=run.start; i--) {
            if (i>=clearRange.start && i<clearRange.start+clearRange.count) continue;
            const Entry *e = i>=copyTo && i<copyTo+copyFrom.count ?
                             source+copyFrom.start+(i-copyTo) : table+i;
            if (e->mode!=Single && e->mode!=Twice) continue;
            const Cmd *c = &e->last;
            int p = inheritPipe ? parent.pipe : c->pipe;
            const U *in = data[inheritBuf ? parent.row : c->row];
            if (compute) {
                if (x<c->n && y==in[0])
                    return (Value){in[1+x],x,x/c->group,p*16777216+c->group*65536+c->n};
            } else if (y>=c->baseInstance && y<c->baseInstance+c->instances) {
                for (int j=c->n-1; j>=0; j--) {
                    int v = c->start+j;
                    if (c->width==2) v = ((indices[c->indexRow][j/2]>>(16*(j%2)))&65535)+c->baseVertex;
                    if (c->width==4) v = indices[c->indexRow][32+j]+c->baseVertex;
                    if (v==x) return (Value){in[1+x],data[inheritBuf?parent.frag:c->frag][1+y],
                                            x+256*y,p+1};
                }
            }
        }
    }
    return (Value){0};
}

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLRenderPipelineState> renderPS[2];
static id<MTLComputePipelineState> computePS[2];
static id<MTLBuffer> input, indexBuf, output;
static id<MTLIndirectCommandBuffer> icb;
static id<MTLComputePipelineState> fillPS[2], rangePS;
static id<MTLArgumentEncoder> args[2];

#define STRINGIFY(...) @#__VA_ARGS__
#define MSL(...) STRINGIFY(__VA_ARGS__)
static NSString *shader(void) {
    return @"#include <metal_stdlib>\n#if __has_include(<metal_command_buffer>)\n#include <metal_command_buffer>\n#endif\n" MSL(
    using namespace metal;
    constant uint variant [[function_constant(0)]];
    struct Point {
        float4 pos [[position]];
        float size [[point_size]];
        uint4 color [[flat]];
    };
    vertex Point pointVS(device const uint *in [[buffer(0)]],
                         uint v [[vertex_id]], uint i [[instance_id]]) {
        Point p;
        p.pos = float4((float(v)+0.5f)/32-1, 1-(float(i)+0.5f)/32, 0, 1);
        p.size = 1;
        p.color = uint4(in[v+1],0,v+(i<<8),variant+1);
        return p;
    }
    fragment uint4 pointFS(Point p [[stage_in]], device const uint *in [[buffer(0)]]) {
        uint4 color = p.color;
        color.y = in[1+(color.z>>8)];
        return color;
    }
    kernel void writeGrid(device const uint *in [[buffer(0)]], device uint4 *out [[buffer(1)]],
                          threadgroup uint *tmp [[threadgroup(0)]],
                          uint t [[thread_position_in_grid]], uint l [[thread_position_in_threadgroup]],
                          uint g [[threadgroup_position_in_grid]], uint size [[threads_per_threadgroup]],
                          uint n [[threads_per_grid]]) {
        tmp[l] = in[1+t];
        threadgroup_barrier(mem_flags::mem_threadgroup);
        out[(n>=56?n:in[0])*64+t] = uint4(tmp[l],t,g,(variant<<24)|(size<<16)|n);
    }
    kernel void writeRange(device uint2 *dst [[buffer(0)]], constant uint2 &range [[buffer(1)]]) {
        *dst = range;
    }
    struct Cmd { CMD_FIELDS };
    struct Entry { Cmd first, last; int mode; };
    struct DrawArgs {
        command_buffer cmds [[id(0)]];
        render_pipeline_state p0 [[id(1)]], p1 [[id(2)]];
    };
    struct GridArgs {
        command_buffer cmds [[id(0)]];
        compute_pipeline_state p0 [[id(1)]], p1 [[id(2)]];
    };
    kernel void fillDraw(constant DrawArgs &a [[buffer(0)]], device const Entry *tab [[buffer(1)]],
                         device uint *in [[buffer(2)]], device uint *idx [[buffer(3)]],
                         constant uint4 &flags [[buffer(4)]], uint i [[thread_position_in_grid]]) {
        Entry e = tab[i];
        if (!e.mode) return;
        render_command cmd(a.cmds,i);
        for (int pass=e.mode==2 ? 0 : 1; pass<=1; pass++) {
            Cmd c = pass ? e.last : e.first;
            if (!flags.x) {
                if (c.pipe) cmd.set_render_pipeline_state(a.p1);
                else cmd.set_render_pipeline_state(a.p0);
            }
            if (!flags.y) {
                cmd.set_vertex_buffer(in+c.row*64,0);
                cmd.set_fragment_buffer(in+c.frag*64,0);
            }
            device uint *base = idx+c.indexRow*64;
            if (c.width==2)
                cmd.draw_indexed_primitives(primitive_type::point,c.n,(device ushort *)base,
                                            c.instances,c.baseVertex,c.baseInstance);
            else if (c.width==4)
                cmd.draw_indexed_primitives(primitive_type::point,c.n,base+32,
                                            c.instances,c.baseVertex,c.baseInstance);
            else cmd.draw_primitives(primitive_type::point,c.start,c.n,c.instances,c.baseInstance);
            if (!pass || e.mode==3) cmd.reset();
        }
    }
    kernel void fillGrid(constant GridArgs &a [[buffer(0)]], device const Entry *tab [[buffer(1)]],
                         device uint *in [[buffer(2)]], device uint4 *out [[buffer(3)]],
                         constant uint4 &flags [[buffer(4)]], uint i [[thread_position_in_grid]]) {
        Entry e = tab[i];
        if (!e.mode) return;
        compute_command cmd(a.cmds,i);
        for (int pass=e.mode==2 ? 0 : 1; pass<=1; pass++) {
            Cmd c = pass ? e.last : e.first;
            if (!flags.x) {
                if (c.pipe) cmd.set_compute_pipeline_state(a.p1);
                else cmd.set_compute_pipeline_state(a.p0);
            }
            if (!flags.y) {
                cmd.set_kernel_buffer(in+c.row*64,0);
                cmd.set_kernel_buffer(out,1);
            }
            cmd.set_threadgroup_memory_length(c.memory,0);
            cmd.set_barrier();
            if (!c.barrier) cmd.clear_barrier();
            uint3 size = uint3(c.group,1,1);
            if (flags.z) cmd.concurrent_dispatch_threads(uint3(c.n,1,1),size);
            else cmd.concurrent_dispatch_threadgroups(uint3(c.n/c.group,1,1),size);
            if (!pass || e.mode==3) cmd.reset();
        }
    }
    );
}

static void setup(void) {
    device = MTLCreateSystemDefaultDevice();
    queue = [device newCommandQueue];
    if (!queue) errx(2,"no Metal queue");
    NSError *error = nil;
    id<MTLLibrary> lib = [device newLibraryWithSource:shader() options:nil error:&error];
    if (!lib) errx(2,"shader: %s",error.description.UTF8String);
    for (U p=0; p<2; p++) {
        MTLFunctionConstantValues *values = [MTLFunctionConstantValues new];
        [values setConstantValue:&p type:MTLDataTypeUInt atIndex:0];
        MTLRenderPipelineDescriptor *r = [MTLRenderPipelineDescriptor new];
        r.supportIndirectCommandBuffers = YES;
        r.vertexFunction = [lib newFunctionWithName:@"pointVS" constantValues:values error:&error];
        r.fragmentFunction = [lib newFunctionWithName:@"pointFS"];
        r.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Uint;
        if (r.vertexFunction && r.fragmentFunction)
            renderPS[p] = [device newRenderPipelineStateWithDescriptor:r error:&error];
        if (!renderPS[p]) errx(2,"render pipeline: %s",error.description.UTF8String);
        MTLComputePipelineDescriptor *k = [MTLComputePipelineDescriptor new];
        k.supportIndirectCommandBuffers = YES;
        k.computeFunction = [lib newFunctionWithName:@"writeGrid" constantValues:values error:&error];
        if (k.computeFunction)
            computePS[p] = [device newComputePipelineStateWithDescriptor:k options:0 reflection:nil error:&error];
        if (!computePS[p]) errx(2,"compute pipeline: %s",error.description.UTF8String);
    }
    for (int i=0; i<3; i++) {
        id<MTLFunction> f = [lib newFunctionWithName:i==2?@"writeRange":i?@"fillGrid":@"fillDraw"];
        if (i<2) args[i] = [f newArgumentEncoderWithBufferIndex:0];
        MTLComputePipelineDescriptor *d = [MTLComputePipelineDescriptor new];
        d.computeFunction = f;
        d.supportIndirectCommandBuffers = YES;
        id<MTLComputePipelineState> ps = f ? [device newComputePipelineStateWithDescriptor:d options:0 reflection:nil error:&error] : nil;
        if (!ps || (i<2 && !args[i])) errx(2,"helper pipeline: %s",error.description.UTF8String);
        if (i==2) rangePS = ps;
        else fillPS[i] = ps;
    }
}

static void encode(int i, Cmd c) {
    if (compute) {
        id<MTLIndirectComputeCommand> cmd = [icb indirectComputeCommandAtIndex:i];
        if (!inheritPipe) [cmd setComputePipelineState:computePS[c.pipe]];
        if (!inheritBuf) {
            [cmd setKernelBuffer:input offset:c.row*Stride atIndex:0];
            [cmd setKernelBuffer:output offset:0 atIndex:1];
        }
        [cmd setThreadgroupMemoryLength:c.memory atIndex:0];
        [cmd setBarrier];
        if (!c.barrier) [cmd clearBarrier];
        MTLSize size = MTLSizeMake(c.group,1,1);
        if (desc.commandTypes==MTLIndirectCommandTypeConcurrentDispatch)
            [cmd concurrentDispatchThreadgroups:MTLSizeMake(c.n/c.group,1,1) threadsPerThreadgroup:size];
        else [cmd concurrentDispatchThreads:MTLSizeMake(c.n,1,1) threadsPerThreadgroup:size];
    } else {
        id<MTLIndirectRenderCommand> cmd = [icb indirectRenderCommandAtIndex:i];
        if (!inheritPipe) [cmd setRenderPipelineState:renderPS[c.pipe]];
        if (!inheritBuf) {
            [cmd setVertexBuffer:input offset:c.row*Stride atIndex:0];
            [cmd setFragmentBuffer:input offset:c.frag*Stride atIndex:0];
        }
        if (c.width)
            [cmd drawIndexedPrimitives:MTLPrimitiveTypePoint indexCount:c.n
                 indexType:c.width==2?MTLIndexTypeUInt16:MTLIndexTypeUInt32 indexBuffer:indexBuf
                 indexBufferOffset:c.indexRow*Stride+(c.width==4?128:0) instanceCount:c.instances
                 baseVertex:c.baseVertex baseInstance:c.baseInstance];
        else [cmd drawPrimitives:MTLPrimitiveTypePoint vertexStart:c.start vertexCount:c.n
                   instanceCount:c.instances baseInstance:c.baseInstance];
    }
}

static void fillCPU(const Entry *entries) {
    for (int i=0; i<count; i++) {
        Entry e = entries[i];
        if (!e.mode) continue;
        encode(i,e.mode==Twice ? e.first : e.last);
        if (e.mode==Twice || e.mode==Reset) {
            if (compute) [[icb indirectComputeCommandAtIndex:i] reset];
            else [[icb indirectRenderCommandAtIndex:i] reset];
        }
        if (e.mode==Twice) encode(i,e.last);
    }
}

static void fillGPU(id<MTLCommandBuffer> cb, const Entry *entries) {
    id<MTLArgumentEncoder> a = args[compute];
    CHECK(a.encodedLength>0 && a.encodedLength<=MaxBytes);
    id<MTLBuffer> ab = [device newBufferWithLength:a.encodedLength options:MTLResourceStorageModeShared];
    id<MTLBuffer> tab = [device newBufferWithBytes:entries length:count*sizeof(Entry) options:MTLResourceStorageModeShared];
    if (!ab || !tab) errx(2,"fill buffers SEQ=%d seed=%llu",seq,seed);
    [a setArgumentBuffer:ab offset:0];
    [a setIndirectCommandBuffer:icb atIndex:0];
    for (int p=0; p<2; p++) {
        if (compute) [a setComputePipelineState:computePS[p] atIndex:p+1];
        else [a setRenderPipelineState:renderPS[p] atIndex:p+1];
    }
    U flags[] = {inheritPipe,inheritBuf,desc.commandTypes==MTLIndirectCommandTypeConcurrentDispatchThreads,0};
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
    [enc setComputePipelineState:fillPS[compute]];
    [enc useResource:icb usage:MTLResourceUsageWrite];
    [enc setBuffer:ab offset:0 atIndex:0];
    [enc setBuffer:tab offset:0 atIndex:1];
    [enc setBuffer:input offset:0 atIndex:2];
    [enc setBuffer:compute?output:indexBuf offset:0 atIndex:3];
    [enc setBytes:flags length:sizeof flags atIndex:4];
    [enc dispatchThreadgroups:MTLSizeMake(count,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
    [enc endEncoding];
}

static void fill(id<MTLCommandBuffer> cb, const Entry *entries) {
    icb = [device newIndirectCommandBufferWithDescriptor:desc maxCommandCount:count options:0];
    if (!icb) errx(2,"ICB allocation SEQ=%d seed=%llu",seq,seed);
    CHECK(icb.allocatedSize<=MaxBytes);
    [icb resetWithRange:NSMakeRange(0,count)];
    if (gpuFill) fillGPU(cb,entries);
    else fillCPU(entries);
}

static void execute(id<MTLCommandBuffer> cb) {
    Run last = runs[Runs-1];
    MTLIndirectCommandBufferExecutionRange range = MTLIndirectCommandBufferExecutionRangeMake(last.start,last.count);
    id<MTLBuffer> ranges = [device newBufferWithLength:Stride+sizeof range options:MTLResourceStorageModeShared];
    if (!ranges) errx(2,"range buffer SEQ=%d seed=%llu",seq,seed);
    if (gpuRange) {
        id<MTLComputeCommandEncoder> w = [cb computeCommandEncoder];
        [w setComputePipelineState:rangePS];
        [w setBuffer:ranges offset:Stride atIndex:0];
        [w setBytes:&range length:sizeof range atIndex:1];
        [w dispatchThreadgroups:MTLSizeMake(1,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
        [w endEncoding];
    } else memcpy((char *)ranges.contents+Stride,&range,sizeof range);

    id<MTLTexture> target = nil;
    id<MTLComputeCommandEncoder> k = nil;
    id<MTLRenderCommandEncoder> r = nil;
    if (compute) {
        memset(output.contents,0,sizeof actual);
        k = [cb computeCommandEncoder];
        [k setComputePipelineState:computePS[parent.pipe]];
        [k setBuffer:input offset:parent.row*Stride atIndex:0];
        [k setBuffer:output offset:0 atIndex:1];
        [k setThreadgroupMemoryLength:parent.memory atIndex:0];
        [k useResource:input usage:MTLResourceUsageRead];
        [k useResource:output usage:MTLResourceUsageWrite];
    } else {
        MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Uint
                                                    width:64 height:64 mipmapped:NO];
        td.usage = MTLTextureUsageRenderTarget;
        td.storageMode = MTLStorageModePrivate;
        target = [device newTextureWithDescriptor:td];
        if (!target) errx(2,"render target SEQ=%d seed=%llu",seq,seed);
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = target;
        pass.colorAttachments[0].loadAction = MTLLoadActionClear;
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0,0,0,0);
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        r = [cb renderCommandEncoderWithDescriptor:pass];
        [r setRenderPipelineState:renderPS[parent.pipe]];
        [r setVertexBuffer:input offset:parent.row*Stride atIndex:0];
        [r setFragmentBuffer:input offset:parent.frag*Stride atIndex:0];
        [r useResource:input usage:MTLResourceUsageRead stages:MTLRenderStageVertex|MTLRenderStageFragment];
        [r useResource:indexBuf usage:MTLResourceUsageRead stages:MTLRenderStageVertex];
    }
    id enc = compute ? (id)k : (id)r;
    if (!enc) errx(2,"encoder SEQ=%d seed=%llu",seq,seed);
    // Bind once so each ordinary operation observes the state left by the preceding range.
    for (int i=0; i<=Runs; i++) {
        if (compute) [k dispatchThreadgroups:MTLSizeMake(Probe+i,1,1) threadsPerThreadgroup:MTLSizeMake(1,1,1)];
        else [r drawPrimitives:MTLPrimitiveTypePoint vertexStart:0 vertexCount:1 instanceCount:1 baseInstance:Probe+i];
        if (i==Runs) break;
        if (compute) [k memoryBarrierWithScope:MTLBarrierScopeBuffers];
        if (i==Runs-1) [enc executeCommandsInBuffer:icb indirectBuffer:ranges indirectBufferOffset:Stride];
        else [enc executeCommandsInBuffer:icb withRange:NSMakeRange(runs[i].start,runs[i].count)];
        if (compute) [k memoryBarrierWithScope:MTLBarrierScopeBuffers];
    }
    [enc endEncoding];
    if (target) {
        id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
        [blit copyFromTexture:target sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
               sourceSize:MTLSizeMake(64,64,1) toBuffer:output destinationOffset:0
               destinationBytesPerRow:64*sizeof(Value) destinationBytesPerImage:sizeof actual];
        [blit endEncoding];
    }
}

static void gpu(void) {
    input = [device newBufferWithBytes:data length:sizeof data options:MTLResourceStorageModeShared];
    indexBuf = [device newBufferWithBytes:indices length:sizeof indices options:MTLResourceStorageModeShared];
    output = [device newBufferWithLength:sizeof actual options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [queue commandBuffer];
    if (!input || !indexBuf || !output || !cb) errx(2,"allocation SEQ=%d seed=%llu",seq,seed);
    id<MTLIndirectCommandBuffer> src = nil;
    if (copyFrom.count) {
        fill(cb,source);
        src = icb;
    }
    fill(cb,table);
    if (src || clearRange.count || optimize.count) {
        id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
        if (src) [blit copyIndirectCommandBuffer:src sourceRange:NSMakeRange(copyFrom.start,copyFrom.count)
                                     destination:icb destinationIndex:copyTo];
        if (clearRange.count) [blit resetCommandsInBuffer:icb withRange:NSMakeRange(clearRange.start,clearRange.count)];
        if (optimize.count) [blit optimizeIndirectCommandBuffer:icb withRange:NSMakeRange(optimize.start,optimize.count)];
        [blit endEncoding];
    }
    execute(cb);
    [cb commit];
    [cb waitUntilCompleted];
    if (cb.status!=MTLCommandBufferStatusCompleted)
        errx(2,"SEQ=%d ./icbgen %llu 1: %s",seq,seed,cb.error.description.UTF8String);
    memcpy(actual,output.contents,sizeof actual);
}

static int run(void) {
    generate();
    forward();
    if (model) for (int i=0; i<Slots; i++) actual[i] = backwards(i);
    else gpu();
    for (int i=0; i<Slots; i++) {
        Value a = expected[i], b = actual[i];
        if (memcmp(&a,&b,sizeof a)) {
            printf("BAD SEQ=%d ./icbgen %s",seq,broken?"-broken ":model?"-model ":"");
            if (broken) printf("%d ",broken);
            printf("%llu 1 %s slot=%d expected=%x,%x,%x,%x got=%x,%x,%x,%x\n",
                   seed,compute?"compute":"render",i,a.a,a.b,a.c,a.d,b.a,b.b,b.c,b.d);
            return 1;
        }
    }
    return 0;
}

static uint64_t number(const char *s, uint64_t max) {
    char *end;
    errno = 0;
    uint64_t v = strtoull(s,&end,0);
    if (*s<'0' || *s>'9' || *end || errno || v>max) errx(2,"invalid number: %s",s);
    return v;
}

int main(int argc, char **argv) { @autoreleasepool {
    int i = 1;
    if (i<argc && !strcmp(argv[i],"-model")) { model = 1; i++; }
    else if (i+1<argc && !strcmp(argv[i],"-broken")) {
        broken = number(argv[i+1],8);
        if (!broken) errx(2,"-broken expects 1..8");
        model = 1; i += 2;
    }
    if (argc!=i+2) errx(2,"usage: icbgen [-model | -broken k] seed count");
    seed = number(argv[i],UINT64_MAX);
    int n = number(argv[i+1],INT_MAX);
    if (!n) errx(2,"positive count required");
    verbose = getenv("SEQ")!=NULL;
    int first = verbose ? number(getenv("SEQ"),INT_MAX-1) : 0;
    if (verbose) n = 1;
    if (!model) setup();
    int bad = 0;
    for (seq=first; seq<first+n; seq++) @autoreleasepool { bad += run(); }
    printf("DONE %d sequences, %d bad\n",n,bad);
    return bad!=0;
} }
