// No visible window or browser. The policy matrix uses a fake transport and
// the WebKit tests use the Bun runner's private loopback watcher.
#import "../src/window/lavish.m"

@interface FixtureReview : SYReview
@property NSInteger status, publicReads;
@property NSNumber *version;
@property BOOL canReload;
@end

@implementation FixtureReview
- (BOOL)supportsVerifiedReload { return self.canReload; }
- (void)read:(NSString *)path then:(void (^)(NSInteger, NSDictionary *))block {
    if ([path hasSuffix:@"/health"]) {
        block(200, @{@"app":@"shipyard-lavish", @"home":@"/", @"protocol":self.version});
        return;
    }
    BOOL scoped = [path hasPrefix:self.base];
    if (!scoped) self.publicReads++;
    if (scoped && self.status != 200) block(self.status, nil);
    else block(200, @{@"task":@"WAVE-2", @"protocol":self.version, @"owner":@"review", @"opening":@1});
}
@end

// Observe the isolated message before the key-window guard. A hidden view
// would otherwise reject even an incorrectly forwarded click and mask a bug.
@interface LinkSink : NSObject <WKScriptMessageHandler>
@property NSInteger messages;
@property BOOL receivedBarrier;
@end
@implementation LinkSink
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    if ([message.body isEqual:@"barrier"]) self.receivedBarrier = YES;
    else self.messages++;
}
@end

static void waitFor(BOOL (^finished)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:5];
    while (!finished() && deadline.timeIntervalSinceNow > 0)
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
    assert(finished());
}

static void checkJS(WKWebView *web, NSString *script) {
    __block BOOL done = NO;
    [web evaluateJavaScript:script completionHandler:^(id value, NSError *error) {
        assert(!error && [value boolValue]);
        done = YES;
    }];
    waitFor(^BOOL{ return done; });
}

// An ordered-out window can exercise AppKit responder changes without
// taking the user's keyboard. Mirror GPUI's drop, attach and focus order.
@interface TestWindow : NSWindow
@end
@implementation TestWindow
- (BOOL)isKeyWindow { return YES; }
@end
@interface TestParent : NSView
@end
@implementation TestParent
- (BOOL)acceptsFirstResponder { return YES; }
@end

static void ignoreMessage(uint64_t copy, const char *json) { (void)copy; (void)json; }

static BOOL hasKeyboard(WKWebView *web) {
    id responder = web.window.firstResponder;
    return [responder isKindOfClass:NSView.class] && [responder isDescendantOf:web];
}

static void dropAttachment(void *view) {
    WKWebView *web = (__bridge WKWebView *)view;
    if (hasKeyboard(web)) assert([web.window makeFirstResponder:host.parent]);
    [web removeFromSuperview];
}

static BOOL simulateGPUIFrame(WKWebView *web) {
    bool focus = false;
    WKWebView *surface = (__bridge WKWebView *)sy_surface(1, &focus);
    if (!surface) {
        assert(!focus && !web.window);
        return NO;
    }
    assert(surface == web);
    if (!web.superview) [host.parent addSubview:web];
    if (focus) assert([web.window makeFirstResponder:web]);
    return YES;
}

// Force a frame between commit and bootstrap verification, independently
// of how quickly WebKit finishes the loopback load.
@interface RedrawReview : SYReview
@property(copy) void (^redraw)(void);
@end
@implementation RedrawReview
- (void)webView:(WKWebView *)web didCommitNavigation:(WKNavigation *)navigation {
    [super webView:web didCommitNavigation:navigation];
    assert(!web.window);
}
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
    if (self.redraw) self.redraw();
    [super webView:web didFinishNavigation:navigation];
}
@end

static void setWatcher(NSString *mode, NSInteger opening) {
    NSDictionary *state = @{@"mode":mode, @"opening":@(opening)};
    assert([[NSJSONSerialization dataWithJSONObject:state options:0 error:nil] writeToFile:@"mode" atomically:YES]);
}

