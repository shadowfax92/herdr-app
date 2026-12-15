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

#import "lavish_target.h"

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
               [@[@"Escape", @"Tab", @"ArrowUp", @"ArrowDown"] containsObject:message.body[@"action"]]) {
        self.key(message);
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
@property(nonatomic, copy) void (^desired)(void);
@property(nonatomic) uint64_t copyID, revision, snapshot, presentation;
@property(nonatomic) SYNotify notify;
@property(nonatomic) SYDetach detach;
@property(nonatomic, strong) id keyMonitor;
@property(nonatomic) BOOL compact, searching, covered, reading;
@property(nonatomic) BOOL focusRequested;
// A redraw during verification may temporarily detach the keyboard owner.
@property(nonatomic, weak) SYReview *detachedKeyboardOwner;
@property(nonatomic, strong) SYReview *provisional, *freezing;
@property(nonatomic, copy) NSString *anchor, *queued, *webAction, *panelScope;
@property(nonatomic, strong) NSHashTable<NSEvent *> *webEvents;
// Only physical directions accepted since the last reservation or other
// input. WebKit may approve several before the picker sees even one.
@property(nonatomic, strong) NSMutableArray<NSString *> *directions;
@property(nonatomic) uint64_t webFloor;
@property(nonatomic, strong) id resignObserver;
@property(nonatomic) uint64_t intent, input, keyPresentation, event, sequence, registrationID;
@property(nonatomic) BOOL composing, activated, seenFeed;
- (SYReview *)activeReview;
- (void)reloadReview:(SYReview *)review;
- (void)cancelPending;
- (void)invalidateSelection;
- (NSDictionary *)record;
- (BOOL)retains:(SYReview *)review;
- (void)withhold:(SYReview *)review;
- (void)publish;
@end

// Data comes from the pinned resolver or original legacy adapter.
// Check both the literal spelling and the parsed origin before using a link.
@interface SYReview : NSObject <WKNavigationDelegate, WKUIDelegate, NSURLSessionTaskDelegate>
@property(nonatomic, copy) NSDictionary *row;
@property(nonatomic, copy) NSString *key, *base, *origin, *browserBase, *owner, *page;
@property(nonatomic, copy) NSString *handle, *sourceInstance;
@property(nonatomic, copy) NSDictionary *capability, *challenge;
@property(nonatomic, copy) NSArray *enrollment;
@property(nonatomic) uint64_t used, registrationID;
@property(nonatomic) BOOL cancelled, quarantined, offline, isolated;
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
        (machine.length && !matches(machine, @"[A-Za-z0-9][A-Za-z0-9_.-]{0,63}")) ||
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
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:path]];
    // Redeem once in our redirect-refusing client. WebKit receives the exact
    // response with a clean simulated request. No subresource sees the grant.
    if ([path isEqual:self.session] && self.row[@"editor"]) {
        if (self.cancelled || ![self.host.installation isEqual:self.host.record] ||
            ![self.enrollment isEqual:enrollment(self.host.installation, self.row[@"machine"])]) {
            block(0, nil);
            return;
        }
        [request setValue:self.row[@"editor"] forHTTPHeaderField:@"X-Lavish-Editor"];
    }
    [[self.client dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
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
    if (self.row[@"ticket"] && (![state[@"owner"] isEqual:self.row[@"owner"]] ||
        ![state[@"opening"] isEqual:self.row[@"opening"]] || ![state[@"page_name"] isEqual:self.row[@"page"]] ||
        ![state[@"protocol"] isEqual:@(SYEmbeddedProtocol)] || ![state[@"state"] isEqual:self.row[@"state"]] ||
        (self.row[@"editor"] && !digest(state[@"source_instance"])))) return NO;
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
    if (self.row[@"ticket"]) {
        if (![info[@"page_name"] isEqual:self.page] || !positiveInteger(info[@"port"]) ||
            ![info[@"port"] isEqual:[NSURL URLWithString:self.origin].port] ||
            ![(info[@"machine"] ?: @"") isEqual:self.row[@"machine"]] || ![info[@"state"] isEqual:self.row[@"state"]])
            return SYInvalid;
        NSDictionary *cap = info[@"draft_v1"];
        if (self.row[@"editor"]) {
            if (![cap isKindOfClass:NSDictionary.class] || !positiveInteger(cap[@"version"]) || ![cap[@"version"] isEqual:@1] ||
                ![cap[@"mode"] isEqual:@"embedded"] || !matches(cap[@"document"], @"e[0-9a-f]{128}") ||
                !digest(cap[@"editor"]) || !digest(cap[@"review"]) || !digest(cap[@"home"]) ||
                ![cap[@"source_instance"] isEqual:self.sourceInstance] || ![cap[@"scope"] isEqual:self.row[@"lavish_scope"]] ||
                !positiveInteger(cap[@"opening"]) || ![cap[@"opening"] isEqual:@(self.opening)] || (self.capability && ![self.capability isEqual:cap])) return SYInvalid;
            self.capability = cap;
        } else if (cap) return SYInvalid;
    }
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
            if ((self.row[@"ticket"] && (code != 200 || version.integerValue != SYEmbeddedProtocol)) ||
                (code != 404 && ![self matchesState:state])) { finish(changed); return; }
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
                self.sourceInstance = state[@"source_instance"];
                if (old || (self.row[@"ticket"] && !browser)) {
                    if (old && (![self.owner isEqual:old.owner] || self.opening < old.opening)) { finish(changed); return; }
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
        if (self.cancelled) {
            if (list) [WKContentRuleListStore.defaultStore removeContentRuleListForIdentifier:identifier completionHandler:nil];
            return;
        }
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
                 "if(e.key==='ArrowDown')action='ArrowDown';if(e.key==='ArrowUp')action='ArrowUp';"
                 "}else if(!e.ctrlKey&&!e.metaKey){"
                 "if(e.key==='Escape'&&!e.shiftKey)action='Escape';if(e.key==='Tab'&&e.shiftKey)action='Tab'}"
                 "const i=pending.findIndex(t=>t.action===action);"
                 "if(i>=0)events.set(e,pending.splice(i,1)[0])},true);"
                 // During recovery, keep native selection and the isolated
                 // shortcut checks but stop events before Lavish can edit.
                 "for(const type of ['click','submit','beforeinput','cut','paste','drop','keydown'])"
                 "window.addEventListener(type,e=>{if(!globalThis.lavishOffline)return;"
                 "e.stopImmediatePropagation();if(type==='keydown'){globalThis.lavishLeave(e);"
                 "if(e.key.startsWith('Arrow')||(e.metaKey&&['a','c'].includes(e.key)))return}"
                 "e.preventDefault()},true)})()";
            [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:keys
                injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES inContentWorld:world]];
            // Register after Lavish's own listeners. An editor, selection,
            // sheet, IME or report frame gets first use of Escape.
            NSString *script =
                @"for(const type of ['paste','drop','change'])window.addEventListener(type,e=>{"
                 "if((e.clipboardData||e.dataTransfer||e.target).files?.length)"
                 "window.webkit.messageHandlers.leave.postMessage('file')},true);"
                 "globalThis.lavishLeave=e=>{const ticket=globalThis.lavishKey(e);"
                 "if(!ticket||!ticket.input||e.isComposing||e.keyCode===229||e.defaultPrevented)return;"
                 "if(e.target!==document.body&&e.target!==document.getElementById('keySink'))return;"
                 "if(e.target.isContentEditable||!getSelection().isCollapsed||e.altKey)return;"
                 "const badge=document.getElementById('modeBadge');"
                 "if((badge&&badge.textContent!=='NORMAL')||document.querySelector('dialog[open],"
                 "[role=dialog]:not([hidden]),#menuPanel:not([hidden]),.modal-backdrop:not([hidden])'))return;"
                 "for(const chip of document.querySelectorAll('.img-chip:not(.is-error)'))if(!chip.querySelector('img'))return;"
                 "e.preventDefault();window.webkit.messageHandlers.leave.postMessage(ticket)};"
                 "window.addEventListener('keydown',globalThis.lavishLeave)";
            [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:script
                injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES inContentWorld:world]];
        }
        self.web = [[SYWebView alloc] initWithFrame:NSMakeRect(0, 0, 1130, 846) configuration:config];
        self.web.navigationDelegate = self;
        self.web.UIDelegate = self;
        self.ready = done;
        NSURLRequest *request = [NSURLRequest requestWithURL:[NSURL URLWithString:self.session]];
        if (@available(macOS 12.0, *)) {
            self.navigation = self.sessionData ?
                [self.web loadSimulatedRequest:request response:self.sessionResponse responseData:self.sessionData] :
                [self.web loadRequest:request];
            self.sessionData = nil;
            self.sessionResponse = nil;
        }
        if (!self.navigation) [self finish:@"Cannot start review."];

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
    if (self.row[@"ticket"]) {
        // A grant is single use. Never let WebKit replay the original GET.
        // The host stages a replacement while this editor remains alive.
        decide(WKNavigationActionPolicyCancel);
        [self.host reloadReview:self];
        return;
    }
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
    if (self.quarantined || self.offline || self.cancelled) allowed = NO;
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
    if (self.offline || !frame.mainFrame || !web.window || self.host.activeReview != self || self.unverified || web.isHiddenOrHasHiddenAncestor) { done(nil); return; }
    self.interaction.fileRevision++;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowsMultipleSelection = params.allowsMultipleSelection;
    [panel beginSheetModalForWindow:web.window completionHandler:^(NSModalResponse result) {
        done(result == NSModalResponseOK && !self.offline ? panel.URLs : nil);
    }];
}

