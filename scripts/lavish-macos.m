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
@property BOOL marked;
@end
@implementation TestParent
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)hasMarkedText { return self.marked; }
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

// A real AppKit event is delivered only to the ordered-out fixture. Use the
// same narrow gate as the app monitor, without posting to any input queue.
static NSEvent *press(NSWindow *window, NSString *text, unsigned short code, NSUInteger flags, BOOL repeat) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil
        characters:text charactersIgnoringModifiers:text isARepeat:repeat keyCode:code];
}

static NSMutableArray *messages;
static void capture(uint64_t copy, const char *json) {
    assert(copy == host.copyID);
    assert(!strstr(json, "lavish_url") && !strstr(json, "lavish_binding") && !strstr(json, "private-error"));
    [messages addObject:[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:json length:strlen(json)]
        options:0 error:nil]];
}

// Use the same check as the picker when nextCommand drains an emitted reply.
static BOOL currentReply(NSDictionary *reply) {
    return sy_current(1, [reply[@"intent"] unsignedLongLongValue], [reply[@"input"] unsignedLongLongValue]);
}

// Hold the actual isolated-world replies before the native host emits them.
// A late key can have the same sender, action and document as the latest one.
static void checkDelayedKeys(NSWindow *window, SYReview *review, NSUInteger chord) {
    WKWebView *web = review.web;
    NSMutableArray<WKScriptMessage *> *held = [NSMutableArray new];
    review.interaction.key = ^(WKScriptMessage *message) { [held addObject:message]; };
    [messages removeAllObjects];
    NSEvent *escape = press(window, @"\033", 53, 0, NO);
    host.waiting = @"second";
    assert(![host handleEvent:escape]);
    [web keyDown:escape];
    assert(![host handleEvent:press(window, @"t", 17, 0, NO)]);
    checkJS(web, @"true");
    for (WKScriptMessage *reply in held) [host webKey:reply];
    assert(messages.count == 1 && [messages.firstObject[@"cancelled"] boolValue]);
    [messages removeAllObjects];
    [held removeAllObjects];

    for (NSEvent *key in @[press(window, @"\033", 53, 0, NO), press(window, @"\uf701", 125, chord, NO)]) {
        assert(![host handleEvent:key]);
        [web keyDown:key];
        waitFor(^BOOL{ return held.count == 1; });
        assert(![host handleEvent:press(window, @"t", 17, 0, NO)]);
        [host webKey:held.firstObject];
        assert(!messages.count);
        [held removeAllObjects];
    }
    for (NSInteger i = 0; i < 6; i++) {
        NSEvent *next = press(window, @"\uf701", 125, chord, NO);
        assert(![host handleEvent:next]);
        [web keyDown:next];
    }
    waitFor(^BOOL{ return held.count == 6; });
    [host webKey:held.firstObject];
    assert(!messages.count);
    [host webKey:held.lastObject];
    [host webKey:held.lastObject];
    assert(messages.count == 1 && [messages.lastObject[@"direction"] isEqual:@"next"]);
    NSDictionary *reply = messages.lastObject;
    assert(currentReply(reply));
    assert(![host handleEvent:press(window, @"t", 17, 0, NO)]);
    assert(!currentReply(reply));
    [held removeAllObjects];
    [messages removeAllObjects];
    NSEvent *next = press(window, @"\uf701", 125, chord, NO);
    assert(![host handleEvent:next]);
    uint64_t once = host.input;
    assert(![host handleEvent:next] && host.input == once);
    [web keyDown:next];
    waitFor(^BOOL{ return held.count == 1; });
    host.presentation++;
    [host webKey:held.firstObject];
    assert(!messages.count);
}

