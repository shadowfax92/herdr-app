// No visible window or browser. The policy matrix uses a fake transport and
// the WebKit tests use the Bun runner's private loopback watcher.
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
static NSMutableArray<NSURL *> *launches;
@interface TestLauncher : NSObject
@end
@implementation TestLauncher
+ (id)sharedWorkspace { return [TestLauncher new]; }
- (BOOL)openURL:(NSURL *)url { [launches addObject:url]; return YES; }
@end
#define NSWorkspace TestLauncher
#import "../src/window/lavish.m"
#undef NSWorkspace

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
    host.queued = @"second";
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
    assert(messages.count == 1 && [messages.lastObject[@"key"] isEqual:@"ArrowDown"]);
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
    uint64_t queued = sy_reserve(1, false, "pending");
    assert([host handleEvent:next] && [messages.lastObject[@"key"] isEqual:@"ArrowDown"]);
    assert(!sy_current(1, queued, 0));
    assert(!sy_composing(1));
    // Hold the direction after native emission. An ignored repeat must
    // leave the one reply that replaces the pending selection usable.
    NSDictionary *pendingNext = messages.lastObject;
    for (int i = 0; i < 5; i++)
        assert([host handleEvent:press(window, @"\uf701", 125, chord, YES)]);
    assert(messages.count == 2 && currentReply(pendingNext));
    sy_reserve(1, false, "third");
    assert(!currentReply(pendingNext));
    sy_request(1, "cancel", "");

    // The same rule holds with an idle picker and the opposite direction.
    assert([host handleEvent:previous] && [messages.lastObject[@"key"] isEqual:@"ArrowUp"]);
    NSDictionary *idlePrevious = messages.lastObject;
    assert([host handleEvent:press(window, @"\uf700", 126, chord, YES)]);
    assert(messages.count == 3 && currentReply(idlePrevious));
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
        assert([direction[@"key"] isEqual:@"ArrowDown"] && currentReply(direction));
        assert(![host handleEvent:local]);
        assert(host.intent == [direction[@"intent"] unsignedLongLongValue] && !currentReply(direction));
    }
    // Idle A, both presses queued. A repeat adds no fact, while a local
    // keystroke invalidates the whole run before dequeue.
    for (int i=0; i<2; ++i) assert([host handleEvent:press(window, @"\uf701", 125, chord, NO)]);
    assert([host handleEvent:press(window, @"\uf701", 125, chord, YES)]);
    assert(([messages.lastObject[@"directions"] isEqual:@[@"ArrowDown", @"ArrowDown"]]));
    NSDictionary *queuedPair = messages.lastObject;
    assert(currentReply(queuedPair));
    assert(![host handleEvent:press(window, @"t", 17, 0, NO)] && !currentReply(queuedPair));
    host.covered = YES;
    assert(![host handleEvent:next]);
    host.covered = NO;
    assert([window makeFirstResponder:web]);
    checkJS(web, @"document.body.tabIndex=0; document.body.focus();document.activeElement===document.body");
    checkDelayedKeys(window, review, chord);
    review.interaction.key = ^(WKScriptMessage *message) { [host webKey:message]; };
    host.queued = @"pending";
    assert(![host handleEvent:next] && !host.queued && [host.anchor isEqual:@"pending"]);
    [web keyDown:next];
    waitFor(^BOOL{ return [messages.lastObject[@"anchor"] isEqual:@"pending"]; });
    // Both WebKit replies reach the native queue before either reaches
    // the picker. Only the second may traverse, still from the cancelled B.
    NSDictionary *first = messages.lastObject;
    assert([first[@"key"] isEqual:@"ArrowDown"] && currentReply(first));
    next = press(window, @"\uf701", 125, chord, NO);
    assert(![host handleEvent:next]);
    [web keyDown:next];
    waitFor(^BOOL{ return messages.lastObject != first; });
    NSDictionary *second = messages.lastObject;
    assert(!currentReply(first) && currentReply(second));
    assert([second[@"key"] isEqual:@"ArrowDown"] && [second[@"anchor"] isEqual:@"pending"]);
    assert(([second[@"directions"] isEqual:@[@"ArrowDown", @"ArrowDown"]]));
    sy_reserve(1, false, "third");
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
    assert([messages.lastObject[@"key"] isEqual:@"l"]);
    assert([host handleEvent:press(window, @"w", 13, NSEventModifierFlagCommand, NO)]);
    assert([messages.lastObject[@"key"] isEqual:@"w"] && host.pool.count == 1);
    [host show:review];
    assert(simulateGPUIFrame(web) && hasKeyboard(web));
}