// Only the top-level watcher chrome owns the frozen state. A page message,
// a previous save or even an earlier proof from this view is insufficient.
- (void)resume {
    NSDictionary *request = self.challenge;
    self.challenge = nil;
    if (request && !self.offline)
        [self.web callAsyncJavaScript:@"return window.LavishDraftV1.resume(request)"
            arguments:@{@"request":request} inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:nil];
}

static BOOL counter(id n) {
    return [n isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)n) != CFBooleanGetTypeID() &&
        [n longLongValue] >= 0 && [n doubleValue] <= 9007199254740991. && [n isEqual:@([n longLongValue])];
}

- (void)prepare:(void (^)(BOOL))done {
    if (self.offline || !self.capability || self.challenge || self.reloadBlocked || self.unverified || self.crashed ||
        self.quarantined || self.navigation || self.probe || self.reload) { done(NO); return; }
    NSDictionary *request = @{@"document":self.capability[@"document"], @"opening":@(self.opening),
                              @"challenge":NSUUID.UUID.UUIDString};
    self.challenge = request;
    uint64_t files = self.interaction.fileRevision;
    [self.web callAsyncJavaScript:
        @"const proof = await window.LavishDraftV1.prepareRelease(request);"
         "return document.body.inert ? proof : null"
        arguments:@{@"request":request} inFrame:nil inContentWorld:WKContentWorld.pageWorld
        completionHandler:^(id proof, NSError *error) {
            // Cancellation already resumed this exact challenge. A late
            // callback cannot consume a subsequent freeze on the same view.
            if (self.challenge != request) return;
            done(!error && [proof isKindOfClass:NSDictionary.class] &&
                [proof[@"challenge"] isEqual:request[@"challenge"]] &&
                [proof[@"document"] isEqual:request[@"document"]] && positiveInteger(proof[@"opening"]) &&
                [proof[@"opening"] isEqual:request[@"opening"]] && counter(proof[@"sequence"]) && counter(proof[@"revision"]) &&
                [proof[@"status"] isEqual:@"safe"] && [proof[@"reason"] isEqual:@"committed"] &&
                self.interaction.fileRevision == files && !self.crashed && !self.quarantined && !self.offline && !self.navigation);
        }];
}
@end


