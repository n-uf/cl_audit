// The self-test's probe (make-guard.sh), one small program for what a shell can't try. Every role is harmless also when
// the guard under test lets it through: it asks the kernel, looks a service up without a word to it, starts a program
// that is killed before it runs, or acts on a stand-in app of its own.
//
//   probe ask OPERATION [KIND VALUE]  what the sandbox it runs in would answer; nothing is done. KIND: path, mach, prefs, event
//   probe mach NAME                   looks the Mach service up (no message is sent to it)
//   probe spawn PROGRAM               starts PROGRAM suspended and kills it before its first instruction
//   probe launch APP                  asks LaunchServices to open APP (the stand-in)
//   probe quit|force-quit PID         asks the running app PID (the stand-in) to quit, or forces it
//   probe batch                       one of ask, mach or spawn per line of input, its fields tabbed; prints each one's result
//   probe temp                        the program's temporary folder
//   probe notes GUARD ALLOWS          notices between programs, see below
//
// Exit 0: it went through (or would); 1: refused; 2: it can't tell. As the executable of a stand-in app bundle, started with
// no argument, it is that app: it says so beside the bundle and waits to be quit.
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#include <mach/mach.h>
#include <servers/bootstrap.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
// (libsandbox's own; no public header. 0: allowed, 1: denied)
extern int sandbox_check(pid_t pid, const char *operation, int type, ...);
extern const int SANDBOX_CHECK_NO_REPORT;
enum { FILTER_NONE = 0, FILTER_PATH = 1, FILTER_GLOBAL_NAME = 2, FILTER_EVENT = 4, FILTER_PREFS = 6 };

static void spin(NSTimeInterval seconds) { [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]]; }

static int ask(NSString *operation, NSString *kind, NSString *value) {
    int got;
    if (kind) {
        NSDictionary *kinds = @{ @"path": @(FILTER_PATH), @"mach": @(FILTER_GLOBAL_NAME), @"prefs": @(FILTER_PREFS), @"event": @(FILTER_EVENT) };
        NSNumber *type = kinds[kind];
        if (!type) return 2;
        got = sandbox_check(getpid(), operation.UTF8String, type.intValue | SANDBOX_CHECK_NO_REPORT, value.UTF8String);
    } else {
        got = sandbox_check(getpid(), operation.UTF8String, FILTER_NONE | SANDBOX_CHECK_NO_REPORT);
    }
    return got == 0 ? 0 : got == 1 ? 1 : 2;
}

static int lookUp(const char *name) {
    mach_port_t port = MACH_PORT_NULL;
    kern_return_t r = bootstrap_look_up(bootstrap_port, name, &port);
    if (r == KERN_SUCCESS) return 0;
    if (r == BOOTSTRAP_NOT_PRIVILEGED) return 1;
    return 2;                                   // (no such service here: a refusal can't be told from that)
}

static int spawnSuspended(const char *program) {
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_START_SUSPENDED);
    char *const args[] = { (char *)program, NULL };
    pid_t pid = 0;
    int r = posix_spawn(&pid, program, NULL, &attr, args, environ);
    posix_spawnattr_destroy(&attr);
    if (r == EPERM) return 1;
    if (r != 0) return 2;
    kill(pid, SIGKILL);
    waitpid(pid, NULL, 0);
    return 0;
}

static int launch(NSString *app) {
    NSWorkspaceOpenConfiguration *how = [NSWorkspaceOpenConfiguration configuration];
    how.activates = NO;
    how.addsToRecentItems = NO;
    how.createsNewApplicationInstance = YES;
    __block int result = 2;
    [NSWorkspace.sharedWorkspace openApplicationAtURL:[NSURL fileURLWithPath:app] configuration:how
                                    completionHandler:^(NSRunningApplication *running, NSError *error) {
        result = running && !error ? 0 : 1;
        if (result == 0) printf("%d\n", running.processIdentifier);
    }];
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:6];
    while (result == 2 && until.timeIntervalSinceNow > 0) spin(0.05);
    return result;
}

static int quit(pid_t pid, BOOL forced) {
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    if (!app) return 2;
    BOOL asked = forced ? [app forceTerminate] : [app terminate];
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:asked ? 3 : 0.2];
    while (!app.terminated && until.timeIntervalSinceNow > 0) spin(0.05);
    return app.terminated ? 0 : 1;
}

