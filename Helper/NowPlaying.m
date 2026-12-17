// Now Playing bridge. Loaded by /usr/bin/perl because since macOS 15.4 only Apple
// processes can read this information (private API, may change with macOS updates).
// stdout: one JSON object per line. stdin: "toggle" | "next" | "prev" | "seek <seconds>".
#import <Foundation/Foundation.h>
#import <dlfcn.h>

static void (*Register)(dispatch_queue_t);
static void (*GetInfo)(dispatch_queue_t, void (^)(NSDictionary *));
static void (*GetPlaying)(dispatch_queue_t, void (^)(Boolean));
static void (*GetClient)(dispatch_queue_t, void (^)(id));
static NSString *(*ClientBundle)(id);
static Boolean (*SendCommand)(int, NSDictionary *);
static void (*SetElapsed)(double);
// Optional: which buttons the current source supports.
static id (*LocalOrigin)(void);
static void (*GetCommands)(id, dispatch_queue_t, void (^)(NSArray *));
static int (*CommandID)(id);
static Boolean (*CommandEnabled)(id);
static NSSet<NSNumber *> *commands;

static NSString *lastLine;
static NSUInteger generation;

static void emit(NSDictionary *d) {
    NSData *j = [NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingSortedKeys error:nil];
    NSString *s = [[NSString alloc] initWithData:j encoding:NSUTF8StringEncoding];
    if (!s || [s isEqualToString:lastLine]) return;
    lastLine = s;
    printf("%s\n", s.UTF8String);
    fflush(stdout);
}

static void refresh(void) {
    dispatch_queue_t q = dispatch_get_main_queue();
    NSUInteger gen = ++generation;
    if (LocalOrigin && GetCommands && CommandID && CommandEnabled)
        GetCommands(LocalOrigin(), q, ^(NSArray *list) {
            NSMutableSet *s = [NSMutableSet set];
            for (id c in list) if (CommandEnabled(c)) [s addObject:@(CommandID(c))];
            if ([s isEqualToSet:commands]) return;
            commands = s;
            refresh();
        });
    GetClient(q, ^(id client) {
        NSString *bundle = client ? ClientBundle(client) : nil;
        GetPlaying(q, ^(Boolean playing) {
            GetInfo(q, ^(NSDictionary *i) {
                if (gen != generation) return;
                #define K(x) i[@"kMRMediaRemoteNowPlayingInfo" x]
                NSString *title = K("Title");
                if (!title) { emit(@{@"bundle": bundle ?: @""}); return; }
                NSMutableDictionary *o = [@{
                    @"bundle": bundle ?: @"", @"title": title, @"playing": @(playing != 0),
                    @"artist": K("Artist") ?: @"",
                    @"duration": K("Duration") ?: @0, @"elapsed": K("ElapsedTime") ?: @0,
                    @"rate": K("PlaybackRate") ?: @1,
                    @"canNext": @(!commands || [commands containsObject:@4]),
                    @"canPrev": @(!commands || [commands containsObject:@5]),
                } mutableCopy];
                for (NSString *k in @[@"duration", @"elapsed", @"rate"])
                    if (!isfinite([o[k] doubleValue])) o[k] = @0;
                NSDate *ts = K("Timestamp");
                if (ts) o[@"timestamp"] = @(ts.timeIntervalSince1970);
                NSData *art = K("ArtworkData");
                if (art.length) o[@"artwork"] = [art base64EncodedStringWithOptions:0];
                emit(o);
            });
        });
    });
}

__attribute__((visibility("default"))) void nowplaying_main(void) {
    @autoreleasepool {
        void *h = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        #define LOAD(v, n) if (!h || !(*(void **)&v = dlsym(h, n))) { fprintf(stderr, "missing %s\n", n); exit(2); }
        LOAD(Register, "MRMediaRemoteRegisterForNowPlayingNotifications")
        LOAD(GetInfo, "MRMediaRemoteGetNowPlayingInfo")
        LOAD(GetPlaying, "MRMediaRemoteGetNowPlayingApplicationIsPlaying")
        LOAD(GetClient, "MRMediaRemoteGetNowPlayingClient")
        LOAD(ClientBundle, "MRNowPlayingClientGetBundleIdentifier")
        LOAD(SendCommand, "MRMediaRemoteSendCommand")
        LOAD(SetElapsed, "MRMediaRemoteSetElapsedTime")
        LocalOrigin = dlsym(h, "MRMediaRemoteGetLocalOrigin");
        GetCommands = dlsym(h, "MRMediaRemoteGetSupportedCommandsForOrigin");
        CommandID = dlsym(h, "MRMediaRemoteCommandInfoGetCommand");
        CommandEnabled = dlsym(h, "MRMediaRemoteCommandInfoGetEnabled");
        Register(dispatch_get_main_queue());
        for (NSString *n in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                              @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                              @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"])
            [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(NSNotification *x) { refresh(); }];
        // Artwork can arrive late without a notification.
        [NSTimer scheduledTimerWithTimeInterval:3 repeats:YES block:^(NSTimer *t) { refresh(); }];
        dispatch_async(dispatch_get_global_queue(0, 0), ^{
            char buf[128];
            while (fgets(buf, sizeof buf, stdin)) {
                NSString *c = [@(buf) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if ([c isEqualToString:@"toggle"]) SendCommand(2, nil);
                    else if ([c isEqualToString:@"next"]) SendCommand(4, nil);
                    else if ([c isEqualToString:@"prev"]) SendCommand(5, nil);
                    else if ([c hasPrefix:@"seek "]) SetElapsed([c substringFromIndex:5].doubleValue);
                });
            }
            exit(0); // the main app has quit
        });
        refresh();
        [NSRunLoop.mainRunLoop run];
    }
}