@implementation SYHost
- (instancetype)init {
    if (!(self = [super init])) return nil;
    _pool = [NSMutableDictionary new];
    _webEvents = [NSHashTable hashTableWithOptions:NSPointerFunctionsWeakMemory | NSPointerFunctionsObjectPointerPersonality];
    return self;
}

// Only an actual mount may observe the window.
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
    if ((pickerKey || inWeb) && chord && e.isARepeat && !marked) return YES;

    BOOL continuing = chord && !marked && self.keyPresentation == self.presentation &&
        inWeb == (self.webFloor != 0);
    NSMutableArray *prior = continuing ? self.directions : nil;
    NSString *priorAnchor = continuing ? self.anchor : nil;
    uint64_t priorFloor = self.webFloor;
    self.directions = nil;
    self.webFloor = 0;
    self.input++;
    self.anchor = self.webAction = nil;
    // GPUI can bubble a key the IME declined, even after Input has
    // unmarked text. Remember how this event began for submit and Escape.
    self.composing = pickerKey && marked;
    if (!active || (key && !pickerKey && !inWeb)) return NO;

    // Cancel B before WebKit decides what to do with input in A. Never
    // authorize that same Escape to dismiss A, even if its reply is delayed.
    NSString *pending = self.target ?: self.queued;
    if (inWeb && pending) [self cancelPending];
    if (!key && self.focusRequested) self.focusRequested = NO;
    if (!key || marked) return NO;
    NSString *direction = e.keyCode == 125 ? @"ArrowDown" : @"ArrowUp";
    if (chord && !inWeb) {
        if (pending) [self cancelPending];
        else { self.intent++; [self invalidateSelection]; }
        self.anchor = pending ?: priorAnchor;
        self.keyPresentation = self.presentation;
        self.directions = prior ?: [NSMutableArray new];
        [self.directions addObject:direction];
        [self emit:@{@"key":direction, @"input":@(self.input), @"directions":self.directions,
                     @"anchor":self.anchor ?: @""}];
        return YES;
    }
    if (inWeb && !e.isARepeat) {
        if (chord) {
            self.webAction = direction;
            self.directions = prior ?: [NSMutableArray new];
            self.webFloor = prior ? priorFloor : self.input;
        }
        else if (!flags && e.keyCode == 53) self.webAction = @"Escape";
        else if (flags == NSEventModifierFlagShift && e.keyCode == 48) self.webAction = @"Tab";
        if (self.webAction) {
            self.anchor = chord ? (pending ?: priorAnchor) : nil;
            self.keyPresentation = self.presentation;
            // Queue a one-use number in the isolated main frame before
            // AppKit forwards this key. No ticket or scope enters page JS.
            BOOL cancelledEscape = pending && [self.webAction isEqual:@"Escape"];
            NSString *script = [NSString stringWithFormat:@"globalThis.lavishArm('%@',%llu)",
                                self.webAction, cancelledEscape ? 0 : self.input];
            if (cancelledEscape) self.webAction = nil;
            [web evaluateJavaScript:script inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld
                  completionHandler:nil];
        }
    }
    if (flags != NSEventModifierFlagCommand) return NO;
    NSString *letter = e.charactersIgnoringModifiers.lowercaseString;
    if (![letter isEqual:@"l"] && ![letter isEqual:@"w"]) return NO;
    if (!e.isARepeat) {
        if (self.target || self.queued) [self cancelPending];
        else { self.intent++; [self invalidateSelection]; }
        [self emit:@{@"key":letter, @"input":@(self.input)}];
    }
    return YES;
}

