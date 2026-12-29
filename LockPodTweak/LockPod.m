#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <AudioToolbox/AudioToolbox.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreMotion/CoreMotion.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <arpa/inet.h>

// MARK: - Runtime Helpers (Substitute/libhooker + MediaRemote + SpringBoard)

typedef void (*LockPodHookFn)(Class _Nullable cls, SEL _Nonnull sel, IMP _Nonnull hook, IMP _Nullable * _Nullable old);

static LockPodHookFn LockPodResolveHookFn(void) {
    static LockPodHookFn fn = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        const char *libs[] = {
            "/usr/lib/libhooker.dylib",
            "/usr/lib/libsubstitute.dylib",
            "/usr/lib/libsubstrate.dylib"
        };
        for (size_t i = 0; i < sizeof(libs) / sizeof(libs[0]); i++) {
            void *handle = dlopen(libs[i], RTLD_LAZY);
            if (handle) {
                fn = (LockPodHookFn)dlsym(handle, "MSHookMessageEx");
                if (fn) break;
            }
        }
        if (!fn) {
            fn = (LockPodHookFn)dlsym(RTLD_DEFAULT, "MSHookMessageEx");
        }
    });
    return fn;
}

static void LockPodHookMessage(Class cls, SEL sel, IMP hook, IMP *oldIMP) {
    if (!cls || !sel || !hook) return;
    LockPodHookFn hookFn = LockPodResolveHookFn();
    if (hookFn) {
        hookFn(cls, sel, hook, oldIMP);
        return;
    }
    Method m = class_getInstanceMethod(cls, sel);
    if (m) {
        IMP prev = method_setImplementation(m, hook);
        if (oldIMP) *oldIMP = prev;
    }
}

typedef void (*MRRegisterFn)(dispatch_queue_t queue);
typedef void (*MRGetNowPlayingInfoFn)(dispatch_queue_t queue, void (^block)(CFDictionaryRef info));
typedef void (*MRGetIsPlayingFn)(dispatch_queue_t queue, void (^block)(Boolean isPlaying));
typedef Boolean (*MRSendCommandFn)(uint32_t command, CFDictionaryRef _Nullable userInfo);

static void *LockPodMediaRemoteHandle(void) {
    static void *handle = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
    });
    return handle;
}

static NSString *LockPodMRKey(const char *symbolName, NSString *fallback) {
    void *h = LockPodMediaRemoteHandle();
    if (h) {
        CFStringRef *sym = (CFStringRef *)dlsym(h, symbolName);
        if (sym && *sym) {
            return (__bridge NSString *)(*sym);
        }
    }
    return fallback;
}

static void LockPodSetSystemStatusBarHidden(BOOL hidden) {
    @try {
        UIApplication *app = [UIApplication sharedApplication];
        if (!app) return;
        UIWindow *sbWin = [app valueForKey:@"statusBarWindow"];
        if ([sbWin isKindOfClass:[UIWindow class]]) {
            sbWin.alpha = hidden ? 0.0 : 1.0;
            sbWin.hidden = hidden;
        }
    } @catch (NSException * __unused ex) {
    }
}

static void LockPodResetIdleTimer(void) {
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    Class blCls = NSClassFromString(@"SBBacklightController");
    if (blCls && [blCls respondsToSelector:sharedSel]) {
        id bl = ((id (*)(id, SEL))objc_msgSend)(blCls, sharedSel);
        SEL resetSel = NSSelectorFromString(@"resetLockScreenIdleTimer");
        if (bl && [bl respondsToSelector:resetSel]) {
            ((void (*)(id, SEL))objc_msgSend)(bl, resetSel);
        }
    }
    Class coordCls = NSClassFromString(@"SBIdleTimerGlobalCoordinator");
    if (coordCls && [coordCls respondsToSelector:sharedSel]) {
        id coord = ((id (*)(id, SEL))objc_msgSend)(coordCls, sharedSel);
        SEL resetSel = NSSelectorFromString(@"resetIdleTimer");
        if (coord && [coord respondsToSelector:resetSel]) {
            ((void (*)(id, SEL))objc_msgSend)(coord, resetSel);
        }
    }
}

static void LockPodTurnOffScreen(void) {
    @try {
        UIApplication *sbApp = [UIApplication sharedApplication];
        SEL simLockSel = NSSelectorFromString(@"_simulateLockButtonPress");
        if (sbApp && [sbApp respondsToSelector:simLockSel]) {
            ((void (*)(id, SEL))objc_msgSend)(sbApp, simLockSel);
            return;
        }

        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        Class blCls = NSClassFromString(@"SBBacklightController");
        if (blCls && [blCls respondsToSelector:sharedSel]) {
            id bl = ((id (*)(id, SEL))objc_msgSend)(blCls, sharedSel);
            SEL animSel = NSSelectorFromString(@"_animateBacklightToFactor:duration:source:silently:completion:");
            SEL setFactorSel = NSSelectorFromString(@"setBacklightFactor:sourceEvent:");
            if (bl && [bl respondsToSelector:animSel]) {
                ((void (*)(id, SEL, float, double, long long, BOOL, id))objc_msgSend)(bl, animSel, 0.0f, 0.25, 0, NO, nil);
                return;
            } else if (bl && [bl respondsToSelector:setFactorSel]) {
                ((void (*)(id, SEL, float, long long))objc_msgSend)(bl, setFactorSel, 0.0f, 0);
                return;
            }
        }

        Class lsMgrCls = NSClassFromString(@"SBLockScreenManager");
        if (lsMgrCls && [lsMgrCls respondsToSelector:sharedSel]) {
            id lsMgr = ((id (*)(id, SEL))objc_msgSend)(lsMgrCls, sharedSel);
            SEL lockSel = NSSelectorFromString(@"lockUIFromSource:withOptions:");
            if (lsMgr && [lsMgr respondsToSelector:lockSel]) {
                ((BOOL (*)(id, SEL, int, id))objc_msgSend)(lsMgr, lockSel, 13, @{ @"SBUILockOptionsUseScreenOffModeKey": @YES });
            }
        }
    } @catch (NSException * __unused ex) {
    }
}

// MARK: - Theme Configuration (Synced with com.local.ipod)

typedef NS_ENUM(NSInteger, LockPodTheme) {
    LockPodThemeObsidian = 0,
    LockPodThemeSandstone,
    LockPodThemeGlacier
};

static BOOL gHasDarwinSyncedState = NO;
static LockPodTheme gDarwinSyncedTheme = LockPodThemeObsidian;
static BOOL gDarwinSyncedGlowEnabled = YES;
static BOOL gDarwinSyncedCustomTintEnabled = NO;
static CGFloat gDarwinSyncedTintR = 0.25;
static CGFloat gDarwinSyncedTintG = 0.52;
static CGFloat gDarwinSyncedTintB = 0.92;
static BOOL gClickSoundEnabled = YES;
static BOOL gHapticsEnabled = YES;
static BOOL gSpeakerOutputEnabled = NO;
static BOOL gHasLoadedDiskPreferences = NO;
static BOOL gHasLandscapeVideoContext = NO;
static void (^gPendingAppReadyCurtainBlock)(void) = nil;
// 0 = holding after lock request, 1 = released (keep screen on), 2 = continuous hold (turn screen off)
static NSInteger gAppLockHoldDecision = 0;
static BOOL gAppLockCurtainFinished = NO;
static BOOL gAppLockDidCommit = NO;
static NSUInteger gAppLockSessionToken = 0;
static UIWindow *gAppLockPendingWindow = nil;

static BOOL LockPodIsSystemOrientationLocked(void) {
    Class mgrCls = NSClassFromString(@"SBOrientationLockManager");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    if (mgrCls && [mgrCls respondsToSelector:sharedSel]) {
        id mgr = ((id (*)(id, SEL))objc_msgSend)(mgrCls, sharedSel);
        SEL lockedSel = NSSelectorFromString(@"isUserLocked");
        if (mgr && [mgr respondsToSelector:lockedSel]) {
            return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, lockedSel);
        }
        SEL effSel = NSSelectorFromString(@"isEffectivelyLocked");
        if (mgr && [mgr respondsToSelector:effSel]) {
            return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, effSel);
        }
    }
    return NO;
}

static NSString *LockPodDiscoverIPodBundleID(NSURL **outContainerURL) {
    Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
    SEL defaultWsSel = NSSelectorFromString(@"defaultWorkspace");
    SEL allAppsSel = NSSelectorFromString(@"allInstalledApplications");
    NSString *matchedBID = nil;
    id matchedProxy = nil;

    if (wsClass && [wsClass respondsToSelector:defaultWsSel]) {
        id ws = ((id (*)(id, SEL))objc_msgSend)(wsClass, defaultWsSel);
        if (ws && [ws respondsToSelector:allAppsSel]) {
            NSArray *apps = ((NSArray *(*)(id, SEL))objc_msgSend)(ws, allAppsSel);
            SEL bidSel = NSSelectorFromString(@"bundleIdentifier");
            SEL nameSel = NSSelectorFromString(@"localizedName");
            SEL urlSel = NSSelectorFromString(@"bundleURL");

            for (id proxy in apps) {
                if (![proxy respondsToSelector:bidSel]) continue;
                NSString *bid = ((NSString *(*)(id, SEL))objc_msgSend)(proxy, bidSel);
                if (![bid isKindOfClass:[NSString class]] || bid.length == 0) continue;

                if ([bid isEqualToString:@"com.local.ipod"]) {
                    matchedProxy = proxy;
                    matchedBID = bid;
                    break;
                }
                NSURL *bURL = [proxy respondsToSelector:urlSel] ? ((NSURL *(*)(id, SEL))objc_msgSend)(proxy, urlSel) : nil;
                NSString *locName = [proxy respondsToSelector:nameSel] ? ((NSString *(*)(id, SEL))objc_msgSend)(proxy, nameSel) : nil;
                if ([bid hasPrefix:@"com.local.ipod."] ||
                    ([bid.lowercaseString containsString:@"ipod"] &&
                     ([bURL.lastPathComponent isEqualToString:@"iPod.app"] || [locName isEqualToString:@"iPod"]))) {
                    matchedProxy = proxy;
                    matchedBID = bid;
                } else if (!matchedProxy && [bURL.lastPathComponent isEqualToString:@"iPod.app"]) {
                    matchedProxy = proxy;
                    matchedBID = bid;
                }
            }
        }
    }

    if (matchedProxy && outContainerURL) {
        SEL dataSel = NSSelectorFromString(@"dataContainerURL");
        if ([matchedProxy respondsToSelector:dataSel]) {
            NSURL *url = ((NSURL *(*)(id, SEL))objc_msgSend)(matchedProxy, dataSel);
            if ([url isKindOfClass:[NSURL class]] && url.path.length > 0) {
                *outContainerURL = url;
            }
        }
    }

    if (matchedBID.length > 0) return matchedBID;
    return @"com.local.ipod";
}

static NSURL *LockPodResolveAppContainerURL(NSString *bundleID) {
    NSString *targetBID = (bundleID.length > 0) ? bundleID : @"com.local.ipod";

    // 1. Dynamic LSApplicationWorkspace proxy match
    NSURL *wsContainer = nil;
    LockPodDiscoverIPodBundleID(&wsContainer);
    if (wsContainer) return wsContainer;

    // 2. LSApplicationProxy class method (+applicationProxyForIdentifier:)
    Class proxyCls = NSClassFromString(@"LSApplicationProxy");
    SEL proxyForIdSel = NSSelectorFromString(@"applicationProxyForIdentifier:");
    SEL containerSel = NSSelectorFromString(@"dataContainerURL");
    if (proxyCls && [proxyCls respondsToSelector:proxyForIdSel]) {
        id proxy = ((id (*)(id, SEL, id))objc_msgSend)(proxyCls, proxyForIdSel, targetBID);
        if (proxy && [proxy respondsToSelector:containerSel]) {
            NSURL *url = ((NSURL *(*)(id, SEL))objc_msgSend)(proxy, containerSel);
            if ([url isKindOfClass:[NSURL class]] && url.path.length > 0) {
                return url;
            }
        }
    }

    // 3. SpringBoard native SBApplicationController -> SBApplication -> info -> dataContainerURL
    Class sbAppCtrlCls = NSClassFromString(@"SBApplicationController");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    SEL appByIdSel = NSSelectorFromString(@"applicationWithBundleIdentifier:");
    if (sbAppCtrlCls && [sbAppCtrlCls respondsToSelector:sharedSel]) {
        id ctrl = ((id (*)(id, SEL))objc_msgSend)(sbAppCtrlCls, sharedSel);
        if (ctrl && [ctrl respondsToSelector:appByIdSel]) {
            id sbApp = ((id (*)(id, SEL, id))objc_msgSend)(ctrl, appByIdSel, targetBID);
            SEL infoSel = NSSelectorFromString(@"info");
            if (sbApp && [sbApp respondsToSelector:infoSel]) {
                id info = ((id (*)(id, SEL))objc_msgSend)(sbApp, infoSel);
                if (info && [info respondsToSelector:containerSel]) {
                    NSURL *url = ((NSURL *(*)(id, SEL))objc_msgSend)(info, containerSel);
                    if ([url isKindOfClass:[NSURL class]] && url.path.length > 0) {
                        return url;
                    }
                }
            }
        }
    }

    return nil;
}

static NSDictionary *LockPodReadAppPreferences(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *containerURL = nil;
    NSString *bundleID = LockPodDiscoverIPodBundleID(&containerURL);
    if (!containerURL) {
        containerURL = LockPodResolveAppContainerURL(bundleID);
    }

    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (containerURL) {
        NSString *prefDir = [containerURL.path stringByAppendingPathComponent:@"Library/Preferences"];
        [candidates addObject:[prefDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.plist", bundleID]]];
        [candidates addObject:[prefDir stringByAppendingPathComponent:@"com.local.ipod.plist"]];
    }
    [candidates addObject:[NSString stringWithFormat:@"/var/mobile/Library/Preferences/%@.plist", bundleID]];
    [candidates addObject:@"/var/mobile/Library/Preferences/com.local.ipod.plist"];

    NSDictionary *bestDict = nil;
    NSDate *bestDate = nil;
    for (NSString *path in candidates) {
        if (![fm fileExistsAtPath:path]) continue;
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        NSDate *mod = attrs[NSFileModificationDate];
        NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:path];
        if (dict && (bestDict == nil || (mod && (!bestDate || [mod compare:bestDate] == NSOrderedDescending)))) {
            bestDict = dict;
            bestDate = mod;
        }
    }
    if (bestDict) return bestDict;

    // Last-resort scan for sideloaded container plists containing ipod theme key
    NSString *appsRoot = @"/var/mobile/Containers/Data/Application";
    NSArray<NSString *> *uuids = [fm contentsOfDirectoryAtPath:appsRoot error:nil];
    for (NSString *uuid in uuids) {
        NSString *prefDir = [[appsRoot stringByAppendingPathComponent:uuid] stringByAppendingPathComponent:@"Library/Preferences"];
        NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:prefDir error:nil];
        for (NSString *fn in files) {
            if (![fn.lowercaseString hasSuffix:@".plist"] || ![fn.lowercaseString containsString:@"ipod"]) continue;
            NSString *fullPath = [prefDir stringByAppendingPathComponent:fn];
            NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:fullPath];
            if (dict && (dict[@"ipod_color_theme"] || dict[@"ipod_ambient_glow_enabled"])) {
                return dict;
            }
        }
    }
    return nil;
}

static BOOL LockPodIsIPodProcessRunning(NSString *targetBID) {
    Class sbAppCtrlCls = NSClassFromString(@"SBApplicationController");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    SEL appByIdSel = NSSelectorFromString(@"applicationWithBundleIdentifier:");
    if (sbAppCtrlCls && [sbAppCtrlCls respondsToSelector:sharedSel]) {
        id ctrl = ((id (*)(id, SEL))objc_msgSend)(sbAppCtrlCls, sharedSel);
        if (ctrl && [ctrl respondsToSelector:appByIdSel]) {
            id sbApp = ((id (*)(id, SEL, id))objc_msgSend)(ctrl, appByIdSel, targetBID);
            if (!sbApp && ![targetBID isEqualToString:@"com.local.ipod"]) {
                sbApp = ((id (*)(id, SEL, id))objc_msgSend)(ctrl, appByIdSel, @"com.local.ipod");
            }
            SEL procStateSel = NSSelectorFromString(@"processState");
            if (sbApp && [sbApp respondsToSelector:procStateSel]) {
                id procState = ((id (*)(id, SEL))objc_msgSend)(sbApp, procStateSel);
                SEL isRunSel = NSSelectorFromString(@"isRunning");
                if (procState && [procState respondsToSelector:isRunSel]) {
                    return ((BOOL (*)(id, SEL))objc_msgSend)(procState, isRunSel);
                }
            }
        }
    }
    return NO;
}

