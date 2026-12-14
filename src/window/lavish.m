// macOS-only companion to the fork's shipyard-lavish mod. One top-level
// document per selected review. No shell bridge, shared browser cookies or
// credential-bearing inputs from the agent-authored report.
#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

typedef void (^SYResult)(NSString *error);

// The host understands this generation of the embedded keyboard and bootstrap
// contract. Browser chrome is served by its own watcher and can evolve separately.
static const NSInteger SYEmbeddedProtocol = 7;
static BOOL positiveInteger(id number) {
    return [number isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)number) != CFBooleanGetTypeID()
        && [number integerValue] > 0 && [number isEqual:@([number integerValue])];
}

static BOOL matches(NSString *s, NSString *pattern) {
    return [s isKindOfClass:NSString.class] &&
        [s rangeOfString:pattern options:NSRegularExpressionSearch].length == s.length && s.length;
}

// Herdr's Edit menu supplies Copy and Paste, but no native Select All or
// Undo items. Resolve those equivalents on the focused document only. Sending
// them back through the app would run a terminal or picker binding instead.
@interface SYWebView : WKWebView
@end
@implementation SYWebView
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    NSUInteger flags = event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
        NSEventModifierFlagControl | NSEventModifierFlagShift);
    BOOL composing = [self respondsToSelector:@selector(hasMarkedText)] && [(id)self hasMarkedText];
    if ((flags & ~NSEventModifierFlagShift) == NSEventModifierFlagCommand && !composing) {
        NSString *key = event.charactersIgnoringModifiers.lowercaseString;
        if ([key isEqual:@"a"] && flags == NSEventModifierFlagCommand) {
            [self selectAll:nil];
            return YES;
        }
        if ([key isEqual:@"z"]) {
            if (flags & NSEventModifierFlagShift) [self.undoManager redo];
            else [self.undoManager undo];
            return YES;
        }
    }
    return [super performKeyEquivalent:event];
}
@end

// Only injected code in WebKit's isolated world can post these messages.
// The page has neither a native API nor a way to mark a synthetic click trusted.
@interface SYInteraction : NSObject <WKScriptMessageHandler>
@property(nonatomic, copy) void (^key)(WKScriptMessage *);
@property(nonatomic, copy) void (^link)(WKScriptMessage *);
@property(nonatomic) uint64_t fileRevision;
@end
@implementation SYInteraction
- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
    WKWebView *web = message.webView;
    // An upload may start while a reload decision is waiting on the network.
    // This only invalidates that decision, even if focus has since moved.
    if (message.frameInfo.mainFrame && [message.name isEqual:@"leave"] && [message.body isEqual:@"file"]) {
        self.fileRevision++;
        return;
    }
    if (!web.window.isKeyWindow || web.window.attachedSheet || web.isHiddenOrHasHiddenAncestor) return;
    if ([message.name isEqual:@"link"]) {
        if (self.link) self.link(message);
    } else if (message.frameInfo.mainFrame && self.key && [message.name isEqual:@"leave"] &&
               [message.body isKindOfClass:NSDictionary.class] && positiveInteger(message.body[@"input"]) &&
               [@[@"escape", @"focus", @"previous", @"next"] containsObject:message.body[@"action"]]) {
        self.key(message);
    }
}
@end

// The popup is disposable. Its session pool is not. A revision invalidates
// async work on search, superseding selections, dismissal and app switching.
// Only the mod receives status messages, never any content in the WKWebView.
typedef void (*SYNotify)(uint64_t, const char *);
typedef void (*SYDetach)(void *);

@class SYReview, SYCatalog;
@interface SYHost : NSObject
@property(nonatomic, weak) NSView *parent;
@property(nonatomic, strong) NSMutableDictionary<NSString *, SYReview *> *pool;
@property(nonatomic, strong) SYCatalog *catalog;
@property(nonatomic, copy) NSString *catalogError;
@property(nonatomic, strong) SYReview *provisional;
@property(nonatomic, copy) NSString *anchor, *queued, *waiting, *webAction;
@property(nonatomic, copy) NSDictionary *expectedRoute;
@property(nonatomic) BOOL composing, trailing, subscribed, activated, restored, installationChanged;
@property(nonatomic, copy) NSString *home, *installPath, *visible, *target;
@property(nonatomic, strong) NSDictionary *installation;
@property(nonatomic, strong) WKWebsiteDataStore *store;
@property(nonatomic, copy) NSString *previous;
@property(nonatomic, copy) void (^desired)(void);
@property(nonatomic) BOOL fresh;
@property(nonatomic, strong) id resignObserver;
@property(nonatomic) uint64_t copyID, revision, snapshot, presentation;
// intent spans both GPUI queues. input identifies a single AppKit event
// while its trusted WebKit decision is in flight, even for identical keys.
@property(nonatomic) uint64_t intent, input, keyPresentation;
@property(nonatomic) SYNotify notify;
@property(nonatomic) SYDetach detach;
@property(nonatomic, strong) id keyMonitor;
@property(nonatomic, strong) NSHashTable<NSEvent *> *webEvents;
@property(nonatomic) BOOL compact, searching, covered, reading;
@property(nonatomic) BOOL focusRequested;
// A redraw during verification may temporarily detach the keyboard owner.
@property(nonatomic, weak) SYReview *detachedKeyboardOwner;
- (NSDictionary *)record;
- (BOOL)retains:(SYReview *)review;
- (void)withhold:(SYReview *)review;
- (void)publish;
@end

// Data comes from the installation's own bearings, never from the mod command.
// Check both the literal spelling and the parsed origin before using a link.
@interface SYReview : NSObject <WKNavigationDelegate, WKUIDelegate, NSURLSessionTaskDelegate>
@property(nonatomic, copy) NSDictionary *row;
@property(nonatomic, copy) NSString *key, *base, *origin, *browserBase, *owner, *page;
@property(nonatomic) NSInteger slot;
@property(nonatomic) BOOL ended, browserOnly;
@property(nonatomic) NSInteger opening;
@property(nonatomic, strong) WKWebView *web;
@property(nonatomic, strong) NSURLSession *client;
@property(nonatomic, copy) SYResult ready;
@property(nonatomic, strong) SYInteraction *interaction;
@property(nonatomic, copy) void (^lost)(void);
// A fresh probe stages the next opening. It must never rewrite the live
// review before the corresponding WebKit navigation has verified its bootstrap.
@property(nonatomic, weak) SYHost *host;
@property(nonatomic, strong) SYReview *probe, *reload;
@property(nonatomic, strong) NSData *sessionData;
@property(nonatomic, strong) NSHTTPURLResponse *sessionResponse;
@property(nonatomic) BOOL loadingResponse;
@property(nonatomic, strong) WKNavigation *navigation;
@property(nonatomic) uint64_t presentation, fileRevision;
@property(nonatomic) BOOL unverified;
@property(nonatomic) BOOL crashed, sessionStarted, reloadBlocked, cancelled;
@property(nonatomic, strong) dispatch_group_t compilation;
@property(nonatomic, strong) WKContentRuleList *rules;
@end