- (void)webKey:(WKScriptMessage *)message {
    SYReview *review = self.activeReview;
    WKWebView *web = review.web;
    id responder = web.window.firstResponder;
    NSString *source = [message.frameInfo.request.URL.absoluteString componentsSeparatedByString:@"#"].firstObject;
    if (!web || !message.frameInfo.mainFrame || web != message.webView || ![source isEqual:review.session] ||
        web.window != self.parent.window || !web.window.isKeyWindow || web.window.attachedSheet ||
        ![responder isKindOfClass:NSView.class] || ![responder isDescendantOf:web]) return;
    NSString *key = message.body[@"action"];
    if (!self.webAction || self.keyPresentation != self.presentation) return;
    uint64_t input = [message.body[@"input"] unsignedLongLongValue];
    if (self.webFloor) {
        // The isolated top frame posts only eligible keys, in dispatch
        // order. A delayed predecessor contributes to the current reply
        // but cannot navigate by itself. Ignore duplicates and older runs.
        if (input < self.webFloor || input > self.input ||
            !([key isEqual:@"ArrowDown"] || [key isEqual:@"ArrowUp"]) ||
            (input == self.input && ![self.webAction isEqual:key])) return;
        [self.directions addObject:key];
        self.webFloor = input + 1;
        if (input != self.input) return;
    } else if (input != self.input || ![self.webAction isEqual:key]) return;
    self.webAction = nil;
    [self emit:@{@"key":key, @"web":@YES, @"anchor":self.anchor ?: @"", @"input":@(self.input),
                 @"directions":self.directions ?: @[]}];
}

- (void)emit:(NSDictionary *)message {
    if (!self.copyID) return;
    // Every effect has an emission number, including multiple outcomes of
    // the same intent. The mod discards duplicates after command dequeue.
    NSMutableDictionary *reply = [message mutableCopy];
    reply[@"event"] = @(++self.event);
    reply[@"intent"] = @(self.intent);
    message = reply;
    NSData *json = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    if (json) self.notify(self.copyID, [[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding].UTF8String);
}
- (void)invalidateSelection {
    self.revision++;
    self.input++;
    self.detachedKeyboardOwner = nil;
    self.focusRequested = NO;
    self.desired = nil;
    self.target = self.queued = self.webAction = self.anchor = self.panelScope = nil;
    self.directions = nil;
    self.webFloor = 0;
    [self.freezing resume];
    self.freezing = nil;
    SYReview *pending = self.provisional;
    self.provisional = nil;
    pending.cancelled = YES;
    pending.ready = nil;
    [pending.client invalidateAndCancel];
    [pending.web stopLoading];
}
- (void)cancelPending {
    self.intent++;
    [self invalidateSelection];
    [self emit:@{@"cancelled":@YES}];
}
- (void)fail:(NSString *)error {
    NSString *scope = self.target;
    [self invalidateSelection];
    [self emit:@{@"error":error, @"scope":scope ?: @""}];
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
        // Allowlist only the labels and inert selection tokens. In
        // particular, never serialize private target or bootstrap objects.
        NSMutableDictionary *item = [NSMutableDictionary new];
        for (NSString *key in @[@"id",@"machine",@"lavish_scope",@"ticket"])
            if (review.row[key]) item[key] = review.row[key];
        item[@"handle"] = review.handle;
        item[@"used"] = @(review.used);
        item[@"replaced"] = @(review.quarantined);
        item[@"offline"] = @(review.offline);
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
                 @"searching":@(self.searching), @"activated":@(self.activated)}];
    self.activated = NO;
}
// During a reload the selection survives, but neither the interactive surface
// nor privileged callbacks may use it until its bootstrap is verified.
- (SYReview *)selectedReview {
    if (!self.copyID || self.covered || !self.visible || (self.compact && self.searching)) return nil;
    SYReview *review = self.pool[self.visible];
    return review.crashed || review.quarantined || (review.offline && !review.isolated) ? nil : review;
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
    if (!review.handle) review.handle = [NSString stringWithFormat:@"%llu", ++self.sequence];
    review.used = ++self.sequence;
    self.activated = YES;
    self.provisional = nil;
    self.visible = review.row[@"lavish_scope"];
    self.target = nil;
    self.searching = NO;
    // Consume this once, when the next GPUI frame includes the document.
    // Ordinary redraws must not steal focus back from the search input.
    self.focusRequested = self.parent.window.isKeyWindow && !self.covered;
    [self publish];
}

- (NSDictionary *)record { return registration(self.installPath, !self.seenFeed); }

// A changed registration revokes even dormant views. Keep the objects for
// explicit release, but detach them and block network activity immediately.
- (void)quarantine:(SYReview *)r {
    if (r.quarantined) return;
    r.quarantined = YES;
    if (self.detach && r.web.window) self.detach((__bridge void *)r.web);
    if (r == self.pool[self.visible ?: @""]) self.visible = nil;
    [self isolate:r];
}

