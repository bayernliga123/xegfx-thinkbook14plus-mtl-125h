// Runs the VideoToolbox color conversions apps use, so that their shaders land in the cache named by NVMTL_FSCACHE_RW_DIR.
// Without them the first conversion in every app costs about 6 s. Prints the time of each; exit 1 if one fails.
//   clang -fobjc-arc -O2 prewarm_vt_transfers.m -framework Foundation -framework VideoToolbox -framework CoreVideo -framework CoreMedia
#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
static CVPixelBufferRef make(OSType f, int w, int h, int hd) {
    CVPixelBufferRef b = 0;
    NSDictionary *a = @{(id)kCVPixelBufferIOSurfacePropertiesKey: @{}, (id)kCVPixelBufferMetalCompatibilityKey: @YES};
    if (CVPixelBufferCreate(0, w, h, f, (__bridge CFDictionaryRef)a, &b)) return 0;
    CFStringRef m = hd ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4;
    if (f != kCVPixelFormatType_32BGRA && f != kCVPixelFormatType_64RGBAHalf) CVBufferSetAttachment(b, kCVImageBufferYCbCrMatrixKey, m, kCVAttachmentMode_ShouldPropagate);
    return b;
}
int main(int c, char **v) { @autoreleasepool {
    const OSType rgb[] = {kCVPixelFormatType_32BGRA, kCVPixelFormatType_64RGBAHalf};
    const OSType yuv[] = {kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange};
    int bad = 0, one = c > 1;   // any argument: only the first conversion
    for (int r = 0; r < 2; r++) for (int y = 0; y < 3; y++) for (int back = 0; back < 2; back++) for (int scale = 0; scale < 2; scale++) {
        if (one && (r | y | back | scale)) continue;
        OSType f = back ? yuv[y] : rgb[r], t = back ? rgb[r] : yuv[y];
        CVPixelBufferRef s = make(f, 1366, 768, 1), d = make(t, scale ? 960 : 1366, scale ? 540 : 768, 1);
        VTPixelTransferSessionRef x = 0; OSStatus e = VTPixelTransferSessionCreate(0, &x);
        double t0 = CFAbsoluteTimeGetCurrent();
        if (!e) e = VTPixelTransferSessionTransferImage(x, s, d);
        printf("%08x -> %08x%s: %d, %.3f s\n", f, t, scale ? " scaled" : "", (int)e, CFAbsoluteTimeGetCurrent() - t0); fflush(stdout);
        bad |= e != 0; if (x) { VTPixelTransferSessionInvalidate(x); CFRelease(x); } CVPixelBufferRelease(s); CVPixelBufferRelease(d);
    }
    return bad;
} }