static void LockPodWriteUnlockLaunchMarker(NSString *targetBID) {
    NSURL *containerURL = LockPodResolveAppContainerURL(targetBID);
    if (!containerURL) return;
    NSString *tmpDir = [containerURL.path stringByAppendingPathComponent:@"tmp"];
    [[NSFileManager defaultManager] createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *markerPath = [tmpDir stringByAppendingPathComponent:@"lockpod_unlock_ts"];
    NSString *payload = [NSString stringWithFormat:@"%.3f", CFAbsoluteTimeGetCurrent()];
    [payload writeToFile:markerPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void LockPodWriteShuffleSongsMarker(NSString *targetBID) {
    NSURL *containerURL = LockPodResolveAppContainerURL(targetBID);
    if (!containerURL) return;
    NSString *tmpDir = [containerURL.path stringByAppendingPathComponent:@"tmp"];
    [[NSFileManager defaultManager] createDirectoryAtPath:tmpDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *markerPath = [tmpDir stringByAppendingPathComponent:@"lockpod_shuffle_ts"];
    NSString *payload = [NSString stringWithFormat:@"%.3f", CFAbsoluteTimeGetCurrent()];
    [payload writeToFile:markerPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void LockPodLaunchIPodSuspendedForShuffle(void) {
    NSString *targetBID = LockPodDiscoverIPodBundleID(NULL);
    if (!targetBID || targetBID.length == 0) {
        targetBID = @"com.local.ipod";
    }
    LockPodWriteShuffleSongsMarker(targetBID);

    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        (__bridge CFStringRef)@"com.local.ipod.shuffleSongsRequest",
        NULL,
        NULL,
        true
    );

    UIApplication *springboardApp = [UIApplication sharedApplication];
    SEL sbLaunchSel = NSSelectorFromString(@"launchApplicationWithIdentifier:suspended:");
    BOOL woken = NO;
    if (springboardApp && [springboardApp respondsToSelector:sbLaunchSel]) {
        woken = ((BOOL (*)(id, SEL, id, BOOL))objc_msgSend)(springboardApp, sbLaunchSel, targetBID, YES);
    }
    if (!woken && ![targetBID isEqualToString:@"com.local.ipod"] && [targetBID hasPrefix:@"com.local.ipod."] && springboardApp && [springboardApp respondsToSelector:sbLaunchSel]) {
        woken = ((BOOL (*)(id, SEL, id, BOOL))objc_msgSend)(springboardApp, sbLaunchSel, @"com.local.ipod", YES);
    }
    if (!woken) {
        Class fbsCls = NSClassFromString(@"FBSOpenApplicationService");
        SEL endpointSel = NSSelectorFromString(@"serviceWithDefaultShellEndpoint");
        SEL openFbsSel = NSSelectorFromString(@"openApplication:withOptions:completion:");
        if (fbsCls && [fbsCls respondsToSelector:endpointSel]) {
            id svc = ((id (*)(id, SEL))objc_msgSend)(fbsCls, endpointSel);
            if (svc && [svc respondsToSelector:openFbsSel]) {
                NSDictionary *opts = @{ @"__ActivateSuspended": @YES };
                ((void (*)(id, SEL, id, id, id))objc_msgSend)(svc, openFbsSel, targetBID, opts, nil);
            }
        }
    }
}

static void LockPodRefreshCustomPreferencesFromDisk(void) {
    NSDictionary *prefs = LockPodReadAppPreferences();
    gHasLoadedDiskPreferences = YES;
    if (!prefs) return;

    id soundVal = prefs[@"ipod_click_sound_enabled"];
    if (soundVal) {
        gClickSoundEnabled = [soundVal boolValue];
    }
    id hapticVal = prefs[@"ipod_haptics_enabled"];
    if (hapticVal) {
        gHapticsEnabled = [hapticVal boolValue];
    }
    id speakerVal = prefs[@"ipod_force_speaker_output"];
    if (speakerVal) {
        gSpeakerOutputEnabled = [speakerVal boolValue];
    }
    id customTintVal = prefs[@"ipod_tint_is_custom"];
    if (customTintVal) {
        gDarwinSyncedCustomTintEnabled = [customTintVal boolValue];
    }
    id rVal = prefs[@"ipod_tint_r"];
    id gVal = prefs[@"ipod_tint_g"];
    id bVal = prefs[@"ipod_tint_b"];
    if (rVal && gVal && bVal) {
        gDarwinSyncedTintR = MIN(MAX((CGFloat)[rVal doubleValue], 0.0), 1.0);
        gDarwinSyncedTintG = MIN(MAX((CGFloat)[gVal doubleValue], 0.0), 1.0);
        gDarwinSyncedTintB = MIN(MAX((CGFloat)[bVal doubleValue], 0.0), 1.0);
    }
}

static void LockPodPlayWheelClickIfEnabled(void) {
    if (gClickSoundEnabled) {
        AudioServicesPlaySystemSound(1104);
    }
}

static void LockPodPlayHapticIfEnabled(void) {
    if (gHapticsEnabled) {
        UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [haptic impactOccurred];
    }
}

static LockPodTheme LockPodCurrentTheme(BOOL *outAmbientGlowEnabled) {
    if (!gHasLoadedDiskPreferences) {
        LockPodRefreshCustomPreferencesFromDisk();
    }
    if (gHasDarwinSyncedState) {
        if (outAmbientGlowEnabled) {
            *outAmbientGlowEnabled = gDarwinSyncedGlowEnabled;
        }
        return gDarwinSyncedTheme;
    }
    NSDictionary *prefs = LockPodReadAppPreferences();
    if (outAmbientGlowEnabled) {
        id glowVal = prefs[@"ipod_ambient_glow_enabled"];
        *outAmbientGlowEnabled = glowVal ? [glowVal boolValue] : YES;
    }
    NSString *key = prefs[@"ipod_color_theme"];
    if ([key isEqualToString:@"sandstone"]) return LockPodThemeSandstone;
    if ([key isEqualToString:@"glacier"]) return LockPodThemeGlacier;
    return LockPodThemeObsidian;
}

static UIColor *LockPodScreenBg(LockPodTheme t) {
    switch (t) {
        case LockPodThemeSandstone: return [UIColor colorWithRed:0.96 green:0.92 blue:0.83 alpha:1.0];
        case LockPodThemeGlacier:   return [UIColor colorWithRed:0.96 green:0.97 blue:0.99 alpha:1.0];
        case LockPodThemeObsidian:
        default:                    return [UIColor colorWithRed:0.06 green:0.06 blue:0.08 alpha:1.0];
    }
}

static UIColor *LockPodPrimaryText(LockPodTheme t) {
    switch (t) {
        case LockPodThemeSandstone: return [UIColor colorWithRed:0.24 green:0.17 blue:0.10 alpha:1.0];
        case LockPodThemeGlacier:   return [UIColor colorWithWhite:0.10 alpha:1.0];
        case LockPodThemeObsidian:
        default:                    return [UIColor colorWithWhite:0.96 alpha:1.0];
    }
}

static UIColor *LockPodSecondaryText(LockPodTheme t) {
    switch (t) {
        case LockPodThemeSandstone: return [UIColor colorWithRed:0.48 green:0.37 blue:0.25 alpha:1.0];
        case LockPodThemeGlacier:   return [UIColor colorWithWhite:0.42 alpha:1.0];
        case LockPodThemeObsidian:
        default:                    return [UIColor colorWithWhite:0.62 alpha:1.0];
    }
}

static UIColor *LockPodHighlightTop(LockPodTheme t) {
    if (gDarwinSyncedCustomTintEnabled) {
        UIColor *raw = [UIColor colorWithRed:gDarwinSyncedTintR green:gDarwinSyncedTintG blue:gDarwinSyncedTintB alpha:1.0];
        if (t != LockPodThemeObsidian) {
            CGFloat h = 0, s = 0, b = 0, a = 1;
            if ([raw getHue:&h saturation:&s brightness:&b alpha:&a]) {
                if (s < 0.20) {
                    b = MIN(b, 0.52);
                } else if (b > 0.80) {
                    b = MIN(b, 0.76);
                }
                if (h > 0.11 && h < 0.22 && b > 0.72) {
                    b = 0.68;
                    s = MAX(s, 0.78);
                }
                return [UIColor colorWithHue:h saturation:s brightness:b alpha:1.0];
            }
        }
        return raw;
    }
    switch (t) {
        case LockPodThemeSandstone: return [UIColor colorWithRed:0.62 green:0.42 blue:0.22 alpha:1.0];
        case LockPodThemeGlacier:   return [UIColor colorWithRed:0.24 green:0.56 blue:0.94 alpha:1.0];
        case LockPodThemeObsidian:
        default:                    return [UIColor colorWithRed:0.25 green:0.52 blue:0.92 alpha:1.0];
    }
}

// MARK: - Status Bar Views (WiFi, Play/Pause, Circular Battery)

typedef NS_ENUM(NSInteger, LockPodWiFiState) {
    LockPodWiFiStateOff = 0,
    LockPodWiFiStateConnected,
    LockPodWiFiStateNoInternet,
    LockPodWiFiStateCellular
};

@interface LockPodWiFiView : UIView
@property (nonatomic, assign) LockPodWiFiState wifiState;
@property (nonatomic, strong) UIColor *iconColor;
@end

@implementation LockPodWiFiView {
    CAShapeLayer *_fanLayer;
    CAShapeLayer *_fanMaskLayer;
    CAShapeLayer *_exclLayer;
    CAShapeLayer *_cellularLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        _iconColor = [UIColor whiteColor];

        _fanLayer = [CAShapeLayer layer];
        _fanLayer.lineWidth = 1.4;
        _fanLayer.lineJoin = kCALineJoinRound;
        _fanLayer.lineCap = kCALineCapRound;
        [self.layer addSublayer:_fanLayer];

        _fanMaskLayer = [CAShapeLayer layer];
        _fanMaskLayer.fillRule = kCAFillRuleEvenOdd;

        _exclLayer = [CAShapeLayer layer];
        _exclLayer.fillColor = _iconColor.CGColor;
        [self.layer addSublayer:_exclLayer];

        _cellularLayer = [CAShapeLayer layer];
        _cellularLayer.fillColor = _iconColor.CGColor;
        _cellularLayer.hidden = YES;
        [self.layer addSublayer:_cellularLayer];
        [self updateAppearance];
    }
    return self;
}

- (void)setWifiState:(LockPodWiFiState)wifiState {
    if (_wifiState != wifiState) {
        _wifiState = wifiState;
        [self updateAppearance];
    }
}

- (void)setIconColor:(UIColor *)iconColor {
    _iconColor = iconColor ?: [UIColor whiteColor];
    _fanLayer.fillColor = _iconColor.CGColor;
    _fanLayer.strokeColor = _iconColor.CGColor;
    _exclLayer.fillColor = _iconColor.CGColor;
    _cellularLayer.fillColor = _iconColor.CGColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w <= 4.0 || h <= 4.0) return;

    CGPoint apex = CGPointMake(w * 0.46, h * 0.86);
    CGFloat radius = MIN(w, h) * 0.72;
    UIBezierPath *fanPath = [UIBezierPath bezierPath];
    [fanPath moveToPoint:apex];
    [fanPath addArcWithCenter:apex radius:radius startAngle:-M_PI * 0.74 endAngle:-M_PI * 0.26 clockwise:YES];
    [fanPath closePath];
    _fanLayer.frame = self.bounds;
    _fanLayer.path = fanPath.CGPath;

    CGRect cutout = CGRectMake(w - 4.2, h - 7.0, 4.2, 7.0);
    UIBezierPath *maskPath = [UIBezierPath bezierPathWithRect:self.bounds];
    [maskPath appendPath:[UIBezierPath bezierPathWithRoundedRect:cutout cornerRadius:1.5]];
    _fanMaskLayer.frame = self.bounds;
    _fanMaskLayer.path = maskPath.CGPath;

    UIBezierPath *exclPath = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(w - 2.5, h - 6.0, 1.3, 3.1) cornerRadius:0.65];
    [exclPath appendPath:[UIBezierPath bezierPathWithOvalInRect:CGRectMake(w - 2.55, h - 2.05, 1.4, 1.4)]];
    _exclLayer.frame = self.bounds;
    _exclLayer.path = exclPath.CGPath;

    UIBezierPath *barsPath = [UIBezierPath bezierPath];
    CGFloat barW = 2.0;
    CGFloat gap = 1.4;
    CGFloat startX = MAX(0.0, (w - (4.0 * barW + 3.0 * gap)) * 0.5);
    CGFloat fracs[4] = {0.34, 0.54, 0.74, 0.94};
    for (int i = 0; i < 4; i++) {
        CGFloat bh = MAX(2.2, h * fracs[i]);
        CGFloat bx = startX + (CGFloat)i * (barW + gap);
        CGFloat by = h - bh - 0.5;
        [barsPath appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(bx, by, barW, bh) cornerRadius:0.7]];
    }
    _cellularLayer.frame = self.bounds;
    _cellularLayer.path = barsPath.CGPath;
}

- (void)updateAppearance {
    switch (_wifiState) {
        case LockPodWiFiStateOff:
            self.hidden = YES;
            _fanLayer.hidden = YES;
            _fanLayer.mask = nil;
            _exclLayer.hidden = YES;
            _cellularLayer.hidden = YES;
            break;
        case LockPodWiFiStateConnected:
            self.hidden = NO;
            _fanLayer.hidden = NO;
            _fanLayer.mask = nil;
            _exclLayer.hidden = YES;
            _cellularLayer.hidden = YES;
            break;
        case LockPodWiFiStateNoInternet:
            self.hidden = NO;
            _fanLayer.hidden = NO;
            _fanLayer.mask = _fanMaskLayer;
            _exclLayer.hidden = NO;
            _cellularLayer.hidden = YES;
            break;
        case LockPodWiFiStateCellular:
            self.hidden = NO;
            _fanLayer.hidden = YES;
            _fanLayer.mask = nil;
            _exclLayer.hidden = YES;
            _cellularLayer.hidden = NO;
            break;
    }
}
@end

@interface LockPodAudioOutputView : UIView
@property (nonatomic, assign) BOOL isSpeaker;
@property (nonatomic, strong) UIColor *iconColor;
@end

@implementation LockPodAudioOutputView {
    CAShapeLayer *_shapeLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        _iconColor = [UIColor whiteColor];
        _shapeLayer = [CAShapeLayer layer];
        _shapeLayer.lineWidth = 1.25;
        _shapeLayer.lineCap = kCALineCapRound;
        _shapeLayer.lineJoin = kCALineJoinRound;
        _shapeLayer.strokeColor = _iconColor.CGColor;
        _shapeLayer.fillColor = [UIColor clearColor].CGColor;
        [self.layer addSublayer:_shapeLayer];
    }
    return self;
}

- (void)setIsSpeaker:(BOOL)isSpeaker {
    if (_isSpeaker != isSpeaker) {
        _isSpeaker = isSpeaker;
        [self rebuildPath];
    }
}

- (void)setIconColor:(UIColor *)iconColor {
    _iconColor = iconColor ?: [UIColor whiteColor];
    _shapeLayer.strokeColor = _iconColor.CGColor;
    _shapeLayer.fillColor = [UIColor clearColor].CGColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _shapeLayer.frame = self.bounds;
    [self rebuildPath];
}

- (void)rebuildPath {
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w <= 3.0 || h <= 3.0) return;
    UIBezierPath *path = [UIBezierPath bezierPath];
    if (_isSpeaker) {
        [path moveToPoint:CGPointMake(w * 0.10, h * 0.36)];
        [path addLineToPoint:CGPointMake(w * 0.32, h * 0.36)];
        [path addLineToPoint:CGPointMake(w * 0.54, h * 0.16)];
        [path addLineToPoint:CGPointMake(w * 0.54, h * 0.84)];
        [path addLineToPoint:CGPointMake(w * 0.32, h * 0.64)];
        [path addLineToPoint:CGPointMake(w * 0.10, h * 0.64)];
        [path closePath];
        [path moveToPoint:CGPointMake(w * 0.72, h * 0.32)];
        [path addArcWithCenter:CGPointMake(w * 0.56, h * 0.50) radius:w * 0.22 startAngle:-0.75 endAngle:0.75 clockwise:YES];
        [path moveToPoint:CGPointMake(w * 0.86, h * 0.18)];
        [path addArcWithCenter:CGPointMake(w * 0.56, h * 0.50) radius:w * 0.39 startAngle:-0.75 endAngle:0.75 clockwise:YES];
    } else {
        [path addArcWithCenter:CGPointMake(w * 0.50, h * 0.52) radius:w * 0.34 startAngle:M_PI endAngle:0 clockwise:YES];
        [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.08, h * 0.52, w * 0.20, h * 0.36) cornerRadius:0.9]];
        [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(w * 0.72, h * 0.52, w * 0.20, h * 0.36) cornerRadius:0.9]];
    }
    _shapeLayer.path = path.CGPath;
}
@end

@interface LockPodPlayStateView : UIView
@property (nonatomic, assign) BOOL isPlayingState;
@property (nonatomic, assign) BOOL hasActiveMedia;
@property (nonatomic, strong) UIColor *iconColor;
@end

@implementation LockPodPlayStateView {
    CAShapeLayer *_playLayer;
    CAShapeLayer *_pauseLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        _iconColor = [UIColor whiteColor];

        _playLayer = [CAShapeLayer layer];
        _playLayer.lineWidth = 1.1;
        _playLayer.lineJoin = kCALineJoinRound;
        _playLayer.lineCap = kCALineCapRound;
        [self.layer addSublayer:_playLayer];

        _pauseLayer = [CAShapeLayer layer];
        [self.layer addSublayer:_pauseLayer];
        [self updateVisibility];
    }
    return self;
}

- (void)setIsPlayingState:(BOOL)isPlayingState {
    if (_isPlayingState != isPlayingState) {
        _isPlayingState = isPlayingState;
        [self updateVisibility];
    }
}

- (void)setHasActiveMedia:(BOOL)hasActiveMedia {
    if (_hasActiveMedia != hasActiveMedia) {
        _hasActiveMedia = hasActiveMedia;
        [self updateVisibility];
    }
}

- (void)setIconColor:(UIColor *)iconColor {
    _iconColor = iconColor ?: [UIColor whiteColor];
    _playLayer.fillColor = _iconColor.CGColor;
    _playLayer.strokeColor = _iconColor.CGColor;
    _pauseLayer.fillColor = _iconColor.CGColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w <= 4.0 || h <= 4.0) return;

    UIBezierPath *playPath = [UIBezierPath bezierPath];
    CGFloat padX = 1.0, padY = 1.2;
    [playPath moveToPoint:CGPointMake(padX, padY)];
    [playPath addLineToPoint:CGPointMake(w - padX, h * 0.5)];
    [playPath addLineToPoint:CGPointMake(padX, h - padY)];
    [playPath closePath];
    _playLayer.frame = self.bounds;
    _playLayer.path = playPath.CGPath;

    CGFloat barW = 2.3, gap = 1.4;
    CGFloat startX = (w - (barW * 2.0 + gap)) * 0.5;
    CGFloat barY = 0.8, barH = h - barY * 2.0;
    UIBezierPath *pausePath = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(startX, barY, barW, barH) cornerRadius:0.7];
    [pausePath appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectMake(startX + barW + gap, barY, barW, barH) cornerRadius:0.7]];
    _pauseLayer.frame = self.bounds;
    _pauseLayer.path = pausePath.CGPath;
}

- (void)updateVisibility {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.hidden = !_hasActiveMedia;
    _playLayer.hidden = !_isPlayingState;
    _pauseLayer.hidden = _isPlayingState;
    [CATransaction commit];
}
@end

@interface LockPodCircularBatteryView : UIView
- (void)applyColorsTrack:(UIColor *)trackColor ring:(UIColor *)ringColor text:(UIColor *)textColor;
- (void)setBatteryLevel:(double)fraction isCharging:(BOOL)isCharging animated:(BOOL)animated;
@end

@implementation LockPodCircularBatteryView {
    CAShapeLayer *_trackLayer;
    CAShapeLayer *_ringLayer;
    UILabel *_percentLabel;
    UIImageView *_boltImageView;
    CGFloat _currentPercent;
    BOOL _isChargingActive;
    BOOL _hasInitial;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        _currentPercent = 0.85;

        _trackLayer = [CAShapeLayer layer];
        _trackLayer.fillColor = nil;
        _trackLayer.lineWidth = 2.0;
        _trackLayer.lineCap = kCALineCapRound;
        [self.layer addSublayer:_trackLayer];

        _ringLayer = [CAShapeLayer layer];
        _ringLayer.fillColor = nil;
        _ringLayer.lineWidth = 2.0;
        _ringLayer.lineCap = kCALineCapRound;
        _ringLayer.strokeEnd = 1.0;
        [self.layer addSublayer:_ringLayer];

        _percentLabel = [[UILabel alloc] init];
        _percentLabel.font = [UIFont monospacedDigitSystemFontOfSize:5.4 weight:UIFontWeightBold];
        _percentLabel.textAlignment = NSTextAlignmentCenter;
        _percentLabel.adjustsFontSizeToFitWidth = YES;
        _percentLabel.minimumScaleFactor = 0.60;
        _percentLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_percentLabel];

        _boltImageView = [[UIImageView alloc] initWithImage:[self makeChargingBoltIcon:CGSizeMake(8.5, 9.5)]];
        _boltImageView.contentMode = UIViewContentModeScaleAspectFit;
        _boltImageView.hidden = YES;
        _boltImageView.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_boltImageView];

        [NSLayoutConstraint activateConstraints:@[
            [_percentLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:3.0],
            [_percentLabel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-3.0],
            [_percentLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:3.0],
            [_percentLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-3.0],

            [_boltImageView.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_boltImageView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_boltImageView.widthAnchor constraintEqualToConstant:8.5],
            [_boltImageView.heightAnchor constraintEqualToConstant:9.5]
        ]];
    }
    return self;
}

- (UIImage *)makeChargingBoltIcon:(CGSize)size {
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) { UIGraphicsEndImageContext(); return nil; }
    CGFloat w = size.width;
    CGFloat h = size.height;
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(w * 0.62, h * 0.04)];
    [path addLineToPoint:CGPointMake(w * 0.16, h * 0.56)];
    [path addLineToPoint:CGPointMake(w * 0.48, h * 0.56)];
    [path addLineToPoint:CGPointMake(w * 0.36, h * 0.96)];
    [path addLineToPoint:CGPointMake(w * 0.84, h * 0.44)];
    [path addLineToPoint:CGPointMake(w * 0.52, h * 0.44)];
    [path closePath];
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    [path fill];
    UIImage *img = [UIGraphicsGetImageFromCurrentImageContext() imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIGraphicsEndImageContext();
    return img;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height);
    if (side <= 4.0) return;
    CGPoint center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGFloat radius = (side / 2.0) - 1.05;
    UIBezierPath *circle = [UIBezierPath bezierPathWithArcCenter:center radius:radius startAngle:-M_PI_2 endAngle:M_PI * 1.5 clockwise:YES];
    _trackLayer.frame = self.bounds;
    _trackLayer.path = circle.CGPath;
    _ringLayer.frame = self.bounds;
    _ringLayer.path = circle.CGPath;
}

- (void)applyColorsTrack:(UIColor *)trackColor ring:(UIColor *)ringColor text:(UIColor *)textColor {
    _trackLayer.strokeColor = trackColor.CGColor;
    _ringLayer.strokeColor = ringColor.CGColor;
    _percentLabel.textColor = textColor;
    _boltImageView.tintColor = textColor;
}