@implementation SYReview
- (instancetype)initWithRow:(NSDictionary *)row {
    self = [super init];
    if (!self) return nil;
    NSString *link = row[@"lavish_url"], *machine = row[@"machine"] ?: @"";
    if (!matches(row[@"lavish_scope"], @"[a-f0-9]{64}") ||
        ![machine isKindOfClass:NSString.class] ||
        (machine.length && !matches(machine, @"[A-Za-z0-9_.-]+")) ||
        ![link isKindOfClass:NSString.class] || ![row[@"id"] isKindOfClass:NSString.class]) return nil;
    NSURL *url = [NSURL URLWithString:link];
    _key = url.lastPathComponent;
    if (!matches(_key, @"[a-f0-9]{16,64}") || url.port.integerValue < 1 || url.port.integerValue > 65535) return nil;
    _origin = [NSString stringWithFormat:@"http://127.0.0.1:%@", url.port];
    NSString *prefix = machine.length ? [@"/remote/" stringByAppendingString:machine] : @"";
    _browserBase = [_origin stringByAppendingString:prefix];
    if (![link isEqual:[NSString stringWithFormat:@"%@/session/%@", _browserBase, _key]]) return nil;
    _base = [NSString stringWithFormat:@"%@/embedded/%@%@", _origin, row[@"lavish_scope"], prefix];
    _row = [row copy];
    return self;
}

- (NSString *)session { return [NSString stringWithFormat:@"%@/session/%@", self.base, self.key]; }

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
    completionHandler:(void (^)(NSURLRequest *))complete {
    complete(nil);
}

// The watcher inlines its chrome. During a reload, inspect the JSON in a
// response before WebKit can replace a document holding drafts. The tag
// belongs to protocol 7. Fail closed if a new template changes the contract.
static NSData *bootstrapJSON(NSData *html) {
    if (html.length > 2 * 1024 * 1024) return nil;
    NSString *page = [[NSString alloc] initWithData:html encoding:NSUTF8StringEncoding];
    NSRange tag = [page rangeOfString:@"<script id=\"lavish-bootstrap\" type=\"application/json\">"];
    if (!tag.length) return nil;
    NSUInteger start = NSMaxRange(tag);
    NSRange end = [page rangeOfString:@"</script>" options:0 range:NSMakeRange(start, page.length - start)];
    if (!end.length) return nil;
    return [[page substringWithRange:NSMakeRange(start, end.location - start)] dataUsingEncoding:NSUTF8StringEncoding];
}

- (void)read:(NSString *)path then:(void (^)(NSInteger, NSDictionary *))block {
    [[self.client dataTaskWithURL:[NSURL URLWithString:path] completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if ([path isEqual:self.session]) {
            if (![response isKindOfClass:NSHTTPURLResponse.class] || ![response.URL.absoluteString isEqual:path] ||
                ![response.MIMEType isEqual:@"text/html"]) { block(0, nil); return; }
            self.sessionResponse = (NSHTTPURLResponse *)response;
            self.sessionData = data;
            data = bootstrapJSON(data);
        }
        id value = !error && [(NSHTTPURLResponse *)response statusCode] == 200 && data.length && data.length < 65536
            ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        block(error ? 0 : [(NSHTTPURLResponse *)response statusCode], [value isKindOfClass:NSDictionary.class] ? value : nil);
    }] resume];
}

- (BOOL)matchesState:(NSDictionary *)state {
    return [state[@"task"] isEqual:self.row[@"id"]] && positiveInteger(state[@"protocol"]) &&
        [state[@"owner"] isKindOfClass:NSString.class] && [state[@"owner"] length] &&
        positiveInteger(state[@"opening"]);
}

// Decide before opening an editor. Once a draft exists, a browser cannot
// inherit its session storage and a second WebKit GET can replace its DOM.
- (BOOL)supportsVerifiedReload {
    if (@available(macOS 12.0, *))
        return [WKWebView instancesRespondToSelector:@selector(loadSimulatedRequest:response:responseData:)];
    return NO;
}

// A pre-embedding watcher can report the same protocol as a newer one. Probe
// the selected scoped state on every cold open so a watcher restart cannot
// inherit cached capability. Never downgrade a binding refusal (409), redirect,
// transport error or wrong identity to an unscoped request.
- (void)verify:(NSString *)home browser:(BOOL)browser then:(SYResult)done {
    [self verify:home browser:browser reopening:nil then:done];
}

typedef NS_ENUM(NSInteger, SYBootstrap) { SYInvalid, SYBrowserOnly, SYSupported };

- (SYBootstrap)checkBootstrap:(NSDictionary *)info {
    BOOL match = [info isKindOfClass:NSDictionary.class] && [info[@"base_path"] isKindOfClass:NSString.class] &&
        positiveInteger(info[@"protocol"]) && positiveInteger(info[@"opening"]) &&
        [info[@"key"] isEqual:self.key] && [info[@"task"] isEqual:self.row[@"id"]] &&
        [info[@"owner"] isEqual:self.owner] && [info[@"opening"] isEqual:@(self.opening)] &&
        [[self.origin stringByAppendingString:info[@"base_path"]] isEqual:self.base];
    if (!match) return SYInvalid;
    return [info[@"protocol"] isEqual:@(SYEmbeddedProtocol)] ? SYSupported : SYBrowserOnly;
}

- (void)verify:(NSString *)home browser:(BOOL)browser reopening:(SYReview *)old then:(SYResult)done {
    NSURLSessionConfiguration *cfg = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    cfg.timeoutIntervalForRequest = 18;
    cfg.connectionProxyDictionary = @{};
    cfg.URLCache = nil;
    self.client = [NSURLSession sessionWithConfiguration:cfg delegate:self delegateQueue:NSOperationQueue.mainQueue];
    SYResult finish = ^(NSString *error) {
        [self.client finishTasksAndInvalidate];
        done(error);
    };
    [self read:[self.origin stringByAppendingString:@"/health"] then:^(NSInteger status, NSDictionary *health) {
        // Foundation shortens /private/tmp to /tmp on macOS.
        NSString *actual = health[@"home"];
        NSNumber *version = health[@"protocol"];
        if (status != 200 || ![actual isKindOfClass:NSString.class] || !actual.isAbsolutePath ||
            ![actual.stringByResolvingSymlinksInPath isEqual:home.stringByResolvingSymlinksInPath] ||
            ![health[@"app"] isEqual:@"shipyard-lavish"] || !positiveInteger(version)) {
            finish(@"Check the Shipyard installation and watcher.");
            return;
        }
        NSString *path = [NSString stringWithFormat:@"/api/%@/state", self.key];
        [self read:[self.base stringByAppendingString:path] then:^(NSInteger code, NSDictionary *state) {
            NSString *changed = @"Report unavailable or changed. Refresh and try again.";
            if (code != 404 && ![self matchesState:state]) { finish(changed); return; }
            self.browserOnly = code == 404 || version.integerValue != SYEmbeddedProtocol ||
                ![state[@"protocol"] isEqual:version] || ![self supportsVerifiedReload];
            if (self.browserOnly && browser) {
                // The explicit browser choice has its own validation, using
                // the same freshly resolved machine, key and laptop port.
                [self read:[self.browserBase stringByAppendingString:path] then:^(NSInteger publicCode, NSDictionary *ordinary) {
                    BOOL ok = publicCode == 200 && [self matchesState:ordinary] && [ordinary[@"protocol"] isEqual:version] &&
                        (!state || ([ordinary[@"owner"] isEqual:state[@"owner"]] &&
                                    [ordinary[@"opening"] isEqual:state[@"opening"]]));
                    finish(ok ? nil : changed);
                }];
                return;
            }
            if (!self.browserOnly) {
                self.owner = state[@"owner"];
                self.page = [state[@"page_name"] isKindOfClass:NSString.class] ? state[@"page_name"] : @"Report";
                self.ended = [state[@"state"] isEqual:@"ended"];
                self.opening = [state[@"opening"] integerValue];
                if (old) {
                    if (![self.owner isEqual:old.owner] || self.opening < old.opening) { finish(changed); return; }
                    [self read:self.session then:^(NSInteger status, NSDictionary *bootstrap) {
                        BOOL valid = status == 200 && [self checkBootstrap:bootstrap] == SYSupported;
                        finish(valid ? nil : changed);
                    }];
                    return;
                }
            }
            finish(nil);
        }];
    }];
}

