// lost_module <plain|full|lock|disk|damage> <store folder> [pipelines]: a kernel without a required threadgroup size, dispatched with six sizes
// after the shader store has lost the module the driver wants to build those sizes from. Every thread must report the size it was asked for.
#import <Metal/Metal.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <mach/mach.h>
#include <fcntl.h>
static id<MTLDevice> d; static id<MTLLibrary> lib; static NSString *dir;
static id<MTLComputePipelineState> make(uint32_t f) {
    MTLFunctionConstantValues *v = [MTLFunctionConstantValues new]; [v setConstantValue:&f type:MTLDataTypeUInt atIndex:0];
    NSError *e = nil; id<MTLFunction> fn = [lib newFunctionWithName:@"k" constantValues:v error:&e];
    id<MTLComputePipelineState> p = fn ? [d newComputePipelineStateWithFunction:fn error:&e] : nil;
    if (!p) { printf("no pipeline: %s\n", e.description.UTF8String); exit(2); }
    return p;
}
static off_t size_of(NSString *n) { struct stat s; return stat([dir stringByAppendingPathComponent:n].fileSystemRepresentation, &s) ? 0 : s.st_size; }
static double mb(void) { task_vm_info_data_t i; mach_msg_type_number_t n = TASK_VM_INFO_COUNT; task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&i, &n); return i.phys_footprint / 1048576.0; }
int main(int c, char **a) { @autoreleasepool {
    if (c < 3) return 2;
    setbuf(stdout, NULL);
    NSString *mode = @(a[1]); dir = @(a[2]); const int N = c > 3 ? atoi(a[3]) : 4;
    setenv("NVMTL_FSCACHE_RW_DIR", a[2], 1); if ([mode isEqual:@"full"]) setenv("NVMTL_FSCACHE_MAX_MB", "1", 1);
    int go[2]; pipe(go); pid_t kid = 0;
    if ([mode isEqual:@"lock"] && !(kid = fork())) {   // another process that holds the writer's lock from the signal on
        char b; close(go[1]); read(go[0], &b, 1);
        int fd = open([dir stringByAppendingPathComponent:@"functions.list"].fileSystemRepresentation, O_RDWR);
        if (fd < 0 || flock(fd, LOCK_EX)) _exit(1);
        read(go[0], &b, 1); _exit(0);                  // until the parent ends
    }
    close(go[0]);
    d = MTLCreateSystemDefaultDevice(); NSError *e = nil;
    lib = [d newLibraryWithSource:@"using namespace metal; constant uint f [[function_constant(0)]];\n"
        "kernel void k(device uint4 *o [[buffer(0)]], uint3 s [[threads_per_threadgroup]], uint3 t [[thread_position_in_threadgroup]],\n"
        " uint3 g [[thread_position_in_grid]], uint3 n [[threads_per_grid]]) {\n"
        " o[g.x + n.x * (g.y + n.y * g.z)] = uint4(s.x | s.y << 8 | s.z << 16, t.x | t.y << 8 | t.z << 16, f, 1u); }" options:nil error:&e];
    if (!lib) { printf("%s\n", e.description.UTF8String); return 2; }
    make(1000000); usleep(500000);                     // the store is open now
    if (kid) { write(go[1], "x", 1); usleep(200000); }
    if ([mode isEqual:@"full"]) for (uint32_t f = 0, same = 0; f < 600 && same < 3; f += 20) @autoreleasepool {
        const off_t was = size_of(@"functions.list"); for (uint32_t k = 0; k < 20; k++) make(2000000 + f + k); usleep(200000); same = size_of(@"functions.list") == was ? same + 1 : 0; }
    if ([mode isEqual:@"disk"]) { int fd = open([dir stringByAppendingPathComponent:@"fill"].fileSystemRepresentation, O_CREAT | O_WRONLY, 0600); static char z[4096]; memset(z, 7, sizeof z);
        for (int i = 0; i < 8192 && write(fd, z, sizeof z) > 0; i++) {} close(fd); }
    const double m0 = mb(); const uint64_t t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW); const off_t before = size_of(@"functions.list");
    NSMutableArray<id<MTLComputePipelineState>> *ps = [NSMutableArray new]; for (int i = 0; i < N; i++) [ps addObject:make(i + 1)];
    const double ms = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - t0) / 1e6;
    usleep(1500000); const double m1 = mb();
    printf("%s: %d pipelines %.0f ms, %.1f KB each, store list %lld -> %lld bytes\n", a[1], N, ms, (m1 - m0) * 1024 / N, (long long)before, (long long)size_of(@"functions.list"));
    if ([mode isEqual:@"damage"]) { int fd = open([dir stringByAppendingPathComponent:@"functions.data"].fileSystemRepresentation, O_RDWR); struct stat s; fstat(fd, &s);
        char z[4096]; memset(z, 0xaa, sizeof z); for (off_t o = 4096; o < s.st_size; o += 4096) pwrite(fd, z, (size_t)MIN((off_t)4096, s.st_size - o), o); close(fd); }
    static const uint32_t S[6][3] = { {1,1,1}, {8,1,1}, {4,4,1}, {64,1,1}, {3,5,2}, {16,8,1} };
    id<MTLCommandQueue> q = [d newCommandQueue]; int bad = 0;
    for (int i = 0; i < MIN(N, 4); i++) for (int k = 0; k < 6; k++) @autoreleasepool {
        const uint32_t *s = S[k], w = 2 * s[0], h = 2 * s[1], n = w * h * s[2];
        id<MTLBuffer> o = [d newBufferWithLength:n * 16 options:MTLResourceStorageModeShared]; memset(o.contents, 0, n * 16);
        id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLComputeCommandEncoder> en = [cb computeCommandEncoder];
        [en setComputePipelineState:ps[i]]; [en setBuffer:o offset:0 atIndex:0];
        [en dispatchThreadgroups:MTLSizeMake(2, 2, 1) threadsPerThreadgroup:MTLSizeMake(s[0], s[1], s[2])]; [en endEncoding]; [cb commit]; [cb waitUntilCompleted];
        const uint32_t *r = o.contents; uint32_t wrong = 0, none = 0;
        for (uint32_t g = 0; g < n; g++, r += 4) { const uint32_t x = g % w, y = g / w % h, z = g / w / h;
            none += !r[3]; wrong += r[3] && (r[0] != (s[0] | s[1] << 8 | s[2] << 16) || r[1] != (x % s[0] | (y % s[1]) << 8 | z << 16) || r[2] != (uint32_t)i + 1); }
        if (wrong || none || cb.status != MTLCommandBufferStatusCompleted) { bad++; if (i == 0) printf("  size %ux%ux%u: %u of %u threads wrong, %u never ran, status %lu\n", s[0], s[1], s[2], wrong, n, none, (unsigned long)cb.status); }
    }
    if (kid) kill(kid, SIGKILL);
    printf("%s %s: %d of %d dispatches wrong\n", bad ? "FAIL" : "PASS", a[1], bad, MIN(N, 4) * 6); return bad != 0;
} }
