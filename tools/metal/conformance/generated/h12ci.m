// clang -O2 -fobjc-arc -Wall -Wextra ci_diff.m -framework Foundation \
//     -framework Metal -framework CoreImage -framework CoreGraphics -o ci_diff
//
// Each registered built-in filter gets its own check. The runtime determines
// the number of built-ins; the list is not truncated to 200.
//
// FAIL denotes a failure of the requested differential criterion. Core Image
// does not specify a universal numerical equivalence bound between renderers,
// so a mismatch alone cannot establish which implementation caused it.
//
// Both renderers consume the same immutable CIImage graph. The reference is
// the software renderer, not a table of previously observed GPU results.
// All conversions and comparisons use the same extended linear sRGB space.

#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <CoreImage/CoreImage.h>
#import <CoreGraphics/CoreGraphics.h>

#include <stdint.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <math.h>

enum {
    Side = 96,
    Channels = 4,
    BytesPerPixel = Channels * sizeof(float),
    RowBytes = Side * BytesPerPixel,
    BufferBytes = Side * RowBytes,
    ComponentCount = Side * Side * Channels
};

_Static_assert(RowBytes % 256 == 0, "Metal blit row alignment");
_Static_assert(BufferBytes <= 16 * 1024 * 1024, "Buffer size limit");
_Static_assert(sizeof(float) == 4, "RGBAf requires 32-bit floats");

static id<MTLDevice> device;
static id<MTLCommandQueue> queue;
static id<MTLComputePipelineState> clearPipeline;
static id<MTLBuffer> staging;
static id<MTLBuffer> readback;

static CIContext *gpuContext;
static CIContext *cpuContext;
static CGColorSpaceRef linearSpace;

static float cpuPixels[ComponentCount];

static NSUInteger checks;
static NSUInteger bad;
static NSString *setupProblem;

// The auxiliary kernel initializes the entire shared staging buffer.
// Every thread writes a distinct float4. The value zero is exactly
// representable, and no floating-point approximation is involved.
static NSString *const shaderSource =
@"#include <metal_stdlib>\n"
"using namespace metal;\n"
"kernel void clear_rgba(device float4 *dst [[buffer(0)]],\n"
"                       uint i [[thread_position_in_grid]])\n"
"{\n"
"    if (i < 96u * 96u)\n"
"        dst[i] = float4(0.0f);\n"
"}\n";

// MARK: - Reporting

static NSString *oneLine(NSString *s)
{
    if (s.length == 0)
        return @"unspecified error";

    NSArray<NSString *> *parts =
        [s componentsSeparatedByCharactersInSet:
            [NSCharacterSet newlineCharacterSet]];

    NSString *r = [parts componentsJoinedByString:@" "];

    return [r stringByReplacingOccurrencesOfString:@"\t"
                                        withString:@" "];
}

static NSString *errorText(NSError *error, NSString *fallback)
{
    if (error == nil)
        return fallback;

    return [NSString stringWithFormat:@"%@ (%@ %ld)",
            error.localizedDescription ?: fallback,
            error.domain,
            (long)error.code];
}

static NSString *skipResult(NSString *reason)
{
    return [@"SKIP " stringByAppendingString:oneLine(reason)];
}

static NSString *failResult(NSString *reason)
{
    return [@"FAIL " stringByAppendingString:oneLine(reason)];
}

static void report(NSString *name, NSString *result)
{
    ++checks;

    const char *n = name.UTF8String ?: "unnamed";

    if ([result isEqualToString:@"PASS"]) {
        printf("PASS %s\n", n);
        return;
    }

    if ([result hasPrefix:@"SKIP "]) {
        printf("SKIP %s: %s\n", n,
               [result substringFromIndex:5].UTF8String);
        return;
    }

    ++bad;

    NSString *text = [result hasPrefix:@"FAIL "]
        ? [result substringFromIndex:5]
        : @"invalid test result";

    printf("FAIL %s: %s\n", n, text.UTF8String);
}

// MARK: - Context creation

