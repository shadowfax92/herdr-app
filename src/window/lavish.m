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
@property(nonatomic, copy) void (^exit)(WKWebView *, BOOL);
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
    } else if (message.frameInfo.mainFrame && self.exit) {
        self.exit(web, [message.body isEqual:@"escape"]);
    }
}
@end

// The popup is disposable. Its session pool is not. A revision invalidates
// async work on search, superseding selections, dismissal and app switching.
// Only the mod receives status messages, never any content in the WKWebView.
typedef void (*SYNotify)(uint64_t, const char *);
typedef void (*SYDetach)(void *);

@class SYReview;
@interface SYHost : NSObject
@property(nonatomic, weak) NSView *parent;
@property(nonatomic, strong) NSMutableDictionary<NSString *, SYReview *> *pool;
@property(nonatomic, strong) NSDictionary *catalog;
@property(nonatomic, copy) NSString *home, *installPath, *visible, *target;
@property(nonatomic, strong) NSDictionary *installation, *bindings;
@property(nonatomic, strong) WKWebsiteDataStore *store;
@property(nonatomic, copy) NSString *previous;
@property(nonatomic, copy) void (^desired)(void);
@property(nonatomic) BOOL fresh;
@property(nonatomic) uint64_t copyID, revision, snapshot, presentation;
@property(nonatomic) SYNotify notify;
@property(nonatomic) SYDetach detach;
@property(nonatomic, strong) id keyMonitor;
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
@property(nonatomic) BOOL crashed, sessionStarted, reloadBlocked;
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

- (void)loadWithStore:(WKWebsiteDataStore *)store then:(SYResult)done {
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
        if (error || !list) { done(@"Web content isolation unavailable."); return; }
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        config.websiteDataStore = store;
        [config.userContentController addContentRuleList:list];
        [WKContentRuleListStore.defaultStore removeContentRuleListForIdentifier:identifier completionHandler:^(NSError *ignored) { (void)ignored; }];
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
            // Register after Lavish's own listeners. An editor, selection,
            // sheet, IME or report frame gets first use of Escape.
            NSString *script =
                @"for(const type of ['paste','drop','change'])window.addEventListener(type,e=>{"
                 "if((e.clipboardData||e.dataTransfer||e.target).files?.length)"
                 "window.webkit.messageHandlers.leave.postMessage('file')},true);"
                 "window.addEventListener('keydown',e=>{"
                 "if(!e.isTrusted||e.isComposing||e.keyCode===229||e.defaultPrevented)return;"
                 "const idle=e.target===document.body||e.target.id==='keySink';"
                 "if(e.key==='Escape'&&idle&&!document.querySelector('dialog[open],.modal-backdrop:not([hidden])'))"
                 "{e.preventDefault();window.webkit.messageHandlers.leave.postMessage('escape')}"
                 "else if(e.key==='Tab'&&e.shiftKey&&idle)"
                 "{e.preventDefault();window.webkit.messageHandlers.leave.postMessage('focus')}})";
            [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:script
                injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES inContentWorld:world]];
        }
        self.web = [[SYWebView alloc] initWithFrame:NSMakeRect(0, 0, 1130, 846) configuration:config];
        self.web.navigationDelegate = self;
        self.web.UIDelegate = self;
        self.ready = done;
        self.navigation = [self.web loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:self.session]]];
    }];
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


@implementation SYHost
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _pool = [NSMutableDictionary new];
    // Only capture commands in the visible popup's own window. Never post or
    // replay a key. Let WebKit and IME composition consume normal input first.
    __weak SYHost *weak = self;
    _keyMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown | NSEventMaskLeftMouseDown handler:^NSEvent *(NSEvent *e) {
        SYHost *host = weak;
        if (!host.copyID || host.covered || !e.window || e.window != host.parent.window || e.window.attachedSheet) return e;
        id responder = e.window.firstResponder;
        // Editing the previous page while a slower one loads supersedes
        // that switch. The completion must not take focus from the editor.
        if (host.target && host.visible) {
            WKWebView *web = host.pool[host.visible].web;
            NSView *target = e.type == NSEventTypeLeftMouseDown ?
                [e.window.contentView hitTest:e.locationInWindow] : responder;
            if ([target isKindOfClass:NSView.class] && [target isDescendantOf:web]) {
                [host cancelPending];
            }
        }
        if (e.type != NSEventTypeKeyDown) return e;
        if ([responder respondsToSelector:@selector(hasMarkedText)] && [responder hasMarkedText]) return e;
        NSUInteger flags = e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagOption | NSEventModifierFlagControl | NSEventModifierFlagShift);
        if (flags == NSEventModifierFlagCommand && [e.charactersIgnoringModifiers isEqual:@"l"]) {
            [host search]; return nil;
        }
        if (flags == NSEventModifierFlagCommand && [e.charactersIgnoringModifiers isEqual:@"w"]) {
            [host emit:@{@"dismiss":@YES}]; return nil;
        }
        return e;
    }];
    return self;
}
- (void)emit:(NSDictionary *)message {
    if (!self.copyID) return;
    NSData *json = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    if (json) self.notify(self.copyID, [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding].UTF8String);
}
- (void)invalidateSelection {
    self.revision++;
    self.detachedKeyboardOwner = nil;
    self.desired = nil;
    self.target = nil;
}
- (void)cancelPending {
    [self invalidateSelection];
    [self emit:@{@"cancelled":@YES}];
}
- (void)fail:(NSString *)error {
    self.desired = nil;
    [self emit:@{@"error":error}];
}