// Compile only the selected scope while its health and state checks run.
// A cancelled selection still removes its temporary rule identifier.
- (void)prepareRules {
    self.compilation = dispatch_group_create();
    dispatch_group_enter(self.compilation);
    // Navigation delegates alone miss scripts, images and fetches. Permit
    // only this scoped review, its own injected bundles and local blob data.
    NSString *allowed = [NSString stringWithFormat:@"^http://127[.]0[.]0[.]1:%@/", [NSURL URLWithString:self.origin].port];
    NSMutableArray *rules = [NSMutableArray arrayWithObject:
        @{@"trigger":@{@"url-filter":@".*"}, @"action":@{@"type":@"block"}}];
    for (NSString *pattern in @[[allowed stringByAppendingString:@"assets/"],
                                [allowed stringByAppendingString:@"whiteboard-assets/"],
                                [allowed stringByAppendingFormat:@"embedded/%@/", self.row[@"lavish_scope"]],
                                @"^data:", @"^blob:", @"^about:blank"]) {
        [rules addObject:@{@"trigger":@{@"url-filter":pattern},
                           @"action":@{@"type":@"ignore-previous-rules"}}];
    }
    NSString *encoded = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:rules options:0 error:nil]
                                               encoding:NSUTF8StringEncoding];
    NSString *identifier = [@"shipyard-loopback-" stringByAppendingString:NSUUID.UUID.UUIDString];
    [WKContentRuleListStore.defaultStore compileContentRuleListForIdentifier:identifier encodedContentRuleList:encoded
        completionHandler:^(WKContentRuleList *list, NSError *error) {
        if (!error) self.rules = list;
        [WKContentRuleListStore.defaultStore removeContentRuleListForIdentifier:identifier completionHandler:^(NSError *ignored) { (void)ignored; }];
        dispatch_group_leave(self.compilation);
    }];
}

- (void)loadWithStore:(WKWebsiteDataStore *)store then:(SYResult)done {
    if (!self.compilation) [self prepareRules];
    dispatch_group_notify(self.compilation, dispatch_get_main_queue(), ^{
        if (self.cancelled) return;
        if (!self.rules) { done(@"Web content isolation unavailable."); return; }
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        config.websiteDataStore = store;
        [config.userContentController addContentRuleList:self.rules];
        self.rules = nil;
        if (@available(macOS 11.0, *)) {
            WKContentWorld *world = WKContentWorld.defaultClientWorld;
            self.interaction = [SYInteraction new];
            [config.userContentController addScriptMessageHandler:self.interaction contentWorld:world name:@"leave"];
            [config.userContentController addScriptMessageHandler:self.interaction contentWorld:world name:@"link"];
            // WKNavigationTypeLinkActivated also describes script-driven a.click().
            // Capture the actual clicked anchor before page handlers can replace
            // its URL. Keep fragments and embedded resources in Lavish itself.
            NSString *links =
                @"window.addEventListener('click',e=>{"
                 "if(!e.isTrusted||e.button!==0||e.defaultPrevented)return;"
                 "const a=e.composedPath().find(n=>n instanceof HTMLAnchorElement);"
                 "if(!a||!a.hasAttribute('href')||a.hasAttribute('download'))return;"
                 "const url=new URL(a.href);"
                 "if(!['http:','https:'].includes(url.protocol)||url.origin===location.origin)return;"
                 "e.preventDefault();window.webkit.messageHandlers.link.postMessage(url.href)"
                 "},true)";
            [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:links
                injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:NO inContentWorld:world]];
            // WebKit can accept several native key events before dispatching
            // the first DOM event. Pair them in order at capture time, even
            // when a page listener later stops propagation. A swallowed key
            // must not leave a ticket in this document indefinitely.
            NSString *keys =
                @"(()=>{const pending=[],events=new WeakMap();"
                 "globalThis.lavishArm=(action,input)=>{"
                 "if(document.activeElement!==document.body&&document.activeElement!==document.getElementById('keySink'))return;"
                 "const ticket={action,input};pending.push(ticket);"
                 "setTimeout(()=>{const i=pending.indexOf(ticket);if(i>=0)pending.splice(i,1)},2000)};"
                 "globalThis.lavishKey=e=>events.get(e);"
                 "window.addEventListener('keydown',e=>{"
                 "if(!e.isTrusted||e.repeat||e.altKey)return;"
                 "let action;"
                 "if(e.ctrlKey&&e.metaKey&&!e.shiftKey){"
                 "if(e.key==='ArrowDown')action='next';if(e.key==='ArrowUp')action='previous';"
                 "}else if(!e.ctrlKey&&!e.metaKey){"
                 "if(e.key==='Escape'&&!e.shiftKey)action='escape';if(e.key==='Tab'&&e.shiftKey)action='focus'}"
                 "const i=pending.findIndex(t=>t.action===action);"
                 "if(i>=0)events.set(e,pending.splice(i,1)[0])},true)})()";
            [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:keys
                injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES inContentWorld:world]];
            // Register after Lavish's own listeners. An editor, selection,
            // sheet, IME or report frame gets first use of Escape.
            NSString *script =
                @"for(const type of ['paste','drop','change'])window.addEventListener(type,e=>{"
                 "if((e.clipboardData||e.dataTransfer||e.target).files?.length)"
                 "window.webkit.messageHandlers.leave.postMessage('file')},true);"
                 "window.addEventListener('keydown',e=>{"
                 "const ticket=globalThis.lavishKey(e);"
                 "if(!ticket||!ticket.input||e.isComposing||e.keyCode===229||e.defaultPrevented)return;"
                 "if(e.target!==document.body&&e.target!==document.getElementById('keySink'))return;"
                 "if(e.target.isContentEditable||!getSelection().isCollapsed||e.altKey)return;"
                 "const badge=document.getElementById('modeBadge');"
                 "if((badge&&badge.textContent!=='NORMAL')||document.querySelector('dialog[open],"
                 "[role=dialog]:not([hidden]),#menuPanel:not([hidden]),.modal-backdrop:not([hidden])'))return;"
                 "for(const chip of document.querySelectorAll('.img-chip:not(.is-error)'))if(!chip.querySelector('img'))return;"
                 "e.preventDefault();window.webkit.messageHandlers.leave.postMessage(ticket)})";
            [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:script
                injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES inContentWorld:world]];
        }
        self.web = [[SYWebView alloc] initWithFrame:NSMakeRect(0, 0, 1130, 846) configuration:config];
        self.web.navigationDelegate = self;
        self.web.UIDelegate = self;
        self.ready = done;
        self.navigation = [self.web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:self.session]]];
    });
}