// Exercise the real top-frame bridge. Only the frozen document holding
// this attempt's challenge may be recycled, even on a delayed reply.
static void checkRelease(WKWebView *web) {
    SYReview *probe = [SYReview new];
    probe.web = web;
    probe.opening = 1;
    probe.capability = @{@"document":@"test"};
    checkJS(web, @"window.LavishDraftV1={prepareRelease(request){document.body.inert=window.freeze;"
                  "return {...request,sequence:4,revision:1,status:'safe',reason:'committed',...window.override}},"
                  "resume(request){document.body.inert=false}};true");
    for (NSString *change in @[@"status:'keep'", @"challenge:'wrong'", @"document:'old'",
                                @"opening:true", @"sequence:-1", @"revision:false", @"reason:'busy'",
                                @"unfrozen:true", @""]) {
        checkJS(web, [NSString stringWithFormat:@"window.override={%@}; window.freeze=!override.unfrozen; true", change]);
        __block BOOL finished = NO;
        [probe prepare:^(BOOL safe) {
            assert(safe == !change.length);
            finished = YES;
        }];
        waitFor(^BOOL{ return finished; });
        [probe resume];
        checkJS(web, @"!document.body.inert");
    }
    [probe prepare:^(BOOL safe) { assert(0 && "retired proof"); }];
    [probe resume];
    checkJS(web, @"!document.body.inert");
    assert(!probe.challenge);
    probe.crashed = YES;
    [probe prepare:^(BOOL safe) { assert(!safe); }];
    probe.crashed = NO;
    probe.capability = nil;
    [probe prepare:^(BOOL safe) { assert(!safe); }];
}

// Keep the actual resolver, validation, private session and openTarget
// callbacks. Only the pinned test paths, OS capability and launcher differ.
@interface PinnedHost : SYHost
@end
@implementation PinnedHost
- (NSDictionary *)record { return self.installation; }
@end