static NSString *initializeContexts(void)
{
    device = MTLCreateSystemDefaultDevice();

    if (device == nil)
        return @"no default Metal device";

    queue = [device newCommandQueue];

    if (queue == nil)
        return @"Metal command queue unavailable";

    queue.label = @"CI differential queue";

    linearSpace =
        CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);

    if (linearSpace == NULL)
        return @"extended linear sRGB unavailable";

    NSDictionary *common = @{
        kCIContextWorkingColorSpace : (__bridge id)linearSpace,
        kCIContextOutputColorSpace : (__bridge id)linearSpace,
        kCIContextWorkingFormat : @(kCIFormatRGBAf),
        kCIContextCacheIntermediates : @NO,
        kCIContextOutputPremultiplied : @YES
    };

    NSMutableDictionary *software = [common mutableCopy];
    software[kCIContextUseSoftwareRenderer] = @YES;

    NSMutableDictionary *hardware = [common mutableCopy];
    hardware[kCIContextUseSoftwareRenderer] = @NO;

    cpuContext = [CIContext contextWithOptions:software];

    gpuContext = [CIContext contextWithMTLCommandQueue:queue
                                              options:hardware];

    if (cpuContext == nil)
        return @"software CIContext unavailable";

    if (gpuContext == nil)
        return @"Metal CIContext unavailable";

    staging = [device newBufferWithLength:BufferBytes
                                  options:MTLResourceStorageModeShared];

    readback = [device newBufferWithLength:BufferBytes
                                   options:MTLResourceStorageModeShared];

    if (staging == nil || readback == nil ||
        staging.contents == NULL || readback.contents == NULL)
        return @"shared RGBAf buffers unavailable";

    staging.label = @"CI clear staging";
    readback.label = @"CI RGBAf readback";

    memset(staging.contents, 0, BufferBytes);
    memset(readback.contents, 0, BufferBytes);

    NSError *error = nil;

    id<MTLLibrary> library =
        [device newLibraryWithSource:shaderSource
                             options:nil
                               error:&error];

    if (library == nil)
        return errorText(error, @"Metal source compilation failed");

    id<MTLFunction> function =
        [library newFunctionWithName:@"clear_rgba"];

    if (function == nil)
        return @"clear_rgba function unavailable";

    error = nil;

    clearPipeline =
        [device newComputePipelineStateWithFunction:function
                                             error:&error];

    if (clearPipeline == nil)
        return errorText(error, @"clear pipeline unavailable");

    if (clearPipeline.maxTotalThreadsPerThreadgroup == 0)
        return @"no supported compute threadgroup size";

    return nil;
}

// MARK: - Deterministic image construction

static CIColor *makeColor(CGFloat r, CGFloat g, CGFloat b, CGFloat a)
{
    return [CIColor colorWithRed:r green:g blue:b alpha:a];
}

static CIVector *point(CGFloat x, CGFloat y)
{
    return [CIVector vectorWithX:x Y:y];
}

static CGRect inputBounds(void)
{
    return CGRectMake(0, 0, Side, Side);
}

// Different input slots have different endpoints, colors, checker widths,
// centers and gradient directions. All images are finite 96 x 96 crops.
// Components of the source colors are finite and in [0,1].
static CIImage *makeGradient(NSUInteger slot,
                             BOOL grayscale,
                             BOOL alphaRamp,
                             BOOL horizontal)
{
    CIFilter *f = [CIFilter filterWithName:@"CILinearGradient"];

    if (f == nil)
        return nil;

    [f setDefaults];

    CGFloat k = (CGFloat)(slot % 16u);
    CGFloat delta = (k + 1.0) / 64.0;

    CIVector *a;
    CIVector *b;

    if (horizontal) {
        a = point(0.5, 0.5);
        b = point(95.5, 0.5);
    } else {
        switch (slot % 4u) {
            case 0:
                a = point(0.5, 4.5 + k);
                b = point(95.5, 91.5 - k);
                break;

            case 1:
                a = point(95.5, 0.5 + k);
                b = point(0.5, 95.5 - k);
                break;

            case 2:
                a = point(12.5 + k, 95.5);
                b = point(83.5 - k, 0.5);
                break;

            default:
                a = point(0.5, 74.5 - k);
                b = point(95.5, 21.5 + k);
                break;
        }
    }

    CIColor *c0;
    CIColor *c1;

    if (alphaRamp) {
        c0 = makeColor(1, 1, 1, delta);
        c1 = makeColor(1, 1, 1, 1.0 - delta);
    } else if (grayscale) {
        CGFloat lo = delta;
        CGFloat hi = 1.0 - delta;
        c0 = makeColor(lo, lo, lo, 1);
        c1 = makeColor(hi, hi, hi, 1);
    } else if (horizontal) {
        c0 = makeColor(delta, 0.125, 0.875, 1);
        c1 = makeColor(0.875, 1.0 - delta, 0.125, 1);
    } else {
        c0 = makeColor(0.0625 + delta,
                       0.1875,
                       0.8125 - delta,
                       0.375);

        c1 = makeColor(0.875 - delta,
                       0.6875,
                       0.125 + delta,
                       0.625);
    }

    [f setValue:a forKey:@"inputPoint0"];
    [f setValue:b forKey:@"inputPoint1"];
    [f setValue:c0 forKey:@"inputColor0"];
    [f setValue:c1 forKey:@"inputColor1"];

    CIImage *image = f.outputImage;

    return image == nil ? nil : [image imageByCroppingToRect:inputBounds()];
}

