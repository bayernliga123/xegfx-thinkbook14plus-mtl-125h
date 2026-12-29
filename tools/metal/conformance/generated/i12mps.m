// mps_test.m
// Build: xcrun clang -std=c11 -O2 -fobjc-arc -fno-modules -Wall -Wextra -Werror mps_test.m -framework Foundation -framework Metal -framework MetalPerformanceShaders -o mps_test
//
// Integral convention:
// https://developer.apple.com/documentation/metalperformanceshaders/mpsimageintegral
// A W x H source has a (W+1) x (H+1) destination. Output (x,y) includes
// exactly the source pixels i < x, j < y. Both image origins are zero.

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <simd/simd.h>
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>

#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

typedef id<MTLBuffer> Buf;
typedef id<MTLTexture> Tex;
typedef id<MTLCommandBuffer> CB;

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLComputePipelineState> vectorInit;
static NSString *unavailable;

static void stop(NSString *kind, NSString *reason) __attribute__((noreturn));
static void stop(NSString *kind, NSString *reason)
{
    @throw [NSException exceptionWithName:kind reason:reason userInfo:nil];
}

static void need(id object, NSString *description)
{
    if (object == nil)
        stop(@"Skip", [NSString stringWithFormat:@"%@ unavailable", description]);
}

static void compareNumber(double got, double want, NSUInteger index)
{
    // Absolute tolerance requested for FP32. GEMM, GEMV, integral, convolution
    // and LU use small dyadic inputs; box normalization can round (e.g. /9).
    // Negating <= also rejects a nonfinite result for a finite reference.
    if (!(fabs(got - want) <= 1e-4))
        stop(@"Mismatch", [NSString stringWithFormat:
            @"got %.10g want %.10g at %lu", got, want, (unsigned long)index]);
}

static void compareUInt(uint32_t got, uint32_t want, NSUInteger index)
{
    if (got != want)
        stop(@"Mismatch", [NSString stringWithFormat:
            @"got %u want %u at %lu", got, want, (unsigned long)index]);
}