// A failed observation revokes the document, even while its view is
// detached. The original view and its ticket are never rebound. Reconnect
// can only reveal it for copying once both WebKit barriers have succeeded.
- (void)isolate:(SYReview *)r {
    if (!r || r.offline || r.crashed) return;
    r.offline = YES;
    if (r == self.pool[self.visible ?: @""]) {
        if (self.detach && r.web.window) self.detach((__bridge void *)r.web);
        self.visible = nil;
    }
    if (r == self.freezing) [self cancelPending];
    [r.web stopLoading];
    [r.client invalidateAndCancel];
    if (!r.quarantined) [self publish];
    NSString *rules = @"[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"block\"}}]";
    [WKContentRuleListStore.defaultStore compileContentRuleListForIdentifier:@"lavish-revoked"
        encodedContentRuleList:rules completionHandler:^(WKContentRuleList *list, NSError *error) {
            if (error || !list) { [self quarantine:r]; [self publish]; return; }
            [r.web.configuration.userContentController addContentRuleList:list];
            if (r.quarantined) return;
            [r.web evaluateJavaScript:@"globalThis.lavishOffline=true;window.stop();"
                    "for(const e of document.querySelectorAll('textarea,input'))e.readOnly=true;"
                    "for(const e of document.querySelectorAll('button,input[type=file]'))e.disabled=true;true"
                inFrame:nil inContentWorld:WKContentWorld.defaultClientWorld completionHandler:^(id ok, NSError *err) {
                    if (err || ![ok isEqual:@YES]) [self quarantine:r];
                    else r.isolated = YES;
                    [self publish];
                }];
        }];
}

- (int64_t)registration {
    NSDictionary *pin = self.record;
    BOOL changed = ![pin isEqual:self.installation] && (pin || self.installation);
    if (changed) {
        self.snapshot++;
        self.reading = NO;
        self.registrationID++;
        self.installation = pin;
        self.home = pin[@"home"];
        if (pin[@"client"]) self.seenFeed = YES;
        self.store = nil;
        self.catalog = self.bindings = nil;
    }
    BOOL revoked = NO;
    for (SYReview *r in self.pool.allValues) {
        if (!r.quarantined && (changed || (r.row[@"ticket"] && ![r.enrollment isEqual:enrollment(pin, r.row[@"machine"])]))) {
            [self quarantine:r];
            revoked = YES;
        }
    }
    if (revoked || (changed && (self.target || self.queued))) {
        [self cancelPending];
        [self publish];
    }
    return !pin ? 0 : pin[@"legacy"] ? -(int64_t)self.registrationID : (int64_t)self.registrationID;
}

- (BOOL)retains:(SYReview *)r {
    NSString *machine = r.row[@"machine"];
    if (r.crashed || r.quarantined || self.pool[r.row[@"lavish_scope"]] != r ||
        ![self.installation isEqual:self.record]) return NO;
    return r.row[@"ticket"] ? r.registrationID == self.registrationID &&
        [r.enrollment isEqual:enrollment(self.installation, machine)] :
        !machine.length || [r.row[@"lavish_binding"] isEqual:self.bindings[machine]];
}

- (void)adopt:(SYReview *)review {
    SYReview *other = self.pool.allValues.firstObject;
    review.slot = other.slot == 1 ? 2 : 1;
    self.pool[review.row[@"lavish_scope"]] = review;
    review.host = self;
    __weak SYHost *weak = self;
    review.interaction.link = ^(WKScriptMessage *message) {
        SYReview *active = weak.activeReview;
        if (!active.offline && active.web == message.webView && [weak retains:active]) [active openLink:message];
    };
    review.interaction.key = ^(WKScriptMessage *message) { [weak webKey:message]; };
    review.lost = ^{
        [weak cancelPending];
        [weak publish];
        [weak fail:@"Web process exited. Unconfirmed edits may be lost."];
    };
    [self show:review];
}

- (BOOL)live:(uint64_t)intent pin:(NSDictionary *)pin {
    if (intent != self.intent || !self.target) return NO;
    if (!self.parent.window.isKeyWindow || self.parent.window.attachedSheet || self.covered ||
        ![self.installation isEqual:pin] || ![pin isEqual:self.record]) {
        [self fail:@"Window or installation changed. Select the report again."];
        return NO;
    }
    return YES;
}

// A direct panel action may finish before the picker has a row. Supply
// only the labels and matching ticket for a deliberate browser handoff.
- (NSDictionary *)browserOffer {
    if (!self.provisional.row[@"ticket"]) return nil;
    return [self.provisional.row dictionaryWithValuesForKeys:
        @[@"id", @"machine", @"owner", @"page", @"ticket", @"lavish_scope"]];
}

- (void)protect:(SYReview *)victim {
    NSString *scope = self.target;
    NSDictionary *offer = self.browserOffer;
    [self invalidateSelection];
    self.searching = YES;
    [self publish];
    [self emit:@{@"full":scope, @"ticket":offer[@"ticket"], @"offer":offer, @"blocked":victim ? @(victim.slot) : @"1 or #2"}];
}

// Search may share the wide popup with an attached document. A watcher
// reload must not take the keyboard back from the picker.
- (BOOL)ownsKeyboard:(SYReview *)review {
    id responder = self.parent.window.firstResponder;
    return [responder isKindOfClass:NSView.class] && [responder isDescendantOf:review.web];
}