- (void)markChanged {
    if (self.reloadBlocked) return;
    self.reloadBlocked = YES;
    [self.host publish];
}

// Lavish decides whether it is safe to retry on its next poll. Never guess
// that an intervening file finished uploading or copy it into the host.
- (BOOL)reloadSuperseded {
    return self.host.presentation != self.presentation || self.interaction.fileRevision != self.fileRevision;
}

// Lavish saves its own drafts and defers location.reload() for pending files.
// Answer only that request, in its original WKWebView. The session storage
// that carries the unsent draft belongs to this view across openings.
- (void)checkReload:(void (^)(WKNavigationActionPolicy))decide {
    SYReview *probe = [[SYReview alloc] initWithRow:self.row];
    self.probe = probe;
    self.presentation = self.host.presentation;
    self.fileRevision = self.interaction.fileRevision;
    if (![self.host retains:self]) {
        self.probe = nil;
        [self markChanged];
        decide(WKNavigationActionPolicyCancel);
        return;
    }
    [probe verify:self.host.home browser:NO reopening:self then:^(NSString *problem) {
        // A later request owns its own decision. WebKit still requires the
        // older handler to resolve exactly once, even after dismissal.
        BOOL latest = self.probe == probe;
        if (latest) self.probe = nil;
        if (!latest || [self reloadSuperseded]) {
            decide(WKNavigationActionPolicyCancel);
            return;
        }
        if (problem || probe.browserOnly || ![self.host retains:self]) {
            [self markChanged];
            decide(WKNavigationActionPolicyCancel);
            return;
        }
        // Never resume the original GET. Only runtimes that can load the
        // exact verified response pass the capability check above.
        decide(WKNavigationActionPolicyCancel);
        if (@available(macOS 12.0, *)) {
            self.reload = probe;
            self.loadingResponse = YES;
            NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:self.session]];
            self.navigation = [self.web loadSimulatedRequest:request response:probe.sessionResponse responseData:probe.sessionData];
            if (!self.navigation) [self finish:@"Reload unavailable."];
        }
    }];
}

- (void)webView:(WKWebView *)web decidePolicyForNavigationResponse:(WKNavigationResponse *)response
    decisionHandler:(void (^)(WKNavigationResponsePolicy))decide {
    if (response.isForMainFrame && self.reload) {
        NSHTTPURLResponse *http = (NSHTTPURLResponse *)response.response;
        // A switch while the request was on the wire or a watcher rejection
        // must leave the old document in place, including its unsent work.
        BOOL stale = [self reloadSuperseded];
        if (stale || ![self.host retains:self] || ![http isKindOfClass:NSHTTPURLResponse.class] ||
            http.statusCode != 200 || ![http.URL.absoluteString isEqual:self.session] ||
            ![http.MIMEType isEqual:@"text/html"]) {
            self.loadingResponse = NO;
            self.reload = nil;
            self.navigation = nil;
            if (!stale) [self markChanged];
            decide(WKNavigationResponsePolicyCancel);
            return;
        }
    }
    decide(WKNavigationResponsePolicyAllow);
}

- (void)finish:(NSString *)error {
    SYResult done = self.ready;
    self.ready = nil;
    self.loadingResponse = NO;
    self.navigation = nil;
    if (self.reload) {
        self.reload = nil;
        if (error) [self markChanged];
    }
    if (done) done(error);
}
- (void)webView:(WKWebView *)web didCommitNavigation:(WKNavigation *)navigation {
    // A committed page may already run scripts. Disable its privileged
    // callbacks until the matching bootstrap has passed the same cold checks.
    if (self.reload && self.navigation == navigation) {
        self.unverified = YES;
        [self.host withhold:self];
    }
}
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
    if (!navigation || navigation != self.navigation) return;
    SYReview *expected = self.reload ?: self;
    [web evaluateJavaScript:@"JSON.parse(document.getElementById('lavish-bootstrap').textContent)"
         completionHandler:^(id info, NSError *error) {
        if (self.navigation != navigation || web != self.web) return;
        SYBootstrap result = error ? SYInvalid : [expected checkBootstrap:info];
        if (self.reload) {
            // Once committed, complete verification even while hidden. Only
            // update this slot's metadata. Never select it or move focus.
            if (result == SYSupported && [self.host retains:self]) {
                self.opening = expected.opening;
                self.page = expected.page;
                self.ended = expected.ended;
                self.reloadBlocked = self.unverified = NO;
            } else {
                self.reloadBlocked = YES;
            }
            [self finish:nil];
            [self.host publish];
            return;
        }
        self.browserOnly = result == SYBrowserOnly;
        [self finish:result == SYInvalid ? @"Review changed during load. Select it again." : nil];
    }];
}
- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)nav withError:(NSError *)err {
    if (nav && nav == self.navigation) [self finish:@"Review failed to load. Retry."];
}
- (void)webView:(WKWebView *)web didFailNavigation:(WKNavigation *)nav withError:(NSError *)err {
    if (nav && nav == self.navigation) [self finish:@"Review interrupted. Retry."];
}
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)web {
    self.crashed = YES;
    self.probe = nil;
    [self finish:@"Web process exited. Unsent work may be lost."];
    if (self.lost) self.lost();
}

// Only the verified session and its scoped report can hand off an external
// link. The browser gets a standalone URL, never WebKit's request or Referer.
- (void)openLink:(WKScriptMessage *)message {
    NSString *source = [message.frameInfo.request.URL.absoluteString componentsSeparatedByString:@"#"].firstObject;
    if (message.frameInfo.mainFrame ? ![source isEqual:self.session] :
        ![source hasPrefix:[self.base stringByAppendingFormat:@"/page/%@/", self.key]]) return;

    NSURL *url = [self externalDestination:message.body];
    if (url) [NSWorkspace.sharedWorkspace openURL:url];
}

- (NSURL *)externalDestination:(NSString *)target {
    if (![target isKindOfClass:NSString.class] || target.length > 8192) return nil;
    NSURL *url = [NSURL URLWithString:target];
    NSString *domain = url.host.lowercaseString;
    // Require a DNS name. This also rules out numeric/abbreviated loopback
    // addresses and IPv6 literals, including IPv4-mapped addresses.
    if (![@[@"https", @"http"] containsObject:url.scheme.lowercaseString] ||
        url.user || url.password || !matches(domain, @"(?:[a-z0-9-]+[.])+[a-z][a-z0-9-]*[.]?") ||
        matches(domain, @".*[.](localhost|local|internal|home[.]arpa)[.]?")) return nil;

    // Check every layer. An encoded percent just before a key could consume
    // its first two digits on the next pass. A literal trailing % is fine.
    NSString *decoded = target;
    for (int i = 0; ; i++) {
        if ([decoded.lowercaseString containsString:self.key] ||
            [decoded.lowercaseString containsString:self.row[@"lavish_scope"]]) return nil;
        if (![decoded rangeOfString:@"%[0-9a-fA-F]{2}" options:NSRegularExpressionSearch].length) return url;
        if (i == 4) return nil;
        decoded = decoded.stringByRemovingPercentEncoding;
        if (!decoded) return nil;
    }
}