static NSString *oneLine(NSString *s)
{
    return [[(s ?: @"unspecified error")
        componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
        componentsJoinedByString:@" "];
}

static Buf shared(NSUInteger bytes)
{
    Buf b = [device newBufferWithLength:bytes options:MTLResourceStorageModeShared];
    need(b, @"shared buffer");
    memset(b.contents, 0, bytes);
    return b;
}

static CB begin(void)
{
    CB cb = [queue commandBuffer];
    need(cb, @"command buffer");
    return cb;
}

static void finish(CB cb)
{
    [cb commit];
    [cb waitUntilCompleted];
    if (cb.status != MTLCommandBufferStatusCompleted)
        stop(@"Mismatch", [NSString stringWithFormat:
            @"got status %lu (%@) want %lu at 0",
            (unsigned long)cb.status, cb.error.localizedDescription ?: @"no error text",
            (unsigned long)MTLCommandBufferStatusCompleted]);
}

static void putFloat(Buf b, NSUInteger off, float x)
{
    memcpy((uint8_t *)b.contents + off, &x, sizeof x);
}

static float getFloat(Buf b, NSUInteger off)
{
    float x;
    memcpy(&x, (const uint8_t *)b.contents + off, sizeof x);
    return x;
}

static uint32_t getUInt(Buf b, NSUInteger off)
{
    uint32_t x;
    memcpy(&x, (const uint8_t *)b.contents + off, sizeof x);
    return x;
}

static MPSMatrix *matrix(NSUInteger rows, NSUInteger cols,
                         MPSDataType type, NSUInteger bufferOffset)
{
    NSUInteger stride = [MPSMatrixDescriptor rowBytesFromColumns:cols dataType:type];
    MPSMatrixDescriptor *d = [MPSMatrixDescriptor
        matrixDescriptorWithRows:rows columns:cols rowBytes:stride dataType:type];
    need(d, @"matrix descriptor");
    Buf b = shared(bufferOffset + rows * stride);
    MPSMatrix *m = [[MPSMatrix alloc] initWithBuffer:b offset:bufferOffset descriptor:d];
    need(m, @"matrix");
    return m;
}

static NSUInteger element(MPSMatrix *m, NSUInteger r, NSUInteger c)
{
    // All matrix element types used here occupy exactly four bytes.
    return m.offset + r * m.rowBytes + c * 4;
}

static void matrixPut(MPSMatrix *m, NSUInteger r, NSUInteger c, float value)
{
    putFloat(m.data, element(m, r, c), value);
}

static float matrixFloat(MPSMatrix *m, NSUInteger r, NSUInteger c)
{
    return getFloat(m.data, element(m, r, c));
}

static uint32_t matrixUInt(MPSMatrix *m, NSUInteger r, NSUInteger c)
{
    return getUInt(m.data, element(m, r, c));
}

static float pattern(NSUInteger row, NSUInteger col, unsigned salt)
{
    int v = (int)((row * 13 + col * 7 + row * col * 3 + salt * 5) % 23);
    return (float)(v - 11) * 0.25f;
}

static void fillMatrix(MPSMatrix *m, unsigned salt)
{
    for (NSUInteger r = 0; r < m.rows; ++r)
        for (NSUInteger c = 0; c < m.columns; ++c)
            matrixPut(m, r, c, pattern(r, c, salt));
}

// All four transpose combinations, with and without offsets.
// https://developer.apple.com/documentation/metalperformanceshaders/mpsmatrixmultiplication
static void gemm(unsigned test)
{
    const BOOL ta = (test & 1u) != 0, tb = (test & 2u) != 0;
    const BOOL shifted = (test & 4u) != 0;
    const NSUInteger m = 5, n = 6, k = 7;
    const NSUInteger ao = shifted ? 4 : 0, bo = shifted ? 8 : 0;
    const NSUInteger co = shifted ? 4 : 0, byteOffset = shifted ? 256 : 0;
    const double alpha = shifted ? -0.5 : 1.0, beta = shifted ? 0.25 : 0.0;

    MPSMatrix *a = matrix(ao + (ta ? k : m), ao + (ta ? m : k),
                          MPSDataTypeFloat32, byteOffset);
    MPSMatrix *b = matrix(bo + (tb ? n : k), bo + (tb ? k : n),
                          MPSDataTypeFloat32, byteOffset * 2);
    MPSMatrix *d = matrix(co + m, co + n, MPSDataTypeFloat32, byteOffset);
    fillMatrix(a, 1);
    fillMatrix(b, 2);
    fillMatrix(d, 3);

    MPSMatrixMultiplication *op = [[MPSMatrixMultiplication alloc]
        initWithDevice:device transposeLeft:ta transposeRight:tb
        resultRows:m resultColumns:n interiorColumns:k alpha:alpha beta:beta];
    need(op, @"GEMM");

    // Matrix origins are in elements, independent of the buffer byte offsets.
    // Apple documentation, retrieved 2026-12-29:
    // https://developer.apple.com/documentation/metalperformanceshaders/mpsmatrixmultiplication/2147846-leftmatrixorigin
    // https://developer.apple.com/documentation/metalperformanceshaders/mpsmatrixmultiplication/2147851-rightmatrixorigin
    op.leftMatrixOrigin = MTLOriginMake(ao, ao, 0);
    op.rightMatrixOrigin = MTLOriginMake(bo, bo, 0);
    op.resultMatrixOrigin = MTLOriginMake(co, co, 0);

    CB cb = begin();
    [op encodeToCommandBuffer:cb leftMatrix:a rightMatrix:b resultMatrix:d];
    finish(cb);

    for (NSUInteger r = 0; r < m; ++r) {
        for (NSUInteger c = 0; c < n; ++c) {
            double sum = 0;
            for (NSUInteger t = 0; t < k; ++t) {
                double av = pattern(ao + (ta ? t : r), ao + (ta ? r : t), 1);
                double bv = pattern(bo + (tb ? c : t), bo + (tb ? t : c), 2);
                sum += av * bv;
            }
            double want = alpha * sum + beta * pattern(co + r, co + c, 3);
            compareNumber(matrixFloat(d, co + r, co + c), want, r * n + c);
        }
    }
}

// MPS supplies the kernels under test. This source shader prepares the GEMV
// input vector; the CPU reference computes its values independently.
static void makeVectorPipeline(void)
{
    if (vectorInit != nil) return;
    NSString *src =
        @"#include <metal_stdlib>\n"
         "using namespace metal;\n"
         "kernel void prepare_vector(device float *v [[buffer(0)]],\n"
         "                           uint i [[thread_position_in_grid]]) {\n"
         "    v[i] = float(int((i * 3u + 1u) % 11u) - 5) * 0.25f;\n"
         "}\n";
    NSError *error = nil;
    id<MTLLibrary> lib = [device newLibraryWithSource:src options:nil error:&error];
    if (!lib)
        stop(@"Skip", [NSString stringWithFormat:@"source library unavailable: %@",
                       error.localizedDescription ?: @"no error text"]);
    id<MTLFunction> f = [lib newFunctionWithName:@"prepare_vector"];
    need(f, @"prepare_vector");
    vectorInit = [device newComputePipelineStateWithFunction:f error:&error];
    if (!vectorInit)
        stop(@"Skip", [NSString stringWithFormat:@"compute pipeline unavailable: %@",
                       error.localizedDescription ?: @"no error text"]);
}

static double vectorValue(NSUInteger i)
{
    return ((int)((i * 3 + 1) % 11) - 5) * 0.25;
}

// https://developer.apple.com/documentation/metalperformanceshaders/mpsmatrixvectormultiplication
static void gemv(unsigned test)
{
    makeVectorPipeline();
    const BOOL trans = (test & 1u) != 0;
    const NSUInteger n = (test & 2u) ? 12 : 8;
    const double alpha = (test & 2u) ? -2.0 : 1.0;
    const double beta = (test & 2u) ? 0.5 : 0.0;
    MPSMatrix *a = matrix(n, n, MPSDataTypeFloat32, 0);
    fillMatrix(a, 4);

    MPSVectorDescriptor *vd = [MPSVectorDescriptor vectorDescriptorWithLength:n
                                                                      dataType:MPSDataTypeFloat32];
    need(vd, @"vector descriptor");
    Buf xb = shared(256), yb = shared(256);
    MPSVector *x = [[MPSVector alloc] initWithBuffer:xb descriptor:vd];
    MPSVector *y = [[MPSVector alloc] initWithBuffer:yb descriptor:vd];
    need(x, @"input vector");
    need(y, @"result vector");
    for (NSUInteger i = 0; i < n; ++i)
        putFloat(yb, 4 * i, pattern(i, 0, 5));

    MPSMatrixVectorMultiplication *op = [[MPSMatrixVectorMultiplication alloc]
        initWithDevice:device transpose:trans rows:n columns:n alpha:alpha beta:beta];
    need(op, @"GEMV");

    CB cb = begin();
    id<MTLComputeCommandEncoder> ce = [cb computeCommandEncoder];
    need(ce, @"compute encoder");
    [ce setComputePipelineState:vectorInit];
    [ce setBuffer:xb offset:0 atIndex:0];
    [ce dispatchThreadgroups:MTLSizeMake(n, 1, 1)
       threadsPerThreadgroup:MTLSizeMake(1, 1, 1)];
    [ce endEncoding];
    [op encodeToCommandBuffer:cb inputMatrix:a inputVector:x resultVector:y];
    finish(cb);

    for (NSUInteger r = 0; r < n; ++r) {
        double sum = 0;
        for (NSUInteger j = 0; j < n; ++j)
            sum += pattern(trans ? j : r, trans ? r : j, 4) * vectorValue(j);
        compareNumber(getFloat(yb, 4 * r), alpha * sum + beta * pattern(r, 0, 5), r);
    }
}

static NSUInteger pitch(NSUInteger width, NSUInteger bytesPerPixel)
{
    return (width * bytesPerPixel + 255u) & ~(NSUInteger)255u;
}

static Tex texture(NSUInteger w, NSUInteger h, MTLPixelFormat fmt, BOOL writable)
{
    MTLTextureDescriptor *d = [MTLTextureDescriptor
        texture2DDescriptorWithPixelFormat:fmt width:w height:h mipmapped:NO];
    d.storageMode = MTLStorageModePrivate;
    d.usage = MTLTextureUsageShaderRead | (writable ? MTLTextureUsageShaderWrite : 0);
    Tex t = [device newTextureWithDescriptor:d];
    need(t, @"private texture");
    return t;
}

static void upload(CB cb, Buf b, NSUInteger rowBytes, Tex t)
{
    id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    need(e, @"upload encoder");
    [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:rowBytes
        sourceBytesPerImage:rowBytes * t.height
        sourceSize:MTLSizeMake(t.width, t.height, 1)
        toTexture:t destinationSlice:0 destinationLevel:0
        destinationOrigin:MTLOriginMake(0, 0, 0)];
    [e endEncoding];
}

static void download(CB cb, Tex t, Buf b, NSUInteger rowBytes)
{
    id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    need(e, @"readback encoder");
    [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
        sourceSize:MTLSizeMake(t.width, t.height, 1) toBuffer:b destinationOffset:0
        destinationBytesPerRow:rowBytes destinationBytesPerImage:rowBytes * t.height];
    [e endEncoding];
}

typedef float (^Pixel)(NSUInteger x, NSUInteger y);

// Integral 64 -> 65 crosses a pitch boundary: 256 source bytes per row,
// 512 destination bytes per row.
static void testImage(MPSUnaryImageKernel *op, NSUInteger sw, NSUInteger sh,
                      NSUInteger dw, NSUInteger dh, Pixel input, Pixel reference)
{
    NSUInteger sp = pitch(sw, sizeof(float)), dp = pitch(dw, sizeof(float));
    Buf src = shared(sp * sh), initial = shared(dp * dh), result = shared(dp * dh);
    Tex st = texture(sw, sh, MTLPixelFormatR32Float, NO);
    Tex dt = texture(dw, dh, MTLPixelFormatR32Float, YES);
    for (NSUInteger y = 0; y < sh; ++y)
        for (NSUInteger x = 0; x < sw; ++x)
            putFloat(src, y * sp + x * sizeof(float), input(x, y));

    // Distinct sentinels expose both a missed destination write (including
    // the zero border) and a missed copy. No row padding is compared.
    for (NSUInteger y = 0; y < dh; ++y)
        for (NSUInteger x = 0; x < dw; ++x) {
            putFloat(initial, y * dp + x * sizeof(float), -128.0f);
            putFloat(result,  y * dp + x * sizeof(float), -256.0f);
        }

    op.offset = (MPSOffset){0, 0, 0};
    op.clipRect = MTLRegionMake2D(0, 0, dw, dh);
    CB cb = begin();
    upload(cb, src, sp, st);
    upload(cb, initial, dp, dt);
    [op encodeToCommandBuffer:cb sourceTexture:st destinationTexture:dt];
    download(cb, dt, result, dp);
    finish(cb);

    for (NSUInteger y = 0; y < dh; ++y)
        for (NSUInteger x = 0; x < dw; ++x)
            compareNumber(getFloat(result, y * dp + x * sizeof(float)),
                          reference(x, y), y * dw + x);
}

static float sampleValue(int x, int y, int w, int h, BOOL clamp, unsigned test)
{
    if (x < 0 || y < 0 || x >= w || y >= h) {
        if (!clamp) return 0.0f;
        if (x < 0) x = 0;
        if (y < 0) y = 0;
        if (x >= w) x = w - 1;
        if (y >= h) y = h - 1;
    }
    unsigned n = ((unsigned)x * 7u + (unsigned)y * 3u +
                  (unsigned)(x * y) + test * 5u) % 29u;
    return (float)(n + 1u) / 1024.0f;
}

// https://developer.apple.com/documentation/metalperformanceshaders/mpsimagebox
static void box(unsigned test)
{
    static const int widths[] = {3, 5, 3, 5}, heights[] = {3, 3, 5, 5};
    int kw = widths[test], kh = heights[test], w = 17, h = 11;
    MPSImageBox *op = [[MPSImageBox alloc] initWithDevice:device
        kernelWidth:(NSUInteger)kw kernelHeight:(NSUInteger)kh];
    need(op, @"box");
    op.edgeMode = MPSImageEdgeModeClamp;
    testImage(op, w, h, w, h, ^float(NSUInteger x, NSUInteger y) {
        return sampleValue((int)x, (int)y, w, h, YES, test);
    }, ^float(NSUInteger x, NSUInteger y) {
        double sum = 0;
        for (int j = -kh / 2; j <= kh / 2; ++j)
            for (int i = -kw / 2; i <= kw / 2; ++i)
                sum += sampleValue((int)x + i, (int)y + j, w, h, YES, test);
        return (float)(sum / (kw * kh));
    });
}

static float weight(unsigned shape, int x, int y)
{
    // Centrosymmetric kernels: rotating the weights by 180 degrees does not
    // change the oracle, but using the wrong neighbours or edge mode does.
    if (shape == 0) {
        if (x == 0 && y == 0) return 0.5f;
        return (x == 0 || y == 0) ? 0.125f : 0.0f;
    }
    if (shape == 1) {
        if (x == 0 && y == 0) return 0.5f;
        return x != 0 && y != 0 ? 0.125f : 0.0f;
    }
    if (x == 0 && y == 0) return 0.5f;
    if (y == 0 && (x == -2 || x == 2)) return 0.1875f;
    if (x == 0 && (y == -2 || y == 2)) return 0.0625f;
    return 0.0f;
}

static void convolution(unsigned test)
{
    unsigned shape = test / 2;
    BOOL clamp = (test & 1u) != 0;
    int kw = shape == 2 ? 5 : 3, r = kw / 2, w = 19, h = 13;
    float weights[25] = {0};
    for (int j = -r; j <= r; ++j)
        for (int i = -r; i <= r; ++i)
            weights[(j + r) * kw + i + r] = weight(shape, i, j);

    MPSImageConvolution *op = [[MPSImageConvolution alloc] initWithDevice:device
        kernelWidth:(NSUInteger)kw kernelHeight:(NSUInteger)kw weights:weights];
    need(op, @"convolution");
    op.edgeMode = clamp ? MPSImageEdgeModeClamp : MPSImageEdgeModeZero;
    op.bias = 0;
    testImage(op, w, h, w, h, ^float(NSUInteger x, NSUInteger y) {
        return sampleValue((int)x, (int)y, w, h, NO, shape);
    }, ^float(NSUInteger x, NSUInteger y) {
        double sum = 0;
        for (int j = -r; j <= r; ++j)
            for (int i = -r; i <= r; ++i)
                sum += weight(shape, i, j) *
                    sampleValue((int)x + i, (int)y + j, w, h, clamp, shape);
        return (float)sum;
    });
}

// https://developer.apple.com/documentation/metalperformanceshaders/mpsimagehistogram
static void histogram(unsigned test)
{
    const BOOL alpha = (test & 1u) != 0;
    const NSUInteger w = test < 2 ? 19 : 65, h = 11 + test;
    const NSUInteger sp = pitch(w, 4), offset = test < 2 ? 0 : 256;
    MPSImageHistogramInfo info = {0};
    info.numberOfHistogramEntries = 256;
    info.histogramForAlpha = alpha;
    info.minPixelValue = (vector_float4){0, 0, 0, 0};
    info.maxPixelValue = (vector_float4){1, 1, 1, 1};
    MPSImageHistogram *op = [[MPSImageHistogram alloc] initWithDevice:device
                                                          histogramInfo:&info];
    need(op, @"histogram");
    op.zeroHistogram = YES;

    Tex t = texture(w, h, MTLPixelFormatRGBA8Unorm, NO);
    Buf src = shared(sp * h);
    NSUInteger size = [op histogramSizeForSourceFormat:t.pixelFormat];
    NSUInteger channels = alpha ? 4 : 3;
    if (size < channels * 256 * sizeof(uint32_t))
        stop(@"Mismatch", [NSString stringWithFormat:
            @"got %lu bytes want at least %lu at 0", (unsigned long)size,
            (unsigned long)(channels * 256 * sizeof(uint32_t))]);
    Buf dst = shared(offset + size);
    memset(dst.contents, 0x53, offset + size);
    uint32_t counts[4][256] = {{0}};
    uint8_t *bytes = src.contents;
    for (NSUInteger y = 0; y < h; ++y)
        for (NSUInteger x = 0; x < w; ++x)
            for (NSUInteger c = 0; c < 4; ++c) {
                // Endpoints avoid relying on how an interior bin boundary rounds.
                uint8_t v = ((x + 3*y + test) % (c + 2) == 0) ? 255 : 0;
                bytes[y * sp + 4*x + c] = v;
                ++counts[c][v];
            }
    CB cb = begin();
    upload(cb, src, sp, t);
    [op encodeToCommandBuffer:cb sourceTexture:t histogram:dst histogramOffset:offset];
    finish(cb);
    for (NSUInteger c = 0; c < channels; ++c)
        for (NSUInteger j = 0; j < 256; ++j) {
            NSUInteger i = 256*c + j;
            compareUInt(getUInt(dst, offset + i * sizeof(uint32_t)), counts[c][j], i);
        }
}

static void integral(unsigned test)
{
    static const NSUInteger widths[]  = {1, 1, 13, 7, 64, 65};
    static const NSUInteger heights[] = {1, 9,  1, 5,  9, 11};
    NSUInteger sw = widths[test], sh = heights[test];
    NSUInteger dw = sw + 1, dh = sh + 1;
    Pixel pixel = ^float(NSUInteger i, NSUInteger j) {
        if (test == 3)
            return (i == sw - 1 && j == sh - 1) ? 7.0f : 0.0f;
        if (test == 4)
            return (float)((i == sw - 1 ? 2 : 0) + (j == sh - 1 ? 3 : 0));
        return (float)(1u + ((3*i + 5*j + test) & 1u));
    };

    MPSImageIntegral *op = [[MPSImageIntegral alloc] initWithDevice:device];
    need(op, @"integral");
    testImage(op, sw, sh, dw, dh, pixel, ^float(NSUInteger x, NSUInteger y) {
        uint32_t sum = 0;
        for (NSUInteger j = 0; j < y; ++j)
            for (NSUInteger i = 0; i < x; ++i)
                sum += (uint32_t)pixel(i, j);
        return (float)sum;
    });
}

static float rankValue(NSUInteger r, NSUInteger c, unsigned test)
{
    // Multiplication by an odd number permutes the 16 residues: no ties.
    int v = (int)((c * (3 + 2 * test) + r * 7 + test) % 16);
    return (float)(v - 8) + (float)r * 0.125f;
}

// https://developer.apple.com/documentation/metalperformanceshaders/mpsmatrixfindtopk
static void topK(unsigned test)
{
    const NSUInteger rows = 5, cols = 16, k = (NSUInteger)1u << test;
    MPSMatrix *a = matrix(rows, cols, MPSDataTypeFloat32, 0);
    MPSMatrix *idx = matrix(rows, k, MPSDataTypeUInt32, 0);
    MPSMatrix *val = matrix(rows, k, MPSDataTypeFloat32, 0);
    for (NSUInteger r = 0; r < rows; ++r)
        for (NSUInteger c = 0; c < cols; ++c)
            matrixPut(a, r, c, rankValue(r, c, test));
    memset(idx.data.contents, 0xff, idx.data.length);
    for (NSUInteger r = 0; r < rows; ++r)
        for (NSUInteger j = 0; j < k; ++j)
            matrixPut(val, r, j, -128.0f);

    MPSMatrixFindTopK *op = [[MPSMatrixFindTopK alloc] initWithDevice:device
                                                  numberOfTopKValues:k];
    need(op, @"top K");
    CB cb = begin();
    [op encodeToCommandBuffer:cb inputMatrix:a resultIndexMatrix:idx resultValueMatrix:val];
    finish(cb);

    for (NSUInteger r = 0; r < rows; ++r) {
        BOOL chosen[16] = {NO}, seen[16] = {NO};
        NSUInteger order[16] = {0};
        for (NSUInteger j = 0; j < k; ++j) {
            NSUInteger best = cols;
            for (NSUInteger c = 0; c < cols; ++c)
                if (!chosen[c] && (best == cols ||
                    rankValue(r, c, test) > rankValue(r, best, test)))
                    best = c;
            chosen[best] = YES;
            order[j] = best;
        }
        for (NSUInteger j = 0; j < k; ++j) {
            uint32_t got = matrixUInt(idx, r, j);
            if (got >= cols || !chosen[got] || seen[got]) {
                NSUInteger first = 0;
                while (first < k && seen[order[first]]) ++first;
                compareUInt(got, (uint32_t)order[first], r*k + j);
            }
            seen[got] = YES;
            compareNumber(matrixFloat(val, r, j), rankValue(r, got, test), r*k + j);
        }
    }
}

static void lu(unsigned test)
{
    const NSUInteger n = 3 + test;
    double ref[8][8] = {{0}};
    MPSMatrix *a = matrix(n, n, MPSDataTypeFloat32, 0);
    MPSMatrix *d = matrix(n, n, MPSDataTypeFloat32, 0);
    MPSMatrix *piv = matrix(1, n, MPSDataTypeUInt32, 0);
    Buf status = shared(256);
    memset(status.contents, 0x55, status.length);

    // L has unit diagonal, U has dominant diagonal, and the largest pivot
    // magnitude is unique. Alternate cases swap two input rows.
    for (NSUInteger r = 0; r < n; ++r) {
        NSUInteger row = r;
        if ((test & 1u) && r == 0) row = n - 1;
        else if ((test & 1u) && r == n - 1) row = 0;
        for (NSUInteger c = 0; c < n; ++c) {
            double v = 0;
            for (NSUInteger j = 0; j < n; ++j) {
                double l = row == j ? 1.0 : row < j ? 0.0 :
                           ((row + j) & 1u) ? 0.125 : -0.125;
                double u = j == c ? 8.0 : j > c ? 0.0 :
                           ((j + c) & 1u) ? 0.5 : -0.25;
                v += l*u;
            }
            ref[r][c] = v;
            matrixPut(a, r, c, (float)v);
            matrixPut(d, r, c, -128.0f);
        }
    }

    // Scalar partial-pivot LU. The diagonal slots belong to U.
    for (NSUInteger j = 0; j < n; ++j) {
        NSUInteger best = j;
        for (NSUInteger r = j+1; r < n; ++r)
            if (fabs(ref[r][j]) > fabs(ref[best][j])) best = r;
        if (best != j)
            for (NSUInteger c = 0; c < n; ++c) {
                double t = ref[j][c];
                ref[j][c] = ref[best][c];
                ref[best][c] = t;
            }
        for (NSUInteger r = j+1; r < n; ++r) {
            ref[r][j] /= ref[j][j];
            for (NSUInteger c = j+1; c < n; ++c)
                ref[r][c] -= ref[r][j] * ref[j][c];
        }
    }

    MPSMatrixDecompositionLU *op = [[MPSMatrixDecompositionLU alloc]
                                    initWithDevice:device rows:n columns:n];
    need(op, @"LU decomposition");
    CB cb = begin();
    [op encodeToCommandBuffer:cb sourceMatrix:a resultMatrix:d pivotIndices:piv status:status];
    finish(cb);
    MPSMatrixDecompositionStatus actual;
    memcpy(&actual, status.contents, sizeof actual);
    compareNumber((double)actual, (double)MPSMatrixDecompositionStatusSuccess, 0);
    for (NSUInteger r = 0; r < n; ++r)
        for (NSUInteger c = 0; c < n; ++c)
            compareNumber(matrixFloat(d, r, c), ref[r][c], r*n + c);
}

typedef struct {
    const char *name;
    void (*run)(unsigned);
    unsigned variant;
} Check;

static const Check checks[] = {
    {"gemm_nn", gemm, 0}, {"gemm_tn", gemm, 1},
    {"gemm_nt", gemm, 2}, {"gemm_tt", gemm, 3},
    {"gemm_nn_offset", gemm, 4}, {"gemm_tn_offset", gemm, 5},
    {"gemm_nt_offset", gemm, 6}, {"gemm_tt_offset", gemm, 7},
    {"gemv_n", gemv, 0}, {"gemv_t", gemv, 1},
    {"gemv_n_accum", gemv, 2}, {"gemv_t_accum", gemv, 3},
    {"box_3x3", box, 0}, {"box_5x3", box, 1},
    {"box_3x5", box, 2}, {"box_5x5", box, 3},
    {"conv_cross_zero", convolution, 0}, {"conv_cross_clamp", convolution, 1},
    {"conv_diag_zero", convolution, 2}, {"conv_diag_clamp", convolution, 3},
    {"conv_wide_zero", convolution, 4}, {"conv_wide_clamp", convolution, 5},
    {"hist_rgb", histogram, 0}, {"hist_rgba", histogram, 1},
    {"hist_rgb_offset", histogram, 2}, {"hist_rgba_offset", histogram, 3},
    {"integral_pixel", integral, 0}, {"integral_column", integral, 1},
    {"integral_row", integral, 2}, {"integral_last_pixel", integral, 3},
    {"integral_pitch_change", integral, 4}, {"integral_rectangle", integral, 5},
    {"top_1", topK, 0}, {"top_2", topK, 1},
    {"top_4", topK, 2}, {"top_8", topK, 3},
    {"lu_3", lu, 0}, {"lu_4_swap", lu, 1},
    {"lu_5", lu, 2}, {"lu_6_swap", lu, 3},
};

#define COUNT (sizeof checks / sizeof checks[0])
_Static_assert(COUNT == 40, "expected 40 checks");

int main(void)
{
    setvbuf(stdout, NULL, _IOLBF, 0);
    unsigned bad = 0;
    @autoreleasepool {
        device = MTLCreateSystemDefaultDevice();
        if (!device) unavailable = @"no default Metal device";
        else if (!MPSSupportsMTLDevice(device)) unavailable = @"MPS does not support this device";
        else {
            queue = [device newCommandQueue];
            if (!queue) unavailable = @"command queue unavailable";
        }
    }
    for (size_t i = 0; i < COUNT; ++i) {
        @autoreleasepool {
            const Check *t = &checks[i];
            @try {
                if (unavailable) stop(@"Skip", unavailable);
                t->run(t->variant);
                printf("PASS %s\n", t->name);
            } @catch (NSException *e) {
                NSString *reason = oneLine(e.reason);
                if ([e.name isEqualToString:@"Skip"]) {
                    printf("SKIP %s: %s\n", t->name, reason.UTF8String);
                } else {
                    ++bad;
                    if ([e.name isEqualToString:@"Mismatch"])
                        printf("FAIL %s: %s\n", t->name, reason.UTF8String);
                    else
                        printf("FAIL %s: got %s (%s) want no exception at 0\n",
                               t->name, oneLine(e.name).UTF8String, reason.UTF8String);
                }
            }
        }
    }
    printf("DONE %zu checks, %u bad\n", COUNT, bad);
    return bad != 0;
}