// A switch can provision one more document, but only the picker nominates
// a hidden handle for eviction. No await separates the final check and swap.
- (void)commit:(SYReview *)review victim:(SYReview *)victim reload:(BOOL)reload {
    NSString *scope = review.row[@"lavish_scope"];
    uint64_t intent = self.intent;
    NSDictionary *pin = self.installation;
    void (^finish)(BOOL) = ^(BOOL safe) {
        if (![self live:intent pin:pin]) return;
        if (reload && (!safe || victim != self.activeReview || ![self ownsKeyboard:victim])) {
            [self fail:@"Reload deferred. Return to the report to retry."];
            return;
        }
        if (!safe || review.crashed || ![review.enrollment isEqual:enrollment(pin, review.row[@"machine"])] ||
            (victim && (victim.offline || !victim.challenge || ![self retains:victim] ||
                (!reload && (victim.web.window || victim == self.pool[self.visible ?: @""]))))) {
            if (reload) [self fail:@"Report changed during reload."];
            else [self protect:victim];
            return;
        }
        if (victim) {
            self.freezing = nil;
            victim.challenge = nil;
            [self.pool removeObjectForKey:victim.row[@"lavish_scope"]];
        }
        if (self.pool[scope].crashed) [self.pool removeObjectForKey:scope];
        [self adopt:review];
    };
    if (victim && !reload) {
        self.freezing = victim;
        [victim prepare:finish];
    } else finish(YES);
}

- (void)openTarget:(NSString *)scope ticket:(NSString *)ticket handle:(NSString *)handle
           browser:(BOOL)browser reload:(BOOL)reload {
    NSDictionary *pin = self.installation;
    SYReview *old = self.pool[scope];
    self.target = scope;
    uint64_t intent = self.intent;
    if (![self live:intent pin:pin]) return;
    BOOL recovering = old.offline || (old && ticket.length && ![old.row[@"ticket"] isEqual:ticket]);
    if (old.quarantined || (recovering && (browser || reload || !ticket.length || ![old.handle isEqual:handle] ||
        ![self retains:old] || old.unverified || old.navigation))) {
        [self fail:@"Use the retained report’s recovery action after refreshing."]; return;
    }
    SYReview *victim = reload ? old : nil;
    BOOL full = !browser && !old && self.pool.count >= 2;
    if (full) {
        for (SYReview *r in self.pool.allValues)
            if ([r.handle isEqual:handle] && !r.web.window && r != self.pool[self.visible ?: @""]) victim = r;
    }
    // The watchdog covers the subprocess, network, WebKit and both async
    // editor calls. Invalidation resumes any surviving challenge.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 45*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self.intent == intent && self.target) [self fail:@"Report timed out. Retry."];
    });
    resolveTarget(pin, scope, ticket, ^(NSDictionary *row) {
        if (![self live:intent pin:pin]) return;
        SYReview *r = row ? [[SYReview alloc] initWithRow:row] : nil;
        r.enrollment = enrollment(pin, row[@"machine"]);
        r.registrationID = self.registrationID;
        if (!r || !r.enrollment || (old && ((!recovering && ![old.row[@"ticket"] isEqual:row[@"ticket"]]) ||
            ![old.row[@"binding"] isEqual:row[@"binding"]] || ![old.enrollment isEqual:r.enrollment]))) {
            [self fail:@"Report changed. Refresh and select it again."]; return;
        }
        if (recovering) {
            for (NSString *field in @[@"installation",@"binding",@"id",@"machine",@"lavish_url",@"owner",@"page",@"opening",@"state"]) {
                if (![old.row[field] isEqual:row[field]]) { [self fail:@"Retained report identity changed."]; return; }
            }
            [self isolate:old];
        } else if (!browser && !reload && old && !old.crashed) {
            if ([self retains:old] && !old.unverified && !old.offline) [self show:old];
            else [self fail:@"Report no longer verified."];
            return;
        }
        self.provisional = r;
        r.host = self;
        if (full && (!victim || ![self retains:victim])) { [self protect:victim]; return; }
        [r verify:pin[@"home"] browser:browser then:^(NSString *problem) {
            if (![self live:intent pin:pin]) return;
            if (problem) { [self fail:problem]; return; }
            if (!browser && r.browserOnly) { [self offerBrowser:scope reason:@"fallback"]; return; }
            void (^verified)(NSString *) = ^(NSString *error) {
                if (![self live:intent pin:pin]) return;
                if (error || (!browser && r.browserOnly)) { [self fail:error ?: @"Unsupported report."]; return; }
                // Resolve after the slow work. A listener or enrollment
                // replacement (even A to B to A) invalidates the ticket.
                resolveTarget(pin, scope, row[@"ticket"], ^(NSDictionary *current) {
                    if (![self live:intent pin:pin]) return;
                    for (NSString *field in @[@"installation",@"binding",@"ticket",@"id",@"machine",@"lavish_url",@"owner",@"page",@"opening",@"state"]) {
                        if (![row[field] isEqual:current[field]]) { [self fail:@"Report changed during load."]; return; }
                    }
                    if ((old.offline && !recovering) || ![r.enrollment isEqual:enrollment(pin, row[@"machine"])] ||
                        (row[@"editor"] != nil) != (current[@"editor"] != nil)) {
                        [self fail:@"Editor identity changed."]; return;
                    }
                    if (recovering) {
                        // Revalidate the new selection independently. Never
                        // load its response or grant into the retained view.
                        if (!old.isolated || ![self retains:old] || ![old.handle isEqual:handle] ||
                            old.unverified || old.navigation || ![old.web.URL.absoluteString isEqual:old.session] ||
                            ![(old.sourceInstance ?: @"") isEqual:(r.sourceInstance ?: @"")]) {
                            [self fail:@"Cannot verify this retained editor. Refresh and retry."];
                            return;
                        }
                        [self show:old];
                        return;
                    }
                    if (browser) {
                        [self invalidateSelection];
                        if ([NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:current[@"lavish_url"]]])
                            [self emit:@{@"browser":@YES}];
                        else [self fail:@"Browser unavailable."];
                        return;
                    }
                    if (!r.capability) { [self commit:r victim:victim reload:reload]; return; }
                    [r.web callAsyncJavaScript:@"return await window.LavishDraftV1.activate(documentId)"
                        arguments:@{@"documentId":r.capability[@"document"]} inFrame:nil inContentWorld:WKContentWorld.pageWorld
                        completionHandler:^(id active, NSError *err) {
                            if (![self live:intent pin:pin]) return;
                            if (err || active != (__bridge id)kCFBooleanTrue) { [self fail:@"Could not restore the saved editor."]; return; }
                            [self commit:r victim:victim reload:reload];
                        }];
                });
            };
            if (browser || recovering) verified(nil);
            else {
                if (!self.store) self.store = WKWebsiteDataStore.nonPersistentDataStore;
                [r loadWithStore:self.store then:verified];
            }
        }];
    });
}

