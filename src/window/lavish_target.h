// Private to lavish.m. Shipyard verifies the route. This layer pins the
// laptop files across an asynchronous handoff and never returns the route
// or the single-use editor credential to the mod.
#import <sys/stat.h>

static BOOL digest(id s) { return matches(s, @"[0-9a-f]{64}"); }

static NSArray *stamp(NSString *path) {
    struct stat st;
    if (!path || lstat(path.fileSystemRepresentation, &st) || !S_ISREG(st.st_mode)) return nil;
    return @[@(st.st_dev), @(st.st_ino), @(st.st_ctimespec.tv_sec), @(st.st_ctimespec.tv_nsec),
             @(st.st_mtimespec.tv_sec), @(st.st_mtimespec.tv_nsec), @(st.st_size)];
}

static NSArray *enrollment(NSDictionary *install, NSString *machine) {
    if (!machine.length) return @[];
    return stamp([install[@"home"] stringByAppendingPathComponent:
        [NSString stringWithFormat:@"mates/firstmate/machines/%@.toml", machine]]);
}

// Record equality includes the inode and change time. An atomic replacement
// with identical JSON must also revoke work started by the earlier install.
static NSDictionary *registration(NSString *path, BOOL allowLegacy) {
    NSArray *file = stamp(path);
    if (!file || [file.lastObject longLongValue] > 1048576) return nil;
    NSData *raw = [NSData dataWithContentsOfFile:path];
    id record = raw ? [NSJSONSerialization JSONObjectWithData:raw options:0 error:nil] : nil;
    if (![record isKindOfClass:NSDictionary.class] || ![record[@"mod"] isEqual:@"shipyard-status"]) return nil;
    for (NSString *key in @[@"root", @"home", @"crew"]) {
        if (![record[key] isKindOfClass:NSString.class] || ![record[key] isAbsolutePath] ||
            [record[key] rangeOfString:@"\0"].length) return nil;
    }
    NSString *root = record[@"root"], *home = record[@"home"];
    NSString *client = [root stringByAppendingPathComponent:@".venv/bin/shipyard-reports"];
    NSString *descriptor = [home stringByAppendingPathComponent:@"state/watcher/reports-v1.json"];
    NSArray *exe = stamp(client), *listener = stamp(descriptor);
    NSMutableDictionary *pin = [@{@"root":root, @"home":home, @"crew":record[@"crew"],
        @"record":record, @"file":file} mutableCopy];
    if (exe && listener && [listener.lastObject longLongValue] <= 8192) {
        NSData *data = [NSData dataWithContentsOfFile:descriptor];
        id service = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if (![service isKindOfClass:NSDictionary.class] || ![service[@"schema"] isEqual:@"shipyard.reports.v1"] ||
            !digest(service[@"installation"]) || !positiveInteger(service[@"port"]) ||
            ![listener isEqual:stamp(descriptor)]) return nil;
        [pin addEntriesFromDictionary:@{@"installation":service[@"installation"], @"port":service[@"port"],
            @"listener":listener, @"client":client, @"executable":exe}];
    } else {
        // Only a recognizable pre-feed watcher may use the original
        // Bearings adapter. A missing executable alone proves nothing.
        if (!allowLegacy || exe || listener) return nil;
        NSString *watcher = [root stringByAppendingPathComponent:@"source/apps/watcher"];
        NSString *manifest = [NSString stringWithContentsOfFile:[watcher stringByAppendingPathComponent:@"pyproject.toml"]
                                                     encoding:NSUTF8StringEncoding error:nil];
        struct stat st;
        for (NSString *candidate in @[client, descriptor, [watcher stringByAppendingPathComponent:@"shipyard/report_client.py"]]) {
            if (!lstat(candidate.fileSystemRepresentation, &st) || errno != ENOENT) return nil;
        }
        if (![manifest containsString:@"shipyard-watcher = \"shipyard.watcher.cli:main\""] ||
            [manifest containsString:@"shipyard-reports"] || !stamp(record[@"crew"])) return nil;
        pin[@"legacy"] = @YES;
    }
    return [file isEqual:stamp(path)] ? pin : nil;
}

// Only a panel click can start without a ticket. A fresh resolve before
// adoption also fences peer changes while a provisional WebKit view loaded.
static void resolveTarget(NSOperationQueue *queue, NSDictionary *pin, NSString *scope, NSString *ticket,
                          void (^done)(NSDictionary *)) {
    [queue addOperationWithBlock:^{
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:pin[@"client"]];
        task.currentDirectoryURL = [NSURL fileURLWithPath:pin[@"root"]];
        NSMutableArray *args = [@[@"--root", pin[@"root"], @"--home", pin[@"home"], @"resolve", scope] mutableCopy];
        if (ticket.length) [args addObjectsFromArray:@[@"--ticket", ticket]];
        task.arguments = args;
        task.environment = @{@"PATH":@"/usr/bin:/bin", @"PYTHONNOUSERSITE":@"1"};
        NSPipe *pipe = [NSPipe pipe];
        task.standardOutput = pipe;
        task.standardInput = task.standardError = NSFileHandle.fileHandleWithNullDevice;
        NSDictionary *target = nil;
        if ([task launchAndReturnError:nil]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20*NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                if (task.running) [task terminate];
            });
            NSData *data = [pipe.fileHandleForReading readDataOfLength:524289];
            [pipe.fileHandleForReading closeFile];
            [task waitUntilExit];
            id r = data.length && data.length <= 524288 && !task.terminationStatus ?
                [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
            if ([r isKindOfClass:NSDictionary.class] && [r[@"schema"] isEqual:@"shipyard.report-target.v1"] &&
                [r[@"installation"] isEqual:pin[@"installation"]] && [r[@"lavish_scope"] isEqual:scope] &&
                digest(r[@"binding"]) && digest(r[@"ticket"]) && (!ticket.length || [ticket isEqual:r[@"ticket"]]) &&
                (!r[@"editor"] || digest(r[@"editor"])) && positiveInteger(r[@"opening"]) &&
                [r[@"page"] isKindOfClass:NSString.class] && [r[@"owner"] isKindOfClass:NSString.class] &&
                [r[@"machine"] isKindOfClass:NSString.class] && [r[@"lavish_url"] isKindOfClass:NSString.class] &&
                [[NSURL URLWithString:r[@"lavish_url"]].port isEqual:pin[@"port"]]) target = r;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(target); });
    }];
}