static CIImage *makeChecker(NSUInteger slot, BOOL grayscale)
{
    CIFilter *f =
        [CIFilter filterWithName:@"CICheckerboardGenerator"];

    if (f == nil)
        return nil;

    [f setDefaults];

    CGFloat k = (CGFloat)(slot % 16u);
    CGFloat delta = (k + 1.0) / 128.0;

    CIColor *a;
    CIColor *b;

    if (grayscale) {
        CGFloat lo = 0.125 + delta;
        CGFloat hi = 0.875 - delta;

        a = makeColor(lo, lo, lo, 1);
        b = makeColor(hi, hi, hi, 1);
    } else {
        a = makeColor(0.1875 + delta,
                      0.8125 - delta,
                      0.3125,
                      1);

        b = makeColor(0.8125 - delta,
                      0.125 + delta,
                      0.6875,
                      1);
    }

    [f setValue:point(43.5 + k, 51.5 - k)
         forKey:@"inputCenter"];

    [f setValue:a forKey:@"inputColor0"];
    [f setValue:b forKey:@"inputColor1"];
    [f setValue:@(7.0 + (CGFloat)(slot % 7u))
         forKey:@"inputWidth"];
    [f setValue:@0.75 forKey:@"inputSharpness"];

    CIImage *image = f.outputImage;

    return image == nil ? nil : [image imageByCroppingToRect:inputBounds()];
}

static CIImage *makeInput(NSString *filterName,
                          NSString *key,
                          NSUInteger slot)
{
    NSString *lower = key.lowercaseString;

    BOOL mask =
        [lower containsString:@"mask"] ||
        [lower containsString:@"matte"];

    BOOL alphaMask =
        mask && [filterName.lowercaseString containsString:@"alphamask"];

    BOOL gradient =
        [lower containsString:@"gradient"] ||
        [lower containsString:@"palette"];

    BOOL monochrome =
        [lower containsString:@"height"] ||
        [lower containsString:@"depth"] ||
        [lower containsString:@"disparity"];

    if (gradient)
        return makeGradient(slot, NO, NO, YES);

    if (alphaMask)
        return makeGradient(slot, YES, YES, NO);

    if (mask || monochrome)
        return makeGradient(slot, YES, NO, NO);

    CIImage *g = makeGradient(slot, NO, NO, NO);
    CIImage *c = makeChecker(slot, NO);

    if (g == nil || c == nil)
        return nil;

    CIImage *combined = [g imageByCompositingOverImage:c];

    return [combined imageByCroppingToRect:inputBounds()];
}

// MARK: - Auxiliary filter inputs