// Reload must flush before the replacement reads the editor. A hidden,
// volatile or busy document remains intact until another verified attempt.
- (void)reloadReview:(SYReview *)r {
    if (r.offline || self.target || self.queued || self.freezing || self.activeReview != r || ![self ownsKeyboard:r] ||
        self.parent.window.attachedSheet || !self.parent.window.isKeyWindow) return;
    if (![self retains:r] || !r.capability) { [r markChanged]; return; }
    [self invalidateSelection];
    uint64_t intent = ++self.intent;
    self.freezing = r;
    self.target = r.row[@"lavish_scope"];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (intent == self.intent && self.freezing == r && !self.provisional) [self cancelPending];
    });
    [r prepare:^(BOOL safe) {
        if (intent != self.intent) return;
        if (!safe) { [self cancelPending]; [self fail:@"Reload deferred. Finish the current edit first."]; return; }
        [self openTarget:r.row[@"lavish_scope"] ticket:r.row[@"ticket"] handle:r.handle browser:NO reload:YES];
    }];
}

// Read the exact installation selected by crew mods sync. Paths and the crew
// binary never come from a mod command. No URLs enter argv or shared storage.
- (void)refresh {
    if (!self.installation[@"legacy"]) return;
    if (self.reading) return;
    NSDictionary *install = [self record];
    if (!install || ![self.installation isEqual:install]) { [self emit:@{@"legacyError":@YES}]; [self fail:@"Check the Shipyard status panel."]; return; }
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
                [self emit:@{@"legacyError":@YES}]; [self fail:@"Task list unavailable."]; return;
            }
            if (![self.installation isEqual:install]) {
                [self fail:@"Installation changed. Finish or release open reports first."]; return;
            }
            // Share only this installation's ephemeral preferences, including
            // explicit Vim choices. Session storage remains per top-level view.
            if (!self.store) self.store = WKWebsiteDataStore.nonPersistentDataStore;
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
    self.target = scope;
    self.desired = ^{ weak.target = nil; [weak activate:scope browser:browser]; };
    if (browser) self.reading = NO;
    [self refresh];
}