// The session is always top level. Reports and whiteboards stay sandboxed
// subframes. Only the isolated click handler can request an external handoff.
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action
    decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
    NSURL *url = action.request.URL;
    NSString *dest = url.absoluteString;
    NSString *withoutFragment = [dest componentsSeparatedByString:@"#"].firstObject;
    BOOL allowed = action.targetFrame && [action.request.HTTPMethod isEqual:@"GET"] &&
        (action.targetFrame.mainFrame ? [withoutFragment isEqual:self.session] :
        ([dest isEqual:@"about:blank"] || [dest hasPrefix:[self.base stringByAppendingFormat:@"/page/%@/", self.key]] ||
        [withoutFragment isEqual:[self.base stringByAppendingFormat:@"/whiteboard/%@", self.key]] ||
        [dest hasPrefix:[self.base stringByAppendingFormat:@"/whiteboard/%@?", self.key]]));
    if (action.targetFrame.mainFrame) {
        BOOL same = allowed && [dest isEqual:self.session];
        if (same && self.loadingResponse && action.navigationType == WKNavigationTypeOther) {
            self.loadingResponse = NO;
            if ([self reloadSuperseded] || ![self.host retains:self]) {
                [self finish:nil];
                allowed = NO;
            }
        } else if (self.sessionStarted) {
            if (same && action.navigationType == WKNavigationTypeReload && !self.ready && !self.reload) {
                // Polls may repeat while a slow machine is answering. Let the
                // existing check finish instead of starving it on each poll.
                if (!self.probe || [self reloadSuperseded]) {
                    [self checkReload:decide];
                    return;
                }
            } else {
                self.probe = nil;
            }
            allowed = NO;
        }
        if (allowed) self.sessionStarted = YES;
    }
    // The navigation delegate never launches a browser, even for links,
    // new-window requests or a redirect following a genuine click.
    decide(allowed ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}
- (void)webView:(WKWebView *)web runOpenPanelWithParameters:(WKOpenPanelParameters *)params
    initiatedByFrame:(WKFrameInfo *)frame completionHandler:(void (^)(NSArray<NSURL *> *))done {
    if (!frame.mainFrame || !web.window || self.unverified || web.isHiddenOrHasHiddenAncestor) { done(nil); return; }
    self.interaction.fileRevision++;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowsMultipleSelection = params.allowsMultipleSelection;
    [panel beginSheetModalForWindow:web.window completionHandler:^(NSModalResponse result) {
        done(result == NSModalResponseOK ? panel.URLs : nil);
    }];
}
@end


#import "lavish_catalog.h"

@implementation SYHost
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _pool = [NSMutableDictionary new];
    _webEvents = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
    return self;
}

// Priming may read a catalog without ever opening the popup. Only a real
// mount installs the local monitor and observes loss of keyboard ownership.
- (void)monitorWindow {
    if (self.keyMonitor) return;
    __weak SYHost *weak = self;
    self.keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskLeftMouseDown
        handler:^NSEvent *(NSEvent *e) { return [weak handleEvent:e] ? nil : e; }];
    self.resignObserver = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidResignKeyNotification
        object:nil queue:nil usingBlock:^(NSNotification *note) {
        SYHost *host = weak;
        if (note.object != host.parent.window) return;
        host.presentation++;
        [host cancelPending];
    }];
}

- (BOOL)handleEvent:(NSEvent *)e {
    if (!self.copyID) return NO;
    // WebKit resends unhandled keys to AppKit. That is still the same
    // keystroke, even if newer input arrived while the page decided.
    // Keep only weak identities, never an editor's keystrokes.
    if ([self.webEvents containsObject:e]) return NO;
    BOOL active = !self.covered && e.window.isKeyWindow && e.window == self.parent.window && !e.window.attachedSheet;
    id responder = active ? e.window.firstResponder : nil;
    WKWebView *web = active ? self.activeReview.web : nil;
    BOOL key = e.type == NSEventTypeKeyDown;
    NSView *target = responder;
    if (active && !key) target = [e.window.contentView hitTest:e.locationInWindow];
    BOOL inWeb = web && [target isKindOfClass:NSView.class] && [target isDescendantOf:web];
    if (key && inWeb) [self.webEvents addObject:e];
    BOOL pickerKey = active && key && responder == self.parent;
    NSUInteger flags = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption |
        NSEventModifierFlagControl | NSEventModifierFlagShift);
    BOOL chord = key && flags == (NSEventModifierFlagControl | NSEventModifierFlagCommand) &&
        (e.keyCode == 125 || e.keyCode == 126);
    BOOL marked = (pickerKey || inWeb) && [responder respondsToSelector:@selector(hasMarkedText)] &&
        [responder hasMarkedText];
    // A held picker shortcut is one gesture. Swallow its repeats before
    // advancing input so the original direction can still reach the picker.
    BOOL repeatedDirection = chord && e.isARepeat && !marked;
    if (pickerKey && repeatedDirection) return YES;

    NSString *priorAnchor = self.keyPresentation == self.presentation ? self.anchor : nil;
    self.input++;
    self.anchor = self.webAction = nil;
    // GPUI can bubble a key the IME declined, even after Input has
    // unmarked text. Remember how this event began for submit and Escape.
    self.composing = pickerKey && marked;
    if (!active || (key && !pickerKey && !inWeb) || repeatedDirection) return NO;

    // Cancel B before WebKit decides what to do with input in A. Never
    // authorize that same Escape to dismiss A, even if its reply is delayed.
    NSString *pending = self.target ?: self.waiting ?: self.queued;
    if (inWeb && pending) [self cancelPending];
    if (!key || marked) return NO;
    if (chord && !inWeb) {
        self.intent++;
        [self invalidateSelection];
        // Tab and plain arrows can move the picker without starting a new
        // selection. Check this input again when the shortcut is dequeued.
        [self emit:@{@"direction":e.keyCode == 125 ? @"next" : @"previous", @"input":@(self.input)}];
        return YES;
    }
    if (inWeb && !e.isARepeat) {
        if (chord) self.webAction = e.keyCode == 125 ? @"next" : @"previous";
        else if (!flags && e.keyCode == 53) self.webAction = @"escape";
        else if (flags == NSEventModifierFlagShift && e.keyCode == 48) self.webAction = @"focus";
        if (self.webAction) {
            self.anchor = chord ? (pending ?: priorAnchor) : nil;
            self.keyPresentation = self.presentation;
            // Queue a one-use number in the isolated main frame before
            // AppKit forwards this key. No ticket or scope enters page JS.
            BOOL cancelledEscape = pending && [self.webAction isEqual:@"escape"];
            NSString *script = [NSString stringWithFormat:@"globalThis.lavishArm('%@',%llu)",
                                self.webAction, cancelledEscape ? 0 : self.input];
            if (cancelledEscape) self.webAction = nil;
            [web evaluateJavaScript:script inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
                  completionHandler:nil];
        }
    }
    if (flags != NSEventModifierFlagCommand) return NO;
    NSString *letter = e.charactersIgnoringModifiers.lowercaseString;
    if ([letter isEqual:@"l"]) {
        if (!e.isARepeat) {
            self.intent++;
            [self search];
        }
        return YES;
    }
    if ([letter isEqual:@"w"]) {
        if (!e.isARepeat) {
            self.intent++;
            [self dismiss];
        }
        return YES;
    }
    return NO;
}

- (void)dismiss {
    [self invalidateSelection];
    [self emit:@{@"dismiss":@YES}];
}