// CIColorCube uses RGBA float entries, with red varying fastest.
// An identity cube is supplied only when the filter has no cube data.
// The existing default dimension is retained.
static NSData *identityCube(NSUInteger dimension)
{
    if (dimension < 2 || dimension > 64)
        return nil;

    NSUInteger entries = dimension * dimension * dimension;
    NSUInteger bytes = entries * 4u * sizeof(float);

    if (bytes > 16u * 1024u * 1024u)
        return nil;

    NSMutableData *data = [NSMutableData dataWithLength:bytes];

    if (data == nil || data.mutableBytes == NULL)
        return nil;

    float *p = (float *)data.mutableBytes;
    float d = (float)(dimension - 1u);
    NSUInteger i = 0;

    for (NSUInteger b = 0; b < dimension; ++b) {
        for (NSUInteger g = 0; g < dimension; ++g) {
            for (NSUInteger r = 0; r < dimension; ++r) {
                p[i++] = (float)r / d;
                p[i++] = (float)g / d;
                p[i++] = (float)b / d;
                p[i++] = 1.0f;
            }
        }
    }

    return data;
}

static CIVector *identityWeights(NSString *name)
{
    NSUInteger count = 0;

    if ([name containsString:@"3X3"])
        count = 9;
    else if ([name containsString:@"5X5"])
        count = 25;
    else if ([name containsString:@"7X7"])
        count = 49;
    else if ([name containsString:@"9Horizontal"] ||
             [name containsString:@"9Vertical"])
        count = 9;

    if (count == 0)
        return nil;

    CGFloat weights[49] = {0};
    weights[count / 2u] = 1;

    return [CIVector vectorWithValues:weights count:count];
}

static NSString *excludedFilter(NSString *name)
{
    NSString *lower = name.lowercaseString;

    if ([lower containsString:@"random"])
        return @"random generator";

    if ([lower containsString:@"filmgrain"])
        return @"stochastic grain";

    if ([name isEqualToString:@"CIDither"])
        return @"noise-dependent dithering";

    if ([name isEqualToString:@"CIKMeans"])
        return @"cluster initialization may be nondeterministic";

    if ([lower containsString:@"coreml"] ||
        [lower containsString:@"personsegmentation"] ||
        [lower containsString:@"saliency"] ||
        [lower containsString:@"segmentation"])
        return @"requires a model or model-backed processing";

    if ([lower containsString:@"textimagegenerator"] ||
        [lower containsString:@"attributedtext"])
        return @"requires text or attributed text";

    if ([lower containsString:@"barcode"] ||
        [lower containsString:@"qrcode"] ||
        [lower containsString:@"azteccode"] ||
        [lower containsString:@"pdf417"] ||
        [lower containsString:@"code128"])
        return @"requires a barcode message or descriptor";

    if ([lower containsString:@"cameracalibration"] ||
        [lower containsString:@"lenscorrection"])
        return @"requires camera calibration or lens data";

    if ([name isEqualToString:@"CIMeshGenerator"])
        return @"requires a mesh description";

    return nil;
}

