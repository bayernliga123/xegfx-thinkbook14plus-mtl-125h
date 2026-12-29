// Loaded into a Metal program with DYLD_INSERT_LIBRARIES; the program itself is not changed.
//   MSL_RECORD=<dir>   writes every source text the program compiles to <dir>/<key>.metal and the options that matter to <dir>/<key>.flags
//   MSL_FENCE=1        adds fence() after every texture write: without it a kernel that reads its own writes back has no defined result
//   MSL_LIBRARY=<dir>  the program gets <dir>/<key>.metallib, compiled beforehand, instead of compiling (MSL_LOG=1 says so on stderr)
#import <Metal/Metal.h>
#import <CommonCrypto/CommonDigest.h>
#import <objc/runtime.h>
static id (*old)(id, SEL, NSString *, MTLCompileOptions *, NSError **);
static NSString *flags(MTLCompileOptions *o) {
  NSMutableArray *f = [NSMutableArray array];
  if (o) {
    unsigned long v = o.languageVersion; [f addObject:[NSString stringWithFormat:v >> 16 >= 3 ? @"-std=metal%lu.%lu" : @"-std=macos-metal%lu.%lu", v >> 16, v & 0xffff]];
    if (o.mathMode == MTLMathModeSafe) [f addObject:@"-fmetal-math-mode=safe"];
    if (o.mathMode == MTLMathModeRelaxed) [f addObject:@"-fmetal-math-mode=relaxed"];
    if (o.optimizationLevel == MTLLibraryOptimizationLevelSize) [f addObject:@"-Os"];
    if (o.preserveInvariance) [f addObject:@"-fpreserve-invariance"];
    for (NSString *k in [o.preprocessorMacros.allKeys sortedArrayUsingSelector:@selector(compare:)]) [f addObject:[NSString stringWithFormat:@"-D%@=%@", k, o.preprocessorMacros[k]]];
  }
  return [f componentsJoinedByString:@"\n"]; }
static id hook(id d, SEL s, NSString *src, MTLCompileOptions *o, NSError **e) {
  if (!src || o.libraryType == MTLLibraryTypeDynamic || o.libraries.count) return old(d, s, src, o, e);
  NSString *f = flags(o); NSData *t = [[src stringByAppendingFormat:@"\n//%@", f] dataUsingEncoding:NSUTF8StringEncoding];
  unsigned char h[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(t.bytes, (CC_LONG)t.length, h);
  NSMutableString *key = [NSMutableString string]; for (int i = 0; i < 10; i++) [key appendFormat:@"%02x", h[i]];
  const char *r = getenv("MSL_RECORD"), *l = getenv("MSL_LIBRARY");
  if (getenv("MSL_FENCE")) {
    NSString *g = [[NSRegularExpression regularExpressionWithPattern:@"([A-Za-z_][\\w.\\[\\]]*)\\.write\\(([^;]*)\\);" options:0 error:nil]
      stringByReplacingMatchesInString:src options:0 range:NSMakeRange(0, src.length) withTemplate:@"{ $1.write($2); $1.fence(); }"];
    id x = old(d, s, g, o, nil); if (x) return x; fprintf(stderr, "MSL no fences: does not compile with them\n"); }
  if (r) { NSString *p = [@(r) stringByAppendingPathComponent:key];
    [src writeToFile:[p stringByAppendingString:@".metal"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [f writeToFile:[p stringByAppendingString:@".flags"] atomically:YES encoding:NSUTF8StringEncoding error:nil]; }
  if (l) { NSString *p = [[@(l) stringByAppendingPathComponent:key] stringByAppendingString:@".metallib"];
    BOOL there = [NSFileManager.defaultManager fileExistsAtPath:p]; if (getenv("MSL_LOG")) fprintf(stderr, "MSL %s %s\n", there ? "library" : "source", key.UTF8String);
    if (there) return [d newLibraryWithURL:[NSURL fileURLWithPath:p] error:e]; }
  return old(d, s, src, o, e); }
__attribute__((constructor)) static void start(void) {
  id d = MTLCreateSystemDefaultDevice(); if (!d) return;
  old = (void *)method_setImplementation(class_getInstanceMethod(object_getClass(d), @selector(newLibraryWithSource:options:error:)), (IMP)hook); }