- (void)webKey:(WKScriptMessage *)message {
    SYReview *review = self.activeReview;
    WKWebView *web = review.web;
    id responder = web.window.firstResponder;
    NSString *source = [message.frameInfo.request.URL.absoluteString componentsSeparatedByString:@"#"].firstObject;
    if (!web || web != message.webView || ![source isEqual:review.session] ||
        web.window != self.parent.window || !web.window.isKeyWindow || web.window.attachedSheet ||
        ![responder isKindOfClass:NSView.class] || ![responder isDescendantOf:web]) return;
    NSString *key = message.body[@"action"];
    if (![self.webAction isEqual:key] || self.keyPresentation != self.presentation ||
        ![message.body[@"input"] isEqual:@(self.input)]) return;
    self.webAction = nil;
    if ([key isEqual:@"focus"]) [self searchFromWeb:YES];
    else if ([key isEqual:@"escape"]) {
        [self invalidateSelection];
        [self emit:@{@"dismiss":@YES, @"input":@(self.input)}];
    } else {
        // Another direction can supersede this reply before the picker
        // consumes it. Keep the cancelled target as the cursor until the
        // picker reserves its next selection or unrelated input clears it.
        [self emit:@{@"direction":key, @"web":@YES, @"anchor":self.anchor ?: @"", @"input":@(self.input)}];
    }
}

- (void)emit:(NSDictionary *)message {
    if (!self.copyID || !self.subscribed) return;
    // Catalog delivery is independent of cursor movement. Selection
    // effects must still belong to this intent when nextCommand drains.
    if (!message[@"rows"] && !message[@"catalogError"] && !message[@"retired"]) {
        NSMutableDictionary *reply = [message mutableCopy];
        reply[@"intent"] = @(self.intent);
        message = reply;
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    if (json) self.notify(self.copyID, [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding].UTF8String);
}
- (void)invalidateSelection {
    self.revision++;
    self.detachedKeyboardOwner = nil;
    self.focusRequested = self.trailing = NO;
    self.input++;
    self.webAction = self.anchor = self.queued = self.waiting = self.target = nil;
    self.expectedRoute = nil;
    self.desired = nil;
    // This object is never one of the two retained documents.
    SYReview *pending = self.provisional;
    self.provisional = nil;
    pending.cancelled = YES;
    pending.ready = nil;
    [pending.client invalidateAndCancel];
    [pending.web stopLoading];
}
- (void)cancelPending {
    // Supersede queued requests and any earlier focus or offer replies,
    // including those already handed off to the picker command channel.
    self.intent++;
    [self invalidateSelection];
    [self emit:@{@"cancelled":@YES}];
}
- (void)fail:(NSString *)error {
    NSString *scope = self.target ?: self.waiting;
    [self invalidateSelection];
    [self emit:@{@"error":error, @"scope":scope ?: @""}];
}

- (void)search {
    [self searchFromWeb:NO];
}
- (void)searchFromWeb:(BOOL)fromWeb {
    [self invalidateSelection];
    if (self.compact && !self.searching) self.presentation++;
    self.searching = YES;
    self.focusRequested = NO;
    [self publish];
    [self emit:@{@"search":@YES, @"input":@(fromWeb ? self.input : 0)}];
}
- (void)publish {
    if (!self.copyID || !self.subscribed) return;
    NSMutableArray *retained = [NSMutableArray new];
    for (SYReview *review in self.pool.allValues) {
        NSMutableDictionary *item = [displayRow(review.row) mutableCopy];
        item[@"replaced"] = @(self.installationChanged || ![self.catalog accepts:review.row]);
        item[@"unverified"] = @(review.unverified);
        item[@"slot"] = @(review.slot);
        item[@"owner"] = review.owner;
        item[@"page"] = review.page;
        item[@"ended"] = @(review.ended);
        item[@"lost"] = @(review.crashed);
        item[@"changed"] = @(review.reloadBlocked);
        [retained addObject:item];
    }
    [retained sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"slot" ascending:YES]]];
    [self emit:@{@"retained":retained, @"visible":self.visible ?: @"", @"compact":@(self.compact),
                 @"searching":@(self.searching), @"activated":@(self.activated), @"restored":@(self.restored)}];
    self.activated = self.restored = NO;
}
// During a reload the selection survives, but neither the interactive surface
// nor privileged callbacks may use it until its bootstrap is verified.
- (SYReview *)selectedReview {
    if (!self.copyID || self.covered || !self.visible || (self.compact && self.searching)) return nil;
    SYReview *review = self.pool[self.visible];
    return review.crashed ? nil : review;
}
- (SYReview *)activeReview {
    SYReview *review = self.selectedReview;
    return review.unverified ? nil : review;
}
// A queued mod update can leave a committed page accepting input until
// the next frame. Have GPUI drop its attachment before returning to AppKit.
- (void)withhold:(SYReview *)review {
    NSWindow *window = review.web.window;
    if (!window) return;
    id responder = window.firstResponder;
    if (review == self.selectedReview && review.presentation == self.presentation && !self.target && !self.desired &&
        window == self.parent.window && window.isKeyWindow && !window.attachedSheet && !review.web.isHiddenOrHasHiddenAncestor &&
        [responder isKindOfClass:NSView.class] && [responder isDescendantOf:review.web]) {
        self.detachedKeyboardOwner = review;
    }
    if (self.detach) self.detach((__bridge void *)review.web);
    [self publish];
}
- (void)show:(SYReview *)review {
    self.presentation++;
    self.previous = self.visible = review.row[@"lavish_scope"];
    self.provisional = nil;
    self.target = self.anchor = nil;
    self.activated = YES;
    self.searching = NO;
    // Consume this once, when the next GPUI frame includes the document.
    // Ordinary redraws must not steal focus back from the search input.
    self.focusRequested = self.parent.window.isKeyWindow && !self.covered;
    [self publish];
}

// The watcher's scoped state request checks the current home and enrollment
// against the digest on every read, even for a hidden, no-longer-preferred
// report. Also reject a changed install record or a known replacement locally.
- (BOOL)retains:(SYReview *)review {
    return !review.crashed && self.pool[review.row[@"lavish_scope"]] == review &&
        [self.installation isEqual:[self record]] &&
        !self.installationChanged && [self.catalog accepts:review.row];
}

- (NSDictionary *)record {
    NSData *data = [NSData dataWithContentsOfFile:self.installPath];
    id install = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![install isKindOfClass:NSDictionary.class] || ![install[@"mod"] isEqual:@"shipyard-status"]) return nil;
    for (NSString *k in @[@"root", @"home", @"crew"]) {
        if (![install[k] isKindOfClass:NSString.class] || ![install[k] isAbsolutePath]) return nil;
    }
    return install;
}

// Installation changes revoke every route, including pending work. A live
// store belongs to its original home until both draft slots are released.
- (BOOL)checkInstall {
    NSDictionary *install = [self record];
    if ([install isEqual:self.installation]) {
        self.installationChanged = NO;
        return YES;
    }
    BOOL replacing = self.installation != nil;
    self.snapshot++;
    self.reading = NO;
    self.catalog = nil;
    self.catalogError = nil;
    if (self.target || self.waiting || self.queued) [self cancelPending];
    self.installationChanged = self.pool.count != 0;
    if (self.installationChanged || !install) {
        self.catalogError = self.installationChanged ? @"Installation changed. Return to a draft or release both reports." :
            @"Install the Shipyard status panel with crew mods sync.";
        [self emit:@{@"catalogError":self.catalogError, @"reset":@YES}];
        [self publish];
        return NO;
    }
    self.installation = install;
    self.home = install[@"home"];
    self.store = nil;
    if (replacing) [self emit:@{@"catalogError":@"Installation changed. Refreshing reports.", @"reset":@YES}];
    return YES;
}