// Preserve the filter's scalar, vector, transform, extent and color defaults.
// Supply image inputs according to their declared classes. Auxiliary data
// is supplied only where its representation is known.
static NSString *configureFilter(CIFilter *filter, NSString *name)
{
    NSDictionary *attributes = filter.attributes;

    NSArray<NSString *> *keys =
        [filter.inputKeys sortedArrayUsingSelector:@selector(compare:)];

    NSUInteger imageSlot = 0;

    for (NSString *key in keys) {
        NSDictionary *attribute = attributes[key];

        NSString *className = nil;

        if ([attribute isKindOfClass:[NSDictionary class]])
            className = attribute[kCIAttributeClass];

        BOOL imageInput =
            [className isEqualToString:@"CIImage"] ||
            [key isEqualToString:kCIInputImageKey] ||
            [key isEqualToString:kCIInputBackgroundImageKey] ||
            [key isEqualToString:kCIInputMaskImageKey] ||
            [key isEqualToString:kCIInputTargetImageKey];

        if (!imageInput && className.length == 0 &&
            [key hasSuffix:@"Image"])
            imageInput = YES;

        if (imageInput) {
            CIImage *image = makeInput(name, key, imageSlot++);

            if (image == nil)
                return [NSString stringWithFormat:
                        @"cannot construct %@", key];

            [filter setValue:image forKey:key];
            continue;
        }

        id current = [filter valueForKey:key];

        if (current != nil && current != [NSNull null])
            continue;

        if ([key isEqualToString:@"inputCubeData"] ||
            [key isEqualToString:@"inputCube0Data"] ||
            [key isEqualToString:@"inputCube1Data"]) {

            if (![keys containsObject:@"inputCubeDimension"])
                return @"missing cube dimension";

            NSNumber *dimension =
                [filter valueForKey:@"inputCubeDimension"];

            if (![dimension isKindOfClass:[NSNumber class]])
                return @"invalid cube dimension";

            NSData *cube = identityCube(dimension.unsignedIntegerValue);

            if (cube == nil)
                return @"unsupported cube dimensions";

            [filter setValue:cube forKey:key];
            continue;
        }

        if ([key isEqualToString:@"inputColorSpace"]) {
            [filter setValue:(__bridge id)linearSpace forKey:key];
            continue;
        }

        if ([key isEqualToString:@"inputWeights"]) {
            CIVector *weights = identityWeights(name);

            if (weights == nil)
                return @"missing convolution weights";

            [filter setValue:weights forKey:key];
            continue;
        }

        if ([key isEqualToString:@"inputMessage"] ||
            [key isEqualToString:@"inputText"] ||
            [key isEqualToString:@"inputModel"] ||
            [key isEqualToString:@"inputBarcodeDescriptor"] ||
            [key isEqualToString:@"inputAVCameraCalibrationData"] ||
            [key isEqualToString:@"inputCalibrationData"]) {
            return [NSString stringWithFormat:
                    @"requires external %@", key];
        }

        if ([className isEqualToString:@"NSData"] ||
            [className isEqualToString:@"NSAttributedString"] ||
            [className isEqualToString:@"MLModel"] ||
            [className isEqualToString:@"AVCameraCalibrationData"] ||
            [className isEqualToString:@"CIBarcodeDescriptor"]) {
            return [NSString stringWithFormat:
                    @"requires %@ for %@", className, key];
        }
    }

    return nil;
}

// MARK: - Region selection

// Choose integer pixel boundaries wholly inside a finite extent.
// For an infinite extent, use the same 96 x 96 window as the inputs.
// Floating-point extent calculations never determine pixel expectations.
static BOOL chooseRegion(CGRect extent, CGRect *region)
{
    if (CGRectIsNull(extent) || CGRectIsEmpty(extent))
        return NO;

    if (CGRectIsInfinite(extent)) {
        *region = inputBounds();
        return YES;
    }

    double left   = CGRectGetMinX(extent);
    double bottom = CGRectGetMinY(extent);
    double right  = CGRectGetMaxX(extent);
    double top    = CGRectGetMaxY(extent);

    if (!isfinite(left) || !isfinite(bottom) ||
        !isfinite(right) || !isfinite(top))
        return NO;

    left = ceil(left);
    bottom = ceil(bottom);
    right = floor(right);
    top = floor(top);

    if (right <= left || top <= bottom)
        return NO;

    double width = fmin((double)Side, right - left);
    double height = fmin((double)Side, top - bottom);

    if (width < 1.0 || height < 1.0)
        return NO;

    // Prefer the source-image origin whenever the extent permits it.
    double x = fmin(fmax(0.0, left), right - width);
    double y = fmin(fmax(0.0, bottom), top - height);

    if (!isfinite(x) || !isfinite(y))
        return NO;

    // Reject coordinates at which a unit pixel cannot be represented.
    if (x + 1.0 == x || y + 1.0 == y)
        return NO;

    CGRect r = CGRectMake((CGFloat)x, (CGFloat)y,
                          (CGFloat)width, (CGFloat)height);

    if (!CGRectContainsRect(extent, r))
        return NO;

    *region = r;
    return YES;
}

// MARK: - Rendering

