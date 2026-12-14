// Private to lavish.m. One immutable result travels from the Bearings worker
// to the main queue. Only rows and machine flags may cross into the picker.
// A failed machine can contribute labels from the same enrollment, never routes.
@interface SYCatalog : NSObject
@property(nonatomic, copy) NSDictionary *lookup, *bindings;
@property(nonatomic, copy) NSArray *rows, *machines;
@property(nonatomic, copy) NSSet *conflicts;
@property(nonatomic) NSTimeInterval observed;
@property(nonatomic) uint64_t started;
@end

static BOOL sameRoute(NSDictionary *a, NSDictionary *b) {
    for (NSString *key in @[@"id", @"machine", @"lavish_url", @"lavish_binding", @"lavish_scope"]) {
        if (a[key] != b[key] && ![a[key] isEqual:b[key]]) return NO;
    }
    return YES;
}

static NSDictionary *displayRow(NSDictionary *source) {
    NSMutableDictionary *row = [NSMutableDictionary new];
    for (NSString *field in @[@"id", @"machine", @"project", @"title", @"active_step", @"state",
                              @"waiting_for", @"agent", @"secondmate", @"lavish_updated_at", @"lavish_scope"]) {
        if ([source[field] isKindOfClass:NSString.class]) row[field] = source[field];
    }
    return row;
}

// Only duplicate, identical routes need a native time comparison. Use a
// canonical serialization as the last tie breaker, independent of group order.
static BOOL preferRow(NSDictionary *row, NSDictionary *other) {
    NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
    NSTimeInterval (^instant)(NSDictionary *) = ^NSTimeInterval(NSDictionary *r) {
        NSString *s = r[@"lavish_updated_at"];
        if (!s) return -INFINITY;
        iso.formatOptions = NSISO8601DateFormatWithInternetDateTime |
            ([s containsString:@"."] ? NSISO8601DateFormatWithFractionalSeconds : 0);
        NSDate *date = [iso dateFromString:s];
        return date ? date.timeIntervalSince1970 : -INFINITY;
    };
    NSTimeInterval a = instant(row), b = instant(other);
    if (a != b) return a > b;
    NSString *(^canonical)(NSDictionary *) = ^(NSDictionary *r) {
        NSData *data = [NSJSONSerialization dataWithJSONObject:r options:NSJSONWritingSortedKeys error:nil];
        return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    };
    return [canonical(row) compare:canonical(other) options:NSLiteralSearch] == NSOrderedAscending;
}

@implementation SYCatalog
- (BOOL)recent {
    // Count sleep and the CLI read itself. Wall time is for the displayed age.
    // Neither a clock rollback nor replaying a snapshot renews its authority.
    NSTimeInterval age = NSDate.date.timeIntervalSince1970 - self.observed;
    uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC);
    return age >= 0 && age < 30 && now >= self.started && now - self.started < 30 * NSEC_PER_SEC;
}

- (BOOL)accepts:(NSDictionary *)row {
    NSString *scope = row[@"lavish_scope"], *machine = row[@"machine"];
    return ![self.conflicts containsObject:scope] &&
        (!machine.length || [row[@"lavish_binding"] isEqual:self.bindings[machine]]) &&
        (!self.lookup[scope] || sameRoute(row, self.lookup[scope]));
}

- (BOOL)decode:(id)data previous:(SYCatalog *)previous {
    if (![data isKindOfClass:NSDictionary.class] || ![data[@"schema"] isEqual:@"shipyard.bearings.v1"] ||
        (data[@"machines"] && ![data[@"machines"] isKindOfClass:NSArray.class])) return NO;
    NSMutableDictionary *bindings = [NSMutableDictionary new], *lookup = [NSMutableDictionary new];
    NSMutableSet *offline = [NSMutableSet new], *conflicts = [NSMutableSet new], *names = [NSMutableSet new];
    NSMutableArray *machines = [NSMutableArray new], *rows = [NSMutableArray new];
    for (id info in data[@"machines"]) {
        if (![info isKindOfClass:NSDictionary.class]) return NO;
        NSString *name = info[@"name"];
        if (!matches(name, @"[A-Za-z0-9_.-]+") || [names containsObject:name]) return NO;
        [names addObject:name];
        if (matches(info[@"lavish_binding"], @"[a-f0-9]{64}")) bindings[name] = info[@"lavish_binding"];
        if (info[@"error"] || !bindings[name]) [offline addObject:name];
        [machines addObject:@{@"name":name, @"error":@([offline containsObject:name])}];
    }
    for (NSString *group in @[@"needs_you", @"active", @"snoozed", @"recently_done", @"dismissed"]) {
        if (!data[group] && [group isEqual:@"dismissed"]) continue;
        if (![data[group] isKindOfClass:NSArray.class]) return NO;
        for (id source in data[group]) {
            if (![source isKindOfClass:NSDictionary.class]) return NO;
            NSString *scope = source[@"lavish_scope"];
            if (!scope || !matches(scope, @"[a-f0-9]{64}") || [conflicts containsObject:scope]) continue;
            NSString *machine = source[@"machine"];
            if (![[SYReview alloc] initWithRow:source] || ![source[@"id"] length] ||
                (machine && (!bindings[machine] || [offline containsObject:machine]))) {
                [conflicts addObject:scope];
                [lookup removeObjectForKey:scope];
                continue;
            }
            NSMutableDictionary *row = [displayRow(source) mutableCopy];
            row[@"lavish_url"] = source[@"lavish_url"];
            if (machine) row[@"lavish_binding"] = bindings[machine];
            NSDictionary *other = lookup[scope];
            if (other && !sameRoute(row, other)) {
                [conflicts addObject:scope];
                [lookup removeObjectForKey:scope];
            } else if (!other || preferRow(row, other)) lookup[scope] = [row copy];
        }
    }
    for (NSDictionary *row in lookup.allValues) [rows addObject:displayRow(row)];
    for (NSDictionary *old in previous.rows) {
        NSString *machine = old[@"machine"], *scope = old[@"lavish_scope"];
        if ([offline containsObject:machine] && [bindings[machine] isEqual:previous.bindings[machine]] &&
            !lookup[scope] && ![conflicts containsObject:scope]) {
            NSMutableDictionary *stale = [old mutableCopy];
            stale[@"offline"] = @YES;
            [rows addObject:stale];
        }
    }
    self.lookup = lookup;
    self.bindings = bindings;
    self.rows = rows;
    self.machines = machines;
    self.conflicts = conflicts;
    return YES;
}

// The executable, roots and URLs all come from the locally installed panel.
// No path or argument from a report or picker participates in the launch.
- (BOOL)read:(NSDictionary *)install previous:(SYCatalog *)previous {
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
    if (![task launchAndReturnError:nil]) return NO;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 90*NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        if (task.running) [task terminate];
    });
    NSData *result = [pipe.fileHandleForReading readDataToEndOfFile];
    [task waitUntilExit];
    if (task.terminationStatus || !result.length || result.length >= 32 * 1024 * 1024) return NO;
    return [self decode:[NSJSONSerialization JSONObjectWithData:result options:0 error:nil] previous:previous];
}
@end
