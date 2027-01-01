// mpsgraph_single: one operation on one Float16 tensor, every operation in its own process, three ways to run it. mpsgraph_single [op mode]
#import <MetalPerformanceShadersGraph/MetalPerformanceShadersGraph.h>
#include <sys/wait.h>
#include <unistd.h>
static const char *ops[] = { "relu", "leaky", "sigmoid", "tanh", "clamp", "max0", "softmax", "abs", "sqrt", "add", "relu(x+0)", "relu rank2", "relu 4D 1x8x8x16", "relu no dimension", "sigmoid no dimension", "add no dimension" };
enum { N = sizeof ops/sizeof *ops };
static int one(int o, int mode, MPSDataType t) { @autoreleasepool {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [d newCommandQueue]; MPSGraph *g = [MPSGraph new];
  NSArray *sh = o >= 13 ? @[] : o == 11 ? @[@4,@8] : o == 12 ? @[@1,@8,@8,@16] : @[@9]; int n = o >= 13 ? 1 : o == 11 ? 32 : o == 12 ? 1024 : 9;
  MPSGraphTensor *x = [g placeholderWithShape:sh dataType:t name:nil], *y = nil, *z = [g constantWithScalar:0 dataType:t];
  switch (o) { case 14: y = [g sigmoidWithTensor:x name:nil]; break; case 15: y = [g additionWithPrimaryTensor:x secondaryTensor:x name:nil]; break; case 13: case 0: case 11: case 12: y = [g reLUWithTensor:x name:nil]; break; case 1: y = [g leakyReLUWithTensor:x alpha:0.25 name:nil]; break; case 2: y = [g sigmoidWithTensor:x name:nil]; break;
    case 3: y = [g tanhWithTensor:x name:nil]; break; case 4: y = [g clampWithTensor:x minValueTensor:z maxValueTensor:[g constantWithScalar:0.5 dataType:t] name:nil]; break;
    case 5: y = [g maximumWithPrimaryTensor:x secondaryTensor:z name:nil]; break; case 6: y = [g softMaxWithTensor:x axis:0 name:nil]; break; case 7: y = [g absoluteWithTensor:x name:nil]; break;
    case 8: y = [g squareRootWithTensor:[g absoluteWithTensor:x name:nil] name:nil]; break; case 9: y = [g additionWithPrimaryTensor:x secondaryTensor:x name:nil]; break;
    default: y = [g reLUWithTensor:[g additionWithPrimaryTensor:x secondaryTensor:z name:nil] name:nil]; }
  id<MTLBuffer> b = [d newBufferWithLength:4096 options:0]; for (int i = 0; i < n; i++) { float v = (i % 9 - 4) * 0.25f; if (t == MPSDataTypeFloat16) ((_Float16 *)b.contents)[i] = v; else ((float *)b.contents)[i] = v; }
  MPSGraphTensorData *in = [[MPSGraphTensorData alloc] initWithMTLBuffer:b shape:sh dataType:t], *r = nil; MPSGraphDevice *gd = [MPSGraphDevice deviceWithMTLDevice:d];
  if (mode == 0) r = [g runWithMTLCommandQueue:q feeds:@{x:in} targetTensors:@[y] targetOperations:nil][y];
  else if (mode == 1) { MPSCommandBuffer *c = [MPSCommandBuffer commandBufferFromCommandQueue:q]; r = [g encodeToCommandBuffer:c feeds:@{x:in} targetTensors:@[y] targetOperations:nil executionDescriptor:nil][y]; [c commit]; [c waitUntilCompleted]; }
  else { MPSGraphExecutable *e = [g compileWithDevice:gd feeds:@{x:[[MPSGraphShapedType alloc] initWithShape:sh dataType:t]} targetTensors:@[y] targetOperations:nil compilationDescriptor:nil]; r = [e runWithMTLCommandQueue:q inputsArray:@[in] resultsArray:nil executionDescriptor:nil][0]; }
  char raw[4096] = {0}; [[r mpsndarray] readBytes:raw strideBytes:nil]; float s = 0, w = 0; for (int i = 0; i < n; i++) { float v = (i % 9 - 4) * 0.25f, a = t == MPSDataTypeFloat16 ? ((_Float16 *)raw)[i] : ((float *)raw)[i];
    float e = o == 0 || (o >= 10 && o < 14) || o == 5 ? fmaxf(v, 0) : o == 1 ? (v > 0 ? v : v*.25f) : o == 2 || o == 14 ? 1/(1+expf(-v)) : o == 3 ? tanhf(v) : o == 4 ? fminf(fmaxf(v,0),.5f) : o == 7 ? fabsf(v) : o == 8 ? sqrtf(fabsf(v)) : o == 9 || o == 15 ? 2*v : a; s = fmaxf(s, fabsf(a - e)); w += a; }
  return s > 0.004f ? 2 : 0; } }
int main(int c, char **v) {
  if (c > 2) return one(atoi(v[1]), atoi(v[2]), c > 3 ? MPSDataTypeFloat32 : MPSDataTypeFloat16);
  int bad = 0, from = c > 1 ? atoi(v[1]) : 0; printf("%-20s queue   MPSCommandBuffer  executable | Float32\n", "Float16");
  for (int o = from; o < N; o++) { printf("%-20s", ops[o]); for (int m = 0; m < 4; m++) { fflush(stdout); pid_t p = fork(); if (!p) { char a[8], b[8]; snprintf(a, 8, "%d", o); snprintf(b, 8, "%d", m % 3); freopen("/dev/null", "w", stderr); if (m == 3) execl(v[0], v[0], a, b, "f", NULL); else execl(v[0], v[0], a, b, NULL); _exit(9); }
      int st; waitpid(p, &st, 0); int ok = WIFEXITED(st) && !WEXITSTATUS(st); bad += !ok; printf(" %-10s", ok ? "ok" : WIFSIGNALED(st) ? "ABORT" : "WRONG"); } printf("\n"); }
  printf("%d of %d bad\n", bad, N*4); return bad != 0; }