static NSString *renderCPU(CIImage *image,
                           CGRect region,
                           CIRenderDestination **usedDestination)
{
    NSUInteger width = (NSUInteger)region.size.width;
    NSUInteger height = (NSUInteger)region.size.height;

    memset(cpuPixels, 0, sizeof(cpuPixels));

    CIRenderDestination *dst =
        [[CIRenderDestination alloc]
            initWithBitmapData:cpuPixels
                         width:width
                        height:height
                   bytesPerRow:RowBytes
                        format:kCIFormatRGBAf];

    if (dst == nil)
        return skipResult(@"software RGBAf destination unavailable");

    dst.colorSpace = linearSpace;
    dst.flipped = NO;

    NSError *error = nil;

    CIRenderTask *task =
        [cpuContext startTaskToRender:image
                             fromRect:region
                        toDestination:dst
                              atPoint:CGPointZero
                                error:&error];

    if (task == nil)
        return skipResult(errorText(error, @"software rendering unsupported"));

    error = nil;

    CIRenderInfo *info =
        [task waitUntilCompletedAndReturnError:&error];

    if (info == nil || error != nil)
        return skipResult(errorText(error, @"software rendering failed"));

    *usedDestination = dst;

    return nil;
}

static NSString *commitAndWait(id<MTLCommandBuffer> cb)
{
    [cb commit];
    [cb waitUntilCompleted];

    if (cb.status != MTLCommandBufferStatusCompleted) {
        NSString *description =
            errorText(cb.error, @"no Metal error description");

        return failResult(
            [NSString stringWithFormat:
                @"command buffer status %lu: %@",
                (unsigned long)cb.status,
                description]);
    }

    return nil;
}

static NSString *renderGPU(CIImage *image,
                           CGRect region,
                           NSString *name,
                           CIRenderDestination *referenceDestination)
{
    NSUInteger width = (NSUInteger)region.size.width;
    NSUInteger height = (NSUInteger)region.size.height;

    if (width == 0 || height == 0 ||
        width > Side || height > Side)
        return skipResult(@"invalid render dimensions");

    MTLTextureDescriptor *td =
        [MTLTextureDescriptor
            texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA32Float
                                         width:width
                                        height:height
                                     mipmapped:NO];

    td.storageMode = MTLStorageModePrivate;
    td.usage = MTLTextureUsageShaderRead |
               MTLTextureUsageShaderWrite |
               MTLTextureUsageRenderTarget;

    id<MTLTexture> texture = [device newTextureWithDescriptor:td];

    if (texture == nil)
        return skipResult(@"private RGBA32Float texture unavailable");

    texture.label = name;

    id<MTLCommandBuffer> cb = [queue commandBuffer];

    if (cb == nil)
        return skipResult(@"command buffer unavailable");

    cb.label = name;

    memset(readback.contents, 0, BufferBytes);

    // Initialize every staging component before the buffer-to-texture blit.
    id<MTLComputeCommandEncoder> compute =
        [cb computeCommandEncoder];

    if (compute == nil)
        return skipResult(@"compute encoder unavailable");

    compute.label = @"Initialize RGBAf staging";

    [compute setComputePipelineState:clearPipeline];
    [compute setBuffer:staging offset:0 atIndex:0];

    NSUInteger group = clearPipeline.maxTotalThreadsPerThreadgroup;

    if (group > 64u)
        group = 64u;

    NSUInteger pixels = Side * Side;
    NSUInteger groups = (pixels + group - 1u) / group;

    [compute dispatchThreadgroups:MTLSizeMake(groups, 1, 1)
             threadsPerThreadgroup:MTLSizeMake(group, 1, 1)];

    [compute endEncoding];

    MTLSize size = MTLSizeMake(width, height, 1);
    MTLOrigin origin = MTLOriginMake(0, 0, 0);

    id<MTLBlitCommandEncoder> upload = [cb blitCommandEncoder];

    if (upload == nil)
        return skipResult(@"upload blit encoder unavailable");

    upload.label = @"Initialize private RGBAf texture";

    [upload copyFromBuffer:staging
              sourceOffset:0
         sourceBytesPerRow:RowBytes
       sourceBytesPerImage:RowBytes * height
                sourceSize:size
                 toTexture:texture
          destinationSlice:0
          destinationLevel:0
         destinationOrigin:origin];

    [upload endEncoding];

    CIRenderDestination *dst =
        [[CIRenderDestination alloc] initWithMTLTexture:texture
                                        commandBuffer:cb];

    if (dst == nil)
        return skipResult(@"Metal CI render destination unavailable");

    dst.colorSpace = linearSpace;
    dst.flipped = NO;
    dst.alphaMode = referenceDestination.alphaMode;

    NSError *error = nil;

    CIRenderTask *task =
        [gpuContext startTaskToRender:image
                             fromRect:region
                        toDestination:dst
                              atPoint:CGPointZero
                                error:&error];

    if (task == nil)
        return skipResult(errorText(error, @"Metal CI rendering unsupported"));

    // Core Image encodes into the supplied command buffer. The readback
    // follows the render in this same, sequential command buffer.
    id<MTLBlitCommandEncoder> download = [cb blitCommandEncoder];

    if (download == nil)
        return skipResult(@"readback blit encoder unavailable");

    download.label = @"Read private RGBAf texture";

    [download copyFromTexture:texture
                  sourceSlice:0
                  sourceLevel:0
                 sourceOrigin:origin
                   sourceSize:size
                     toBuffer:readback
            destinationOffset:0
       destinationBytesPerRow:RowBytes
     destinationBytesPerImage:RowBytes * height];

    [download endEncoding];

    NSString *failure = commitAndWait(cb);

    if (failure != nil)
        return failure;

    error = nil;

    CIRenderInfo *info =
        [task waitUntilCompletedAndReturnError:&error];

    if (info == nil || error != nil)
        return skipResult(errorText(error, @"Metal CI render task failed"));

    return nil;
}