- (void)search {
    [self invalidateSelection];
    if (self.compact && !self.searching) self.presentation++;
    self.searching = YES;
    self.focusRequested = NO;
    [self publish];
    [self emit:@{@"search":@YES}];
}
- (void)publish {
    NSMutableArray *retained = [NSMutableArray new];
    for (SYReview *review in self.pool.allValues) {
        NSMutableDictionary *item = [review.row mutableCopy];
        [item removeObjectForKey:@"lavish_url"];
        NSString *machine = item[@"machine"];
        NSString *binding = machine ? self.bindings[machine] : nil;
        item[@"replaced"] = @(binding && ![binding isEqual:item[@"lavish_binding"]]);
        [item removeObjectForKey:@"lavish_binding"];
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
                 @"searching":@(self.searching)}];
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
    self.target = nil;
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
    NSString *machine = review.row[@"machine"];
    return !review.crashed && self.pool[review.row[@"lavish_scope"]] == review &&
        [self.installation isEqual:[self record]] &&
        (!machine.length || [review.row[@"lavish_binding"] isEqual:self.bindings[machine]]);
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

// Read the exact installation selected by crew mods sync. Paths and the crew
// binary never come from a mod command. No URLs enter argv or shared storage.
- (void)refresh {
    if (self.reading) return;
    NSDictionary *install = [self record];
    if (!install) { [self fail:@"Install the Shipyard status panel with crew mods sync."]; return; }
    self.reading = YES;
    uint64_t snapshot = ++self.snapshot;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:install[@"crew"]];
        task.currentDirectoryURL = [NSURL fileURLWithPath:install[@"root"]];
        NSMutableDictionary *env = [NSProcessInfo.processInfo.environment mutableCopy];
        [env removeObjectsForKeys:@[@"SHIPYARD_TASK",@"SHIPYARD_STEP",@"SHIPYARD_MATE",@"SHIPYARD_FIRSTMATE_OFFLINE",
            @"SHIPYARD_FIRST_MATE_OFFLINE",@"HC_TERMINAL_ID",@"HC_TERMINAL_SOCKET",@"HC_SCOPE"]];
        [env addEntriesFromDictionary:@{@"SHIPYARD_ROOT":install[@"root"], @"SHIPYARD_HOME":install[@"home"],
            @"SHIPYARD_AGENT_ID":@"you",@"SHIPYARD_ROLE":@"you",@"SHIPYARD_OUTPUT":@"plain"}];
        task.environment = env;
        task.arguments = @[@"bearings",@"--panel",@"--active-limit",@"0",@"--recent-limit",@"0",@"--recent-hours",@"0",@"--dismissed"];
        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        task.standardError = NSFileHandle.fileHandleWithNullDevice;
        task.standardInput = NSFileHandle.fileHandleWithNullDevice;
        NSDictionary *data = nil;
        if ([task launchAndReturnError:nil]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 90*NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
                if (task.running) [task terminate];
            });
            NSData *result = [pipe.fileHandleForReading readDataToEndOfFile];
            [task waitUntilExit];
            if (!task.terminationStatus && result.length < 32 * 1024 * 1024) {
                data = [NSJSONSerialization JSONObjectWithData:result options:0 error:nil];
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.snapshot != snapshot) return;
            self.reading = NO;
            if (![install isEqual:[self record]] || ![data isKindOfClass:NSDictionary.class] ||
                ![data[@"schema"] isEqual:@"shipyard.bearings.v1"]) {
                [self fail:@"Task list unavailable. Showing last known reports."]; return;
            }
            if (self.pool.count && ![self.installation isEqual:install]) {
                [self fail:@"Installation changed. Finish or release open reports first."]; return;
            }
            // Share only this installation's ephemeral preferences, including
            // explicit Vim choices. Session storage remains per top-level view.
            if (![self.installation isEqual:install]) {
                self.store = WKWebsiteDataStore.nonPersistentDataStore;
                self.bindings = @{};
            }
            self.installation = install;
            self.home = install[@"home"];
            NSMutableDictionary *bindings = [NSMutableDictionary new];
            for (NSDictionary *info in data[@"machines"]) {
                if ([info[@"name"] isKindOfClass:NSString.class] && matches(info[@"lavish_binding"], @"[a-f0-9]{64}"))
                    bindings[info[@"name"]] = info[@"lavish_binding"];
            }
            self.bindings = bindings;
            NSMutableArray *rows = [NSMutableArray new];
            NSMutableDictionary *lookup = [NSMutableDictionary new];
            for (NSString *group in @[@"needs_you",@"active",@"snoozed",@"recently_done",@"dismissed"]) {
                for (NSDictionary *source in data[group]) {
                    NSMutableDictionary *row = [NSMutableDictionary new];
                    for (NSString *field in @[@"id",@"machine",@"project",@"title",@"active_step",@"state",@"terminal_status",
                         @"waiting_for",@"waiting_since",@"wait_epoch",@"wait_mark",@"waking",@"lavish_updated_at",@"lavish_scope"]) {
                        if (source[field]) row[field] = source[field];
                    }
                    // Only the laptop may certify a local live step, by
                    // matching its home, task and step for a pane action.
                    if (!source[@"machine"] && !source[@"pane_action"] &&
                        ([row[@"terminal_status"] isEqual:@"working"] || [row[@"terminal_status"] isEqual:@"starting"]))
                        row[@"terminal_status"] = @"unknown";
                    row[@"group"] = group;
                    if ([[SYReview alloc] initWithRow:source]) {
                        NSString *scope = row[@"lavish_scope"];
                        lookup[scope] = [row mutableCopy];
                        lookup[scope][@"lavish_url"] = source[@"lavish_url"];
                        if (row[@"machine"]) lookup[scope][@"lavish_binding"] = bindings[row[@"machine"]];
                    } else {
                        [row removeObjectForKey:@"lavish_scope"];
                    }
                    [rows addObject:row];
                }
            }
            // Machine diagnostics can include transport details. The rail
            // only needs the machine name and whether this read failed.
            NSMutableArray *machines = [NSMutableArray new];
            for (NSDictionary *info in data[@"machines"]) {
                if (![info[@"name"] isKindOfClass:NSString.class]) continue;
                [machines addObject:@{@"name":info[@"name"], @"error":@(info[@"error"] != nil)}];
            }
            self.catalog = lookup;
            [self emit:@{@"rows":rows, @"machines":machines}];
            [self publish];
            void (^activate)(void) = self.desired;
            self.desired = nil;
            if (activate) activate();
        });
    });
}