static void checkKeyboard(NSWindow *window, SYReview *review) {
    WKWebView *web = review.web;
    messages = [NSMutableArray new];
    host.notify = capture;
    NSUInteger chord = NSEventModifierFlagControl | NSEventModifierFlagCommand;
    NSEvent *next = press(window, @"\uf701", 125, chord, NO);
    NSEvent *previous = press(window, @"\uf700", 126, chord, NO);
    assert(!window.visible && [window makeFirstResponder:window.contentView]);
    TestParent *parent = (TestParent *)window.contentView;
    parent.marked = YES;
    assert(![host handleEvent:press(window, @"\r", 36, 0, NO)]);
    parent.marked = NO;
    assert(sy_composing(1));
    uint64_t queued = sy_reserve(1, "pending");
    assert([host handleEvent:next] && [messages.lastObject[@"direction"] isEqual:@"next"]);
    assert(!sy_current(1, queued, 0));
    assert(!sy_composing(1));
    // Hold the direction after native emission. An ignored repeat must
    // leave the one reply that replaces the pending selection usable.
    NSDictionary *pendingNext = messages.lastObject;
    for (int i = 0; i < 5; i++)
        assert([host handleEvent:press(window, @"\uf701", 125, chord, YES)]);
    assert(messages.count == 1 && currentReply(pendingNext));
    sy_reserve(1, "third");
    assert(!currentReply(pendingNext));
    sy_request(1, "cancel", "");

    // The same rule holds with an idle picker and the opposite direction.
    assert([host handleEvent:previous] && [messages.lastObject[@"direction"] isEqual:@"previous"]);
    NSDictionary *idlePrevious = messages.lastObject;
    assert([host handleEvent:press(window, @"\uf700", 126, chord, YES)]);
    assert(messages.count == 2 && currentReply(idlePrevious));
    parent.marked = YES;
    assert(![host handleEvent:press(window, @"\uf700", 126, chord, YES)]);
    assert(sy_composing(1) && !currentReply(idlePrevious));
    parent.marked = NO;
    assert(![host handleEvent:press(window, @"\uf701", 125, chord | NSEventModifierFlagShift, NO)]);
    // The picker has no pending selection to cancel. Tab and plain arrows
    // move locally without reserving a new intent before the shortcut drains.
    for (NSEvent *local in @[press(window, @"\t", 48, 0, NO),
                             press(window, @"\t", 48, NSEventModifierFlagShift, NO),
                             press(window, @"\uf700", 126, 0, NO),
                             press(window, @"\uf701", 125, 0, NO)]) {
        assert([host handleEvent:press(window, @"\uf701", 125, chord, NO)]);
        NSDictionary *direction = messages.lastObject;
        assert([direction[@"direction"] isEqual:@"next"] && currentReply(direction));
        assert(![host handleEvent:local]);
        assert(host.intent == [direction[@"intent"] unsignedLongLongValue] && !currentReply(direction));
    }
    host.covered = YES;
    assert(![host handleEvent:next]);
    host.covered = NO;
    assert([window makeFirstResponder:web]);
    checkJS(web, @"document.body.tabIndex=0; document.body.focus();document.activeElement===document.body");
    checkDelayedKeys(window, review, chord);
    review.interaction.key = ^(WKScriptMessage *message) { [host webKey:message]; };
    host.waiting = @"pending";
    assert(![host handleEvent:next] && !host.waiting && [host.anchor isEqual:@"pending"]);
    [web keyDown:next];
    waitFor(^BOOL{ return [messages.lastObject[@"anchor"] isEqual:@"pending"]; });
    // Both WebKit replies reach the native queue before either reaches
    // the picker. Only the second may traverse, still from the cancelled B.
    NSDictionary *first = messages.lastObject;
    assert([first[@"direction"] isEqual:@"next"] && currentReply(first));
    next = press(window, @"\uf701", 125, chord, NO);
    assert(![host handleEvent:next]);
    [web keyDown:next];
    waitFor(^BOOL{ return messages.lastObject != first; });
    NSDictionary *second = messages.lastObject;
    assert(!currentReply(first) && currentReply(second));
    assert([second[@"direction"] isEqual:@"next"] && [second[@"anchor"] isEqual:@"pending"]);
    sy_reserve(1, "third");
    assert(!host.anchor && !currentReply(second));
    sy_request(1, "cancel", "");
    [messages removeAllObjects];
    // The page owns selection, editors, commands, composition and modals.
    // Drain the WebKit queue with a script after each refusal.
    for (NSString *setup in @[
        @"document.querySelector('textarea').focus()",
        @"document.body.focus();getSelection().selectAllChildren(document.querySelector('a'))",
        @"getSelection().removeAllRanges();document.body.insertAdjacentHTML('beforeend','<span id=modeBadge>NORMAL [g]</span>')",
        @"modeBadge.textContent='INSERT'",
        @"modeBadge.textContent='NORMAL';document.body.insertAdjacentHTML('beforeend','<div role=dialog></div>')",
        @"document.querySelector('[role=dialog]').remove();window.addEventListener('keydown',e=>e.preventDefault(),{once:true,capture:true})"
    ]) {
        checkJS(web, [setup stringByAppendingString:@";true"]);
        next = press(window, @"\uf701", 125, chord, NO);
        assert(![host handleEvent:next]);
        [web keyDown:next];
        checkJS(web, @"true");
        assert(!messages.count);
    }
    checkJS(web, @"document.body.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowDown',ctrlKey:true,metaKey:true,bubbles:true}));true");
    assert(!messages.count);
    host.target = @"second";
    NSEvent *escape = press(window, @"\033", 53, 0, NO);
    assert(![host handleEvent:escape] && !host.target);
    [web keyDown:escape];
    checkJS(web, @"true");
    assert(messages.count == 1 && [messages.lastObject[@"cancelled"] boolValue]);
    assert([host handleEvent:press(window, @"l", 37, NSEventModifierFlagCommand, NO)]);
    assert([messages.lastObject[@"search"] boolValue]);
    assert([host handleEvent:press(window, @"w", 13, NSEventModifierFlagCommand, NO)]);
    assert([messages.lastObject[@"dismiss"] boolValue] && host.pool.count == 1);
    [host show:review];
    assert(simulateGPUIFrame(web) && hasKeyboard(web));
}