- (void)publishCatalog {
    if (!self.copyID || !self.subscribed) return;
    SYCatalog *catalog = self.catalog;
    NSMutableDictionary *msg = [NSMutableDictionary dictionaryWithDictionary:
        @{@"generation":@(self.snapshot), @"refreshing":@(self.reading)}];
    if (catalog) {
        msg[@"observed"] = @(catalog.observed * 1000);
        msg[@"stale"] = @(self.catalogError || !catalog.recent);
        msg[@"rows"] = catalog.rows;
        msg[@"machines"] = catalog.machines;
    }
    if (self.catalogError) msg[@"catalogError"] = self.catalogError;
    if (catalog || self.catalogError) [self emit:msg];
}

- (void)changed {
    [self invalidateSelection];
    [self emit:@{@"error":@"Report changed. Select it again.", @"invalid":@YES}];
}

// A retained earlier page can outlive its preferred row. A provisional
// document cannot. Check the complete route again at every async handoff.
- (BOOL)currentRoute:(NSDictionary *)row {
    NSString *scope = row[@"lavish_scope"];
    return row && [self.catalog accepts:row] &&
        (self.catalog.lookup[scope] || self.pool[scope]) &&
        (!self.expectedRoute || sameRoute(self.expectedRoute, row));
}

- (void)commit:(SYCatalog *)catalog {
    self.reading = NO;
    if (catalog) {
        self.catalog = catalog;
        self.catalogError = nil;
        for (SYReview *review in self.pool.allValues) {
            NSDictionary *updated = catalog.lookup[review.row[@"lavish_scope"]];
            if (updated && sameRoute(updated, review.row)) review.row = updated;
        }
    } else {
        self.catalogError = @"Couldn’t refresh reports.";
    }
    // Revoke before sending any new list. No old request may finish into
    // the new snapshot, even when the picker has not processed the update.
    if (self.provisional && (!catalog || ![self currentRoute:self.provisional.row])) [self changed];
    [self publishCatalog];
    [self publish];
    if (self.trailing) {
        self.trailing = NO;
        [self refresh];
    } else if (self.desired) {
        void (^activate)(void) = self.desired;
        self.desired = nil;
        if (catalog) activate();
        else [self fail:@"Report unavailable. Refresh and try again."];
    }
}

// A read is installation-scoped. Remounts replace the subscriber without
// restarting a worker or inheriting a selection from the old popup.
- (void)refresh {
    if (![self checkInstall] || self.reading) return;
    self.reading = YES;
    uint64_t generation = ++self.snapshot;
    NSDictionary *install = self.installation;
    SYCatalog *previous = self.catalog, *result = [SYCatalog new];
    result.observed = NSDate.date.timeIntervalSince1970;
    result.started = clock_gettime_nsec_np(CLOCK_MONOTONIC);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL valid = [result read:install previous:previous];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self.snapshot) return;
            if (![install isEqual:[self record]]) {
                if ([self checkInstall]) {
                    [self emit:@{@"catalogError":@"Installation changed. Refresh reports.", @"reset":@YES}];
                }
                return;
            }
            [self commit:valid ? result : nil];
        });
    });
}

// Both opening paths join the same first read. The overlay channel queues
// replies even when a panel click arrives before the mod's initial request.
- (void)start:(BOOL)exact {
    if (!self.fresh) return;
    self.fresh = NO;
    self.subscribed = YES;
    if (![self checkInstall]) return;
    SYReview *previous = self.previous ? self.pool[self.previous] : nil;
    if (!exact && previous && !previous.unverified && [self retains:previous]) {
        self.presentation++;
        self.visible = self.previous;
        self.restored = YES;
    }
    [self publish];
    [self refresh];
    [self publishCatalog];
}

- (void)resolve:(NSString *)scope browser:(BOOL)browser {
    [self invalidateSelection];
    if (!browser) self.presentation++;
    NSDictionary *prior = self.installation;
    if (![self checkInstall]) {
        [self fail:@"Installation unavailable."]; return;
    }
    if (prior && ![prior isEqual:self.installation]) {
        [self changed];
        [self refresh];
        return;
    }
    SYReview *old = self.pool[scope];
    self.expectedRoute = old.row ?: self.catalog.lookup[scope];
    if (!browser && (old || (!self.catalogError && self.catalog.recent && self.expectedRoute))) {
        [self activate:scope browser:NO];
        return;
    }
    // Never use a cached or already-started read to authorize a browser
    // handoff. Cancellation drops the trailing read as well as its action.
    self.waiting = scope;
    self.trailing = browser && self.reading;
    __weak SYHost *weak = self;
    self.desired = ^{ [weak activate:scope browser:browser]; };
    [self refresh];
}

- (void)offerBrowser:(NSString *)scope reason:(NSString *)reason {
    [self search];
    [self emit:@{reason:scope, @"scope":scope}];
}

// Return is a deliberate route to a draft, even if its machine changed.
// Never navigate, reload or hand off that document using a new enrollment.
- (void)returnTo:(NSString *)scope {
    [self invalidateSelection];
    SYReview *old = self.pool[scope];
    if (!old || old.crashed || old.unverified) { [self changed]; return; }
    [self show:old];
}

- (BOOL)canFinish:(SYReview *)review revision:(uint64_t)revision {
    if (self.revision != revision || self.provisional != review) return NO;
    if (!self.copyID || self.covered || !self.parent.window.isKeyWindow || self.parent.window.attachedSheet) {
        [self cancelPending]; return NO;
    }
    // A changed installation invalidates the whole catalog immediately,
    // including the routes behind the other rows and any retained drafts.
    NSDictionary *install = self.installation;
    if (![self checkInstall] || ![install isEqual:self.installation]) return NO;
    if (![self currentRoute:review.row]) { [self changed]; return NO; }
    return YES;
}