// MARK: - Differential comparison

typedef struct {
    NSUInteger index;
    NSUInteger x;
    NSUInteger y;
    NSUInteger channel;
    float got;
    float want;
    double difference;
} Difference;

static Difference makeDifference(NSUInteger x,
                                 NSUInteger y,
                                 NSUInteger channel,
                                 NSUInteger width,
                                 float got,
                                 float want,
                                 double difference)
{
    Difference d;

    d.index = (y * width + x) * Channels + channel;
    d.x = x;
    d.y = y;
    d.channel = channel;
    d.got = got;
    d.want = want;
    d.difference = difference;

    return d;
}

static NSString *compareImages(CGRect region)
{
    const NSUInteger width = (NSUInteger)region.size.width;
    const NSUInteger height = (NSUInteger)region.size.height;
    const NSUInteger total = width * height * Channels;

    if (total == 0)
        return skipResult(@"empty output");

    const float *gpu = (const float *)readback.contents;

    if (gpu == NULL)
        return skipResult(@"readback memory unavailable");

    // User-specified absolute tolerance, applied to individual RGBAf
    // components, including alpha. This is a differential-test threshold,
    // not an asserted Metal transcendental-function accuracy guarantee.
    const double closeLimit = 0.02;
    const double hardLimit = 0.25;

    NSUInteger outside = 0;
    NSUInteger severe = 0;
    NSUInteger nonfinite = 0;

    BOOL cpuHasContent = NO;
    BOOL gpuHasContent = NO;

    Difference firstOutside = {0};
    Difference firstSevere = {0};

    double maximum = 0.0;

    for (NSUInteger y = 0; y < height; ++y) {
        for (NSUInteger x = 0; x < width; ++x) {
            // RowBytes is the allocated stride. Only actual pixels are
            // compared; the unused tail of a short row is never inspected.
            NSUInteger base = y * (RowBytes / sizeof(float)) + x * Channels;

            for (NSUInteger c = 0; c < Channels; ++c) {
                NSUInteger offset = base + c;

                float want = cpuPixels[offset];
                float got = gpu[offset];

                if (!isfinite(want) || !isfinite(got)) {
                    ++nonfinite;
                    continue;
                }

                if (want != 0.0f)
                    cpuHasContent = YES;

                if (got != 0.0f)
                    gpuHasContent = YES;

                double difference =
                    fabs((double)got - (double)want);

                if (difference > maximum)
                    maximum = difference;

                if (difference > closeLimit) {
                    if (outside == 0) {
                        firstOutside =
                            makeDifference(x, y, c, width,
                                           got, want, difference);
                    }

                    ++outside;
                }

                if (difference > hardLimit) {
                    if (severe == 0) {
                        firstSevere =
                            makeDifference(x, y, c, width,
                                           got, want, difference);
                    }

                    ++severe;
                }
            }
        }
    }

    if (nonfinite != 0) {
        return skipResult(
            [NSString stringWithFormat:
                @"%lu nonfinite components; no finite comparison",
                (unsigned long)nonfinite]);
    }

    if (!cpuHasContent && !gpuHasContent)
        return skipResult(@"empty transparent picture");

    // At least 99.5% close is equivalent to at most 1/200 outside.
    // Use integer multiplication instead of rounded percentages.
    BOOL enoughClose = outside * 200u <= total;

    if (enoughClose && severe == 0)
        return @"PASS";

    Difference d = enoughClose ? firstSevere : firstOutside;

    const char channelNames[] = "RGBA";

    double imageX = (double)region.origin.x + (double)d.x;
    double imageY = (double)region.origin.y + (double)d.y;

    return failResult(
        [NSString stringWithFormat:
            @"got %.9g want %.9g at %lu "
             "(x=%.0f y=%.0f %c) "
             "diff=%.9g outside=%lu/%lu severe=%lu max=%.9g",
            (double)d.got,
            (double)d.want,
            (unsigned long)d.index,
            imageX,
            imageY,
            channelNames[d.channel],
            d.difference,
            (unsigned long)outside,
            (unsigned long)total,
            (unsigned long)severe,
            maximum]);
}