- (void)setBatteryLevel:(double)fraction isCharging:(BOOL)isCharging animated:(BOOL)animated {
    CGFloat clamped = (CGFloat)MIN(MAX(fraction, 0.0), 1.0);
    NSInteger pctInt = (NSInteger)llround((double)clamped * 100.0);
    _isChargingActive = isCharging;
    _boltImageView.hidden = !isCharging;
    _percentLabel.hidden = isCharging || (pctInt >= 100);
    _percentLabel.text = (isCharging || pctInt >= 100) ? nil : [NSString stringWithFormat:@"%ld", (long)pctInt];

    CGFloat targetStart = 1.0 - clamped;
    BOOL shouldAnim = animated && _hasInitial && fabs(_currentPercent - clamped) > 0.001;
    _currentPercent = clamped;
    _hasInitial = YES;

    if (shouldAnim) {
        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"strokeStart"];
        anim.fromValue = @(_ringLayer.presentationLayer ? ((CAShapeLayer *)_ringLayer.presentationLayer).strokeStart : _ringLayer.strokeStart);
        anim.toValue = @(targetStart);
        anim.duration = 0.35;
        anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_ringLayer addAnimation:anim forKey:@"batteryStrokeStart"];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _ringLayer.strokeStart = targetStart;
    _ringLayer.hidden = (clamped <= 0.005);
    [CATransaction commit];
}
@end

// MARK: - Click Wheel View with Clean Dial-to-Unlock Gesture

@class LockPodWheelView;

@protocol LockPodWheelDelegate <NSObject>
- (void)lockPodWheelDidUpdateUnlockProgress:(CGFloat)progress animated:(BOOL)animated;
- (void)lockPodWheelDidCompleteUnlock;
- (void)lockPodWheelDidPressPlayPause;
- (void)lockPodWheelDidLongPressPlayPause;
- (void)lockPodWheelDidLongPressCenter;
- (void)lockPodWheelDidPressNext;
- (void)lockPodWheelDidPressPrevious;
@end

@interface LockPodWheelGestureRecognizer : UIGestureRecognizer
@property (nonatomic, weak) LockPodWheelView *wheelView;
@end

@interface LockPodWheelView : UIView
@property (nonatomic, weak) id<LockPodWheelDelegate> delegate;
- (void)applyTheme:(LockPodTheme)theme;
- (void)resetUnlockProgress;
- (BOOL)isPointInCenterButton:(CGPoint)point;
- (void)handleWheelTouchBeganAt:(CGPoint)pt;
- (void)handleWheelTouchMovedAt:(CGPoint)pt;
- (void)handleWheelTouchEndedAt:(CGPoint)pt wasCancelled:(BOOL)cancelled;
@end

@implementation LockPodWheelGestureRecognizer

- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)preventingGestureRecognizer {
    return NO;
}

- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)preventedGestureRecognizer {
    return YES;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    UITouch *t = [touches anyObject];
    if (!t || !self.wheelView) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    CGPoint pt = [t locationInView:self.wheelView];
    [self.wheelView handleWheelTouchBeganAt:pt];
    self.state = UIGestureRecognizerStateBegan;
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    UITouch *t = [touches anyObject];
    if (!t || !self.wheelView) return;
    [self.wheelView handleWheelTouchMovedAt:[t locationInView:self.wheelView]];
    if (self.state == UIGestureRecognizerStateBegan || self.state == UIGestureRecognizerStateChanged) {
        self.state = UIGestureRecognizerStateChanged;
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    UITouch *t = [touches anyObject];
    if (self.wheelView && t) {
        [self.wheelView handleWheelTouchEndedAt:[t locationInView:self.wheelView] wasCancelled:NO];
    }
    self.state = UIGestureRecognizerStateEnded;
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    UITouch *t = [touches anyObject];
    if (self.wheelView && t) {
        [self.wheelView handleWheelTouchEndedAt:[t locationInView:self.wheelView] wasCancelled:YES];
    }
    self.state = UIGestureRecognizerStateCancelled;
}

@end

@implementation LockPodWheelView {
    CAShapeLayer *_wheelLayer;
    UIView *_centerButton;
    UILabel *_menuLabel;
    UIImageView *_nextIconView;
    UIImageView *_prevIconView;
    UIImageView *_playPauseIconView;

    BOOL _hasLastAngle;
    CGFloat _lastAngle;
    CGFloat _accumulatedClickAngle;
    BOOL _didScrollDuringTouch;
    CGFloat _unlockProgress;
    BOOL _didTriggerUnlockThisGesture;
    CGPoint _touchDownPoint;
    NSTimer *_playPauseHoldTimer;
    NSTimer *_centerHoldTimer;
    BOOL _touchStartedInCenter;
    BOOL _longPressFired;
}

- (void)dealloc {
    [_playPauseHoldTimer invalidate];
    _playPauseHoldTimer = nil;
    [_centerHoldTimer invalidate];
    _centerHoldTimer = nil;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        [self setupWheel];
        [self applyTheme:LockPodThemeObsidian];
    }
    return self;
}

- (void)setupWheel {
    _wheelLayer = [CAShapeLayer layer];
    _wheelLayer.lineWidth = 0;
    _wheelLayer.shadowColor = [UIColor blackColor].CGColor;
    _wheelLayer.shadowOpacity = 0.32;
    _wheelLayer.shadowOffset = CGSizeMake(0, 4);
    _wheelLayer.shadowRadius = 8;
    [self.layer addSublayer:_wheelLayer];

    _menuLabel = [[UILabel alloc] init];
    _menuLabel.text = @"MENU";
    _menuLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightHeavy];
    _menuLabel.textAlignment = NSTextAlignmentCenter;
    [self addSubview:_menuLabel];

    _nextIconView = [[UIImageView alloc] initWithImage:[self makeNextIcon:CGSizeMake(24, 14)]];
    _nextIconView.contentMode = UIViewContentModeScaleAspectFit;
    [self addSubview:_nextIconView];

    _prevIconView = [[UIImageView alloc] initWithImage:[self makePrevIcon:CGSizeMake(24, 14)]];
    _prevIconView.contentMode = UIViewContentModeScaleAspectFit;
    [self addSubview:_prevIconView];

    _playPauseIconView = [[UIImageView alloc] initWithImage:[self makePlayPauseIcon:CGSizeMake(26, 14)]];
    _playPauseIconView.contentMode = UIViewContentModeScaleAspectFit;
    [self addSubview:_playPauseIconView];

    _centerButton = [[UIView alloc] init];
    _centerButton.userInteractionEnabled = NO;
    [self addSubview:_centerButton];

    LockPodWheelGestureRecognizer *wheelGR = [[LockPodWheelGestureRecognizer alloc] init];
    wheelGR.wheelView = self;
    [self addGestureRecognizer:wheelGR];
}

- (UIImage *)makeNextIcon:(CGSize)size {
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) { UIGraphicsEndImageContext(); return nil; }
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGFloat h = size.height;
    CGContextMoveToPoint(ctx, 2, 1);
    CGContextAddLineToPoint(ctx, 11, h / 2);
    CGContextAddLineToPoint(ctx, 2, h - 1);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    CGContextMoveToPoint(ctx, 11, 1);
    CGContextAddLineToPoint(ctx, 20, h / 2);
    CGContextAddLineToPoint(ctx, 11, h - 1);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    CGContextFillRect(ctx, CGRectMake(20.5, 1, 2.8, h - 2));
    UIImage *img = [UIGraphicsGetImageFromCurrentImageContext() imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIGraphicsEndImageContext();
    return img;
}

- (UIImage *)makePrevIcon:(CGSize)size {
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) { UIGraphicsEndImageContext(); return nil; }
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGFloat h = size.height;
    CGContextFillRect(ctx, CGRectMake(0.7, 1, 2.8, h - 2));
    CGContextMoveToPoint(ctx, 13, 1);
    CGContextAddLineToPoint(ctx, 4, h / 2);
    CGContextAddLineToPoint(ctx, 13, h - 1);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    CGContextMoveToPoint(ctx, 22, 1);
    CGContextAddLineToPoint(ctx, 13, h / 2);
    CGContextAddLineToPoint(ctx, 22, h - 1);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    UIImage *img = [UIGraphicsGetImageFromCurrentImageContext() imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIGraphicsEndImageContext();
    return img;
}

- (UIImage *)makePlayPauseIcon:(CGSize)size {
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) { UIGraphicsEndImageContext(); return nil; }
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGFloat h = size.height;
    CGContextMoveToPoint(ctx, 2, 1);
    CGContextAddLineToPoint(ctx, 12.5, h / 2);
    CGContextAddLineToPoint(ctx, 2, h - 1);
    CGContextClosePath(ctx);
    CGContextFillPath(ctx);
    CGContextFillRect(ctx, CGRectMake(15.5, 1, 3.2, h - 2));
    CGContextFillRect(ctx, CGRectMake(20.8, 1, 3.2, h - 2));
    UIImage *img = [UIGraphicsGetImageFromCurrentImageContext() imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIGraphicsEndImageContext();
    return img;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat side = MIN(self.bounds.size.width, self.bounds.size.height);
    CGRect wheelRect = CGRectMake((self.bounds.size.width - side) / 2.0,
                                  (self.bounds.size.height - side) / 2.0,
                                  side, side);
    _wheelLayer.frame = self.bounds;
    _wheelLayer.path = [UIBezierPath bezierPathWithOvalInRect:wheelRect].CGPath;

    CGFloat centerSide = side * 0.36;
    _centerButton.frame = CGRectMake((self.bounds.size.width - centerSide) / 2.0,
                                     (self.bounds.size.height - centerSide) / 2.0,
                                     centerSide, centerSide);
    _centerButton.layer.cornerRadius = centerSide / 2.0;

    CGFloat inset = side * 0.14;
    _menuLabel.frame = CGRectMake((self.bounds.size.width - 70) / 2.0, CGRectGetMinY(wheelRect) + inset - 6, 70, 20);
    _playPauseIconView.frame = CGRectMake((self.bounds.size.width - 26) / 2.0, CGRectGetMaxY(wheelRect) - inset - 11, 26, 14);
    _prevIconView.frame = CGRectMake(CGRectGetMinX(wheelRect) + inset - 2, (self.bounds.size.height - 14) / 2.0, 24, 14);
    _nextIconView.frame = CGRectMake(CGRectGetMaxX(wheelRect) - inset - 22, (self.bounds.size.height - 14) / 2.0, 24, 14);
}

- (void)applyTheme:(LockPodTheme)theme {
    UIColor *iconTint;
    switch (theme) {
        case LockPodThemeSandstone:
            _wheelLayer.fillColor = [UIColor colorWithRed:0.96 green:0.93 blue:0.87 alpha:1.0].CGColor;
            _centerButton.backgroundColor = [UIColor colorWithRed:0.86 green:0.80 blue:0.70 alpha:1.0];
            iconTint = [UIColor colorWithRed:0.34 green:0.25 blue:0.16 alpha:1.0];
            break;
        case LockPodThemeGlacier:
            _wheelLayer.fillColor = [UIColor colorWithWhite:0.96 alpha:1.0].CGColor;
            _centerButton.backgroundColor = [UIColor colorWithWhite:0.84 alpha:1.0];
            iconTint = [UIColor colorWithWhite:0.32 alpha:1.0];
            break;
        case LockPodThemeObsidian:
        default:
            _wheelLayer.fillColor = [UIColor colorWithRed:0.06 green:0.06 blue:0.08 alpha:1.0].CGColor;
            _centerButton.backgroundColor = [UIColor colorWithRed:0.15 green:0.15 blue:0.17 alpha:1.0];
            iconTint = [UIColor colorWithWhite:0.90 alpha:1.0];
            break;
    }
    _menuLabel.textColor = iconTint;
    _nextIconView.tintColor = iconTint;
    _prevIconView.tintColor = iconTint;
    _playPauseIconView.tintColor = iconTint;
}

- (void)resetUnlockProgress {
    [_playPauseHoldTimer invalidate];
    _playPauseHoldTimer = nil;
    [_centerHoldTimer invalidate];
    _centerHoldTimer = nil;
    _touchStartedInCenter = NO;
    _centerButton.transform = CGAffineTransformIdentity;
    _longPressFired = NO;
    _unlockProgress = 0.0;
    _hasLastAngle = NO;
    _accumulatedClickAngle = 0;
    _didScrollDuringTouch = NO;
    _didTriggerUnlockThisGesture = NO;
}

- (void)cancelPlayPauseHoldTimer {
    [_playPauseHoldTimer invalidate];
    _playPauseHoldTimer = nil;
}

- (void)cancelCenterHoldTimer {
    [_centerHoldTimer invalidate];
    _centerHoldTimer = nil;
    if (_touchStartedInCenter) {
        [UIView animateWithDuration:0.12 animations:^{
            self->_centerButton.transform = CGAffineTransformIdentity;
        }];
    }
}

- (void)handlePlayPauseHoldTimer:(NSTimer *)timer {
    [self cancelPlayPauseHoldTimer];
    if (_touchStartedInCenter || _didScrollDuringTouch || _didTriggerUnlockThisGesture || _longPressFired) return;
    _longPressFired = YES;
    _hasLastAngle = NO;
    _accumulatedClickAngle = 0;
    if (_unlockProgress > 0.0) {
        _unlockProgress = 0.0;
        [self.delegate lockPodWheelDidUpdateUnlockProgress:0.0 animated:NO];
    }
    LockPodPlayHapticIfEnabled();
    LockPodPlayWheelClickIfEnabled();
    [self.delegate lockPodWheelDidLongPressPlayPause];
}

- (void)handleCenterHoldTimer:(NSTimer *)timer {
    [self cancelCenterHoldTimer];
    if (!_touchStartedInCenter || _didScrollDuringTouch || _didTriggerUnlockThisGesture || _longPressFired) return;
    _longPressFired = YES;
    _hasLastAngle = NO;
    _accumulatedClickAngle = 0;
    LockPodPlayHapticIfEnabled();
    LockPodPlayWheelClickIfEnabled();
    [self.delegate lockPodWheelDidLongPressCenter];
}

- (BOOL)isPointInCenterButton:(CGPoint)point {
    return CGRectContainsPoint(_centerButton.frame, point);
}

- (CGFloat)angleForPoint:(CGPoint)point {
    CGPoint c = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    return atan2(point.y - c.y, point.x - c.x);
}

- (void)handleWheelTouchBeganAt:(CGPoint)pt {
    LockPodResetIdleTimer();
    [self cancelPlayPauseHoldTimer];
    [_centerHoldTimer invalidate];
    _centerHoldTimer = nil;
    _longPressFired = NO;
    _touchDownPoint = pt;
    _accumulatedClickAngle = 0;
    _didScrollDuringTouch = NO;
    _didTriggerUnlockThisGesture = NO;

    if ([self isPointInCenterButton:pt]) {
        _touchStartedInCenter = YES;
        _hasLastAngle = NO;
        [UIView animateWithDuration:0.10 animations:^{
            self->_centerButton.transform = CGAffineTransformMakeScale(0.94, 0.94);
        }];
        _centerHoldTimer = [NSTimer timerWithTimeInterval:0.55 target:self selector:@selector(handleCenterHoldTimer:) userInfo:nil repeats:NO];
        [[NSRunLoop mainRunLoop] addTimer:_centerHoldTimer forMode:NSRunLoopCommonModes];
        return;
    }

    _touchStartedInCenter = NO;
    _hasLastAngle = YES;
    _lastAngle = [self angleForPoint:pt];

    CGPoint c = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGFloat dx = pt.x - c.x;
    CGFloat dy = pt.y - c.y;
    CGFloat r = hypot(dx, dy);
    CGFloat maxR = MIN(self.bounds.size.width, self.bounds.size.height) / 2.0;
    if (r <= maxR && dy > 0 && fabs(dy) >= fabs(dx)) {
        _playPauseHoldTimer = [NSTimer timerWithTimeInterval:0.55 target:self selector:@selector(handlePlayPauseHoldTimer:) userInfo:nil repeats:NO];
        [[NSRunLoop mainRunLoop] addTimer:_playPauseHoldTimer forMode:NSRunLoopCommonModes];
    }
}

- (void)handleWheelTouchMovedAt:(CGPoint)pt {
    if (_touchStartedInCenter) {
        if (!_longPressFired && hypot(pt.x - _touchDownPoint.x, pt.y - _touchDownPoint.y) > 20.0) {
            [self cancelCenterHoldTimer];
        }
        return;
    }
    if (_longPressFired || !_hasLastAngle || _didTriggerUnlockThisGesture) return;
    LockPodResetIdleTimer();

    if (hypot(pt.x - _touchDownPoint.x, pt.y - _touchDownPoint.y) > 12.0) {
        [self cancelPlayPauseHoldTimer];
    }

    CGFloat curAngle = [self angleForPoint:pt];
    CGFloat delta = curAngle - _lastAngle;
    if (delta > M_PI) delta -= 2.0 * M_PI;
    if (delta < -M_PI) delta += 2.0 * M_PI;
    _lastAngle = curAngle;

    _accumulatedClickAngle += delta;
    CGFloat clickThreshold = 0.28;
    NSInteger steps = (NSInteger)(_accumulatedClickAngle / clickThreshold);
    if (steps != 0) {
        _didScrollDuringTouch = YES;
        [self cancelPlayPauseHoldTimer];
        _accumulatedClickAngle -= (CGFloat)steps * clickThreshold;
        LockPodPlayWheelClickIfEnabled();
    }

    // Smooth ~0.62 clockwise turn (approx 223 deg) fills 0 -> 100%
    CGFloat fullTurnRadians = 2.0 * M_PI * 0.62;
    CGFloat nextProgress = MIN(MAX(_unlockProgress + (delta / fullTurnRadians), 0.0), 1.0);
    if (fabs(nextProgress - _unlockProgress) > 0.001) {
        if (nextProgress > 0.025) {
            _didScrollDuringTouch = YES;
            [self cancelPlayPauseHoldTimer];
        }
        _unlockProgress = nextProgress;
        [self.delegate lockPodWheelDidUpdateUnlockProgress:nextProgress animated:NO];
    }

    if (_unlockProgress >= 0.995 && !_didTriggerUnlockThisGesture) {
        [self cancelPlayPauseHoldTimer];
        _didTriggerUnlockThisGesture = YES;
        _unlockProgress = 1.0;
        [self.delegate lockPodWheelDidUpdateUnlockProgress:1.0 animated:NO];
        LockPodPlayHapticIfEnabled();
        LockPodPlayWheelClickIfEnabled();
        [self.delegate lockPodWheelDidCompleteUnlock];
    }
}

- (void)handleWheelTouchEndedAt:(CGPoint)pt wasCancelled:(BOOL)cancelled {
    [self cancelPlayPauseHoldTimer];
    [self cancelCenterHoldTimer];
    BOOL startedInCenter = _touchStartedInCenter;
    BOOL firedLongPress = _longPressFired;
    BOOL didScroll = _didScrollDuringTouch;
    BOOL unlocked = _didTriggerUnlockThisGesture;
    _touchStartedInCenter = NO;
    _longPressFired = NO;
    _hasLastAngle = NO;
    _accumulatedClickAngle = 0;
    _didScrollDuringTouch = NO;

    if (!unlocked) {
        if (_unlockProgress > 0.0) {
            _unlockProgress = 0.0;
            [self.delegate lockPodWheelDidUpdateUnlockProgress:0.0 animated:YES];
        }
    }

    if (startedInCenter || cancelled || firedLongPress || didScroll || unlocked) return;

    CGPoint c = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGFloat dx = pt.x - c.x;
    CGFloat dy = pt.y - c.y;
    CGFloat r = hypot(dx, dy);
    CGFloat maxR = MIN(self.bounds.size.width, self.bounds.size.height) / 2.0;
    if (r > maxR || [self isPointInCenterButton:pt]) return;

    LockPodPlayWheelClickIfEnabled();
    if (fabs(dx) > fabs(dy)) {
        if (dx > 0) {
            [self.delegate lockPodWheelDidPressNext];
        } else {
            [self.delegate lockPodWheelDidPressPrevious];
        }
    } else if (dy > 0) {
        [self.delegate lockPodWheelDidPressPlayPause];
    }
}

@end

// MARK: - LockPod Full Lock Screen View

static UIWindow *gLockPodTransitionWindow = nil;
static BOOL gLockPodAnimatingToLock = NO;
static void LockPodCleanupTransitionWindow(void);

@interface LockPodLockScreenView : UIView <LockPodWheelDelegate>
@property (nonatomic, copy) void (^onUnlockRequest)(void);
@property (nonatomic, copy) void (^onOpenCameraRequest)(void);
@property (nonatomic, readonly) UIView *screenView;
- (void)activateOnLockScreen;
- (void)deactivateFromLockScreen;
- (void)refreshNowPlayingMedia;
- (void)prepareAppToLockCurtain;
- (void)animateAppToLockCurtainWithCompletion:(void (^)(void))completion;
- (void)revealOuterShellAfterCurtain;
- (void)updateClockOrientationAnimated:(BOOL)animated;
@end