static void checkWebKit(NSString *origin, NSDictionary *row) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    [NSApp finishLaunching];
    TestWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1200, 900)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
    window.contentView = [TestParent new];
    host = [SYHost new];
    host.parent = window.contentView;
    host.copyID = 1;
    host.notify = ignoreMessage;
    sy_on_unverified(dropAttachment);
    host.home = NSFileManager.defaultManager.currentDirectoryPath;
    host.installPath = [host.home stringByAppendingPathComponent:@"install.json"];
    host.installation = @{@"mod":@"shipyard-status", @"home":host.home, @"root":host.home, @"crew":@"/usr/bin/false"};
    assert([[NSJSONSerialization dataWithJSONObject:host.installation options:0 error:nil]
        writeToFile:host.installPath atomically:YES]);
    NSMutableDictionary *local = [row mutableCopy];
    local[@"lavish_url"] = [origin stringByAppendingString:@"/session/61abcdef01234567"];
    RedrawReview *r = [[RedrawReview alloc] initWithRow:local];
    if (@available(macOS 12.0, *)) {
        assert([r supportsVerifiedReload]);
    } else {
        return;
    }
    host.pool[row[@"lavish_scope"]] = r;
    r.host = host;
    setWatcher(@"initial", 1);
    __block BOOL loaded = NO;
    [r verify:host.home browser:NO then:^(NSString *problem) {
        assert(!problem && !r.browserOnly);
        [r loadWithStore:WKWebsiteDataStore.nonPersistentDataStore then:^(NSString *error) {
            assert(!error);
            loaded = YES;
        }];
    }];
    waitFor(^BOOL{ return loaded; });
    WKWebView *web = r.web;
    assert(!web.window && r.opening == 1);
    WKUserContentController *controller = web.configuration.userContentController;
    WKContentWorld *world = WKContentWorld.defaultClientWorld;
    LinkSink *sink = [LinkSink new];
    [controller removeScriptMessageHandlerForName:@"link" contentWorld:world];
    [controller addScriptMessageHandler:sink contentWorld:world name:@"link"];
    checkJS(web, @"let a=document.querySelector('a'); a.click(); a.dispatchEvent(new MouseEvent('click',{bubbles:true})); true");
    [web evaluateJavaScript:@"webkit.messageHandlers.link.postMessage('barrier')" inFrame:nil
        inContentWorld:world completionHandler:nil];
    waitFor(^BOOL{ return sink.receivedBarrier; });
    assert(sink.messages == 0);

    [host show:r];
    assert(simulateGPUIFrame(web) && hasKeyboard(web));
    checkJS(web, @"window.marker=true; sessionStorage.draft=document.querySelector('textarea').value='unsent'; true");
    for (NSString *mode in @[@"drift", @"wrong", @"bad-bootstrap", @"pinned", @"again", @"search", @"unfocused"]) {
        NSInteger previous = r.opening;
        if ([mode isEqual:@"search"]) {
            sy_mount((__bridge void *)host.parent, 1, host.installPath.UTF8String, ignoreMessage, false, false);
        }
        BOOL unfocused = [mode isEqual:@"unfocused"];
        BOOL redraw = [mode isEqual:@"again"] || [mode isEqual:@"search"] || unfocused;
        __block BOOL detached = NO;
        if (redraw) {
            assert(hasKeyboard(web) == !unfocused);
            r.redraw = ^{
                assert(!simulateGPUIFrame(web) && !web.window);
                detached = YES;
                // A resize across the compact breakpoint preserves the
                // selected review when the search rail is closed.
                if ([mode isEqual:@"again"]) {
                    sy_mount((__bridge void *)host.parent, 1, host.installPath.UTF8String, ignoreMessage, true, false);
                }
                if ([mode isEqual:@"search"]) sy_request(1, "search", "");
                assert(!simulateGPUIFrame(web));
            };
        }
        setWatcher(mode, previous + 1);
        r.reloadBlocked = NO;
        [web evaluateJavaScript:@"location.reload()" completionHandler:nil];
        waitFor(^BOOL{ return r.reloadBlocked || r.opening != previous; });
        assert(r.web == web);
        if ([mode isEqual:@"pinned"] || redraw) {
            assert(r.opening == previous + 1 && !r.reloadBlocked);
            assert(detached == redraw && simulateGPUIFrame(web));
            assert(hasKeyboard(web) == (![mode isEqual:@"search"] && !unfocused));
            assert([web.URL.absoluteString isEqual:r.session]);
            checkJS(web, @"!window.marker && document.querySelector('textarea').value==='unsent'");
        } else {
            assert(r.opening == 1 && r.reloadBlocked);
            checkJS(web, @"window.marker && document.querySelector('textarea').value==='unsent'");
        }
    }
    r.redraw = nil;
}

// A missing route, incompatible protocol or missing WebKit capability
// offers the named browser action. Only a click can check public state,
// and even that click must respect a scoped refusal.
static void checkCompatibility(NSDictionary *row, BOOL canReload) {
    for (NSNumber *version in @[@(SYEmbeddedProtocol), @(SYEmbeddedProtocol + 1)]) {
        for (NSNumber *status in @[@200, @404, @409]) {
            for (int browser = 0; browser <= 1; browser++) {
                FixtureReview *r = [[FixtureReview alloc] initWithRow:row];
                r.version = version;
                r.canReload = canReload;
                r.status = status.integerValue;
                __block BOOL finished = NO;
                [r verify:@"/" browser:browser then:^(NSString *error) {
                    finished = YES;
                    BOOL refused = r.status == 409;
                    BOOL fallback = !refused && (!canReload || r.status == 404 ||
                        version.integerValue != SYEmbeddedProtocol);
                    assert((error != nil) == refused);
                    assert(r.browserOnly == fallback);
                    assert(r.publicReads == (browser && fallback));
                }];
                assert(finished);
            }
        }
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *scope = [@"b" stringByPaddingToLength:64 withString:@"b" startingAtIndex:0];
        NSDictionary *row = @{@"id":@"WAVE-2", @"lavish_scope":scope,
            @"lavish_url":@"http://127.0.0.1:8000/session/61abcdef01234567"};
        FixtureReview *r = [[FixtureReview alloc] initWithRow:row];
        assert([r externalDestination:@"https://example.org/50%25"]);
        assert(![r externalDestination:@"http://127.1/"]);
        assert(![r externalDestination:@"https://u@example.org/"]);
        assert(![r externalDestination:[@"https://example.org/#" stringByAppendingString:scope]]);
        assert(![r externalDestination:@"https://example.org/%25361abcdef01234567"]);
        assert(![r externalDestination:@"https://example.org/%2561abcdef01234567"]);

        checkCompatibility(row, YES);
        checkCompatibility(row, NO);
        assert(argc == 2);
        checkWebKit([NSString stringWithUTF8String:argv[1]], row);
    }
}