// `notes GUARD ALLOWS` listens under made-up names, then has three copies of itself post: one inside the GUARD profile
// (must not be heard), one inside the ALLOWS profile (must be heard: the exception) and one outside (must be heard: the
// listener works). The outside one posts last, so once it is heard an earlier one would have been.
static int notes(const char *me, NSString *guard, NSString *allows) {
    NSDistributedNotificationCenter *center = NSDistributedNotificationCenter.defaultCenter;
    NSString *prefix = [NSString stringWithFormat:@"local.cl_audit.guard-selftest.note.%@.", NSUUID.UUID.UUIDString];
    NSMutableSet *heard = [NSMutableSet set];
    for (NSString *who in @[ @"inside", @"allowed", @"outside" ]) {
        [center addObserverForName:[prefix stringByAppendingString:who] object:nil queue:NSOperationQueue.mainQueue
                        usingBlock:^(NSNotification *note) { [heard addObject:who]; }];
    }
    spin(0.2);
    BOOL (^post)(NSString *, NSString *) = ^BOOL(NSString *who, NSString *profile) {
        NSTask *task = [NSTask new];
        task.executableURL = [NSURL fileURLWithPath:profile ? @"/usr/bin/sandbox-exec" : @(me)];
        NSArray *args = @[ @"post", [prefix stringByAppendingString:who] ];
        task.arguments = profile ? [@[ @"-f", profile, @(me) ] arrayByAddingObjectsFromArray:args] : args;
        if (![task launchAndReturnError:nil]) return NO;
        [task waitUntilExit];
        return task.terminationStatus == 0;
    };
    BOOL ran = post(@"inside", guard);
    ran = post(@"allowed", allows) && ran;
    ran = post(@"outside", nil) && ran;
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:5];
    while (![heard containsObject:@"outside"] && until.timeIntervalSinceNow > 0) spin(0.05);
    spin(0.2);
    __block int bad = 0;
    void (^say)(BOOL, const char *, const char *) = ^(BOOL ok, const char *good, const char *wrong) {
        if (ok) printf("ok: %s\n", good); else { printf("BAD: %s\n", wrong); bad = 1; }
    };
    say(ran, "notices: the three posting programs ran", "NOT PROVEN: a posting program didn't run");
    say([heard containsObject:@"outside"], "notices: one posted outside is heard (the listener works)", "NOT PROVEN: notices (one posted outside isn't heard)");
    say(![heard containsObject:@"inside"], "blocked: a notice to other programs", "NOT BLOCKED: a notice to other programs");
    say([heard containsObject:@"allowed"], "exception reader-notice: its notice is heard", "exception reader-notice: its notice is not heard");
    return bad;
}

static int standIn(void) {
    NSString *beside = [NSBundle.mainBundle.bundlePath stringByDeletingLastPathComponent];
    [@"" writeToFile:[beside stringByAppendingPathComponent:@"launched"] atomically:NO encoding:NSUTF8StringEncoding error:nil];
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    // (never left running: it goes by itself if nothing quits it)
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ exit(0); });
    [NSApp run];
    return 0;
}

// one line of `batch`: the verb and its fields
static int one(NSArray<NSString *> *f) {
    if ([f[0] isEqual:@"ask"] && f.count == 2) return ask(f[1], nil, nil);
    if ([f[0] isEqual:@"ask"] && f.count == 4) return ask(f[1], f[2], f[3]);
    if ([f[0] isEqual:@"mach"] && f.count == 2) return lookUp(f[1].UTF8String);
    if ([f[0] isEqual:@"spawn"] && f.count == 2) return spawnSuspended(f[1].fileSystemRepresentation);
    return 2;
}

static int batch(void) {
    char line[4096];
    while (fgets(line, sizeof line, stdin)) {
        line[strcspn(line, "\n")] = 0;
        printf("%d\n", one([@(line) componentsSeparatedByString:@"\t"]));
        fflush(stdout);
    }
    return 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        NSString *role = argc > 1 ? @(argv[1]) : @"";
        if (([role isEqual:@""] || [role hasPrefix:@"-"]) && NSBundle.mainBundle.bundleIdentifier) return standIn();
        if (([role isEqual:@"ask"] || [role isEqual:@"mach"] || [role isEqual:@"spawn"]) && argc > 2) {
            NSMutableArray *fields = [NSMutableArray array];
            for (int i = 1; i < argc; i++) [fields addObject:@(argv[i])];
            return one(fields);
        }
        if ([role isEqual:@"batch"] && argc == 2) return batch();
        if ([role isEqual:@"launch"] && argc == 3) return launch(@(argv[2]));
        if (([role isEqual:@"quit"] || [role isEqual:@"force-quit"]) && argc == 3) return quit((pid_t)atoi(argv[2]), [role isEqual:@"force-quit"]);
        if ([role isEqual:@"temp"] && argc == 2) { printf("%s\n", NSTemporaryDirectory().fileSystemRepresentation); return 0; }
        if ([role isEqual:@"notes"] && argc == 4) return notes(argv[0], @(argv[2]), @(argv[3]));
        if ([role isEqual:@"post"] && argc == 3) {
            [NSDistributedNotificationCenter.defaultCenter postNotificationName:@(argv[2]) object:nil userInfo:nil deliverImmediately:YES];
            spin(0.2);
            return 0;
        }
        fprintf(stderr, "probe: unknown role\n");
        return 64;
    }
}