// The worker has no AppKit state. Replay valid and malformed producer rows
// here, including a binding swap while an activation is awaiting verification.
static NSDictionary *snapshot(NSArray *rows, NSArray *machines) {
    return @{@"schema":@"shipyard.bearings.v1", @"needs_you":@[], @"active":rows, @"snoozed":@[],
             @"recently_done":@[], @"dismissed":@[], @"machines":machines};
}

static void checkCatalog(NSDictionary *row) {
    NSString *scope = row[@"lavish_scope"];
    NSMutableDictionary *newer = [row mutableCopy];
    newer[@"lavish_updated_at"] = @"2026-04-01T10:00:00Z";
    newer[@"agent"] = @"astra";
    newer[@"title"] = @[@"/private-error"];
    newer[@"secret"] = @"private-error";
    NSMutableDictionary *other = [newer mutableCopy];
    other[@"id"] = @"OTHER";
    SYCatalog *catalog = [SYCatalog new];
    assert(![catalog decode:@{} previous:nil]);
    assert(![catalog decode:snapshot(@[NSNull.null], @[]) previous:nil]);
    assert([catalog decode:snapshot(@[newer, row, @{@"id":@"EMPTY"}], @[]) previous:nil]);
    assert(catalog.rows.count == 1 && [catalog.rows[0][@"agent"] isEqual:@"astra"]);
    assert(!catalog.rows[0][@"lavish_url"] && !catalog.rows[0][@"secret"] && !catalog.rows[0][@"title"]);
    assert([catalog decode:snapshot(@[row, other, newer], @[]) previous:nil]);
    assert(!catalog.lookup.count && ![catalog accepts:row]);
    newer[@"machine"] = @"mini";
    newer[@"lavish_url"] = @"http://127.0.0.1:8000/remote/mini/session/61abcdef01234567";
    NSDictionary *machine = @{@"name":@"mini", @"lavish_binding":scope};
    assert([catalog decode:snapshot(@[newer], @[machine]) previous:nil]);
    assert(catalog.lookup.count == 1 && !catalog.rows[0][@"lavish_binding"]);
    NSMutableDictionary *down = [machine mutableCopy];
    down[@"error"] = @"private-error";
    SYCatalog *offline = [SYCatalog new];
    assert([offline decode:snapshot(@[], @[down]) previous:catalog]);
    assert(!offline.lookup.count && [offline.rows[0][@"offline"] boolValue]);
    SYCatalog *next = [SYCatalog new];
    assert([next decode:snapshot(@[], @[machine]) previous:offline]);
    assert(!next.rows.count);
    down[@"lavish_binding"] = [scope stringByReplacingOccurrencesOfString:@"b" withString:@"c"];
    assert([next decode:snapshot(@[], @[down]) previous:offline]);
    assert(!next.rows.count && ![next accepts:catalog.lookup[scope]]);
    assert([next decode:snapshot(@[], @[]) previous:catalog]);
    assert(![next accepts:catalog.lookup[scope]]);
    catalog.observed = NSDate.date.timeIntervalSince1970;
    catalog.started = clock_gettime_nsec_np(CLOCK_MONOTONIC);
    assert(catalog.recent);
    catalog.observed -= 31;
    assert(!catalog.recent);
    catalog.observed += 32;
    assert(!catalog.recent);
}