// A panel selection can arrive while an earlier review fills a compact
// popup. Bring back the rail so its named browser action remains visible.
- (void)offerBrowser:(NSString *)scope reason:(NSString *)reason {
    NSDictionary *offer = self.browserOffer;
    [self invalidateSelection];
    self.searching = YES;
    [self publish];
    [self emit:@{reason:scope, @"blocked":@"1 or #2", @"ticket":offer[@"ticket"] ?: @"", @"offer":offer ?: NSNull.null}];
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
    if (old.quarantined || !row || (old && machine.length &&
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
    self.provisional = review;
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
            [self adopt:review];
        }];
    }];
}
- (void)releaseReview:(NSString *)scope handle:(NSString *)handle {
    SYReview *r = self.pool[scope];
    if (![r.handle isEqual:handle] || !self.parent.window.isKeyWindow || self.parent.window.attachedSheet) return;
    uint64_t copy = self.copyID;
    NSWindow *window = self.parent.window;
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Release #%ld · %@ on %@?", (long)r.slot, r.row[@"id"], [r.row[@"machine"] length] ? r.row[@"machine"] : @"Laptop"];
    alert.informativeText = [NSString stringWithFormat:@"%@ · %@\n\nUnsent comments and attachments may be lost. Dismiss the popup instead to keep them.", r.owner, r.page];
    [alert addButtonWithTitle:@"Cancel"]; [alert addButtonWithTitle:@"Release"];
    [alert beginSheetModalForWindow:self.parent.window completionHandler:^(NSModalResponse response) {
        if (response != NSAlertSecondButtonReturn || self.pool[scope] != r || ![r.handle isEqual:handle] ||
            self.copyID != copy || self.parent.window != window || self.covered) return;
        [self search];
        [self.pool removeObjectForKey:scope];
        if ([self.visible isEqual:scope]) self.visible = nil;
        [self publish];
        if (self.installation[@"legacy"]) [self refresh];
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
    [host monitorWindow];
    BOOL changing = host.copyID != copyID || view != host.parent;
    BOOL resize = host.compact != compact, cover = host.covered != covered;
    if (changing || cover || (resize && host.searching)) {
        host.presentation++;
        host.input++;
    }
    if (changing || cover) {
        if (host.copyID) {
            [host cancelPending];
            if (changing && copyID && view != host.parent) [host emit:@{@"retired":@YES}];
        }
        host.snapshot++;
        host.reading = NO;
        host.covered = covered;
        if (changing) {
            host.visible = nil;
            host.copyID = copyID;
            host.notify = notify;
            host.parent = copyID ? view : nil;
            host.installPath = [NSString stringWithUTF8String:path];
            host.searching = YES;
            host.composing = NO;
        }
    }
    if (!copyID) return;
    host.compact = compact;
    if (changing || cover) {
        [host registration];
        [host emit:@{@"mounted":@(!covered)}];
    }
    if (changing || cover || resize) [host publish];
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

// These checks run synchronously before GPUI queues an action or consumes a
// reply. Never let an old copy select a report in the new presentation.
int64_t sy_registration(uint64_t copyID) {
    return copyID && host.copyID == copyID && !host.covered ? host.registration : 0;
}

uint64_t sy_reserve(uint64_t copyID, bool panel, const char *selection) {
    if (!copyID || copyID != host.copyID || host.covered) return 0;
    NSString *scope = selection ? [NSString stringWithUTF8String:selection] : nil;
    if (panel && ![host.panelScope isEqual:scope]) return 0;
    [host invalidateSelection];
    host.queued = scope;
    return ++host.intent;
}

bool sy_current(uint64_t copyID, uint64_t intent, uint64_t input) {
    return copyID && copyID == host.copyID && host.intent == intent &&
        (!input || (input == host.input && !host.covered && host.parent.window.isKeyWindow && !host.parent.window.attachedSheet));
}

// A GPUI overlay.close can be queued behind a newer key. Correlate it
// exactly like other key replies. WebKit already had its own first refusal.
bool sy_escape(uint64_t copyID) {
    if (!copyID || copyID != host.copyID) return false;
    NSWindow *window = host.parent.window;
    if (!host.composing && !host.covered && window.isKeyWindow && !window.attachedSheet &&
        ![host.webEvents containsObject:NSApp.currentEvent])
        [host emit:@{@"key":@"Escape", @"input":@(host.input)}];
    return true;
}

bool sy_composing(uint64_t copyID) {
    return copyID && copyID == host.copyID && host.composing;
}

void sy_request(uint64_t copyID, const char *action, const char *selection) {
    if (!copyID || copyID != host.copyID || host.covered) return;
    NSString *value = [NSString stringWithUTF8String:selection];
    if (!strcmp(action, "present") && digest(value)) {
        [host invalidateSelection];
        host.intent++;
        host.panelScope = host.queued = value;
        [host emit:@{@"opening":value}];
        return;
    }
    if (!strcmp(action, "refresh")) { [host refresh]; return; }
    if (!strcmp(action, "isolate")) {
        NSArray *parts = [value componentsSeparatedByString:@":"];
        if (parts.count != 3) return;
        SYReview *r = host.pool[parts[0]];
        if ([r.handle isEqual:parts[2]] && [r.row[@"ticket"] isEqual:parts[1]]) [host isolate:r];
        return;
    }
    host.queued = nil;
    if (!strcmp(action, "search")) { [host search]; return; }
    if (!strcmp(action, "cancel")) return;
    NSArray *args = [value componentsSeparatedByString:@":"];
    if (args.count != 3 || !digest(args[0])) return;
    NSString *scope = args[0], *ticket = args[1], *handle = args[2];
    if (!strcmp(action, "release")) { [host releaseReview:scope handle:handle]; return; }
    BOOL browser = !strcmp(action, "browser"), panel = !strcmp(action, "panel");
    BOOL returning = !strcmp(action, "return");
    if (!browser && !panel && !returning && strcmp(action, "open")) return;
    if (returning && ![host.pool[scope].handle isEqual:handle]) { [host fail:@"Retained view changed."]; return; }
    if (!host.installation || ![host.installation isEqual:host.record]) { [host fail:@"Check the Shipyard installation."]; return; }
    if (!host.parent.window.isKeyWindow || host.parent.window.attachedSheet) {
        [host cancelPending];
        return;
    }
    if (host.installation[@"legacy"]) {
        if (browser || panel) [host resolve:scope browser:browser];
        else [host activate:scope browser:NO];
    } else if (panel || digest(ticket)) {
        // An eviction nominee on open is not authority to recover that
        // same scope. Only the dedicated Return action carries its handle.
        if (!returning && host.pool[scope]) handle = nil;
        [host openTarget:scope ticket:ticket handle:handle browser:browser reload:NO];
    } else [host fail:@"Select a current report."];
}