// Keep the scope and its intended presentation together until Bearings
// returns. A browser click requires a binding read started after that click.
- (void)resolve:(NSString *)scope browser:(BOOL)browser {
    // A switch starts at selection, before even the Bearings read. An old
    // reload may otherwise commit while the next document is still loading.
    if (!browser) self.presentation++;
    [self invalidateSelection];
    __weak SYHost *weak = self;
    self.desired = ^{ [weak activate:scope browser:browser]; };
    if (browser) self.reading = NO;
    [self refresh];
}

// A panel selection can arrive while an earlier review fills a compact
// popup. Bring back the rail so its named browser action remains visible.
- (void)offerBrowser:(NSString *)scope reason:(NSString *)reason {
    if (!self.searching) [self search];
    [self emit:@{reason:scope}];
}

// The mod names a row by a digest issued by the laptop. Never accept a URL,
// file path or arbitrary executable from the overlay. Stale completions may
// neither replace the selected page nor steal first responder from the rail.
- (void)activate:(NSString *)scope browser:(BOOL)browser {
    if (![scope isKindOfClass:NSString.class]) return;
    self.desired = nil;
    SYReview *old = self.pool[scope];
    // Bearings lists only the preferred page. A retained earlier page has
    // its own verified URL, but may no longer have the same enrollment.
    NSDictionary *row = old.row ?: self.catalog[scope];
    NSString *machine = row[@"machine"];
    if (!row || (browser && old && machine.length &&
        ![row[@"lavish_binding"] isEqual:self.bindings[machine]])) {
        [self fail:@"Report changed. Refresh and select it again."]; return;
    }
    if ([self.target isEqual:scope] && !browser) return;
    if (!browser) self.presentation++;
    uint64_t request = ++self.revision;
    self.target = nil;
    if (old && !browser) {
        if (old.crashed) [self fail:@"Web process exited. Unsent changes may be lost. Release before reloading."];
        else [self show:old];
        return;
    }
    if (![self.installation isEqual:[self record]]) {
        [self fail:@"Installation changed. Finish or release open reports first."]; return;
    }
    if (!browser && self.pool.count >= 2) {
        [self offerBrowser:scope reason:@"full"]; return;
    }
    self.target = scope;
    SYReview *review = [[SYReview alloc] initWithRow:row];
    // Bound the lifetime of loads whose navigation delegate never fires.
    // A cancelled request may complete, but cannot claim a retained slot.
    __weak SYReview *pending = review;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 45*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (pending.ready) {
            [pending.web stopLoading];
            [pending finish:@"Review timed out. Select it to retry."];
        }
    });
    [review verify:self.home browser:browser then:^(NSString *problem) {
        if (self.revision != request) return;
        if (problem || ![self.installation isEqual:[self record]]) {
            self.target = nil; [self fail:problem ?: @"Installation changed."]; return;
        }
        if (browser) {
            self.target = nil;
            if (![NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:row[@"lavish_url"]]]) {
                [self fail:@"Browser unavailable. Try again."];
                return;
            }
            [self emit:@{@"browser":@YES}];
            return;
        }
        if (review.browserOnly) {
            self.target = nil;
            [self offerBrowser:scope reason:@"fallback"];
            return;
        }
        [review loadWithStore:self.store then:^(NSString *error) {
            if (self.revision != request) return;
            self.target = nil;
            if (!self.parent.window || self.parent.window.attachedSheet) {
                [self fail:@"Review paused. Select it again."]; return;
            }
            if (error || ![self.installation isEqual:[self record]]) {
                [self fail:error ?: @"Installation changed."]; return;
            }
            if (review.browserOnly) { [self offerBrowser:scope reason:@"fallback"]; return; }
            SYReview *other = self.pool.allValues.firstObject;
            review.slot = other.slot == 1 ? 2 : 1;
            self.pool[scope] = review;
            __weak SYHost *weak = self;
            review.interaction.link = ^(WKScriptMessage *message) {
                SYReview *active = weak.activeReview;
                if (active.web == message.webView) [active openLink:message];
            };
            review.interaction.exit = ^(WKWebView *web, BOOL dismiss) {
                SYHost *host = weak;
                if (host.activeReview.web != web) return;
                if (dismiss) [host emit:@{@"dismiss":@YES}]; else [host search];
            };
            review.host = self;
            review.lost = ^{
                [weak publish];
                [weak fail:@"Web process exited. Unsent work may be lost. Release before reloading."];
            };
            [self show:review];
        }];
    }];
}
- (void)releaseReview:(NSString *)scope {
    SYReview *r = self.pool[scope];
    if (!r || !self.parent.window || self.parent.window.attachedSheet) return;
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
void sy_mount(void *parent, uint64_t copyID, const char *path, SYNotify notify,
              bool compact, bool covered) {
    NSView *view = (__bridge NSView *)parent;
    if (!copyID && (!host || view != host.parent || !host.copyID)) return;
    if (!host) host = [SYHost new];
    BOOL changing = host.copyID != copyID || view != host.parent;
    // Crossing the breakpoint only changes document visibility during search.
    if (changing || covered != host.covered || (compact != host.compact && host.searching)) host.presentation++;
    if (changing || covered != host.covered) {
        if (host.target || host.desired) [host cancelPending];
        if (changing) {
            if (host.copyID && copyID && view != host.parent) [host emit:@{@"dismiss":@YES}];
            host.snapshot++;
            host.reading = NO;
            host.copyID = 0;
            // Keep both documents, but do not flash the previously shown
            // one under a newly created header while selection resolves.
            host.visible = nil;
            host.fresh = YES;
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
    if (resize || changing) [host publish];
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

void sy_request(uint64_t copyID, const char *action, const char *selection) {
    if (!copyID || copyID != host.copyID || host.covered) return;
    NSString *scope = [NSString stringWithUTF8String:selection];
    // A panel click enters through a private, typed request. It never
    // travels through overlay props, command arguments or shared storage.
    if (!strcmp(action, "present") && scope.length) {
        host.fresh = NO;
        [host emit:@{@"opening":scope}];
        if (host.pool[scope]) [host activate:scope browser:NO];
        else [host resolve:scope browser:NO];
    }
    if (!strcmp(action, "refresh")) {
        // Ordinary reopen restores the previous document beneath search.
        // Exact opens suppress this step to avoid flashing the wrong page.
        if (host.fresh && host.previous && [host.installation isEqual:[host record]]) {
            host.presentation++;
            host.visible = host.previous;
        }
        host.fresh = NO;
        [host publish];
        [host refresh];
    }
    if (!strcmp(action, "search")) [host search];
    if (!strcmp(action, "cancel")) [host invalidateSelection];
    if (!strcmp(action, "open")) [host activate:scope browser:NO];
    if (!strcmp(action, "browser") && scope.length) [host resolve:scope browser:YES];
    if (!strcmp(action, "release")) [host releaseReview:scope];
}