@implementation LockPodLockScreenView {
    CAGradientLayer *_bodyGradient;
    UIImageView *_ambientGlowImageView;
    CGSize _lastGlowSize;

    UIView *_screenView;
    UIView *_headerBar;
    CAGradientLayer *_headerSubtleTint;
    UIView *_headerLeftClipView;
    UIView *_headerLeftContentView;
    UIView *_headerMarqueeTrackView;
    UILabel *_headerLeftLabel;
    UILabel *_headerLeftLoopLabel;
    NSString *_activeMediaTitle;
    NSString *_renderedHeaderTitle;
    CGFloat _lastHeaderClipWidth;
    CGFloat _lastHeaderOrientationAngle;
    BOOL _lastHeaderWasLandscape;
    BOOL _isMarqueeActive;
    BOOL _shouldMarqueeBeRunning;
    NSUInteger _marqueeRestartToken;
    LockPodPlayStateView *_playStateView;
    LockPodAudioOutputView *_audioOutputView;
    LockPodWiFiView *_wifiView;
    UIStackView *_rightIconsStack;
    LockPodCircularBatteryView *_batteryView;

    // Big Center Clock (always shown on Lock Screen)
    UIView *_idleClockContainer;
    UIView *_clockGroupView;
    UIView *_clockDigitsView;
    UILabel *_bigClockLabel;
    UILabel *_bigMinuteLabel;
    UIView *_clockAccentMaskHost;
    UILabel *_bigClockAccentLabel;
    UILabel *_bigMinuteAccentLabel;
    CAShapeLayer *_bigClockMaskLayer;
    UILabel *_bigDateLabel;

    LockPodWheelView *_clickWheel;
    NSLayoutConstraint *_screenTopConstraint;
    NSLayoutConstraint *_wheelBottomConstraint;
    NSLayoutConstraint *_clockGroupCenterYConstraint;
    NSLayoutConstraint *_portraitClockBottomConstraint;
    NSLayoutConstraint *_minuteTopConstraint;
    NSLayoutConstraint *_landscapeMinuteBottomConstraint;
    NSLayoutConstraint *_dateTopConstraint;

    LockPodTheme _theme;
    BOOL _isAmbientGlowEnabled;
    UIImage *_currentArtwork;
    NSData *_lastArtworkData;
    NSUInteger _mediaRefreshSeq;
    NSTimer *_tickTimer;
    NSDateFormatter *_timeFormatter;
    NSDateFormatter *_hourFormatter;
    NSDateFormatter *_minuteFormatter;
    NSDateFormatter *_dateFormatter;
    NSDateFormatter *_shortDateFormatter;
    CMMotionManager *_motionManager;
    CGFloat _currentUnlockProgress;
    CGFloat _clockOrientationAngle;
    CGFloat _motionOrientationAngle;
    BOOL _hasMotionOrientation;
    BOOL _isTrackingOrientation;
    BOOL _isUnlocking;
    CFTimeInterval _lastShuffleTriggerTime;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor blackColor];
        _theme = LockPodThemeObsidian;
        _isAmbientGlowEnabled = YES;

        _timeFormatter = [[NSDateFormatter alloc] init];
        _timeFormatter.dateFormat = @"HH:mm";
        _hourFormatter = [[NSDateFormatter alloc] init];
        _hourFormatter.dateFormat = @"HH";
        _minuteFormatter = [[NSDateFormatter alloc] init];
        _minuteFormatter.dateFormat = @"mm";
        _dateFormatter = [[NSDateFormatter alloc] init];
        _dateFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
        _dateFormatter.dateFormat = @"EEEE, d MMMM";
        _shortDateFormatter = [[NSDateFormatter alloc] init];
        _shortDateFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
        _shortDateFormatter.dateFormat = @"E, d MMM";

        [self setupUI];
        [self registerNotifications];
        [self reloadThemeAndMedia];
    }
    return self;
}

- (void)dealloc {
    [_tickTimer invalidate];
    if (_motionManager) {
        [_motionManager stopAccelerometerUpdates];
    }
    if (_isTrackingOrientation) {
        _isTrackingOrientation = NO;
        [[UIDevice currentDevice] endGeneratingDeviceOrientationNotifications];
    }
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setupUI {
    _bodyGradient = [CAGradientLayer layer];
    [self.layer insertSublayer:_bodyGradient atIndex:0];

    _ambientGlowImageView = [[UIImageView alloc] init];
    _ambientGlowImageView.contentMode = UIViewContentModeScaleToFill;
    _ambientGlowImageView.userInteractionEnabled = NO;
    _ambientGlowImageView.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_ambientGlowImageView];

    _screenView = [[UIView alloc] init];
    _screenView.layer.cornerRadius = 8.0;
    _screenView.clipsToBounds = YES;
    _screenView.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_screenView];

    // Header Bar (height 28pt matching IPodScreenView)
    _headerBar = [[UIView alloc] init];
    _headerBar.translatesAutoresizingMaskIntoConstraints = NO;
    [_screenView addSubview:_headerBar];

    _headerSubtleTint = [CAGradientLayer layer];
    _headerSubtleTint.locations = @[@0.0, @1.0];
    [_headerBar.layer insertSublayer:_headerSubtleTint atIndex:0];

    _headerLeftClipView = [[UIView alloc] init];
    _headerLeftClipView.clipsToBounds = YES;
    _headerLeftClipView.userInteractionEnabled = NO;
    _headerLeftClipView.translatesAutoresizingMaskIntoConstraints = NO;
    [_headerBar addSubview:_headerLeftClipView];

    _headerLeftContentView = [[UIView alloc] init];
    _headerLeftContentView.clipsToBounds = YES;
    _headerLeftContentView.userInteractionEnabled = NO;
    [_headerLeftClipView addSubview:_headerLeftContentView];

    _headerMarqueeTrackView = [[UIView alloc] init];
    _headerMarqueeTrackView.userInteractionEnabled = NO;
    [_headerLeftContentView addSubview:_headerMarqueeTrackView];

    _headerLeftLabel = [[UILabel alloc] init];
    _headerLeftLabel.text = @"iPod";
    _headerLeftLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold];
    _headerLeftLabel.lineBreakMode = NSLineBreakByClipping;
    _headerLeftLabel.numberOfLines = 1;
    [_headerMarqueeTrackView addSubview:_headerLeftLabel];

    _headerLeftLoopLabel = [[UILabel alloc] init];
    _headerLeftLoopLabel.text = @"iPod";
    _headerLeftLoopLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold];
    _headerLeftLoopLabel.lineBreakMode = NSLineBreakByClipping;
    _headerLeftLoopLabel.numberOfLines = 1;
    _headerLeftLoopLabel.hidden = YES;
    [_headerMarqueeTrackView addSubview:_headerLeftLoopLabel];

    _batteryView = [[LockPodCircularBatteryView alloc] init];
    _batteryView.translatesAutoresizingMaskIntoConstraints = NO;
    [_headerBar addSubview:_batteryView];

    _audioOutputView = [[LockPodAudioOutputView alloc] init];
    _audioOutputView.translatesAutoresizingMaskIntoConstraints = NO;
    _audioOutputView.isSpeaker = gSpeakerOutputEnabled;

    _wifiView = [[LockPodWiFiView alloc] init];
    _wifiView.translatesAutoresizingMaskIntoConstraints = NO;

    _playStateView = [[LockPodPlayStateView alloc] init];
    _playStateView.translatesAutoresizingMaskIntoConstraints = NO;

    _rightIconsStack = [[UIStackView alloc] initWithArrangedSubviews:@[_audioOutputView, _wifiView, _playStateView]];
    _rightIconsStack.axis = UILayoutConstraintAxisHorizontal;
    _rightIconsStack.alignment = UIStackViewAlignmentCenter;
    _rightIconsStack.distribution = UIStackViewDistributionFill;
    _rightIconsStack.spacing = 5.0;
    _rightIconsStack.translatesAutoresizingMaskIntoConstraints = NO;
    [_headerBar addSubview:_rightIconsStack];

    // Big Center Clock Container (always shown on Lock Screen)
    _idleClockContainer = [[UIView alloc] init];
    _idleClockContainer.userInteractionEnabled = NO;
    _idleClockContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [_screenView insertSubview:_idleClockContainer belowSubview:_headerBar];

    _clockGroupView = [[UIView alloc] init];
    _clockGroupView.userInteractionEnabled = NO;
    _clockGroupView.clipsToBounds = NO;
    _clockGroupView.translatesAutoresizingMaskIntoConstraints = NO;
    [_idleClockContainer addSubview:_clockGroupView];

    _clockDigitsView = [[UIView alloc] init];
    _clockDigitsView.userInteractionEnabled = NO;
    _clockDigitsView.clipsToBounds = NO;
    _clockDigitsView.transform = CGAffineTransformMakeScale(1.04, 1.16);
    _clockDigitsView.translatesAutoresizingMaskIntoConstraints = NO;
    [_clockGroupView addSubview:_clockDigitsView];

    _bigClockLabel = [[UILabel alloc] init];
    _bigClockLabel.font = [UIFont monospacedDigitSystemFontOfSize:64.0 weight:UIFontWeightMedium];
    _bigClockLabel.textAlignment = NSTextAlignmentCenter;
    _bigClockLabel.clipsToBounds = NO;
    _bigClockLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_clockDigitsView addSubview:_bigClockLabel];

    _bigMinuteLabel = [[UILabel alloc] init];
    _bigMinuteLabel.font = [UIFont monospacedDigitSystemFontOfSize:64.0 weight:UIFontWeightSemibold];
    _bigMinuteLabel.textAlignment = NSTextAlignmentCenter;
    _bigMinuteLabel.clipsToBounds = NO;
    _bigMinuteLabel.hidden = YES;
    _bigMinuteLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_clockDigitsView addSubview:_bigMinuteLabel];

    _clockAccentMaskHost = [[UIView alloc] init];
    _clockAccentMaskHost.userInteractionEnabled = NO;
    _clockAccentMaskHost.clipsToBounds = NO;
    _clockAccentMaskHost.translatesAutoresizingMaskIntoConstraints = NO;
    _bigClockMaskLayer = [CAShapeLayer layer];
    _clockAccentMaskHost.layer.mask = _bigClockMaskLayer;
    [_clockDigitsView addSubview:_clockAccentMaskHost];

    _bigClockAccentLabel = [[UILabel alloc] init];
    _bigClockAccentLabel.font = [UIFont monospacedDigitSystemFontOfSize:64.0 weight:UIFontWeightMedium];
    _bigClockAccentLabel.textAlignment = NSTextAlignmentCenter;
    _bigClockAccentLabel.clipsToBounds = NO;
    _bigClockAccentLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_clockAccentMaskHost addSubview:_bigClockAccentLabel];

    _bigMinuteAccentLabel = [[UILabel alloc] init];
    _bigMinuteAccentLabel.font = [UIFont monospacedDigitSystemFontOfSize:64.0 weight:UIFontWeightSemibold];
    _bigMinuteAccentLabel.textAlignment = NSTextAlignmentCenter;
    _bigMinuteAccentLabel.clipsToBounds = NO;
    _bigMinuteAccentLabel.hidden = YES;
    _bigMinuteAccentLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_clockAccentMaskHost addSubview:_bigMinuteAccentLabel];

    _bigDateLabel = [[UILabel alloc] init];
    _bigDateLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    _bigDateLabel.textAlignment = NSTextAlignmentCenter;
    _bigDateLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_clockGroupView addSubview:_bigDateLabel];

    _clickWheel = [[LockPodWheelView alloc] init];
    _clickWheel.delegate = self;
    _clickWheel.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_clickWheel];

    _screenTopConstraint = [_screenView.topAnchor constraintEqualToAnchor:self.topAnchor constant:14];
    _wheelBottomConstraint = [_clickWheel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-48];
    _clockGroupCenterYConstraint = [_clockGroupView.centerYAnchor constraintEqualToAnchor:_screenView.centerYAnchor constant:0];
    _portraitClockBottomConstraint = [_bigClockLabel.bottomAnchor constraintEqualToAnchor:_clockDigitsView.bottomAnchor];
    _minuteTopConstraint = [_bigMinuteLabel.topAnchor constraintEqualToAnchor:_bigClockLabel.bottomAnchor constant:-16];
    _landscapeMinuteBottomConstraint = [_bigMinuteLabel.bottomAnchor constraintEqualToAnchor:_clockDigitsView.bottomAnchor];
    _dateTopConstraint = [_bigDateLabel.topAnchor constraintEqualToAnchor:_clockDigitsView.bottomAnchor constant:4];

    NSLayoutConstraint *wifiW = [_wifiView.widthAnchor constraintEqualToConstant:14];
    wifiW.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *playW = [_playStateView.widthAnchor constraintEqualToConstant:9];
    playW.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        _screenTopConstraint,
        [_screenView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14],
        [_screenView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
        [_screenView.heightAnchor constraintEqualToAnchor:_screenView.widthAnchor multiplier:(234.0 / 292.0)],

        [_ambientGlowImageView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_ambientGlowImageView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_ambientGlowImageView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_ambientGlowImageView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],

        _wheelBottomConstraint,
        [_clickWheel.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_clickWheel.widthAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.70],
        [_clickWheel.heightAnchor constraintEqualToAnchor:_clickWheel.widthAnchor],

        [_headerBar.topAnchor constraintEqualToAnchor:_screenView.topAnchor],
        [_headerBar.leadingAnchor constraintEqualToAnchor:_screenView.leadingAnchor],
        [_headerBar.trailingAnchor constraintEqualToAnchor:_screenView.trailingAnchor],
        [_headerBar.heightAnchor constraintEqualToConstant:28],

        [_headerLeftClipView.leadingAnchor constraintEqualToAnchor:_headerBar.leadingAnchor constant:14],
        [_headerLeftClipView.centerYAnchor constraintEqualToAnchor:_headerBar.centerYAnchor],
        [_headerLeftClipView.heightAnchor constraintEqualToAnchor:_headerBar.heightAnchor],
        [_headerLeftClipView.widthAnchor constraintEqualToAnchor:_headerBar.widthAnchor multiplier:(1.0 / 3.0)],

        [_batteryView.trailingAnchor constraintEqualToAnchor:_headerBar.trailingAnchor constant:-12],
        [_batteryView.centerYAnchor constraintEqualToAnchor:_headerBar.centerYAnchor],
        [_batteryView.widthAnchor constraintEqualToConstant:15],
        [_batteryView.heightAnchor constraintEqualToConstant:15],

        [_audioOutputView.widthAnchor constraintEqualToConstant:12],
        [_audioOutputView.heightAnchor constraintEqualToConstant:11],
        wifiW,
        [_wifiView.heightAnchor constraintEqualToConstant:11],
        playW,
        [_playStateView.heightAnchor constraintEqualToConstant:11],

        [_rightIconsStack.trailingAnchor constraintEqualToAnchor:_batteryView.leadingAnchor constant:-6],
        [_rightIconsStack.centerYAnchor constraintEqualToAnchor:_headerBar.centerYAnchor],

        // Big Center Clock (centered vertically against full _screenView ignoring headerBar)
        [_idleClockContainer.topAnchor constraintEqualToAnchor:_headerBar.bottomAnchor],
        [_idleClockContainer.leadingAnchor constraintEqualToAnchor:_screenView.leadingAnchor],
        [_idleClockContainer.trailingAnchor constraintEqualToAnchor:_screenView.trailingAnchor],
        [_idleClockContainer.bottomAnchor constraintEqualToAnchor:_screenView.bottomAnchor],

        [_clockGroupView.centerXAnchor constraintEqualToAnchor:_idleClockContainer.centerXAnchor],
        _clockGroupCenterYConstraint,
        [_clockGroupView.leadingAnchor constraintGreaterThanOrEqualToAnchor:_idleClockContainer.leadingAnchor constant:8],
        [_clockGroupView.trailingAnchor constraintLessThanOrEqualToAnchor:_idleClockContainer.trailingAnchor constant:-8],

        [_clockDigitsView.topAnchor constraintEqualToAnchor:_clockGroupView.topAnchor],
        [_clockDigitsView.centerXAnchor constraintEqualToAnchor:_clockGroupView.centerXAnchor],
        [_clockDigitsView.leadingAnchor constraintGreaterThanOrEqualToAnchor:_clockGroupView.leadingAnchor],
        [_clockDigitsView.trailingAnchor constraintLessThanOrEqualToAnchor:_clockGroupView.trailingAnchor],

        [_bigClockLabel.topAnchor constraintEqualToAnchor:_clockDigitsView.topAnchor],
        _portraitClockBottomConstraint,
        [_bigClockLabel.centerXAnchor constraintEqualToAnchor:_clockDigitsView.centerXAnchor],
        [_bigClockLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_clockDigitsView.leadingAnchor],
        [_bigClockLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_clockDigitsView.trailingAnchor],

        [_bigMinuteLabel.centerXAnchor constraintEqualToAnchor:_clockDigitsView.centerXAnchor],
        [_bigMinuteLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_clockDigitsView.leadingAnchor],
        [_bigMinuteLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_clockDigitsView.trailingAnchor],

        [_clockAccentMaskHost.topAnchor constraintEqualToAnchor:_clockDigitsView.topAnchor],
        [_clockAccentMaskHost.bottomAnchor constraintEqualToAnchor:_clockDigitsView.bottomAnchor],
        [_clockAccentMaskHost.leadingAnchor constraintEqualToAnchor:_clockDigitsView.leadingAnchor],
        [_clockAccentMaskHost.trailingAnchor constraintEqualToAnchor:_clockDigitsView.trailingAnchor],

        [_bigClockAccentLabel.topAnchor constraintEqualToAnchor:_bigClockLabel.topAnchor],
        [_bigClockAccentLabel.bottomAnchor constraintEqualToAnchor:_bigClockLabel.bottomAnchor],
        [_bigClockAccentLabel.leadingAnchor constraintEqualToAnchor:_bigClockLabel.leadingAnchor],
        [_bigClockAccentLabel.trailingAnchor constraintEqualToAnchor:_bigClockLabel.trailingAnchor],

        [_bigMinuteAccentLabel.topAnchor constraintEqualToAnchor:_bigMinuteLabel.topAnchor],
        [_bigMinuteAccentLabel.bottomAnchor constraintEqualToAnchor:_bigMinuteLabel.bottomAnchor],
        [_bigMinuteAccentLabel.leadingAnchor constraintEqualToAnchor:_bigMinuteLabel.leadingAnchor],
        [_bigMinuteAccentLabel.trailingAnchor constraintEqualToAnchor:_bigMinuteLabel.trailingAnchor],

        _dateTopConstraint,
        [_bigDateLabel.centerXAnchor constraintEqualToAnchor:_clockGroupView.centerXAnchor],
        [_bigDateLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_clockGroupView.leadingAnchor],
        [_bigDateLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_clockGroupView.trailingAnchor],
        [_bigDateLabel.bottomAnchor constraintEqualToAnchor:_clockGroupView.bottomAnchor]
    ]];
}

- (void)registerNotifications {
    [[UIDevice currentDevice] setBatteryMonitoringEnabled:YES];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(updateBatteryStatus) name:UIDeviceBatteryLevelDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(updateBatteryStatus) name:UIDeviceBatteryStateDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(updateBatteryStatus) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(handleDeviceOrientationChanged) name:UIDeviceOrientationDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(handleDeviceOrientationChanged) name:@"LockPodLandscapeVideoContextDidChangeNotification" object:nil];

    void *mr = LockPodMediaRemoteHandle();
    if (mr) {
        MRRegisterFn regFn = (MRRegisterFn)dlsym(mr, "MRMediaRemoteRegisterForNowPlayingNotifications");
        if (regFn) {
            regFn(dispatch_get_main_queue());
        }
    }
    NSString *infoNotif = LockPodMRKey("kMRMediaRemoteNowPlayingInfoDidChangeNotification", @"kMRMediaRemoteNowPlayingInfoDidChangeNotification");
    NSString *playNotif = LockPodMRKey("kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification", @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification");
    [nc addObserver:self selector:@selector(refreshNowPlayingMedia) name:infoNotif object:nil];
    [nc addObserver:self selector:@selector(refreshNowPlayingMedia) name:playNotif object:nil];
    [nc addObserver:self selector:@selector(reloadThemeAndMedia) name:@"LockPodAppThemeDidChangeNotification" object:nil];
    [nc addObserver:self selector:@selector(handleScreenDidWakeNotification) name:@"LockPodScreenDidWakeNotification" object:nil];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window != nil) {
        _marqueeRestartToken += 1;
        NSUInteger tok = _marqueeRestartToken;
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            LockPodLockScreenView *strongSelf = weakSelf;
            if (!strongSelf || strongSelf->_marqueeRestartToken != tok || !strongSelf.window) return;
            [strongSelf updateHeaderLeftMarqueeForceRestart:YES];
        });
    }
}