static void checkTargets(NSWindow *window, NSDictionary *local) {
    host = [PinnedHost new];
    host.parent = window.contentView;
    host.copyID = 1;
    host.notify = capture;
    messages = [NSMutableArray new];
    launches = [NSMutableArray new];
    NSString *root = NSFileManager.defaultManager.currentDirectoryPath;
    NSString *script = [root stringByAppendingPathComponent:@"client"];
    assert([@"#!/bin/sh\n/bin/cat target.json\n" writeToFile:script atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    assert(!chmod(script.fileSystemRepresentation, 0700));
    NSString *scope = local[@"lavish_scope"], *ticket = [@"a" stringByPaddingToLength:64 withString:@"a" startingAtIndex:0];
    host.installation = @{@"root":root, @"home":root, @"client":script, @"installation":scope,
                          @"port":[NSURL URLWithString:local[@"lavish_url"]].port};
    NSMutableDictionary *row = [local mutableCopy];
    [row addEntriesFromDictionary:@{@"schema":@"shipyard.report-target.v1", @"installation":scope, @"binding":scope,
        @"machine":@"", @"ticket":ticket, @"owner":@"review", @"page":@"page.html", @"opening":@1, @"state":@"open"}];
    void (^save)(void) = ^{
        assert([[NSJSONSerialization dataWithJSONObject:row options:0 error:nil] writeToFile:@"target.json" atomically:YES]);
    };
    save();
    Method capability = class_getInstanceMethod(SYReview.class, @selector(supportsVerifiedReload));
    IMP original = method_setImplementation(capability, imp_implementationWithBlock(^BOOL(id review){return NO;}));
    setWatcher(@"initial", 1);
    [host openTarget:scope ticket:ticket handle:nil browser:NO reload:NO];
    waitFor(^BOOL{ return !host.target; });
    assert([messages.lastObject[@"fallback"] isEqual:scope] && !launches.count && !host.pool.count);
    [host openTarget:scope ticket:ticket handle:nil browser:YES reload:NO];
    waitFor(^BOOL{ return !host.target; });
    assert(launches.count == 1 && [launches[0].absoluteString isEqual:row[@"lavish_url"]]);
    for (NSString *mode in @[@"wrong-home", @"public-changed"]) {
        setWatcher(mode, 1);
        [host openTarget:scope ticket:ticket handle:nil browser:YES reload:NO];
        waitFor(^BOOL{ return !host.target; });
        assert(launches.count == 1 && messages.lastObject[@"error"]);
    }
    imp_removeBlock(method_setImplementation(capability, original));

    // A volatile document is never replaced by a newly resolved opening.
    setWatcher(@"initial", 1);
    [host openTarget:scope ticket:ticket handle:nil browser:NO reload:NO];
    waitFor(^BOOL{ return !host.target; });
    SYReview *held = host.activeReview;
    assert(held && !held.capability);
    checkJS(held.web, @"document.querySelector('textarea').value='volatile';true");

    // Two tab-only views must not prevent the next verified load. Use
    // separate scoped frames on the same disposable loopback watcher.
    NSString *second = [@"c" stringByPaddingToLength:64 withString:@"c" startingAtIndex:0];
    NSString *third = [@"d" stringByPaddingToLength:64 withString:@"d" startingAtIndex:0];
    for (NSString *next in @[second, third]) {
        row[@"lavish_scope"] = next;
        save();
        [host openTarget:next ticket:ticket handle:nil browser:NO reload:NO];
        waitFor(^BOOL{ return !host.target; });
        assert([host.visible isEqual:next] && !host.activeReview.capability);
        assert(!messages.lastObject[@"full"] && !messages.lastObject[@"fallback"]);
        if (next == second) checkJS(host.activeReview.web, @"document.querySelector('textarea').value='two';true");
    }
    assert(host.pool.count == 3 && host.pool[scope] == held && launches.count == 1);
    checkJS(host.pool[second].web, @"document.querySelector('textarea').value==='two'");
    for (NSDictionary *item in messages.lastObject[@"retained"]) assert(!item[@"slot"]);

    // Pause the queue so ten overlapping selections are deterministic.
    // Superseded clients must not consume the watcher's connection budget.
    host.resolutions.suspended = YES;
    for (int i = 0; i < 10; i++) {
        NSString *next = i % 2 ? third : second;
        assert(sy_reserve(1, false, next.UTF8String));
        sy_request(1, "open", [NSString stringWithFormat:@"%@:%@:", next, ticket].UTF8String);
    }
    NSInteger pending = 0;
    for (NSOperation *operation in host.resolutions.operations) if (!operation.cancelled) pending++;
    assert(pending == 1);
    host.resolutions.suspended = NO;
    waitFor(^BOOL{ return !host.target; });
    assert([host.visible isEqual:third] && !messages.lastObject[@"error"]);
    row[@"lavish_scope"] = scope;

    // A return racing cleanup keeps the original view. Only a later
    // challenge issued after hiding it again can retire that document.
    SYReview *other = host.pool[second];
    other.capability = @{@"document":@"other"};
    checkJS(other.web, @"window.LavishDraftV1={prepareRelease(request){document.body.inert=true;"
                       "return new Promise(resolve=>window.finishProof=()=>resolve({...request,sequence:2,"
                       "revision:1,status:'safe',reason:'committed'}))},resume(){document.body.inert=false}};true");
    [host recycle:other];
    checkJS(other.web, @"document.body.inert");
    [host show:other];
    checkJS(other.web, @"finishProof();!document.body.inert && document.querySelector('textarea').value==='two'");
    [host recycle:other];
    assert(!other.challenge && host.activeReview == other);
    [host show:host.pool[third]];
    [host recycle:other];
    checkJS(other.web, @"finishProof();true");
    waitFor(^BOOL{ return !host.pool[second]; });
    assert([host.visible isEqual:third] && host.pool[scope] == held);

    // Interrupt a real WebKit freeze. The refused/late reply must neither
    // remove the view nor restart page activity after it goes offline.
    held.capability = @{@"document":@"test"};
    checkJS(held.web, @"window.LavishDraftV1={prepareRelease(request){document.body.inert=true;"
                      "return new Promise(resolve=>window.reply=()=>resolve({...request,sequence:1,"
                      "revision:1,status:'safe',reason:'committed'}))},resume(){window.resumed=true}};true");
    NSString *payload = [NSString stringWithFormat:@"%@:%@:%@", scope, ticket, held.handle];
    sy_request(1, "recycle", [payload stringByAppendingString:@"9"].UTF8String);
    assert(!held.challenge);
    sy_request(1, "recycle", payload.UTF8String);
    checkJS(held.web, @"document.body.inert");
    host.visible = nil;
    [host isolate:held];
    waitFor(^BOOL{ return held.isolated; });
    checkJS(held.web, @"reply();!document.body.inert && !window.resumed");
    assert(!held.challenge && host.pool[scope] == held);
    row[@"ticket"] = scope;
    save();
    for (NSString *bad in @[@"99", @""]) {
        [host openTarget:scope ticket:scope handle:bad browser:NO reload:NO];
        assert(!host.visible && !host.target);
    }
    [host openTarget:scope ticket:ticket handle:held.handle browser:NO reload:NO];
    waitFor(^BOOL{ return !host.target; });
    assert(!host.visible);
    [host openTarget:scope ticket:scope handle:held.handle browser:NO reload:NO];
    waitFor(^BOOL{ return !host.target; });
    assert(host.activeReview == held && [held.row[@"ticket"] isEqual:ticket]);
    checkJS(held.web, @"document.querySelector('textarea').readOnly && document.querySelector('textarea').value==='volatile'");
    checkJS(held.web, @"document.querySelector('textarea').focus();document.querySelector('button').disabled=false;true");
    checkJS(held.web, @"document.activeElement.tagName==='TEXTAREA' && document.querySelector('button').disabled");
    host.visible = nil;
    row[@"opening"] = @2;
    save();
    [host openTarget:scope ticket:scope handle:held.handle browser:NO reload:NO];
    waitFor(^BOOL{ return !host.target; });
    assert(!host.visible && host.pool[scope] == held && launches.count == 1);

    // The legacy adapter has no durable draft proof. It must reuse even a
    // non-preferred original view after opening a third preferred page.
    host = [PinnedHost new];
    host.parent = window.contentView;
    host.home = root;
    host.installation = @{@"legacy":@YES, @"home":root};
    host.store = WKWebsiteDataStore.nonPersistentDataStore;
    host.copyID = 1;
    host.notify = capture;
    for (NSString *next in @[scope,second,third,scope]) {
        NSMutableDictionary *legacy = [local mutableCopy];
        legacy[@"lavish_scope"] = next;
        host.catalog = @{next:legacy};
        [host activate:next browser:NO];
        waitFor(^BOOL{ return !host.target; });
        assert([host.visible isEqual:next] && launches.count == 1);
        if (host.pool.count == 1) checkJS(host.activeReview.web, @"document.querySelector('textarea').value='legacy';true");
    }
    assert(host.pool.count == 3);
    checkJS(host.activeReview.web, @"document.querySelector('textarea').value==='legacy'");
}

static void checkWebKit(NSString *origin, NSDictionary *row) {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
    [NSApp finishLaunching];
    TestWindow *window = [[TestWindow alloc] initWithContentRect:NSMakeRect(0, 0, 1200, 900)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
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
    // Legacy is reached only with the actual earlier package marker and
    // no descriptor, client executable or report module.
    assert(![host record]);
    assert([NSFileManager.defaultManager createDirectoryAtPath:@"source/apps/watcher"
        withIntermediateDirectories:YES attributes:nil error:nil]);
    assert([@"shipyard-watcher = \"shipyard.watcher.cli:main\"" writeToFile:@"source/apps/watcher/pyproject.toml"
        atomically:YES encoding:NSUTF8StringEncoding error:nil]);
    assert([host registration] < 0);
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
    checkKeyboard(window, r);
    checkJS(web, @"window.marker=true; sessionStorage.draft=document.querySelector('textarea').value='unsent'; true");
    for (NSString *mode in @[@"drift", @"wrong", @"wrong-home", @"redirect", @"bad-bootstrap", @"pinned", @"again", @"search", @"unfocused"]) {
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
    checkRelease(web);
    r.redraw = nil;
    NSDictionary *original = host.record;
    assert([[NSData dataWithContentsOfFile:host.installPath] writeToFile:host.installPath atomically:YES]);
    assert(![original isEqual:host.record]);
    assert(host.registration < 0 && r.quarantined && !host.activeReview);
    host.seenFeed = YES;
    assert(!host.record);
    checkTargets(window, local);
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