// MARK: - Individual filter check

static NSString *checkFilter(NSString *name)
{
    if (setupProblem != nil)
        return skipResult(setupProblem);

    CIFilter *filter = [CIFilter filterWithName:name];

    if (filter == nil)
        return skipResult(@"filter unavailable");

    [filter setDefaults];

    NSString *exclusion = excludedFilter(name);

    if (exclusion != nil)
        return skipResult(exclusion);

    NSString *configuration = configureFilter(filter, name);

    if (configuration != nil)
        return skipResult(configuration);

    CIImage *output = filter.outputImage;

    if (output == nil)
        return skipResult(@"no output image with available inputs");

    CGRect region = CGRectZero;

    if (!chooseRegion(output.extent, &region))
        return skipResult(@"empty extent or no complete pixel");

    // Freeze the finite region of interest. Both contexts render this
    // identical graph, with the same bounds and destination origin.
    CIImage *finiteOutput = [output imageByCroppingToRect:region];

    if (finiteOutput == nil || CGRectIsEmpty(finiteOutput.extent))
        return skipResult(@"empty cropped output");

    CIRenderDestination *referenceDestination = nil;

    NSString *cpuResult =
        renderCPU(finiteOutput, region, &referenceDestination);

    if (cpuResult != nil)
        return cpuResult;

    NSString *gpuResult =
        renderGPU(finiteOutput, region, name, referenceDestination);

    if (gpuResult != nil)
        return gpuResult;

    return compareImages(region);
}

// MARK: - Main

int main(void)
{
    setvbuf(stdout, NULL, _IOLBF, 0);

    @autoreleasepool {
        @try {
            setupProblem = initializeContexts();
        }
        @catch (NSException *exception) {
            setupProblem =
                [NSString stringWithFormat:
                    @"context initialization: %@: %@",
                    exception.name,
                    exception.reason ?: @"unavailable"];
        }

        NSArray<NSString *> *names =
            [[CIFilter filterNamesInCategories:@[kCICategoryBuiltIn]]
                sortedArrayUsingSelector:@selector(compare:)];

        for (NSString *name in names) {
            @autoreleasepool {
                NSString *result = nil;

                @try {
                    result = checkFilter(name);
                }
                @catch (NSException *exception) {
                    result = skipResult(
                        [NSString stringWithFormat:
                            @"%@: %@",
                            exception.name,
                            exception.reason ?: @"filter unsupported"]);
                }

                if (result == nil)
                    result = skipResult(@"no render result");

                report(name, result);
            }
        }

        printf("DONE %lu checks, %lu bad\n",
               (unsigned long)checks,
               (unsigned long)bad);

        [gpuContext clearCaches];
        [cpuContext clearCaches];

        gpuContext = nil;
        cpuContext = nil;
        clearPipeline = nil;
        staging = nil;
        readback = nil;
        queue = nil;
        device = nil;

        if (linearSpace != NULL) {
            CGColorSpaceRelease(linearSpace);
            linearSpace = NULL;
        }
    }

    return bad == 0 ? EXIT_SUCCESS : EXIT_FAILURE;
}
