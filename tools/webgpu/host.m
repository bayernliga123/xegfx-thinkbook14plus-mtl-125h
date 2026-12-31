// host <page.html> <base URL> <seconds> [text for @QUERY@]: loads a page in a WKWebView that has no window, prints what the page logs, ends at DONE.
// Exit: 0 done, 2 out of time, 3 page not loaded, 4 the web process ended.
#import <WebKit/WebKit.h>
@interface H : NSObject <WKScriptMessageHandler, WKNavigationDelegate> @end
@implementation H
- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)m { NSString *s = [m.body description]; puts(s.UTF8String); fflush(stdout); if ([s hasPrefix:@"DONE"]) exit(0); }
- (void)webView:(WKWebView *)w didFailProvisionalNavigation:(WKNavigation *)n withError:(NSError *)e { printf("LOAD %s\n", e.localizedDescription.UTF8String); exit(3); }
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)w { puts("CRASH the web process ended"); exit(4); }
@end
int main(int argc, char **argv) { @autoreleasepool {
  if (argc < 4) { fprintf(stderr, "host <page.html> <base URL> <seconds> [query]\n"); return 1; }
  [NSApplication sharedApplication]; NSApp.activationPolicy = NSApplicationActivationPolicyProhibited; NSError *e = nil;
  NSString *html = [NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:&e]; if (!html) { fprintf(stderr, "%s\n", e.localizedDescription.UTF8String); return 1; }
  html = [html stringByReplacingOccurrencesOfString:@"@QUERY@" withString:argc > 4 ? @(argv[4]) : @""];
  WKWebViewConfiguration *c = [WKWebViewConfiguration new]; c.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore; c.preferences.inactiveSchedulingPolicy = WKInactiveSchedulingPolicyNone;
  H *h = [H new]; [c.userContentController addScriptMessageHandler:h name:@"log"]; WKWebView *w = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 800, 600) configuration:c]; w.navigationDelegate = h;
  [w loadHTMLString:html baseURL:[NSURL URLWithString:@(argv[2])]];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(atof(argv[3]) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ puts("TIMEOUT"); exit(2); });
  [NSApp run]; } }
