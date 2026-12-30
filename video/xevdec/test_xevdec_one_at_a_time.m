/* test_xevdec_one_at_a_time <clip>... : a caller that sends the next packet only after the answer to the last one, with
 * asynchronous decoding and temporal processing allowed (WebKit's decompression session), must get every picture without
 * waiting. Every picture is compared byte by byte with Apple's software decoder, also when all packets are sent at once.
 * Needs the decoder under test registered in this process (DYLD_INSERT_LIBRARIES=load.dylib XEVDEC=<libxevdec.dylib>)
 * or the installed one. Exit code 0 = right.
 * clang -fobjc-arc test_xevdec_one_at_a_time.m -framework AVFoundation -framework VideoToolbox -framework CoreMedia -framework CoreVideo -framework Foundation */
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <zlib.h>

static double ms(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }
static NSNumber *sum(CVPixelBufferRef p) {
    CVPixelBufferLockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
    uLong c = 0; const BOOL ten = CVPixelBufferGetPixelFormatType(p) == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
    for (size_t i = 0; i < CVPixelBufferGetPlaneCount(p); i++) {
        const uint8_t *b = CVPixelBufferGetBaseAddressOfPlane(p, i);
        const size_t w = CVPixelBufferGetWidthOfPlane(p, i) * (i ? 2 : 1) * (ten ? 2 : 1), s = CVPixelBufferGetBytesPerRowOfPlane(p, i);
        for (size_t y = 0; y < CVPixelBufferGetHeightOfPlane(p, i); y++) c = crc32(c, b + y * s, (uInt)w);
    }
    CVPixelBufferUnlockBaseAddress(p, kCVPixelBufferLock_ReadOnly);
    return @(c);
}
/* time stamp -> checksum; *late = answers that took more than 200 ms, *order = answers in the order of the packets */
static NSDictionary *run(NSArray *packets, BOOL hw, BOOL one, int *late, double *worst, int *empty, BOOL *isHW) {
    NSMutableDictionary *got = [NSMutableDictionary new]; VTDecompressionSessionRef d = NULL; *late = *empty = 0; *worst = 0;
    CMFormatDescriptionRef f = CMSampleBufferGetFormatDescription((__bridge CMSampleBufferRef)packets[0]);
    if (VTDecompressionSessionCreate(NULL, f, (__bridge CFDictionaryRef)@{(id)kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder: @(hw)},
        (__bridge CFDictionaryRef)@{(id)kCVPixelBufferPixelFormatTypeKey: @(getenv("TEN") ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), (id)kCVPixelBufferIOSurfacePropertiesKey: @{}}, NULL, &d)) return nil;
    CFBooleanRef u = NULL; VTSessionCopyProperty(d, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL, &u); *isHW = u == kCFBooleanTrue;
    for (id o in packets) {
        if (o == NSNull.null) { VTDecompressionSessionWaitForAsynchronousFrames(d); continue; }
        const double t0 = ms(); dispatch_semaphore_t q = dispatch_semaphore_create(0);
        VTDecompressionSessionDecodeFrameWithOutputHandler(d, (__bridge CMSampleBufferRef)o,
            kVTDecodeFrame_EnableAsynchronousDecompression | kVTDecodeFrame_EnableTemporalProcessing, NULL,
            ^(OSStatus st, VTDecodeInfoFlags fl, CVImageBufferRef im, CMTime p, CMTime du) {
                const double t = ms() - t0; NSNumber *c = !st && im ? sum(im) : nil;
                @synchronized(got) { if (c) got[@(llround(CMTimeGetSeconds(p) * 1e6))] = c; else (*empty)++; if (one && t > *worst) *worst = t; }
                dispatch_semaphore_signal(q); });
        if (one && dispatch_semaphore_wait(q, dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC)) && ++*late >= 5) break;
    }
    VTDecompressionSessionFinishDelayedFrames(d); VTDecompressionSessionWaitForAsynchronousFrames(d); VTDecompressionSessionInvalidate(d); CFRelease(d);
    return got;
}
int main(int argc, char **argv) { @autoreleasepool {
    int bad = argc < 2; setvbuf(stdout, NULL, _IONBF, 0);
    for (int i = 1; i < argc; i++) @autoreleasepool {
        AVURLAsset *a = [AVURLAsset assetWithURL:[NSURL fileURLWithPath:@(argv[i])]]; __block NSArray *tr = nil; dispatch_semaphore_t w = dispatch_semaphore_create(0);
        [a loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray *t, NSError *e) { tr = t; dispatch_semaphore_signal(w); }]; dispatch_semaphore_wait(w, DISPATCH_TIME_FOREVER);
        NSMutableArray *P = [NSMutableArray new]; int late, empty, e2; double worst; BOOL hw = NO, h0 = NO;
        if (tr.count) { AVAssetReader *r = [AVAssetReader assetReaderWithAsset:a error:NULL]; AVAssetReaderTrackOutput *o = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:tr[0] outputSettings:nil];
            [r addOutput:o]; [r startReading]; for (CMSampleBufferRef s; P.count < 600 && (s = [o copyNextSampleBuffer]);) { id k = CFBridgingRelease(s); if (CMSampleBufferGetNumSamples(s) == 1 && CMSampleBufferGetDataBuffer(s)) [P addObject:k]; } }
        if (!P.count) { printf("FAIL %s: no packets\n", argv[i]); bad++; continue; }
        /* seek: a third of the clip, then a jump to its last key picture, then the clip from the start, in one session */
        NSMutableArray *J = [[P subarrayWithRange:NSMakeRange(0, (P.count + 2) / 3)] mutableCopy]; NSUInteger key = 0;
        for (NSUInteger k = 0; k < P.count; k++) { CFArrayRef t = CMSampleBufferGetSampleAttachmentsArray((__bridge CMSampleBufferRef)P[k], false);
            if (!t || !CFDictionaryContainsKey(CFArrayGetValueAtIndex(t, 0), kCMSampleAttachmentKey_NotSync)) key = k; }
        [J addObject:NSNull.null]; [J addObjectsFromArray:[P subarrayWithRange:NSMakeRange(key, P.count - key)]]; [J addObject:NSNull.null]; [J addObjectsFromArray:P];
        for (int one = 2; one >= 0; one--) {
            NSArray *in = one == 2 ? J : P; NSDictionary *sw = run(in, NO, NO, &late, &worst, &e2, &h0);
            NSDictionary *got = run(in, YES, one, &late, &worst, &empty, &hw); int differ = 0; for (id k in sw) if (![got[k] isEqual:sw[k]]) differ++;
            const BOOL ok = hw && !h0 && sw.count && got.count == sw.count && !late && !differ && (one == 2 || empty == e2);   /* after a jump a skipped leading picture may stay empty */ bad += !ok;
            printf("%s %s %s: %lu packets, %lu pictures (software %lu), empty %d (%d), different %d, answers over 200 ms %d, longest %.0f ms, hardware %d\n", ok ? "PASS" : "FAIL",
                   strrchr(argv[i], '/') ? strrchr(argv[i], '/') + 1 : argv[i], one == 2 ? "one at a time with seeks" : one ? "one at a time" : "all at once", P.count, got.count, sw.count, empty, e2, differ, late, worst, hw);
        }
    }
    return bad != 0; } }