// Drive the public mount/request boundary with an isolated catalog worker.
// A mount may share a read, but cannot inherit the previous copy's intent.
static void checkRequests(NSWindow *window, NSDictionary *row) {
    NSString *root = NSFileManager.defaultManager.currentDirectoryPath;
    NSString *path = [root stringByAppendingPathComponent:@"install.json"];
    NSString *crew = [root stringByAppendingPathComponent:@"fixture-crew"];
    NSString *command = @"#!/bin/sh\nexec /bin/cat snapshot\n";
    assert([command writeToFile:crew atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    assert([NSFileManager.defaultManager setAttributes:@{NSFilePosixPermissions:@0700} ofItemAtPath:crew error:nil]);
    NSDictionary *install = @{@"mod":@"shipyard-status", @"home":root, @"root":root, @"crew":crew};
    NSData *valid = [NSJSONSerialization dataWithJSONObject:snapshot(@[row], @[]) options:0 error:nil];
    assert([valid writeToFile:@"snapshot" atomically:YES]);
    assert([[NSJSONSerialization dataWithJSONObject:install options:0 error:nil] writeToFile:path atomically:YES]);
    messages = [NSMutableArray new];
    void *parent = (__bridge void *)window.contentView;
    NSString *scope = row[@"lavish_scope"];
    sy_mount(parent, 7, path.UTF8String, capture, false, false);
    sy_request(7, "present", scope.UTF8String);
    uint64_t generation = host.snapshot;
    assert(host.desired && host.reading);
    sy_request(7, "initial", "");
    assert(host.snapshot == generation);
    sy_mount(parent, 0, path.UTF8String, capture, false, false);
    sy_mount(parent, 8, path.UTF8String, capture, false, false);
    sy_request(8, "initial", "");
    assert(host.snapshot == generation && !host.desired);
    waitFor(^BOOL{ return !host.reading; });
    assert(host.catalog.recent && !host.target && !host.pool.count);

    sy_request(8, "present", scope.UTF8String);
    SYReview *first = host.provisional;
    assert(first && !host.reading);
    sy_request(8, "cancel", "");
    sy_request(8, "open", scope.UTF8String);
    assert(first.cancelled && host.provisional && host.provisional != first);
    // The new lookup revokes a target even before the picker consumes it.
    SYCatalog *empty = [SYCatalog new];
    assert([empty decode:snapshot(@[], @[]) previous:host.catalog]);
    SYReview *second = host.provisional;
    [host commit:empty];
    assert(second.cancelled && !host.target && !host.pool.count);

    sy_request(8, "refresh", "");
    sy_request(8, "browser", scope.UTF8String);
    assert(host.trailing && host.desired);
    sy_request(8, "cancel", "");
    waitFor(^BOOL{ return !host.reading; });
    assert(host.snapshot == generation + 1 && !host.trailing && !host.desired);
    host.catalog.observed -= 31;
    sy_request(8, "open", scope.UTF8String);
    assert(host.desired && !host.target);
    sy_mount(parent, 8, path.UTF8String, capture, false, true);
    waitFor(^BOOL{ return !host.reading; });
    assert(!host.target && !host.desired && !host.visible);
    sy_mount(parent, 8, path.UTF8String, capture, false, false);
    assert([@"{" writeToFile:@"snapshot" atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    sy_request(8, "refresh", "");
    waitFor(^BOOL{ return !host.reading; });
    assert(host.catalogError && host.catalog.rows.count == 1);
    sy_request(8, "open", scope.UTF8String);
    assert(host.desired && !host.provisional);
    waitFor(^BOOL{ return !host.reading; });
    assert(!host.desired && !host.visible);
    assert([valid writeToFile:@"snapshot" atomically:YES]);
    sy_request(8, "refresh", "");
    waitFor(^BOOL{ return !host.reading; });
    assert(!host.catalogError && host.catalog.recent);
    uint64_t a = sy_reserve(8, scope.UTF8String);
    [host offerBrowser:scope reason:@"full"];
    NSDictionary *offer = messages.lastObject;
    assert([offer[@"intent"] unsignedLongLongValue] == a && [offer[@"full"] isEqual:scope]);
    uint64_t b = sy_reserve(8, "other");
    uint64_t retry = sy_reserve(8, scope.UTF8String);
    assert(!sy_current(8, a, 0) && !sy_current(8, b, 0) && sy_current(8, retry, 0));
    assert(!sy_current(7, retry, 0));
    sy_request(8, "open", scope.UTF8String);
    assert(host.provisional);

    // Detect the new installation at the verification callback itself.
    // Keep the old view for explicit draft recovery, never as a new route.
    NSMutableDictionary *draftRow = [row mutableCopy];
    NSString *draft = [@"a" stringByPaddingToLength:64 withString:@"a" startingAtIndex:0];
    draftRow[@"lavish_scope"] = draft;
    SYReview *retained = [[SYReview alloc] initWithRow:draftRow];
    retained.slot = 1;
    host.pool[draft] = retained;
    SYReview *loading = host.provisional;
    NSMutableDictionary *replacement = [install mutableCopy];
    replacement[@"home"] = [root stringByAppendingPathComponent:@"other"];
    assert([[NSJSONSerialization dataWithJSONObject:replacement options:0 error:nil] writeToFile:path atomically:YES]);
    assert(![host canFinish:loading revision:host.revision]);
    assert(loading.cancelled && !host.catalog && !host.provisional && !host.visible && !host.reading);
    assert([messages[messages.count-2][@"reset"] boolValue]);
    assert([messages.lastObject[@"retained"][0][@"replaced"] boolValue]);
    sy_request(8, "open", scope.UTF8String);
    assert(!host.target && !host.waiting && !host.visible);
    sy_request(8, "return", draft.UTF8String);
    assert([host.visible isEqual:draft] && host.pool[draft] == retained);
    [host.pool removeAllObjects];
    host.visible = nil;
    assert([@"{}" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    sy_request(8, "refresh", "");
    assert(!host.catalog && !host.provisional && !host.visible);
    sy_mount(parent, 0, path.UTF8String, capture, false, false);
    [NSEvent removeMonitor:host.keyMonitor];
    [NSNotificationCenter.defaultCenter removeObserver:host.resignObserver];
    host = nil;
}

static void checkWebKit(NSString *origin, NSDictionary *row) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    [NSApp finishLaunching];
    TestWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1200, 900)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    window.contentView = [TestParent new];
    NSMutableDictionary *fixture = [row mutableCopy];
    fixture[@"lavish_url"] = [origin stringByAppendingString:@"/session/61abcdef01234567"];
    setWatcher(@"initial", 1);
    checkRequests(window, fixture);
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
    RedrawReview *r = [[RedrawReview alloc] initWithRow:fixture];
    if (@available(macOS 12.0, *)) {
        assert([r supportsVerifiedReload]);
    } else {
        return;
    }
    host.pool[row[@"lavish_scope"]] = r;
    host.catalog = [SYCatalog new];
    host.subscribed = YES;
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
    checkKeyboard(window, r);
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

        checkCatalog(row);
        checkCompatibility(row, YES);
        checkCompatibility(row, NO);
        assert(argc == 2);
        checkWebKit([NSString stringWithUTF8String:argv[1]], row);
    }
}