- (void)handleScreenDidWakeNotification {
    if (!self.superview || !self.window) return;
    [self activateOnLockScreen];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w <= 1.0 || h <= 1.0) return;

    // Exact match to IPodViewController constraints: screen top +14pt, clickWheel bottom = -15% width (48pt on 320pt)
    _screenTopConstraint.constant = 14.0;
    _wheelBottomConstraint.constant = -(w * 0.15);

    [self updateClockAndDate];
    [self updateHeaderLeftMarqueeForceRestart:NO];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _bodyGradient.frame = self.bounds;
    _headerSubtleTint.frame = _headerBar.bounds;
    [CATransaction commit];

    [self updateClockSweepMaskProgress:_currentUnlockProgress animated:NO];
    [self applyClockOrientationLayoutAnimated:NO];

    if (!CGSizeEqualToSize(_ambientGlowImageView.bounds.size, CGSizeZero) &&
        !CGSizeEqualToSize(_ambientGlowImageView.bounds.size, _lastGlowSize) &&
        !CGRectIsEmpty(_screenView.frame)) {
        _lastGlowSize = _ambientGlowImageView.bounds.size;
        _ambientGlowImageView.image = [self makeSmoothLcdAmbientImage:_lastGlowSize lcdRect:_screenView.frame];
    }
}

- (UIView *)screenView {
    return _screenView;
}

- (void)prepareAppToLockCurtain {
    [self layoutIfNeeded];
    CGFloat lcdH = (_screenView.bounds.size.height > 1.0) ? _screenView.bounds.size.height : 280.0;
    self.backgroundColor = [UIColor clearColor];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _bodyGradient.hidden = YES;
    [CATransaction commit];
    _ambientGlowImageView.hidden = YES;
    _clickWheel.hidden = YES;
    _screenView.backgroundColor = [UIColor clearColor];
    _headerBar.backgroundColor = LockPodScreenBg(_theme);
    _headerBar.transform = CGAffineTransformMakeTranslation(0.0, -lcdH);
    _idleClockContainer.transform = CGAffineTransformMakeTranslation(0.0, -lcdH);
}

- (void)animateAppToLockCurtainWithCompletion:(void (^)(void))completion {
    [UIView animateWithDuration:0.32 delay:0.0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self->_headerBar.transform = CGAffineTransformIdentity;
        self->_idleClockContainer.transform = CGAffineTransformIdentity;
    } completion:^(BOOL finished) {
        if (completion) completion();
    }];
}

- (void)revealOuterShellAfterCurtain {
    self.backgroundColor = [UIColor blackColor];
    _screenView.backgroundColor = LockPodScreenBg(_theme);
    _headerBar.backgroundColor = [UIColor clearColor];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _bodyGradient.hidden = NO;
    [CATransaction commit];
    _ambientGlowImageView.hidden = NO;
    _clickWheel.hidden = NO;
}

- (void)startAccelerometerOrientationUpdates {
    if (!_motionManager) {
        _motionManager = [[CMMotionManager alloc] init];
        _motionManager.accelerometerUpdateInterval = 0.16;
    }
    if (!_motionManager.accelerometerAvailable || _motionManager.accelerometerActive) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    [_motionManager startAccelerometerUpdatesToQueue:[NSOperationQueue mainQueue] withHandler:^(CMAccelerometerData * _Nullable data, NSError * _Nullable error) {
        LockPodLockScreenView *strongSelf = weakSelf;
        if (!strongSelf || !data) return;
        BOOL canRotate = (!LockPodIsSystemOrientationLocked() || gHasLandscapeVideoContext);
        if (!canRotate) {
            if (strongSelf->_hasMotionOrientation || fabs(strongSelf->_clockOrientationAngle) > 0.01) {
                strongSelf->_hasMotionOrientation = NO;
                strongSelf->_motionOrientationAngle = 0.0;
                [strongSelf updateClockOrientationAnimated:YES];
            }
            return;
        }
        double ax = data.acceleration.x;
        double ay = data.acceleration.y;
        CGFloat nextAngle = strongSelf->_motionOrientationAngle;
        if (ax < -0.58 && fabs(ax) > fabs(ay) * 1.2) {
            nextAngle = M_PI_2;
        } else if (ax > 0.58 && fabs(ax) > fabs(ay) * 1.2) {
            nextAngle = -M_PI_2;
        } else if (ay < -0.58 && fabs(ay) > fabs(ax) * 1.2) {
            nextAngle = 0.0;
        } else {
            return;
        }
        if (!strongSelf->_hasMotionOrientation || fabs(nextAngle - strongSelf->_clockOrientationAngle) > 0.01) {
            strongSelf->_hasMotionOrientation = YES;
            strongSelf->_motionOrientationAngle = nextAngle;
            [strongSelf updateClockOrientationAnimated:YES];
        }
    }];
}

- (void)stopAccelerometerOrientationUpdates {
    if (_motionManager && _motionManager.accelerometerActive) {
        [_motionManager stopAccelerometerUpdates];
    }
    _hasMotionOrientation = NO;
    _motionOrientationAngle = 0.0;
}

- (void)activateOnLockScreen {
    if (!gLockPodAnimatingToLock) {
        LockPodCleanupTransitionWindow();
    }
    _isUnlocking = NO;
    _currentUnlockProgress = 0.0;
    [_clickWheel resetUnlockProgress];
    [self updateClockSweepMaskProgress:0.0 animated:NO];
    if (!_isTrackingOrientation) {
        _isTrackingOrientation = YES;
        [[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];
    }
    [self startAccelerometerOrientationUpdates];
    [self updateClockOrientationAnimated:NO];
    LockPodSetSystemStatusBarHidden(YES);
    _headerMarqueeTrackView.layer.speed = 1.0f;
    _headerMarqueeTrackView.layer.timeOffset = 0.0;
    _renderedHeaderTitle = nil;
    [self reloadThemeAndMedia];
    [self updateHeaderLeftMarqueeForceRestart:YES];
    _marqueeRestartToken += 1;
    NSUInteger tok = _marqueeRestartToken;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        LockPodLockScreenView *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_marqueeRestartToken != tok || !strongSelf.window) return;
        [strongSelf updateHeaderLeftMarqueeForceRestart:YES];
    });
    [self startClockTimer];
}

- (void)deactivateFromLockScreen {
    [_tickTimer invalidate];
    _tickTimer = nil;
    _marqueeRestartToken += 1;
    _renderedHeaderTitle = nil;
    [_headerMarqueeTrackView.layer removeAnimationForKey:@"marqueeScroll"];
    _headerMarqueeTrackView.layer.transform = CATransform3DIdentity;
    _isMarqueeActive = NO;
    [self stopAccelerometerOrientationUpdates];
    if (_isTrackingOrientation) {
        _isTrackingOrientation = NO;
        [[UIDevice currentDevice] endGeneratingDeviceOrientationNotifications];
    }
    _clockOrientationAngle = 0.0;
    _isUnlocking = NO;
    _currentUnlockProgress = 0.0;
    [_clickWheel resetUnlockProgress];
    [self updateClockSweepMaskProgress:0.0 animated:NO];
    LockPodSetSystemStatusBarHidden(NO);
}

- (void)handleDeviceOrientationChanged {
    [self updateClockOrientationAnimated:YES];
}

- (CGFloat)resolvedClockAngleForCurrentDeviceOrientation {
    BOOL canRotate = (!LockPodIsSystemOrientationLocked() || gHasLandscapeVideoContext);
    if (!canRotate) {
        return 0.0;
    }
    if (_hasMotionOrientation) {
        return _motionOrientationAngle;
    }
    UIDeviceOrientation devOrient = [UIDevice currentDevice].orientation;
    // Portrait chassis keeps Wheel at hardware bottom:
    // Tilted LEFT -> wheel on right -> clock rotates +90deg to read upright
    // Tilted RIGHT -> wheel on left -> clock rotates -90deg to read upright
    if (devOrient == UIDeviceOrientationLandscapeLeft) {
        return M_PI_2;
    }
    if (devOrient == UIDeviceOrientationLandscapeRight) {
        return -M_PI_2;
    }
    if (devOrient == UIDeviceOrientationPortrait) {
        return 0.0;
    }
    UIInterfaceOrientation io = [UIApplication sharedApplication].statusBarOrientation;
    if (io == UIInterfaceOrientationLandscapeRight) {
        return M_PI_2;
    }
    if (io == UIInterfaceOrientationLandscapeLeft) {
        return -M_PI_2;
    }
    if (io == UIInterfaceOrientationPortrait) {
        return 0.0;
    }
    return _clockOrientationAngle;
}

- (void)updateClockOrientationAnimated:(BOOL)animated {
    CGFloat nextAngle = [self resolvedClockAngleForCurrentDeviceOrientation];
    if (fabs(nextAngle - _clockOrientationAngle) < 0.01) {
        [self applyClockOrientationLayoutAnimated:NO];
        return;
    }
    _clockOrientationAngle = nextAngle;
    [self updateClockAndDate];
    [_idleClockContainer setNeedsLayout];
    [_idleClockContainer layoutIfNeeded];
    [self applyClockOrientationLayoutAnimated:animated];
    [self updateHeaderLeftMarqueeForceRestart:NO];
}

- (void)applyClockOrientationLayoutAnimated:(BOOL)animated {
    BOOL isLandscapeClock = (fabs(_clockOrientationAngle) > 0.1);
    CGFloat targetCenterY = 0.0;
    CGFloat fitScale = 1.0;
    if (isLandscapeClock && _screenView.bounds.size.height > 60.0) {
        CGFloat clockVisualW = _clockDigitsView.bounds.size.width * 1.06;
        CGFloat dateVisualW = _bigDateLabel.bounds.size.width;
        CGFloat contentW = MAX(clockVisualW, dateVisualW);
        // Rotated clock width runs along chassis Y centered at lcdH/2; keep symmetric margin clear of 28pt headerBar
        CGFloat usableAlongY = MAX(100.0, _screenView.bounds.size.height - 68.0);
        if (contentW > usableAlongY && contentW > 1.0) {
            fitScale = MIN(fitScale, MAX(0.76, usableAlongY / contentW));
        }
        // Rotated clock height runs along chassis X (lcdW)
        CGFloat contentH = _clockGroupView.bounds.size.height * 1.06;
        CGFloat usableAlongX = MAX(140.0, _screenView.bounds.size.width - 20.0);
        if (contentH > usableAlongX && contentH > 1.0) {
            fitScale = MIN(fitScale, MAX(0.76, usableAlongX / contentH));
        }
    }
    CGAffineTransform targetTransform = CGAffineTransformScale(CGAffineTransformMakeRotation(_clockOrientationAngle), fitScale, fitScale);

    CGAffineTransform iconTransform = (fabs(_clockOrientationAngle) > 0.1)
        ? CGAffineTransformMakeRotation(_clockOrientationAngle)
        : CGAffineTransformIdentity;

    if (animated) {
        _clockGroupCenterYConstraint.constant = targetCenterY;
        [UIView animateWithDuration:0.24 delay:0.0 options:(UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState) animations:^{
            self->_clockGroupView.transform = targetTransform;
            self->_batteryView.transform = iconTransform;
            self->_playStateView.transform = iconTransform;
            self->_audioOutputView.transform = iconTransform;
            self->_wifiView.transform = iconTransform;
            self->_headerLeftContentView.transform = iconTransform;
            [self->_idleClockContainer layoutIfNeeded];
        } completion:^(BOOL finished) {
            [self updateClockSweepMaskProgress:self->_currentUnlockProgress animated:NO];
        }];
    } else {
        if (fabs(_clockGroupCenterYConstraint.constant - targetCenterY) > 0.25) {
            _clockGroupCenterYConstraint.constant = targetCenterY;
        }
        _clockGroupView.transform = targetTransform;
        _batteryView.transform = iconTransform;
        _playStateView.transform = iconTransform;
        _audioOutputView.transform = iconTransform;
        _wifiView.transform = iconTransform;
        _headerLeftContentView.transform = iconTransform;
        [self updateClockSweepMaskProgress:_currentUnlockProgress animated:NO];
    }
}

- (void)startClockTimer {
    [_tickTimer invalidate];
    __weak typeof(self) weakSelf = self;
    _tickTimer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer * _Nonnull timer) {
        [weakSelf updateClockAndDate];
    }];
    [[NSRunLoop mainRunLoop] addTimer:_tickTimer forMode:NSRunLoopCommonModes];
    [self updateClockAndDate];
}

- (void)reloadThemeAndMedia {
    _theme = LockPodCurrentTheme(&_isAmbientGlowEnabled);
    [self applyTheme];
    [self updateClockAndDate];
    [self updateBatteryStatus];
    [self updateWiFiStatus];
    [self refreshNowPlayingMedia];
}

- (void)applyTheme {
    BOOL isObsidian = (_theme == LockPodThemeObsidian);
    [_clickWheel applyTheme:_theme];

    switch (_theme) {
        case LockPodThemeSandstone:
            _bodyGradient.colors = @[
                (id)[UIColor colorWithRed:0.90 green:0.85 blue:0.76 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.80 green:0.74 blue:0.63 alpha:1.0].CGColor
            ];
            _headerSubtleTint.colors = @[
                (id)[UIColor colorWithWhite:0.0 alpha:0.05].CGColor,
                (id)[UIColor clearColor].CGColor
            ];
            break;
        case LockPodThemeGlacier:
            _bodyGradient.colors = @[
                (id)[UIColor colorWithRed:0.865 green:0.870 blue:0.880 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.805 green:0.812 blue:0.825 alpha:1.0].CGColor
            ];
            _headerSubtleTint.colors = @[
                (id)[UIColor colorWithWhite:0.0 alpha:0.05].CGColor,
                (id)[UIColor clearColor].CGColor
            ];
            break;
        case LockPodThemeObsidian:
        default:
            _bodyGradient.colors = @[
                (id)[UIColor colorWithRed:0.225 green:0.225 blue:0.250 alpha:1.0].CGColor,
                (id)[UIColor colorWithRed:0.175 green:0.175 blue:0.200 alpha:1.0].CGColor
            ];
            _headerSubtleTint.colors = @[
                (id)[UIColor colorWithWhite:1.0 alpha:0.06].CGColor,
                (id)[UIColor clearColor].CGColor
            ];
            break;
    }

    _screenView.backgroundColor = LockPodScreenBg(_theme);
    _idleClockContainer.backgroundColor = LockPodScreenBg(_theme);
    UIColor *pri = LockPodPrimaryText(_theme);
    UIColor *sec = LockPodSecondaryText(_theme);
    UIColor *accent = LockPodHighlightTop(_theme);

    _headerLeftLabel.textColor = pri;
    _headerLeftLoopLabel.textColor = pri;
    _bigClockLabel.textColor = pri;
    _bigMinuteLabel.textColor = pri;
    _bigClockAccentLabel.textColor = accent;
    _bigMinuteAccentLabel.textColor = accent;
    _bigDateLabel.textColor = sec;

    UIColor *statusIcon = isObsidian ? [UIColor whiteColor] : pri;
    _playStateView.iconColor = statusIcon;
    _wifiView.iconColor = statusIcon;
    _audioOutputView.iconColor = statusIcon;
    _audioOutputView.isSpeaker = gSpeakerOutputEnabled;
    float rawBat = [UIDevice currentDevice].batteryLevel;
    double curBat = (rawBat >= 0.0f) ? (double)rawBat : 0.85;
    [self applyBatteryColorsForFraction:curBat];

    [self updateGlowAppearance];
}

- (void)updateGlowAppearance {
    if (!_isAmbientGlowEnabled) {
        _ambientGlowImageView.alpha = 0.0;
        return;
    }
    BOOL isObsidian = (_theme == LockPodThemeObsidian);
    UIColor *glowColor = [self extractDominantColor:_currentArtwork] ?: LockPodHighlightTop(_theme);
    _ambientGlowImageView.tintColor = glowColor;
    _ambientGlowImageView.alpha = isObsidian ? 0.85 : 0.52;
}

- (void)updateClockSweepMaskProgress:(CGFloat)progress animated:(BOOL)animated {
    CGFloat clamped = MIN(MAX(progress, 0.0), 1.0);
    _currentUnlockProgress = clamped;

    CGRect bounds = _clockAccentMaskHost.bounds;
    _bigClockMaskLayer.frame = bounds;
    CGRect targetRect = CGRectMake(0, -12, bounds.size.width * clamped, bounds.size.height + 24);
    CGPathRef targetPath = [UIBezierPath bezierPathWithRect:targetRect].CGPath;
    if (animated) {
        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"path"];
        anim.fromValue = (__bridge id)(_bigClockMaskLayer.presentationLayer ? ((CAShapeLayer *)_bigClockMaskLayer.presentationLayer).path : _bigClockMaskLayer.path);
        anim.toValue = (__bridge id)targetPath;
        anim.duration = 0.22;
        anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
        [_bigClockMaskLayer addAnimation:anim forKey:@"sweepPath"];
    } else {
        [_bigClockMaskLayer removeAnimationForKey:@"sweepPath"];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _bigClockMaskLayer.path = targetPath;
    [CATransaction commit];
}

- (void)updateClockAndDate {
    NSDate *now = [NSDate date];
    BOOL isLandscapeClock = (fabs(_clockOrientationAngle) > 0.1);
    CGFloat w = MAX(248.0, self.bounds.size.width);
    CGFloat lcdW = MAX(220.0, w - 28.0);
    CGFloat targetDatePt = MIN(MAX(round(lcdW * 0.046 * 2.0) / 2.0, 13.5), 16.0);

    if (isLandscapeClock) {
        CGFloat usableV = (_screenView.bounds.size.height > 60.0) ? MAX(120.0, _screenView.bounds.size.height - 28.0 - 16.0) : 206.0;
        CGFloat landscapePt = round(MIN(MAX(usableV * 0.35, 62.0), 86.0));
        UIFont *stackedFont = [UIFont monospacedDigitSystemFontOfSize:landscapePt weight:UIFontWeightSemibold];
        NSString *hourStr = [_hourFormatter stringFromDate:now];
        NSString *minStr = [_minuteFormatter stringFromDate:now];

        _portraitClockBottomConstraint.active = NO;
        _minuteTopConstraint.constant = -round(landscapePt * 0.25);
        _minuteTopConstraint.active = YES;
        _landscapeMinuteBottomConstraint.active = YES;

        _bigMinuteLabel.hidden = NO;
        _bigMinuteAccentLabel.hidden = NO;
        _bigClockLabel.numberOfLines = 1;
        _bigClockAccentLabel.numberOfLines = 1;
        _bigClockLabel.attributedText = nil;
        _bigClockAccentLabel.attributedText = nil;

        _bigClockLabel.font = stackedFont;
        _bigClockAccentLabel.font = stackedFont;
        _bigMinuteLabel.font = stackedFont;
        _bigMinuteAccentLabel.font = stackedFont;

        _bigClockLabel.text = hourStr;
        _bigClockAccentLabel.text = hourStr;
        _bigMinuteLabel.text = minStr;
        _bigMinuteAccentLabel.text = minStr;

        _clockDigitsView.transform = CGAffineTransformMakeScale(1.06, 1.06);
        _dateTopConstraint.constant = -round(landscapePt * 0.06);
        _bigDateLabel.font = [UIFont systemFontOfSize:MIN(MAX(targetDatePt, 13.5), 15.5) weight:UIFontWeightMedium];
        _bigDateLabel.text = [_shortDateFormatter stringFromDate:now];
    } else {
        CGFloat portraitPt = round(MIN(MAX(lcdW * 0.220, 60.0), 78.0));
        UIFont *portraitFont = [UIFont monospacedDigitSystemFontOfSize:portraitPt weight:UIFontWeightMedium];
        NSString *timeStr = [_timeFormatter stringFromDate:now];

        _minuteTopConstraint.active = NO;
        _landscapeMinuteBottomConstraint.active = NO;
        _portraitClockBottomConstraint.active = YES;

        _bigMinuteLabel.hidden = YES;
        _bigMinuteAccentLabel.hidden = YES;
        _bigClockLabel.numberOfLines = 1;
        _bigClockAccentLabel.numberOfLines = 1;
        _bigClockLabel.attributedText = nil;
        _bigClockAccentLabel.attributedText = nil;
        _bigClockLabel.font = portraitFont;
        _bigClockAccentLabel.font = portraitFont;
        _bigClockLabel.text = timeStr;
        _bigClockAccentLabel.text = timeStr;

        _clockDigitsView.transform = CGAffineTransformMakeScale(1.04, 1.16);
        _dateTopConstraint.constant = 4.0;
        _bigDateLabel.font = [UIFont systemFontOfSize:targetDatePt weight:UIFontWeightMedium];
        _bigDateLabel.text = [_dateFormatter stringFromDate:now];
    }
    if (_shouldMarqueeBeRunning && self.window != nil && [_headerMarqueeTrackView.layer animationForKey:@"marqueeScroll"] == nil) {
        [self updateHeaderLeftMarqueeForceRestart:YES];
    }
}