- (void)activate:(NSString *)scope browser:(BOOL)browser {
    self.waiting = nil;
    SYReview *old = self.pool[scope];
    NSDictionary *row = old.row ?: self.catalog.lookup[scope];
    if (![self currentRoute:row] || (old && (old.crashed || old.unverified))) {
        [self changed]; return;
    }
    if (!browser && old) { [self show:old]; return; }
    if (!browser && self.pool.count >= 2) { [self offerBrowser:scope reason:@"full"]; return; }
    self.target = scope;
    uint64_t request = self.revision;
    SYReview *review = [[SYReview alloc] initWithRow:row];
    self.provisional = review;
    if (!browser) {
        if (!self.store) self.store = WKWebsiteDataStore.nonPersistentDataStore;
        [review prepareRules];
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 45*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self.revision == request && self.target) [self fail:@"Review timed out. Select it to retry."];
    });
    [review verify:self.home browser:browser then:^(NSString *problem) {
        if (![self canFinish:review revision:request]) return;
        if (problem) { [self fail:problem]; return; }
        if (browser) {
            self.provisional = nil;
            self.target = nil;
            if (![NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:row[@"lavish_url"]]]) {
                [self fail:@"Browser unavailable. Try again."];
                return;
            }
            [self emit:@{@"browser":@YES, @"scope":scope}];
            return;
        }
        if (review.browserOnly) { [self offerBrowser:scope reason:@"fallback"]; return; }
        [review loadWithStore:self.store then:^(NSString *error) {
            if (![self canFinish:review revision:request]) return;
            if (error) { [self fail:error]; return; }
            if (review.browserOnly) { [self offerBrowser:scope reason:@"fallback"]; return; }
            SYReview *other = self.pool.allValues.firstObject;
            review.slot = other.slot == 1 ? 2 : 1;
            self.pool[scope] = review;
            __weak SYHost *weak = self;
            review.interaction.link = ^(WKScriptMessage *message) {
                SYReview *active = weak.activeReview;
                if (active.web == message.webView) [active openLink:message];
            };
            review.interaction.key = ^(WKScriptMessage *message) { [weak webKey:message]; };
            review.host = self;
            review.lost = ^{ [weak publish]; };
            [self show:review];
        }];
    }];
}
- (void)releaseReview:(NSString *)scope {
    SYReview *r = self.pool[scope];
    if (!r || !self.parent.window || self.parent.window.attachedSheet) return;
    [self invalidateSelection];
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Release #%ld · %@ on %@?", (long)r.slot, r.row[@"id"], r.row[@"machine"] ?: @"Laptop"];
    alert.informativeText = [NSString stringWithFormat:@"%@ · %@\n\nUnsent comments and attachments may be lost. Dismiss the popup instead to keep them.", r.owner, r.page];
    [alert addButtonWithTitle:@"Cancel"]; [alert addButtonWithTitle:@"Release"];
    [alert beginSheetModalForWindow:self.parent.window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertSecondButtonReturn || self.pool[scope] != r) return;
        [self search];
        [self.pool removeObjectForKey:scope];
        if ([self.visible isEqual:scope]) self.visible = nil;
        if ([self.previous isEqual:scope]) self.previous = nil;
        [self publish];
        [self refresh];
    }];
}
@end

// Rust only calls these functions on GPUI's main thread. The parent is
// borrowed while mounted, so closing the workspace cannot keep it alive.
static SYHost *host;

// The visible panel can warm the report list once, without a document,
// monitor, keyboard owner, mod subscriber or repeating background poll.
void sy_prime(const char *path) {
    if (host) return;
    SYHost *candidate = [SYHost new];
    candidate.installPath = [NSString stringWithUTF8String:path];
    if (![candidate record]) return;
    host = candidate;
    [host refresh];
}

void sy_mount(void *parent, uint64_t copyID, const char *path, SYNotify notify,
              bool compact, bool covered) {
    NSView *view = (__bridge NSView *)parent;
    if (!copyID && (!host || view != host.parent || !host.copyID)) return;
    if (!host) host = [SYHost new];
    [host monitorWindow];
    BOOL changing = host.copyID != copyID || view != host.parent;
    // Crossing the breakpoint only changes document visibility during search.
    BOOL uncovered = host.covered && !covered;
    if (changing || covered != host.covered || (compact != host.compact && host.searching)) {
        host.presentation++;
        host.input++;
    }
    if (changing || covered != host.covered) {
        if (host.target || host.desired || host.queued) [host cancelPending];
        if (changing) {
            // This one dismissal belongs to the outgoing copy after the
            // native host has already moved to a different window.
            if (host.copyID && copyID && view != host.parent) [host emit:@{@"dismiss":@YES, @"retired":@YES}];
            [host invalidateSelection];
            host.subscribed = NO;
            // Keep both documents, but do not flash the previously shown
            // one under a newly created header while selection resolves.
            host.visible = nil;
            host.fresh = YES;
            host.intent++;
            host.composing = NO;
            host.copyID = copyID;
            host.notify = notify;
            host.parent = copyID ? view : nil;
            host.installPath = [NSString stringWithUTF8String:path];
            host.searching = YES;
        }
        host.focusRequested = NO;
        host.detachedKeyboardOwner = nil;
        host.covered = covered;
    }
    if (!copyID) return;
    BOOL resize = host.compact != compact;
    host.compact = compact;
    if (uncovered && !changing && host.fresh) [host start:NO];
    else if (resize || changing || uncovered) [host publish];
}

void sy_on_unverified(SYDetach detach) { host.detach = detach; }

// Search and other GPUI controls share the same AppKit first responder.
void sy_cancel_reload_focus(void) { host.detachedKeyboardOwner = nil; }

// The pool owns the document. Only GPUI may attach, position, focus or
// detach the NSView. Rust takes a retaining handle before the next run loop.
void *sy_surface(uint64_t copyID, bool *focus) {
    if (host.copyID != copyID) return NULL;
    SYReview *review = host.activeReview;
    if (!review) return NULL;
    NSWindow *window = host.parent.window;
    // GPUI's Attachment::drop returns first responder to its parent NSView.
    // A new selection, dismissal, or another responder supersedes that handoff.
    BOOL restore = host.detachedKeyboardOwner == review && review.presentation == host.presentation &&
        !host.target && !host.desired && !window.attachedSheet && window.firstResponder == host.parent;
    *focus = window.isKeyWindow && (host.focusRequested || restore);
    host.detachedKeyboardOwner = nil;
    host.focusRequested = NO;
    return (__bridge void *)review.web;
}

// Dismissed and hidden documents can still have unsent work.
bool sy_has_reviews(void) { return host.pool.count != 0; }

// A picker gesture supersedes both native work and already queued
// replies synchronously, before its request reaches the window queue.
uint64_t sy_reserve(uint64_t copyID, const char *selection) {
    if (!copyID || copyID != host.copyID || host.covered) return 0;
    [host invalidateSelection];
    if (selection) host.queued = [NSString stringWithUTF8String:selection];
    return ++host.intent;
}

bool sy_current(uint64_t copyID, uint64_t intent, uint64_t input) {
    return copyID && copyID == host.copyID && host.intent == intent && (!input || input == host.input);
}

bool sy_composing(uint64_t copyID) {
    return copyID && copyID == host.copyID && host.composing;
}

void sy_request(uint64_t copyID, const char *action, const char *selection) {
    if (!copyID || copyID != host.copyID || host.covered) return;
    NSString *scope = [NSString stringWithUTF8String:selection];
    if (!strcmp(action, "initial") || !strcmp(action, "present")) {
        BOOL exact = !strcmp(action, "present") && scope.length;
        [host start:exact];
        if (exact) {
            host.intent++;
            [host emit:@{@"opening":scope}];
            [host resolve:scope browser:NO];
        }
    } else if (!strcmp(action, "refresh")) {
        if (host.fresh) [host start:NO]; else [host refresh];
    } else if (!strcmp(action, "search")) [host search];
    else if (!strcmp(action, "cancel")) [host invalidateSelection];
    else if (scope.length && !host.parent.window.attachedSheet) {
        if (!strcmp(action, "open")) [host resolve:scope browser:NO];
        else if (!strcmp(action, "return")) [host returnTo:scope];
        else if (!strcmp(action, "browser")) [host resolve:scope browser:YES];
        else if (!strcmp(action, "release")) [host releaseReview:scope];
    }
}