- (void)updateHeaderLeftMarqueeForceRestart:(BOOL)forceRestart {
    NSString *target = (_activeMediaTitle.length > 0) ? _activeMediaTitle : @"iPod";
    BOOL hasActiveMediaTitle = (_activeMediaTitle.length > 0);
    BOOL isLandscape = (fabs(_clockOrientationAngle) > 0.1);
    CGFloat clipW = _headerLeftClipView.bounds.size.width;
    CGFloat clipH = _headerLeftClipView.bounds.size.height;
    if (clipW <= 1.0) {
        CGFloat fallbackScreenW = (_screenView.bounds.size.width > 1.0) ? _screenView.bounds.size.width : MAX(220.0, self.bounds.size.width - 28.0);
        clipW = floor(fallbackScreenW / 3.0);
    }
    if (clipH <= 1.0) {
        clipH = 28.0;
    }

    BOOL titleSame = (_renderedHeaderTitle != nil && [_renderedHeaderTitle isEqualToString:target]);
    BOOL widthSame = (fabs(clipW - _lastHeaderClipWidth) <= 0.5);
    BOOL orientSame = (_lastHeaderWasLandscape == isLandscape) && (fabs(_clockOrientationAngle - _lastHeaderOrientationAngle) <= 0.01);
    if (!forceRestart && titleSame && widthSame && orientSame) {
        if (!_isMarqueeActive || [_headerMarqueeTrackView.layer animationForKey:@"marqueeScroll"] != nil) {
            return;
        }
    }

    _renderedHeaderTitle = [target copy];
    _lastHeaderClipWidth = clipW;
    _lastHeaderWasLandscape = isLandscape;
    _lastHeaderOrientationAngle = _clockOrientationAngle;

    [_headerMarqueeTrackView.layer removeAnimationForKey:@"marqueeScroll"];
    _headerMarqueeTrackView.layer.speed = 1.0f;
    _headerMarqueeTrackView.layer.timeOffset = 0.0;
    _headerMarqueeTrackView.layer.transform = CATransform3DIdentity;

    CGAffineTransform iconTransform = isLandscape
        ? CGAffineTransformMakeRotation(_clockOrientationAngle)
        : CGAffineTransformIdentity;

    if (isLandscape) {
        CGFloat boxW = MAX(20.0, clipH - 2.0); // 26pt inside 28pt bar
        CGFloat boxH = clipW;                  // 1/3 status bar span along vertical axis
        _headerLeftContentView.bounds = CGRectMake(0.0, 0.0, boxW, boxH);
        _headerLeftContentView.center = CGPointMake(clipW * 0.5, clipH * 0.5);
        _headerLeftContentView.transform = iconTransform;

        _headerLeftLoopLabel.hidden = YES;

        // Tilted LEFT (+pi/2) -> portrait-left edge sits at BOTTOM; tilted RIGHT (-pi/2) -> TOP.
        BOOL pinToBottom = (_clockOrientationAngle > 0.1);

        if (!hasActiveMediaTitle) {
            _isMarqueeActive = NO;
            _shouldMarqueeBeRunning = NO;
            UIFont *idleFont = [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold];
            _headerLeftLabel.font = idleFont;
            _headerLeftLabel.textAlignment = NSTextAlignmentCenter;
            _headerLeftLabel.numberOfLines = 1;
            _headerLeftLabel.lineBreakMode = NSLineBreakByTruncatingTail;
            _headerLeftLabel.text = @"iPod";
            _headerMarqueeTrackView.frame = CGRectMake(0.0, 0.0, boxW, boxH);
            CGFloat idleY = pinToBottom ? (boxH - 16.0) : 0.0;
            _headerLeftLabel.frame = CGRectMake(0.0, idleY, boxW, 16.0);
            return;
        }

        // Stack characters vertically, center-aligned, scrolling upward from bottom
        NSMutableArray<NSString *> *glyphLines = [NSMutableArray array];
        [target enumerateSubstringsInRange:NSMakeRange(0, target.length)
                                   options:NSStringEnumerationByComposedCharacterSequences
                                usingBlock:^(NSString * _Nullable sub, NSRange sr, NSRange er, BOOL * _Nonnull stop) {
            if (!sub) return;
            if ([sub isEqualToString:@"\n"] || [sub isEqualToString:@"\r"]) {
                [glyphLines addObject:@" "];
            } else {
                [glyphLines addObject:sub];
            }
        }];
        NSString *verticalText = (glyphLines.count > 0) ? [glyphLines componentsJoinedByString:@"\n"] : target;

        UIFont *vertFont = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
        _headerLeftLabel.font = vertFont;
        _headerLeftLabel.textAlignment = NSTextAlignmentCenter;
        _headerLeftLabel.numberOfLines = 0;
        _headerLeftLabel.lineBreakMode = NSLineBreakByClipping;
        _headerLeftLabel.text = verticalText;

        NSMutableParagraphStyle *pStyle = [[NSMutableParagraphStyle alloc] init];
        pStyle.alignment = NSTextAlignmentCenter;
        CGRect measured = [verticalText boundingRectWithSize:CGSizeMake(boxW, CGFLOAT_MAX)
                                                     options:(NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading)
                                                  attributes:@{ NSFontAttributeName: vertFont, NSParagraphStyleAttributeName: pStyle }
                                                     context:nil];
        CGFloat textH = MAX(16.0, ceil(measured.size.height));
        if (textH <= boxH + 0.5) {
            _isMarqueeActive = NO;
            _shouldMarqueeBeRunning = NO;
            _headerMarqueeTrackView.frame = CGRectMake(0.0, 0.0, boxW, boxH);
            CGFloat staticY = pinToBottom ? MAX(0.0, boxH - textH) : 0.0;
            _headerLeftLabel.frame = CGRectMake(0.0, staticY, boxW, textH);
            return;
        }

        _headerMarqueeTrackView.frame = CGRectMake(0.0, 0.0, boxW, textH);
        _headerLeftLabel.frame = CGRectMake(0.0, 0.0, boxW, textH);

        _isMarqueeActive = YES;
        _shouldMarqueeBeRunning = YES;
        CGFloat travel = boxH + textH;
        CGFloat duration = MAX(3.5, travel / 18.0);
        CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
        anim.fromValue = @(boxH);
        anim.toValue = @(-textH);
        anim.duration = duration;
        anim.beginTime = 0.0;
        anim.repeatCount = HUGE_VALF;
        anim.removedOnCompletion = NO;
        anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear];
        [_headerMarqueeTrackView.layer addAnimation:anim forKey:@"marqueeScroll"];
        return;
    }

    // Portrait layout
    _headerLeftContentView.bounds = CGRectMake(0.0, 0.0, clipW, clipH);
    _headerLeftContentView.center = CGPointMake(clipW * 0.5, clipH * 0.5);
    _headerLeftContentView.transform = CGAffineTransformIdentity;

    UIFont *portraitFont = [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold];
    _headerLeftLabel.font = portraitFont;
    _headerLeftLabel.textAlignment = NSTextAlignmentLeft;
    _headerLeftLabel.numberOfLines = 1;
    _headerLeftLoopLabel.font = portraitFont;
    _headerLeftLoopLabel.textAlignment = NSTextAlignmentLeft;
    _headerLeftLoopLabel.numberOfLines = 1;

    _headerLeftLabel.text = target;
    _headerLeftLoopLabel.text = target;

    CGFloat textW = ceil([target sizeWithAttributes:@{ NSFontAttributeName: portraitFont }].width);
    if (textW <= clipW + 0.5) {
        _isMarqueeActive = NO;
        _shouldMarqueeBeRunning = NO;
        _headerLeftLoopLabel.hidden = YES;
        _headerLeftLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        _headerMarqueeTrackView.frame = CGRectMake(0.0, 0.0, clipW, clipH);
        _headerLeftLabel.frame = CGRectMake(0.0, 0.0, clipW, clipH);
        return;
    }

    _isMarqueeActive = YES;
    _shouldMarqueeBeRunning = YES;
    _headerLeftLoopLabel.hidden = NO;
    _headerLeftLabel.lineBreakMode = NSLineBreakByClipping;
    _headerLeftLoopLabel.lineBreakMode = NSLineBreakByClipping;

    CGFloat gap = 28.0;
    CGFloat cycle = textW + gap;
    _headerMarqueeTrackView.frame = CGRectMake(0.0, 0.0, cycle + textW, clipH);
    _headerLeftLabel.frame = CGRectMake(0.0, 0.0, textW, clipH);
    _headerLeftLoopLabel.frame = CGRectMake(cycle, 0.0, textW, clipH);

    CGFloat scrollDuration = MAX(2.0, cycle / 18.0);
    CGFloat holdDuration = 1.0;
    CGFloat totalDuration = holdDuration + scrollDuration;
    double holdRatio = (double)(holdDuration / totalDuration);

    CAKeyframeAnimation *anim = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    anim.values = @[@(0.0), @(0.0), @(-cycle)];
    anim.keyTimes = @[@(0.0), @(holdRatio), @(1.0)];
    anim.duration = totalDuration;
    anim.beginTime = 0.0;
    anim.repeatCount = HUGE_VALF;
    anim.removedOnCompletion = NO;
    anim.calculationMode = kCAAnimationLinear;
    [_headerMarqueeTrackView.layer addAnimation:anim forKey:@"marqueeScroll"];
}

- (void)applyBatteryColorsForFraction:(double)fraction {
    UIDeviceBatteryState state = [UIDevice currentDevice].batteryState;
    BOOL isChargingOrFull = (state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull);
    BOOL isFullPercent = (state == UIDeviceBatteryStateFull || fraction >= 0.995);
    BOOL isLowPowerMode = [NSProcessInfo processInfo].isLowPowerModeEnabled;
    BOOL isLow = (!isChargingOrFull && !isLowPowerMode && fraction <= 0.15);

    UIColor *lowPowerOrange = [UIColor colorWithRed:1.0 green:0.62 blue:0.04 alpha:1.0];
    UIColor *chargingAccent = LockPodHighlightTop(_theme);
    UIColor *lowRed = [UIColor colorWithRed:0.92 green:0.28 blue:0.26 alpha:1.0];

    UIColor *tint = nil;
    if (isLowPowerMode) {
        tint = lowPowerOrange;
    } else if (isChargingOrFull && !isFullPercent) {
        tint = chargingAccent;
    } else if (isLow) {
        tint = lowRed;
    }

    if (tint) {
        [_batteryView applyColorsTrack:[tint colorWithAlphaComponent:0.26] ring:tint text:tint];
    } else {
        BOOL isObsidian = (_theme == LockPodThemeObsidian);
        UIColor *pri = LockPodPrimaryText(_theme);
        UIColor *statusIcon = isObsidian ? [UIColor whiteColor] : pri;
        UIColor *trackCol = isObsidian ? [UIColor colorWithWhite:1.0 alpha:0.24] : [pri colorWithAlphaComponent:0.20];
        [_batteryView applyColorsTrack:trackCol ring:statusIcon text:statusIcon];
    }
}

- (void)updateBatteryStatus {
    UIDeviceBatteryState state = [UIDevice currentDevice].batteryState;
    BOOL isCharging = (state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull);
    float raw = [UIDevice currentDevice].batteryLevel;
    double level = (raw >= 0.0f) ? (double)raw : 0.85;
    [_batteryView setBatteryLevel:level isCharging:isCharging animated:YES];
    [self applyBatteryColorsForFraction:level];
}

- (void)updateWiFiStatus {
    BOOL wifiInterfaceUp = [self isWiFiInterfaceActive];
    SCNetworkReachabilityRef reach = SCNetworkReachabilityCreateWithName(NULL, "apple.com");
    SCNetworkReachabilityFlags flags = 0;
    BOOL ok = NO;
    if (reach) {
        ok = SCNetworkReachabilityGetFlags(reach, &flags);
        CFRelease(reach);
    }
    BOOL reachable = ok && ((flags & kSCNetworkReachabilityFlagsReachable) != 0);
    BOOL needsConn = (flags & kSCNetworkReachabilityFlagsConnectionRequired) != 0;
    BOOL isWWAN = ok && ((flags & kSCNetworkReachabilityFlagsIsWWAN) != 0);
    if (!wifiInterfaceUp) {
        _wifiView.wifiState = (reachable && !needsConn && isWWAN) ? LockPodWiFiStateCellular : LockPodWiFiStateOff;
        return;
    }
    _wifiView.wifiState = (reachable && !needsConn) ? LockPodWiFiStateConnected : LockPodWiFiStateNoInternet;
}

- (BOOL)isWiFiInterfaceActive {
    struct ifaddrs *addrs = NULL;
    if (getifaddrs(&addrs) != 0 || !addrs) return NO;
    BOOL active = NO;
    for (struct ifaddrs *cur = addrs; cur != NULL; cur = cur->ifa_next) {
        if (!cur->ifa_name || !cur->ifa_addr) continue;
        if (strcmp(cur->ifa_name, "en0") == 0 && (cur->ifa_flags & IFF_UP) && (cur->ifa_flags & IFF_RUNNING)) {
            if (cur->ifa_addr->sa_family == AF_INET || cur->ifa_addr->sa_family == AF_INET6) {
                active = YES;
                break;
            }
        }
    }
    freeifaddrs(addrs);
    return active;
}

- (void)refreshNowPlayingMedia {
    void *mr = LockPodMediaRemoteHandle();
    if (!mr) return;
    MRGetNowPlayingInfoFn getInfo = (MRGetNowPlayingInfoFn)dlsym(mr, "MRMediaRemoteGetNowPlayingInfo");
    MRGetIsPlayingFn getPlaying = (MRGetIsPlayingFn)dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    if (!getInfo) return;

    NSUInteger seq = ++_mediaRefreshSeq;
    __weak typeof(self) weakSelf = self;

    void (^applyMediaStatus)(CFDictionaryRef, BOOL, BOOL) = ^(CFDictionaryRef infoRef, BOOL hasAuthPlaying, BOOL authPlaying) {
        LockPodLockScreenView *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_mediaRefreshSeq != seq) return;

        NSDictionary *info = (__bridge NSDictionary *)infoRef;
        NSString *title = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoTitle", @"kMRMediaRemoteNowPlayingInfoTitle")];
        if (!title || title.length == 0) {
            strongSelf->_activeMediaTitle = nil;
            [strongSelf updateHeaderLeftMarqueeForceRestart:NO];
            strongSelf->_playStateView.hasActiveMedia = NO;
            strongSelf->_playStateView.isPlayingState = NO;
            strongSelf->_lastArtworkData = nil;
            strongSelf->_currentArtwork = nil;
            [strongSelf updateGlowAppearance];
            return;
        }

        strongSelf->_activeMediaTitle = [title copy];
        [strongSelf updateHeaderLeftMarqueeForceRestart:NO];

        NSNumber *rateNum = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoPlaybackRate", @"kMRMediaRemoteNowPlayingInfoPlaybackRate")];
        NSData *artData = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoArtworkData", @"kMRMediaRemoteNowPlayingInfoArtworkData")];
        double rawRate = rateNum ? rateNum.doubleValue : 0.0;
        BOOL effectivePlaying = hasAuthPlaying ? authPlaying : (rawRate > 0.01);

        strongSelf->_playStateView.hasActiveMedia = YES;
        strongSelf->_playStateView.isPlayingState = effectivePlaying;

        if ([artData isKindOfClass:[NSData class]] && artData.length > 0) {
            if (!strongSelf->_lastArtworkData || ![strongSelf->_lastArtworkData isEqualToData:artData]) {
                UIImage *artImg = [UIImage imageWithData:artData];
                if (artImg) {
                    strongSelf->_lastArtworkData = artData;
                    strongSelf->_currentArtwork = artImg;
                    [strongSelf updateGlowAppearance];
                }
            }
        } else if (strongSelf->_currentArtwork != nil) {
            // Keep existing glow color for active track when partial info omits artwork
        } else {
            strongSelf->_lastArtworkData = nil;
            strongSelf->_currentArtwork = nil;
            [strongSelf updateGlowAppearance];
        }
    };

    if (getPlaying) {
        getPlaying(dispatch_get_main_queue(), ^(Boolean isPlaying) {
            LockPodLockScreenView *strongSelf = weakSelf;
            if (!strongSelf || strongSelf->_mediaRefreshSeq != seq) return;
            BOOL authPlaying = (isPlaying != 0);
            getInfo(dispatch_get_main_queue(), ^(CFDictionaryRef infoRef) {
                applyMediaStatus(infoRef, YES, authPlaying);
            });
        });
    } else {
        getInfo(dispatch_get_main_queue(), ^(CFDictionaryRef infoRef) {
            applyMediaStatus(infoRef, NO, NO);
        });
    }
}

// MARK: LockPodWheelDelegate

- (void)lockPodWheelDidUpdateUnlockProgress:(CGFloat)progress animated:(BOOL)animated {
    [self updateClockSweepMaskProgress:progress animated:animated];
}

- (void)lockPodWheelDidCompleteUnlock {
    if (_isUnlocking) return;
    _isUnlocking = YES;
    [self updateClockSweepMaskProgress:1.0 animated:NO];
    if (self.onUnlockRequest) {
        self.onUnlockRequest();
    }
}

- (void)lockPodWheelDidPressPlayPause {
    LockPodResetIdleTimer();
    void *mr = LockPodMediaRemoteHandle();
    if (!mr) return;
    MRSendCommandFn sendCmd = (MRSendCommandFn)dlsym(mr, "MRMediaRemoteSendCommand");
    if (sendCmd) {
        sendCmd(2, NULL); // kMRTogglePlayPause
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.28 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf refreshNowPlayingMedia];
    });
}

- (void)lockPodWheelDidLongPressPlayPause {
    LockPodTurnOffScreen();
}

- (void)lockPodWheelDidLongPressCenter {
    LockPodResetIdleTimer();
    LockPodPlayHapticIfEnabled();
    gSpeakerOutputEnabled = !gSpeakerOutputEnabled;
    _audioOutputView.isSpeaker = gSpeakerOutputEnabled;
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("com.local.ipod.toggleAudioOutput"),
        NULL,
        NULL,
        true
    );
}

- (void)lockPodWheelDidPressNext {
    LockPodResetIdleTimer();
    void *mr = LockPodMediaRemoteHandle();
    if (!mr) return;
    MRSendCommandFn sendCmd = (MRSendCommandFn)dlsym(mr, "MRMediaRemoteSendCommand");
    if (sendCmd) {
        sendCmd(4, NULL); // kMRNextTrack
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshNowPlayingMedia];
    });
}

- (void)lockPodWheelDidPressPrevious {
    LockPodResetIdleTimer();
    void *mr = LockPodMediaRemoteHandle();
    if (!mr) return;
    MRSendCommandFn sendCmd = (MRSendCommandFn)dlsym(mr, "MRMediaRemoteSendCommand");
    if (sendCmd) {
        sendCmd(5, NULL); // kMRPreviousTrack
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self refreshNowPlayingMedia];
    });
}

// MARK: Artwork & Visual Helpers

- (UIColor *)extractDominantColor:(UIImage *)image {
    CGImageRef cgImg = image.CGImage;
    if (!cgImg) return nil;
    NSUInteger w = 12, h = 12;
    uint8_t raw[12 * 12 * 4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(raw, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cgImg);
    CGContextRelease(ctx);

    CGFloat r = 0, g = 0, b = 0;
    CGFloat count = (CGFloat)(w * h);
    for (size_t i = 0; i < sizeof(raw); i += 4) {
        r += raw[i] / 255.0;
        g += raw[i + 1] / 255.0;
        b += raw[i + 2] / 255.0;
    }
    UIColor *avg = [UIColor colorWithRed:r / count green:g / count blue:b / count alpha:1.0];
    CGFloat hue = 0, sat = 0, bri = 0, alp = 0;
    if ([avg getHue:&hue saturation:&sat brightness:&bri alpha:&alp]) {
        return [UIColor colorWithHue:hue saturation:MIN(0.78, MAX(sat * 1.15, 0.24)) brightness:MIN(0.92, MAX(bri * 1.18, 0.66)) alpha:1.0];
    }
    return avg;
}

- (UIImage *)makeSmoothLcdAmbientImage:(CGSize)canvasSize lcdRect:(CGRect)lcdRect {
    UIGraphicsBeginImageContextWithOptions(canvasSize, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) { UIGraphicsEndImageContext(); return nil; }
    UIBezierPath *haloPath = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(lcdRect, 1.5, 1.5) cornerRadius:8.0];
    const CGFloat blurs[4]  = {48.0, 26.0, 14.0, 6.0};
    const CGFloat alphas[4] = {0.20, 0.34, 0.48, 0.38};
    for (int i = 0; i < 4; i++) {
        CGContextSaveGState(ctx);
        CGContextSetShadowWithColor(ctx, CGSizeZero, blurs[i], [UIColor colorWithWhite:1.0 alpha:alphas[i]].CGColor);
        [[UIColor whiteColor] setFill];
        [haloPath fill];
        CGContextRestoreGState(ctx);
    }
    UIImage *img = [UIGraphicsGetImageFromCurrentImageContext() imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    UIGraphicsEndImageContext();
    return img;
}

@end

// MARK: - Instant SpringBoard Unlock + Smooth LCD Transition + Open iPod App

static void LockPodLayoutOverlayInHostView(LockPodLockScreenView *overlay, UIView *hostView, UIViewController *dashVC);

static void LockPodCleanupTransitionWindow(void) {
    if (gLockPodTransitionWindow) {
        gLockPodTransitionWindow.hidden = YES;
        gLockPodTransitionWindow = nil;
    }
}

static void LockPodExecuteAppLockCommit(BOOL turnOffScreen, NSUInteger sessionToken) {
    if (gAppLockDidCommit || sessionToken != gAppLockSessionToken) return;
    gAppLockDidCommit = YES;
    UIWindow *targetWin = gAppLockPendingWindow;
    gAppLockPendingWindow = nil;

    @try {
        LockPodSetSystemStatusBarHidden(YES);
        Class lsMgrCls = NSClassFromString(@"SBLockScreenManager");
        Class csMgrCls = NSClassFromString(@"SBCoverSheetPresentationManager");
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");

        [UIView performWithoutAnimation:^{
            if (lsMgrCls && [lsMgrCls respondsToSelector:sharedSel]) {
                id lsMgr = ((id (*)(id, SEL))objc_msgSend)(lsMgrCls, sharedSel);
                SEL lockSel = NSSelectorFromString(@"lockUIFromSource:withOptions:");
                if (lsMgr && [lsMgr respondsToSelector:lockSel]) {
                    NSDictionary *opts = @{
                        @"SBUILockOptionsUseScreenOffModeKey": @NO,
                        @"SBUILockOptionsAnimateLockScreenActivationKey": @NO,
                        @"SBUILockOptionsLockAutomaticallyKey": @NO
                    };
                    ((BOOL (*)(id, SEL, int, id))objc_msgSend)(lsMgr, lockSel, 13, opts);
                }
            }

            if (csMgrCls && [csMgrCls respondsToSelector:sharedSel]) {
                id csMgr = ((id (*)(id, SEL))objc_msgSend)(csMgrCls, sharedSel);
                SEL isPresSel = NSSelectorFromString(@"isPresented");
                SEL setPresSel = NSSelectorFromString(@"setCoverSheetPresented:animated:withCompletion:");
                BOOL isPres = (csMgr && [csMgr respondsToSelector:isPresSel]) ? ((BOOL (*)(id, SEL))objc_msgSend)(csMgr, isPresSel) : NO;
                if (!isPres && csMgr && [csMgr respondsToSelector:setPresSel]) {
                    ((void (*)(id, SEL, BOOL, BOOL, void (^)(void)))objc_msgSend)(csMgr, setPresSel, YES, NO, nil);
                }
            }
        }];

        if (turnOffScreen) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                LockPodTurnOffScreen();
            });
        } else {
            LockPodResetIdleTimer();
        }
    } @catch (NSException * __unused ex) {
    }

    NSTimeInterval cleanupDelay = turnOffScreen ? 0.42 : 0.34;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(cleanupDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gLockPodAnimatingToLock = NO;
        if (targetWin && gLockPodTransitionWindow == targetWin) {
            gLockPodTransitionWindow.hidden = YES;
            gLockPodTransitionWindow = nil;
        }
    });
}

static void LockPodLockFromAppRequest(void) {
    if (gLockPodAnimatingToLock) return;

    Class lsMgrCls = NSClassFromString(@"SBLockScreenManager");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    SEL isUILockedSel = NSSelectorFromString(@"isUILocked");
    if (lsMgrCls && [lsMgrCls respondsToSelector:sharedSel]) {
        id lsMgr = ((id (*)(id, SEL))objc_msgSend)(lsMgrCls, sharedSel);
        if (lsMgr && [lsMgr respondsToSelector:isUILockedSel]) {
            BOOL alreadyLocked = ((BOOL (*)(id, SEL))objc_msgSend)(lsMgr, isUILockedSel);
            if (alreadyLocked) return;
        }
    }

    gLockPodAnimatingToLock = YES;
    gAppLockSessionToken += 1;
    NSUInteger activeToken = gAppLockSessionToken;
    gAppLockHoldDecision = 0;
    gAppLockCurtainFinished = NO;
    gAppLockDidCommit = NO;
    gAppLockPendingWindow = nil;
    LockPodCleanupTransitionWindow();

    CGRect screenBounds = [UIScreen mainScreen].bounds;
    UIWindow *win = [[UIWindow alloc] initWithFrame:screenBounds];
    win.windowLevel = 100000.0;
    win.userInteractionEnabled = NO;
    win.backgroundColor = [UIColor clearColor];

    LockPodLockScreenView *preview = [[LockPodLockScreenView alloc] initWithFrame:win.bounds];
    [win addSubview:preview];
    LockPodLayoutOverlayInHostView(preview, win, nil);
    [preview updateClockOrientationAnimated:NO];
    [preview prepareAppToLockCurtain];

    win.hidden = NO;
    gLockPodTransitionWindow = win;
    gAppLockPendingWindow = win;

    [preview animateAppToLockCurtainWithCompletion:^{
        if (activeToken != gAppLockSessionToken) return;
        [preview revealOuterShellAfterCurtain];
        LockPodSetSystemStatusBarHidden(YES);
        gAppLockCurtainFinished = YES;

        if (gAppLockHoldDecision == 2) {
            LockPodExecuteAppLockCommit(YES, activeToken);
        } else if (gAppLockHoldDecision == 1) {
            LockPodExecuteAppLockCommit(NO, activeToken);
        } else {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (activeToken == gAppLockSessionToken && !gAppLockDidCommit) {
                    gAppLockHoldDecision = 1;
                    LockPodExecuteAppLockCommit(NO, activeToken);
                }
            });
        }
    }];
}

static BOOL LockPodIsBundleIDFrontmost(NSString *targetBID) {
    if (!targetBID || targetBID.length == 0) return NO;
    UIApplication *springboardApp = [UIApplication sharedApplication];
    SEL frontAppSel = NSSelectorFromString(@"_accessibilityFrontMostApplication");
    if (springboardApp && [springboardApp respondsToSelector:frontAppSel]) {
        id frontApp = ((id (*)(id, SEL))objc_msgSend)(springboardApp, frontAppSel);
        SEL bidSel = NSSelectorFromString(@"bundleIdentifier");
        if (frontApp && [frontApp respondsToSelector:bidSel]) {
            NSString *bid = ((NSString *(*)(id, SEL))objc_msgSend)(frontApp, bidSel);
            if ([bid isEqualToString:targetBID]) {
                return YES;
            }
            if ([targetBID hasPrefix:@"com.local.ipod"] && [bid isEqualToString:@"com.local.ipod"]) {
                return YES;
            }
        }
    }
    return NO;
}

static BOOL LockPodIsIPodFrontmost(NSString *targetBID) {
    return LockPodIsBundleIDFrontmost(targetBID ?: @"com.local.ipod");
}

static void LockPodLaunchBundleIdentifierNow(NSString *targetBID) {
    if (!targetBID || targetBID.length == 0) return;
    if (LockPodIsBundleIDFrontmost(targetBID)) return;

    UIApplication *springboardApp = [UIApplication sharedApplication];
    BOOL activated = NO;
    SEL sbLaunchSel = NSSelectorFromString(@"launchApplicationWithIdentifier:suspended:");
    if (springboardApp && [springboardApp respondsToSelector:sbLaunchSel]) {
        activated = ((BOOL (*)(id, SEL, id, BOOL))objc_msgSend)(springboardApp, sbLaunchSel, targetBID, NO);
    }
    if (!activated && [targetBID isEqualToString:@"com.local.ipod"] == NO && [targetBID hasPrefix:@"com.local.ipod."] && springboardApp && [springboardApp respondsToSelector:sbLaunchSel]) {
        activated = ((BOOL (*)(id, SEL, id, BOOL))objc_msgSend)(springboardApp, sbLaunchSel, @"com.local.ipod", NO);
    }

    if (!activated) {
        Class fbsCls = NSClassFromString(@"FBSOpenApplicationService");
        SEL endpointSel = NSSelectorFromString(@"serviceWithDefaultShellEndpoint");
        SEL openFbsSel = NSSelectorFromString(@"openApplication:withOptions:completion:");
        if (fbsCls && [fbsCls respondsToSelector:endpointSel]) {
            id svc = ((id (*)(id, SEL))objc_msgSend)(fbsCls, endpointSel);
            if (svc && [svc respondsToSelector:openFbsSel]) {
                ((void (*)(id, SEL, id, id, id))objc_msgSend)(svc, openFbsSel, targetBID, nil, nil);
                activated = YES;
            }
        }
    }

    if (!activated) {
        Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
        SEL defaultWsSel = NSSelectorFromString(@"defaultWorkspace");
        SEL openSel = NSSelectorFromString(@"openApplicationWithBundleID:");
        if (wsClass && [wsClass respondsToSelector:defaultWsSel]) {
            id ws = ((id (*)(id, SEL))objc_msgSend)(wsClass, defaultWsSel);
            if (ws && [ws respondsToSelector:openSel]) {
                activated = ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, openSel, targetBID);
            }
        }
    }

    if (!activated) {
        Class sbAppCtrlCls = NSClassFromString(@"SBApplicationController");
        Class sbUICls = NSClassFromString(@"SBUIController");
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        SEL appByIdSel = NSSelectorFromString(@"applicationWithBundleIdentifier:");
        SEL activateSel = NSSelectorFromString(@"activateApplicationAnimated:");
        if (sbAppCtrlCls && sbUICls && [sbAppCtrlCls respondsToSelector:sharedSel] && [sbUICls respondsToSelector:sharedSel]) {
            id ctrl = ((id (*)(id, SEL))objc_msgSend)(sbAppCtrlCls, sharedSel);
            id sbUI = ((id (*)(id, SEL))objc_msgSend)(sbUICls, sharedSel);
            if (ctrl && sbUI && [ctrl respondsToSelector:appByIdSel] && [sbUI respondsToSelector:activateSel]) {
                id sbApp = ((id (*)(id, SEL, id))objc_msgSend)(ctrl, appByIdSel, targetBID);
                if (sbApp) {
                    ((void (*)(id, SEL, id))objc_msgSend)(sbUI, activateSel, sbApp);
                }
            }
        }
    }
}

static void LockPodLaunchIPodAppNow(void) {
    NSString *targetBID = LockPodDiscoverIPodBundleID(NULL);
    LockPodLaunchBundleIdentifierNow(targetBID);
}

static void LockPodUnlockAndOpenCamera(LockPodLockScreenView *overlay) {
    LockPodResetIdleTimer();
    LockPodSetSystemStatusBarHidden(NO);
    LockPodCleanupTransitionWindow();

    CGRect screenBounds = [UIScreen mainScreen].bounds;
    if (overlay && overlay.window) {
        UIWindow *win = [[UIWindow alloc] initWithFrame:screenBounds];
        win.windowLevel = 2050.0;
        win.userInteractionEnabled = NO;
        win.backgroundColor = [UIColor blackColor];

        UIView *fullSnap = [overlay snapshotViewAfterScreenUpdates:NO];
        if (fullSnap) {
            UIView *chassisContainer = [[UIView alloc] initWithFrame:overlay.bounds];
            chassisContainer.bounds = overlay.bounds;
            chassisContainer.center = CGPointMake(win.bounds.size.width * 0.5, win.bounds.size.height * 0.5);
            chassisContainer.transform = overlay.transform;
            fullSnap.frame = chassisContainer.bounds;
            [chassisContainer addSubview:fullSnap];
            [win addSubview:chassisContainer];
        }
        win.hidden = NO;
        gLockPodTransitionWindow = win;
    }

    __block BOOL didTrigger = NO;
    void (^openCameraOnce)(void) = ^{
        if (didTrigger) return;
        didTrigger = YES;

        Class lsMgrCls = NSClassFromString(@"SBLockScreenManager");
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        if (lsMgrCls && [lsMgrCls respondsToSelector:sharedSel]) {
            id lsMgr = ((id (*)(id, SEL))objc_msgSend)(lsMgrCls, sharedSel);
            SEL unlockSel = NSSelectorFromString(@"unlockUIFromSource:withOptions:");
            if (lsMgr && [lsMgr respondsToSelector:unlockSel]) {
                [UIView performWithoutAnimation:^{
                    ((BOOL (*)(id, SEL, int, id))objc_msgSend)(lsMgr, unlockSel, 13, @{ @"SBUIUnlockOptionsBypassPasscodeKey": @YES });
                }];
            }
        }

        [UIView performWithoutAnimation:^{
            LockPodLaunchBundleIdentifierNow(@"com.apple.camera");
        }];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!LockPodIsBundleIDFrontmost(@"com.apple.camera")) {
                [UIView performWithoutAnimation:^{
                    LockPodLaunchBundleIdentifierNow(@"com.apple.camera");
                }];
            }
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.26 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIWindow *win = gLockPodTransitionWindow;
            if (!win) return;
            [UIView animateWithDuration:0.22 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                win.alpha = 0.0;
            } completion:^(BOOL finished) {
                if (gLockPodTransitionWindow == win) {
                    gLockPodTransitionWindow.hidden = YES;
                    gLockPodTransitionWindow = nil;
                }
            }];
        });
    };

    Class csMgrCls = NSClassFromString(@"SBCoverSheetPresentationManager");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    SEL setPresSel = NSSelectorFromString(@"setCoverSheetPresented:animated:withCompletion:");
    BOOL dismissedViaCoverSheet = NO;
    if (csMgrCls && [csMgrCls respondsToSelector:sharedSel]) {
        id csMgr = ((id (*)(id, SEL))objc_msgSend)(csMgrCls, sharedSel);
        if (csMgr && [csMgr respondsToSelector:setPresSel]) {
            dismissedViaCoverSheet = YES;
            [UIView performWithoutAnimation:^{
                ((void (*)(id, SEL, BOOL, BOOL, void (^)(void)))objc_msgSend)(csMgr, setPresSel, NO, NO, openCameraOnce);
            }];
        }
    }
    if (!dismissedViaCoverSheet) {
        openCameraOnce();
    } else {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), openCameraOnce);
    }
}

static void LockPodUnlockAndOpenIPodApp(LockPodLockScreenView *overlay) {
    LockPodResetIdleTimer();
    LockPodSetSystemStatusBarHidden(NO);
    LockPodCleanupTransitionWindow();
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFSTR("com.local.ipod.willUnlockFromLockPod"),
        NULL,
        NULL,
        true
    );

    // 1. Capture transition window above CoverSheet: outer body stays anchored with an LCD cutout,
    // while ONLY the LCD snapshot slides straight upward like stock iPhone unlock curtain.
    UIView * __block lcdSnapshot = nil;
    CGRect __block capturedLcdFrame = CGRectZero;
    CGRect screenBounds = [UIScreen mainScreen].bounds;
    if (overlay && overlay.window) {
        UIWindow *win = [[UIWindow alloc] initWithFrame:screenBounds];
        win.windowLevel = 2050.0;
        win.userInteractionEnabled = NO;
        win.backgroundColor = [UIColor clearColor];

        UIView *fullSnap = [overlay snapshotViewAfterScreenUpdates:NO];
        UIView *lcd = overlay.screenView;
        UIView *chassisContainer = [[UIView alloc] initWithFrame:overlay.bounds];
        chassisContainer.bounds = overlay.bounds;
        chassisContainer.center = CGPointMake(win.bounds.size.width * 0.5, win.bounds.size.height * 0.5);
        chassisContainer.transform = overlay.transform;
        chassisContainer.backgroundColor = [UIColor clearColor];
        [win addSubview:chassisContainer];

        if (lcd && !CGRectIsEmpty(lcd.bounds)) {
            CGRect lcdFrame = lcd.frame;
            capturedLcdFrame = lcdFrame;

            if (fullSnap) {
                fullSnap.frame = chassisContainer.bounds;
                // Punch an EvenOdd rounded-rect hole at lcdFrame so the live app LCD shows underneath as the curtain lifts
                UIBezierPath *outerPath = [UIBezierPath bezierPathWithRect:chassisContainer.bounds];
                UIBezierPath *holePath = [UIBezierPath bezierPathWithRoundedRect:lcdFrame cornerRadius:8.0];
                [outerPath appendPath:holePath];
                outerPath.usesEvenOddFillRule = YES;

                CAShapeLayer *mask = [CAShapeLayer layer];
                mask.frame = chassisContainer.bounds;
                mask.fillRule = kCAFillRuleEvenOdd;
                mask.path = outerPath.CGPath;
                fullSnap.layer.mask = mask;
                [chassisContainer addSubview:fullSnap];
            }

            UIView *lcdClipContainer = [[UIView alloc] initWithFrame:lcdFrame];
            lcdClipContainer.layer.cornerRadius = 8.0;
            lcdClipContainer.clipsToBounds = YES;
            lcdClipContainer.backgroundColor = [UIColor clearColor];
            [chassisContainer addSubview:lcdClipContainer];

            UIView *snap = [lcd snapshotViewAfterScreenUpdates:NO];
            if (snap) {
                snap.frame = lcdClipContainer.bounds;
                [lcdClipContainer addSubview:snap];
                lcdSnapshot = snap;
            }
        } else if (fullSnap) {
            fullSnap.frame = chassisContainer.bounds;
            [chassisContainer addSubview:fullSnap];
        }
        win.hidden = NO;
        gLockPodTransitionWindow = win;
    }

    NSString *targetBID = LockPodDiscoverIPodBundleID(NULL);
    BOOL wasProcessRunning = LockPodIsIPodProcessRunning(targetBID);
    BOOL wasIPodFrontmost = LockPodIsIPodFrontmost(targetBID);
    if (!wasProcessRunning) {
        LockPodWriteUnlockLaunchMarker(targetBID);
    }

    __block BOOL didCompleteUnlock = NO;
    __block BOOL didStartCurtain = NO;
    void (^runLCDUnlockCurtain)(void) = ^{
        if (didStartCurtain) return;
        didStartCurtain = YES;
        gPendingAppReadyCurtainBlock = nil;
        UIWindow *win = gLockPodTransitionWindow;
        if (!win) return;
        CGFloat liftDistance = (capturedLcdFrame.size.height > 1.0) ? capturedLcdFrame.size.height : 280.0;
        if (lcdSnapshot) {
            [UIView animateWithDuration:0.30 delay:0.0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
                lcdSnapshot.transform = CGAffineTransformMakeTranslation(0.0, -liftDistance);
            } completion:^(BOOL finished) {
                [UIView animateWithDuration:0.09 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                    win.alpha = 0.0;
                } completion:^(BOOL done) {
                    if (gLockPodTransitionWindow == win) {
                        gLockPodTransitionWindow.hidden = YES;
                        gLockPodTransitionWindow = nil;
                    }
                }];
            }];
        } else {
            [UIView animateWithDuration:0.18 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                win.alpha = 0.0;
            } completion:^(BOOL done) {
                if (gLockPodTransitionWindow == win) {
                    gLockPodTransitionWindow.hidden = YES;
                    gLockPodTransitionWindow = nil;
                }
            }];
        }
    };

    void (^launchNow)(void) = ^{
        [UIView performWithoutAnimation:^{
            LockPodLaunchIPodAppNow();
        }];
    };

    void (^completeOnce)(void) = ^{
        if (didCompleteUnlock) return;
        didCompleteUnlock = YES;

        Class lsMgrCls = NSClassFromString(@"SBLockScreenManager");
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        SEL isUILockedSel = NSSelectorFromString(@"isUILocked");
        if (lsMgrCls && [lsMgrCls respondsToSelector:sharedSel]) {
            id lsMgr = ((id (*)(id, SEL))objc_msgSend)(lsMgrCls, sharedSel);
            BOOL locked = (lsMgr && [lsMgr respondsToSelector:isUILockedSel]) ? ((BOOL (*)(id, SEL))objc_msgSend)(lsMgr, isUILockedSel) : YES;
            if (locked) {
                SEL unlockSel = NSSelectorFromString(@"unlockUIFromSource:withOptions:");
                if ([lsMgr respondsToSelector:unlockSel]) {
                    [UIView performWithoutAnimation:^{
                        ((BOOL (*)(id, SEL, int, id))objc_msgSend)(lsMgr, unlockSel, 13, @{ @"SBUIUnlockOptionsBypassPasscodeKey": @YES });
                    }];
                }
            }
        }

        launchNow();
        // If CoverSheet settled one runloop tick later and deferred initial launch, retry once immediately via Workspace/FBS
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.04 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!LockPodIsIPodFrontmost(targetBID)) {
                launchNow();
            }
        });

        if (wasProcessRunning && wasIPodFrontmost) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), runLCDUnlockCurtain);
        } else if (wasProcessRunning) {
            // Coming from another app: wait until iPod app is actually frontmost + settle delay so the previous app never flickers through the LCD cutout.
            __block int pollCount = 0;
            void (^__block waitForFrontmost)(void) = nil;
            waitForFrontmost = ^{
                if (didStartCurtain) {
                    waitForFrontmost = nil;
                    return;
                }
                pollCount++;
                if (LockPodIsIPodFrontmost(targetBID) || pollCount >= 22) {
                    waitForFrontmost = nil;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.50 * NSEC_PER_SEC)), dispatch_get_main_queue(), runLCDUnlockCurtain);
                    return;
                }
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.04 * NSEC_PER_SEC)), dispatch_get_main_queue(), waitForFrontmost);
            };
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), waitForFrontmost);
        } else {
            gPendingAppReadyCurtainBlock = ^{
                // Give SpringBoard app-launch workspace zoom (~0.26s) time to settle behind gLockPodTransitionWindow before lifting the LCD curtain
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.26 * NSEC_PER_SEC)), dispatch_get_main_queue(), runLCDUnlockCurtain);
            };
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.80 * NSEC_PER_SEC)), dispatch_get_main_queue(), runLCDUnlockCurtain);
        }
    };

    // Start unlock + launch immediately in parallel with CoverSheet dismissal when cold-launching or switching from another app
    if (!wasProcessRunning || !wasIPodFrontmost) {
        Class lsMgrCls = NSClassFromString(@"SBLockScreenManager");
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        if (lsMgrCls && [lsMgrCls respondsToSelector:sharedSel]) {
            id lsMgr = ((id (*)(id, SEL))objc_msgSend)(lsMgrCls, sharedSel);
            SEL unlockSel = NSSelectorFromString(@"unlockUIFromSource:withOptions:");
            if (lsMgr && [lsMgr respondsToSelector:unlockSel]) {
                [UIView performWithoutAnimation:^{
                    ((BOOL (*)(id, SEL, int, id))objc_msgSend)(lsMgr, unlockSel, 13, @{ @"SBUIUnlockOptionsBypassPasscodeKey": @YES });
                }];
            }
        }
        launchNow();
    }

    // 2. Dismiss CoverSheet WITHOUT stock upward slide animation
    Class csMgrCls = NSClassFromString(@"SBCoverSheetPresentationManager");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    SEL setPresSel = NSSelectorFromString(@"setCoverSheetPresented:animated:withCompletion:");
    BOOL dismissedViaCoverSheet = NO;
    if (csMgrCls && [csMgrCls respondsToSelector:sharedSel]) {
        id csMgr = ((id (*)(id, SEL))objc_msgSend)(csMgrCls, sharedSel);
        if (csMgr && [csMgr respondsToSelector:setPresSel]) {
            dismissedViaCoverSheet = YES;
            [UIView performWithoutAnimation:^{
                ((void (*)(id, SEL, BOOL, BOOL, void (^)(void)))objc_msgSend)(csMgr, setPresSel, NO, NO, completeOnce);
            }];
        }
    }

    if (!dismissedViaCoverSheet) {
        completeOnce();
    } else {
        // Safety guard if CoverSheet completion doesn't invoke within 160ms
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), completeOnce);
    }
}

// MARK: - SBDashBoardViewController Hooks (iOS 12)

static const NSInteger kLockPodOverlayTag = 0x4C504F44;
static IMP orig_dashViewDidLoad = NULL;
static IMP orig_dashViewWillAppear = NULL;
static IMP orig_dashViewDidDisappear = NULL;
static IMP orig_dashViewDidLayoutSubviews = NULL;
static IMP orig_dashSetInScreenOffMode = NULL;
static IMP orig_dashSetInScreenOffModeAuto = NULL;
static IMP orig_dashPrefersStatusBarHidden = NULL;

static void LockPodLayoutOverlayInHostView(LockPodLockScreenView *overlay, UIView *hostView, UIViewController *dashVC) {
    if (!overlay || !hostView) return;
    CGFloat hw = hostView.bounds.size.width;
    CGFloat hh = hostView.bounds.size.height;
    if (hw <= 1.0 || hh <= 1.0) return;

    CGFloat pW = MIN(hw, hh);
    CGFloat pH = MAX(hw, hh);
    CGFloat counterAngle = 0.0;

    if (hw > hh) {
        UIInterfaceOrientation io = UIInterfaceOrientationUnknown;
        if (dashVC && [dashVC respondsToSelector:@selector(interfaceOrientation)]) {
            io = ((UIInterfaceOrientation (*)(id, SEL))objc_msgSend)(dashVC, @selector(interfaceOrientation));
        }
        if (io != UIInterfaceOrientationLandscapeLeft && io != UIInterfaceOrientationLandscapeRight) {
            io = [UIApplication sharedApplication].statusBarOrientation;
        }
        if (io == UIInterfaceOrientationLandscapeRight) {
            counterAngle = -M_PI_2;
        } else if (io == UIInterfaceOrientationLandscapeLeft) {
            counterAngle = M_PI_2;
        } else {
            UIDeviceOrientation devO = [UIDevice currentDevice].orientation;
            counterAngle = (devO == UIDeviceOrientationLandscapeRight) ? M_PI_2 : -M_PI_2;
        }
    } else if (dashVC && [dashVC respondsToSelector:@selector(interfaceOrientation)]) {
        UIInterfaceOrientation io = ((UIInterfaceOrientation (*)(id, SEL))objc_msgSend)(dashVC, @selector(interfaceOrientation));
        if (io == UIInterfaceOrientationPortraitUpsideDown) {
            counterAngle = M_PI;
        }
    }

    overlay.autoresizingMask = UIViewAutoresizingNone;
    overlay.bounds = CGRectMake(0.0, 0.0, pW, pH);
    overlay.center = CGPointMake(hw * 0.5, hh * 0.5);
    overlay.transform = (fabs(counterAngle) > 0.01) ? CGAffineTransformMakeRotation(counterAngle) : CGAffineTransformIdentity;
}

static LockPodLockScreenView *LockPodEnsureOverlayInDashBoard(UIViewController *dashVC) {
    if (!dashVC || !dashVC.isViewLoaded) return nil;
    SEL scrollSel = NSSelectorFromString(@"scrollView");
    if ([dashVC respondsToSelector:scrollSel]) {
        id sv = ((id (*)(id, SEL))objc_msgSend)(dashVC, scrollSel);
        if ([sv isKindOfClass:[UIScrollView class]]) {
            ((UIScrollView *)sv).scrollEnabled = NO;
        }
    }
    UIView *hostView = dashVC.view;
    LockPodLockScreenView *overlay = (LockPodLockScreenView *)[hostView viewWithTag:kLockPodOverlayTag];
    if (!overlay || ![overlay isKindOfClass:[LockPodLockScreenView class]]) {
        CGFloat hw = hostView.bounds.size.width;
        CGFloat hh = hostView.bounds.size.height;
        CGRect initFrame = CGRectMake(0.0, 0.0, MIN(hw, hh), MAX(hw, hh));
        overlay = [[LockPodLockScreenView alloc] initWithFrame:initFrame];
        overlay.tag = kLockPodOverlayTag;
        __weak LockPodLockScreenView *weakOverlay = overlay;
        overlay.onUnlockRequest = ^{
            LockPodUnlockAndOpenIPodApp(weakOverlay);
        };
        overlay.onOpenCameraRequest = ^{
            LockPodUnlockAndOpenCamera(weakOverlay);
        };
        [hostView addSubview:overlay];
    }
    LockPodLayoutOverlayInHostView(overlay, hostView, dashVC);
    [hostView bringSubviewToFront:overlay];
    return overlay;
}

static BOOL hook_dashPrefersStatusBarHidden(UIViewController *self, SEL _cmd) {
    return YES;
}

static void hook_dashViewDidLoad(UIViewController *self, SEL _cmd) {
    if (orig_dashViewDidLoad) {
        ((void (*)(id, SEL))orig_dashViewDidLoad)(self, _cmd);
    }
    if ([self respondsToSelector:@selector(setNeedsStatusBarAppearanceUpdate)]) {
        [self setNeedsStatusBarAppearanceUpdate];
    }
    LockPodLockScreenView *overlay = LockPodEnsureOverlayInDashBoard(self);
    [overlay activateOnLockScreen];
}

static void hook_dashViewWillAppear(UIViewController *self, SEL _cmd, BOOL animated) {
    if (orig_dashViewWillAppear) {
        ((void (*)(id, SEL, BOOL))orig_dashViewWillAppear)(self, _cmd, animated);
    }
    if ([self respondsToSelector:@selector(setNeedsStatusBarAppearanceUpdate)]) {
        [self setNeedsStatusBarAppearanceUpdate];
    }
    LockPodLockScreenView *overlay = LockPodEnsureOverlayInDashBoard(self);
    [overlay activateOnLockScreen];
}

static void hook_dashViewDidDisappear(UIViewController *self, SEL _cmd, BOOL animated) {
    if (orig_dashViewDidDisappear) {
        ((void (*)(id, SEL, BOOL))orig_dashViewDidDisappear)(self, _cmd, animated);
    }
    LockPodLockScreenView *overlay = (LockPodLockScreenView *)[self.view viewWithTag:kLockPodOverlayTag];
    if ([overlay isKindOfClass:[LockPodLockScreenView class]]) {
        [overlay deactivateFromLockScreen];
    } else {
        LockPodSetSystemStatusBarHidden(NO);
    }
}

static void hook_dashViewDidLayoutSubviews(UIViewController *self, SEL _cmd) {
    if (orig_dashViewDidLayoutSubviews) {
        ((void (*)(id, SEL))orig_dashViewDidLayoutSubviews)(self, _cmd);
    }
    UIView *rawOverlay = [self.view viewWithTag:kLockPodOverlayTag];
    if ([rawOverlay isKindOfClass:[LockPodLockScreenView class]]) {
        LockPodLockScreenView *overlay = (LockPodLockScreenView *)rawOverlay;
        LockPodLayoutOverlayInHostView(overlay, self.view, self);
        [overlay updateClockOrientationAnimated:YES];
        if (self.view.subviews.lastObject != overlay) {
            [self.view bringSubviewToFront:overlay];
        }
    }
}

static void hook_dashSetInScreenOffMode(UIViewController *self, SEL _cmd, BOOL offMode) {
    if (orig_dashSetInScreenOffMode) {
        ((void (*)(id, SEL, BOOL))orig_dashSetInScreenOffMode)(self, _cmd, offMode);
    }
    LockPodLockScreenView *overlay = (LockPodLockScreenView *)[self.view viewWithTag:kLockPodOverlayTag];
    if (![overlay isKindOfClass:[LockPodLockScreenView class]]) return;
    if (offMode) {
        [overlay deactivateFromLockScreen];
    } else {
        [overlay activateOnLockScreen];
    }
}

static void hook_dashSetInScreenOffModeAuto(UIViewController *self, SEL _cmd, BOOL offMode, BOOL autoUnlock) {
    if (orig_dashSetInScreenOffModeAuto) {
        ((void (*)(id, SEL, BOOL, BOOL))orig_dashSetInScreenOffModeAuto)(self, _cmd, offMode, autoUnlock);
    }
    LockPodLockScreenView *overlay = (LockPodLockScreenView *)[self.view viewWithTag:kLockPodOverlayTag];
    if (![overlay isKindOfClass:[LockPodLockScreenView class]]) return;
    if (offMode) {
        [overlay deactivateFromLockScreen];
    } else {
        [overlay activateOnLockScreen];
    }
}

static IMP orig_backlightAnimateToFactor = NULL;

static void hook_backlightAnimateToFactor(id self, SEL _cmd, float factor, double duration, long long source, BOOL silently, id completion) {
    if (orig_backlightAnimateToFactor) {
        ((void (*)(id, SEL, float, double, long long, BOOL, id))orig_backlightAnimateToFactor)(self, _cmd, factor, duration, source, silently, completion);
    }
    if (factor > 0.1f) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:@"LockPodScreenDidWakeNotification" object:nil];
        });
    }
}

static void LockPodDarwinThemeChangedCallback(CFNotificationCenterRef center, void *observer, CFNotificationName name, const void *object, CFDictionaryRef userInfo) {
    NSString *notifName = (__bridge NSString *)name;
    if ([notifName isEqualToString:@"com.local.ipod.appReadyOnScreen"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gPendingAppReadyCurtainBlock) {
                void (^cb)(void) = gPendingAppReadyCurtainBlock;
                gPendingAppReadyCurtainBlock = nil;
                cb();
            }
        });
        return;
    }
    if ([notifName isEqualToString:@"com.local.ipod.videoLandscape.1"] ||
        [notifName isEqualToString:@"com.local.ipod.videoLandscape.0"]) {
        gHasLandscapeVideoContext = [notifName isEqualToString:@"com.local.ipod.videoLandscape.1"];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:@"LockPodLandscapeVideoContextDidChangeNotification" object:nil];
        });
        return;
    }
    if ([notifName isEqualToString:@"com.local.ipod.lockScreenRequest"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            LockPodLockFromAppRequest();
        });
        return;
    }
    if ([notifName isEqualToString:@"com.local.ipod.lockScreenPlayPauseReleased"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (gAppLockHoldDecision == 0) {
                gAppLockHoldDecision = 1;
            }
            if (gAppLockCurtainFinished && !gAppLockDidCommit) {
                LockPodExecuteAppLockCommit(gAppLockHoldDecision == 2, gAppLockSessionToken);
            }
        });
        return;
    }
    if ([notifName isEqualToString:@"com.local.ipod.lockScreenTurnOff"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            gAppLockHoldDecision = 2;
            if (gAppLockCurtainFinished && !gAppLockDidCommit) {
                LockPodExecuteAppLockCommit(YES, gAppLockSessionToken);
            }
        });
        return;
    }
    if ([notifName hasPrefix:@"com.local.ipod.sync."]) {
        NSArray<NSString *> *parts = [notifName componentsSeparatedByString:@"."];
        if (parts.count >= 6) {
            NSString *themeKey = parts[4];
            NSString *glowFlag = parts[5];
            LockPodTheme parsedTheme = LockPodThemeObsidian;
            if ([themeKey isEqualToString:@"sandstone"]) parsedTheme = LockPodThemeSandstone;
            else if ([themeKey isEqualToString:@"glacier"]) parsedTheme = LockPodThemeGlacier;
            gDarwinSyncedTheme = parsedTheme;
            gDarwinSyncedGlowEnabled = [glowFlag isEqualToString:@"1"];
            gHasDarwinSyncedState = YES;
        }
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([notifName isEqualToString:@"com.local.ipod.themeDidChange"]) {
            LockPodRefreshCustomPreferencesFromDisk();
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:@"LockPodAppThemeDidChangeNotification" object:nil];
    });
}

__attribute__((constructor))
static void LockPodInit(void) {
    @autoreleasepool {
        CFNotificationCenterRef darwinCenter = CFNotificationCenterGetDarwinNotifyCenter();
        NSArray<NSString *> *syncNames = @[
            @"com.local.ipod.themeDidChange",
            @"com.local.ipod.lockScreenRequest",
            @"com.local.ipod.lockScreenPlayPauseReleased",
            @"com.local.ipod.lockScreenTurnOff",
            @"com.local.ipod.appReadyOnScreen",
            @"com.local.ipod.videoLandscape.0",
            @"com.local.ipod.videoLandscape.1",
            @"com.local.ipod.sync.obsidian.0",
            @"com.local.ipod.sync.obsidian.1",
            @"com.local.ipod.sync.sandstone.0",
            @"com.local.ipod.sync.sandstone.1",
            @"com.local.ipod.sync.glacier.0",
            @"com.local.ipod.sync.glacier.1"
        ];
        for (NSString *n in syncNames) {
            CFNotificationCenterAddObserver(
                darwinCenter,
                NULL,
                LockPodDarwinThemeChangedCallback,
                (__bridge CFStringRef)n,
                NULL,
                CFNotificationSuspensionBehaviorDeliverImmediately
            );
        }
        Class dashCls = NSClassFromString(@"SBDashBoardViewController");
        if (!dashCls) return;
        LockPodHookMessage(dashCls, @selector(prefersStatusBarHidden), (IMP)hook_dashPrefersStatusBarHidden, &orig_dashPrefersStatusBarHidden);
        LockPodHookMessage(dashCls, @selector(viewDidLoad), (IMP)hook_dashViewDidLoad, &orig_dashViewDidLoad);
        LockPodHookMessage(dashCls, @selector(viewWillAppear:), (IMP)hook_dashViewWillAppear, &orig_dashViewWillAppear);
        LockPodHookMessage(dashCls, @selector(viewDidDisappear:), (IMP)hook_dashViewDidDisappear, &orig_dashViewDidDisappear);
        LockPodHookMessage(dashCls, @selector(viewDidLayoutSubviews), (IMP)hook_dashViewDidLayoutSubviews, &orig_dashViewDidLayoutSubviews);
        SEL offModeSel = NSSelectorFromString(@"setInScreenOffMode:");
        if (class_respondsToSelector(dashCls, offModeSel)) {
            LockPodHookMessage(dashCls, offModeSel, (IMP)hook_dashSetInScreenOffMode, &orig_dashSetInScreenOffMode);
        }
        SEL offModeAutoSel = NSSelectorFromString(@"setInScreenOffMode:forAutoUnlockNotification:");
        if (class_respondsToSelector(dashCls, offModeAutoSel)) {
            LockPodHookMessage(dashCls, offModeAutoSel, (IMP)hook_dashSetInScreenOffModeAuto, &orig_dashSetInScreenOffModeAuto);
        }
        Class blCls = NSClassFromString(@"SBBacklightController");
        SEL blAnimSel = NSSelectorFromString(@"_animateBacklightToFactor:duration:source:silently:completion:");
        if (blCls && class_respondsToSelector(blCls, blAnimSel)) {
            LockPodHookMessage(blCls, blAnimSel, (IMP)hook_backlightAnimateToFactor, &orig_backlightAnimateToFactor);
        }
    }
}
