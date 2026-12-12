#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <AudioToolbox/AudioToolbox.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <QuartzCore/QuartzCore.h>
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

// MARK: - Theme Configuration (Synced with com.local.ipod)

typedef NS_ENUM(NSInteger, LockPodTheme) {
    LockPodThemeObsidian = 0,
    LockPodThemeSandstone,
    LockPodThemeGlacier
};

static BOOL gHasDarwinSyncedState = NO;
static LockPodTheme gDarwinSyncedTheme = LockPodThemeObsidian;
static BOOL gDarwinSyncedGlowEnabled = YES;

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

static LockPodTheme LockPodCurrentTheme(BOOL *outAmbientGlowEnabled) {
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

static double LockPodReadSleepTimerEndTimestamp(void) {
    NSDictionary *prefs = LockPodReadAppPreferences();
    id val = prefs[@"ipod_sleep_timer_end_ts"];
    return val ? [val doubleValue] : 0.0;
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
    switch (t) {
        case LockPodThemeSandstone: return [UIColor colorWithRed:0.62 green:0.42 blue:0.22 alpha:1.0];
        case LockPodThemeGlacier:   return [UIColor colorWithRed:0.24 green:0.56 blue:0.94 alpha:1.0];
        case LockPodThemeObsidian:
        default:                    return [UIColor colorWithRed:0.25 green:0.52 blue:0.92 alpha:1.0];
    }
}

static UIColor *LockPodHighlightBottom(LockPodTheme t) {
    switch (t) {
        case LockPodThemeSandstone: return [UIColor colorWithRed:0.44 green:0.28 blue:0.13 alpha:1.0];
        case LockPodThemeGlacier:   return [UIColor colorWithRed:0.11 green:0.38 blue:0.80 alpha:1.0];
        case LockPodThemeObsidian:
        default:                    return [UIColor colorWithRed:0.14 green:0.36 blue:0.74 alpha:1.0];
    }
}

static NSString *LockPodFormatDuration(double seconds) {
    if (!isfinite(seconds) || seconds < 0) seconds = 0;
    NSInteger total = (NSInteger)floor(seconds);
    NSInteger hrs = total / 3600;
    NSInteger mins = (total % 3600) / 60;
    NSInteger secs = total % 60;
    if (hrs > 0) {
        return [NSString stringWithFormat:@"%ld:%02ld:%02ld", (long)hrs, (long)mins, (long)secs];
    }
    return [NSString stringWithFormat:@"%ld:%02ld", (long)mins, (long)secs];
}

// MARK: - Status Bar Views (WiFi, Play/Pause, Circular Battery)

typedef NS_ENUM(NSInteger, LockPodWiFiState) {
    LockPodWiFiStateOff = 0,
    LockPodWiFiStateConnected,
    LockPodWiFiStateNoInternet
};

@interface LockPodWiFiView : UIView
@property (nonatomic, assign) LockPodWiFiState wifiState;
@property (nonatomic, strong) UIColor *iconColor;
@end

@implementation LockPodWiFiView {
    CAShapeLayer *_fanLayer;
    CAShapeLayer *_fanMaskLayer;
    CAShapeLayer *_exclLayer;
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
}

- (void)updateAppearance {
    switch (_wifiState) {
        case LockPodWiFiStateOff:
            self.hidden = YES;
            _fanLayer.mask = nil;
            _exclLayer.hidden = YES;
            break;
        case LockPodWiFiStateConnected:
            self.hidden = NO;
            _fanLayer.mask = nil;
            _exclLayer.hidden = YES;
            break;
        case LockPodWiFiStateNoInternet:
            self.hidden = NO;
            _fanLayer.mask = _fanMaskLayer;
            _exclLayer.hidden = NO;
            break;
    }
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
    self.hidden = !_hasActiveMedia;
    _playLayer.hidden = !_isPlayingState;
    _pauseLayer.hidden = _isPlayingState;
}
@end

@interface LockPodLockIconView : UIView
@property (nonatomic, strong) UIColor *iconColor;
@end

@implementation LockPodLockIconView {
    CAShapeLayer *_shackleLayer;
    CAShapeLayer *_bodyLayer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = [UIColor clearColor];
        _iconColor = [UIColor whiteColor];

        _shackleLayer = [CAShapeLayer layer];
        _shackleLayer.fillColor = [UIColor clearColor].CGColor;
        _shackleLayer.strokeColor = _iconColor.CGColor;
        _shackleLayer.lineWidth = 1.35;
        _shackleLayer.lineCap = kCALineCapRound;
        [self.layer addSublayer:_shackleLayer];

        _bodyLayer = [CAShapeLayer layer];
        _bodyLayer.fillColor = _iconColor.CGColor;
        [self.layer addSublayer:_bodyLayer];
    }
    return self;
}

- (void)setIconColor:(UIColor *)iconColor {
    _iconColor = iconColor ?: [UIColor whiteColor];
    _shackleLayer.strokeColor = _iconColor.CGColor;
    _bodyLayer.fillColor = _iconColor.CGColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w <= 4.0 || h <= 4.0) return;

    CGFloat bodyY = h * 0.44;
    CGFloat bodyW = w - 1.6;
    CGFloat bodyH = h - bodyY - 0.6;
    CGRect bodyRect = CGRectMake((w - bodyW) * 0.5, bodyY, bodyW, bodyH);
    _bodyLayer.frame = self.bounds;
    _bodyLayer.path = [UIBezierPath bezierPathWithRoundedRect:bodyRect cornerRadius:1.4].CGPath;

    CGFloat archR = (bodyW * 0.5) - 1.4;
    if (archR < 1.5) archR = 1.5;
    CGFloat cx = w * 0.5;
    CGFloat cy = 1.0 + archR;
    UIBezierPath *shackle = [UIBezierPath bezierPath];
    [shackle moveToPoint:CGPointMake(cx - archR, bodyY + 0.4)];
    [shackle addLineToPoint:CGPointMake(cx - archR, cy)];
    [shackle addArcWithCenter:CGPointMake(cx, cy) radius:archR startAngle:M_PI endAngle:0.0 clockwise:YES];
    [shackle addLineToPoint:CGPointMake(cx + archR, bodyY + 0.4)];
    _shackleLayer.frame = self.bounds;
    _shackleLayer.path = shackle.CGPath;
}
@end

@interface LockPodCircularBatteryView : UIView
- (void)applyColorsTrack:(UIColor *)trackColor ring:(UIColor *)ringColor text:(UIColor *)textColor;
- (void)setBatteryLevel:(double)fraction animated:(BOOL)animated;
@end

@implementation LockPodCircularBatteryView {
    CAShapeLayer *_trackLayer;
    CAShapeLayer *_ringLayer;
    UILabel *_percentLabel;
    CGFloat _currentPercent;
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

        [NSLayoutConstraint activateConstraints:@[
            [_percentLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:3.0],
            [_percentLabel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-3.0],
            [_percentLabel.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:3.0],
            [_percentLabel.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-3.0]
        ]];
    }
    return self;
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
}

- (void)setBatteryLevel:(double)fraction animated:(BOOL)animated {
    CGFloat clamped = (CGFloat)MIN(MAX(fraction, 0.0), 1.0);
    NSInteger pctInt = (NSInteger)llround((double)clamped * 100.0);
    _percentLabel.text = [NSString stringWithFormat:@"%ld", (long)pctInt];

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
- (void)lockPodWheelDidPressCenter;
- (void)lockPodWheelDidPressPlayPause;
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
- (void)updateSleepTimerRemainingSeconds:(NSInteger)remainingSeconds active:(BOOL)active;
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
    if ([self.wheelView isPointInCenterButton:pt]) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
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
    CALayer *_timerRingContainerLayer;
    CAShapeLayer *_timerTicksLayer;
    CAShapeLayer *_timerTrackLayer;
    CAShapeLayer *_timerArcLayer;
    UIView *_centerButton;
    UIView *_timerCenterContainer;
    UIImageView *_timerIconView;
    UILabel *_timerTimeLabel;
    UILabel *_menuLabel;
    UIImageView *_nextIconView;
    UIImageView *_prevIconView;
    UIImageView *_playPauseIconView;

    LockPodTheme _currentTheme;
    BOOL _isSleepTimerActive;
    NSInteger _sleepRemainingSeconds;
    BOOL _isTimerOverlayVisible;

    BOOL _hasLastAngle;
    CGFloat _lastAngle;
    CGFloat _accumulatedClickAngle;
    BOOL _didScrollDuringTouch;
    CGFloat _unlockProgress;
    BOOL _didTriggerUnlockThisGesture;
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

    _timerRingContainerLayer = [CALayer layer];
    _timerRingContainerLayer.hidden = YES;
    _timerRingContainerLayer.opacity = 0.0;
    [self.layer addSublayer:_timerRingContainerLayer];

    _timerTicksLayer = [CAShapeLayer layer];
    _timerTicksLayer.fillColor = [UIColor clearColor].CGColor;
    _timerTicksLayer.lineCap = kCALineCapRound;
    [_timerRingContainerLayer addSublayer:_timerTicksLayer];

    _timerTrackLayer = [CAShapeLayer layer];
    _timerTrackLayer.fillColor = [UIColor clearColor].CGColor;
    _timerTrackLayer.lineWidth = 4.5;
    [_timerRingContainerLayer addSublayer:_timerTrackLayer];

    _timerArcLayer = [CAShapeLayer layer];
    _timerArcLayer.fillColor = [UIColor clearColor].CGColor;
    _timerArcLayer.lineWidth = 4.5;
    _timerArcLayer.lineCap = kCALineCapRound;
    _timerArcLayer.strokeStart = 0.0;
    _timerArcLayer.strokeEnd = 0.0;
    [_timerRingContainerLayer addSublayer:_timerArcLayer];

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
    _centerButton.userInteractionEnabled = YES;
    [self addSubview:_centerButton];

    _timerCenterContainer = [[UIView alloc] init];
    _timerCenterContainer.userInteractionEnabled = NO;
    _timerCenterContainer.hidden = YES;
    _timerCenterContainer.alpha = 0.0;
    _timerCenterContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [_centerButton addSubview:_timerCenterContainer];

    _timerIconView = [[UIImageView alloc] initWithImage:[self makeCircularTimerIcon:CGSizeMake(34, 34)]];
    _timerIconView.contentMode = UIViewContentModeScaleAspectFit;
    _timerIconView.userInteractionEnabled = NO;
    _timerIconView.translatesAutoresizingMaskIntoConstraints = NO;
    [_timerCenterContainer addSubview:_timerIconView];

    _timerTimeLabel = [[UILabel alloc] init];
    _timerTimeLabel.font = [UIFont monospacedDigitSystemFontOfSize:19.0 weight:UIFontWeightBold];
    _timerTimeLabel.textAlignment = NSTextAlignmentCenter;
    _timerTimeLabel.adjustsFontSizeToFitWidth = YES;
    _timerTimeLabel.minimumScaleFactor = 0.65;
    _timerTimeLabel.userInteractionEnabled = NO;
    _timerTimeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_timerCenterContainer addSubview:_timerTimeLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_timerCenterContainer.topAnchor constraintEqualToAnchor:_centerButton.topAnchor],
        [_timerCenterContainer.bottomAnchor constraintEqualToAnchor:_centerButton.bottomAnchor],
        [_timerCenterContainer.leadingAnchor constraintEqualToAnchor:_centerButton.leadingAnchor],
        [_timerCenterContainer.trailingAnchor constraintEqualToAnchor:_centerButton.trailingAnchor],

        [_timerIconView.centerXAnchor constraintEqualToAnchor:_timerCenterContainer.centerXAnchor],
        [_timerIconView.centerYAnchor constraintEqualToAnchor:_timerCenterContainer.centerYAnchor constant:-15.0],
        [_timerIconView.widthAnchor constraintEqualToConstant:16.0],
        [_timerIconView.heightAnchor constraintEqualToConstant:16.0],

        [_timerTimeLabel.centerXAnchor constraintEqualToAnchor:_timerCenterContainer.centerXAnchor],
        [_timerTimeLabel.centerYAnchor constraintEqualToAnchor:_timerCenterContainer.centerYAnchor constant:9.0],
        [_timerTimeLabel.leadingAnchor constraintEqualToAnchor:_timerCenterContainer.leadingAnchor constant:8.0],
        [_timerTimeLabel.trailingAnchor constraintEqualToAnchor:_timerCenterContainer.trailingAnchor constant:-8.0]
    ]];

    UILongPressGestureRecognizer *centerPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleCenterButtonPress:)];
    centerPress.minimumPressDuration = 0.0;
    [_centerButton addGestureRecognizer:centerPress];

    LockPodWheelGestureRecognizer *wheelGR = [[LockPodWheelGestureRecognizer alloc] init];
    wheelGR.wheelView = self;
    [self addGestureRecognizer:wheelGR];
}

- (void)handleCenterButtonPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state == UIGestureRecognizerStateBegan) {
        [UIView animateWithDuration:0.08 delay:0.0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            self->_centerButton.transform = CGAffineTransformMakeScale(0.94, 0.94);
        } completion:nil];
    } else if (gr.state == UIGestureRecognizerStateEnded) {
        [UIView animateWithDuration:0.12 delay:0.0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            self->_centerButton.transform = CGAffineTransformIdentity;
        } completion:nil];
        CGPoint p = [gr locationInView:_centerButton];
        if (CGRectContainsPoint(CGRectInset(_centerButton.bounds, -6.0, -6.0), p)) {
            UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
            [haptic impactOccurred];
            AudioServicesPlaySystemSound(1104);
            [self.delegate lockPodWheelDidPressCenter];
        }
    } else if (gr.state == UIGestureRecognizerStateCancelled || gr.state == UIGestureRecognizerStateFailed) {
        [UIView animateWithDuration:0.12 delay:0.0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            self->_centerButton.transform = CGAffineTransformIdentity;
        } completion:nil];
    }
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
    CGContextFillRect(ctx, CGRectMake(20, 1, 2.5, h - 2));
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
    CGContextFillRect(ctx, CGRectMake(1.5, 1, 2.5, h - 2));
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

- (UIImage *)makeCircularTimerIcon:(CGSize)size {
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) { UIGraphicsEndImageContext(); return nil; }
    CGContextSetStrokeColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    CGFloat w = size.width, h = size.height;
    CGPoint center = CGPointMake(w / 2.0, h / 2.0 + 1.8);
    CGFloat r = MIN(w, h) * 0.34;

    CGContextSetLineWidth(ctx, 2.0);
    CGContextMoveToPoint(ctx, center.x - 3.6, center.y - r - 4.4);
    CGContextAddLineToPoint(ctx, center.x + 3.6, center.y - r - 4.4);
    CGContextMoveToPoint(ctx, center.x, center.y - r - 4.4);
    CGContextAddLineToPoint(ctx, center.x, center.y - r - 0.8);
    CGContextStrokePath(ctx);

    CGContextSetLineWidth(ctx, 2.2);
    CGContextAddArc(ctx, center.x, center.y, r, 0, M_PI * 2.0, 0);
    CGContextStrokePath(ctx);

    CGContextSetLineWidth(ctx, 2.0);
    CGContextMoveToPoint(ctx, center.x, center.y);
    CGContextAddLineToPoint(ctx, center.x, center.y - r * 0.56);
    CGContextMoveToPoint(ctx, center.x, center.y);
    CGContextAddLineToPoint(ctx, center.x + r * 0.42, center.y + r * 0.16);
    CGContextStrokePath(ctx);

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

    CGPoint center = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGFloat wheelOuterRadius = side / 2.0;
    CGFloat timerRingRadius = wheelOuterRadius + 6.5;
    CGFloat ticksInnerBase = timerRingRadius + 4.5;

    UIBezierPath *ticksPath = [UIBezierPath bezierPath];
    for (int i = 0; i < 60; i++) {
        CGFloat angle = ((CGFloat)i / 60.0) * 2.0 * M_PI - M_PI_2;
        BOOL isMajor = (i % 5 == 0);
        CGFloat outerTickR = ticksInnerBase + (isMajor ? 4.2 : 2.2);
        [ticksPath moveToPoint:CGPointMake(center.x + cos(angle) * ticksInnerBase, center.y + sin(angle) * ticksInnerBase)];
        [ticksPath addLineToPoint:CGPointMake(center.x + cos(angle) * outerTickR, center.y + sin(angle) * outerTickR)];
    }
    _timerRingContainerLayer.frame = self.bounds;
    _timerTicksLayer.frame = self.bounds;
    _timerTicksLayer.lineWidth = 1.15;
    _timerTicksLayer.path = ticksPath.CGPath;

    CGPathRef ringArcPath = [UIBezierPath bezierPathWithArcCenter:center radius:timerRingRadius startAngle:-M_PI_2 endAngle:1.5 * M_PI clockwise:YES].CGPath;
    _timerTrackLayer.frame = self.bounds;
    _timerTrackLayer.path = ringArcPath;
    _timerArcLayer.frame = self.bounds;
    _timerArcLayer.path = ringArcPath;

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
    _currentTheme = theme;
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
    [self renderSleepTimerAnimated:NO];
}

- (void)updateSleepTimerRemainingSeconds:(NSInteger)remainingSeconds active:(BOOL)active {
    NSInteger clamped = MAX(0, remainingSeconds);
    BOOL effectiveActive = active && (clamped > 0);
    if (_isSleepTimerActive == effectiveActive && _sleepRemainingSeconds == clamped && _isTimerOverlayVisible == effectiveActive) {
        return;
    }
    _isSleepTimerActive = effectiveActive;
    _sleepRemainingSeconds = clamped;
    [self renderSleepTimerAnimated:YES];
}

- (void)renderSleepTimerAnimated:(BOOL)animated {
    UIColor *accent = LockPodHighlightTop(_currentTheme);
    UIColor *centerTint = LockPodSecondaryText(_currentTheme);
    _timerTicksLayer.strokeColor = [centerTint colorWithAlphaComponent:0.32].CGColor;
    _timerTrackLayer.strokeColor = (_currentTheme == LockPodThemeObsidian
        ? [UIColor colorWithWhite:1.0 alpha:0.14]
        : [UIColor colorWithWhite:0.0 alpha:0.11]).CGColor;
    _timerArcLayer.strokeColor = accent.CGColor;

    if (_currentTheme == LockPodThemeObsidian) {
        _timerArcLayer.shadowColor = accent.CGColor;
        _timerArcLayer.shadowRadius = 6.0;
        _timerArcLayer.shadowOpacity = _isSleepTimerActive ? 0.65 : 0.0;
        _timerArcLayer.shadowOffset = CGSizeZero;
    } else {
        _timerArcLayer.shadowOpacity = 0.0;
    }

    CGFloat ratio = _isSleepTimerActive ? MIN(MAX((CGFloat)_sleepRemainingSeconds / 3600.0, 0.0), 1.0) : 0.0;
    if (_isSleepTimerActive) {
        _timerTimeLabel.text = [NSString stringWithFormat:@"%ld:%02ld", (long)(_sleepRemainingSeconds / 60), (long)(_sleepRemainingSeconds % 60)];
        _timerTimeLabel.textColor = accent;
        _timerIconView.tintColor = accent;
    }

    [CATransaction begin];
    [CATransaction setAnimationDuration:animated ? 0.28 : 0.0];
    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
    _timerArcLayer.strokeEnd = ratio;
    [CATransaction commit];

    if (_isSleepTimerActive != _isTimerOverlayVisible) {
        _isTimerOverlayVisible = _isSleepTimerActive;
        if (_isSleepTimerActive) {
            _timerCenterContainer.hidden = NO;
            _timerRingContainerLayer.hidden = NO;
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            _timerRingContainerLayer.opacity = 1.0;
            [CATransaction commit];
            if (animated) {
                _timerCenterContainer.alpha = 0.0;
                _timerCenterContainer.transform = CGAffineTransformMakeScale(0.82, 0.82);
                [UIView animateWithDuration:0.30 delay:0.0 usingSpringWithDamping:0.84 initialSpringVelocity:0.18 options:UIViewAnimationOptionCurveEaseOut animations:^{
                    self->_timerCenterContainer.alpha = 1.0;
                    self->_timerCenterContainer.transform = CGAffineTransformIdentity;
                } completion:nil];
            } else {
                _timerCenterContainer.alpha = 1.0;
                _timerCenterContainer.transform = CGAffineTransformIdentity;
            }
        } else {
            if (animated) {
                [UIView animateWithDuration:0.20 delay:0.0 options:UIViewAnimationOptionCurveEaseIn animations:^{
                    self->_timerCenterContainer.alpha = 0.0;
                    self->_timerCenterContainer.transform = CGAffineTransformMakeScale(0.86, 0.86);
                } completion:^(BOOL finished) {
                    if (!self->_isTimerOverlayVisible) {
                        self->_timerCenterContainer.hidden = YES;
                        self->_timerCenterContainer.transform = CGAffineTransformIdentity;
                    }
                }];
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                _timerRingContainerLayer.opacity = 0.0;
                _timerRingContainerLayer.hidden = YES;
                [CATransaction commit];
            } else {
                _timerCenterContainer.alpha = 0.0;
                _timerCenterContainer.hidden = YES;
                _timerCenterContainer.transform = CGAffineTransformIdentity;
                [CATransaction begin];
                [CATransaction setDisableActions:YES];
                _timerRingContainerLayer.opacity = 0.0;
                _timerRingContainerLayer.hidden = YES;
                [CATransaction commit];
            }
        }
    }
}

- (void)resetUnlockProgress {
    _unlockProgress = 0.0;
    _hasLastAngle = NO;
    _accumulatedClickAngle = 0;
    _didScrollDuringTouch = NO;
    _didTriggerUnlockThisGesture = NO;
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
    _hasLastAngle = YES;
    _lastAngle = [self angleForPoint:pt];
    _accumulatedClickAngle = 0;
    _didScrollDuringTouch = NO;
    _didTriggerUnlockThisGesture = NO;
}

- (void)handleWheelTouchMovedAt:(CGPoint)pt {
    if (!_hasLastAngle || _didTriggerUnlockThisGesture) return;
    LockPodResetIdleTimer();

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
        _accumulatedClickAngle -= (CGFloat)steps * clickThreshold;
        AudioServicesPlaySystemSound(1104);
    }

    // Smooth ~0.62 clockwise turn (approx 223 deg) fills 0 -> 100%
    CGFloat fullTurnRadians = 2.0 * M_PI * 0.62;
    CGFloat nextProgress = MIN(MAX(_unlockProgress + (delta / fullTurnRadians), 0.0), 1.0);
    if (fabs(nextProgress - _unlockProgress) > 0.001) {
        if (nextProgress > 0.025) {
            _didScrollDuringTouch = YES;
        }
        _unlockProgress = nextProgress;
        [self.delegate lockPodWheelDidUpdateUnlockProgress:nextProgress animated:NO];
    }

    if (_unlockProgress >= 0.995 && !_didTriggerUnlockThisGesture) {
        _didTriggerUnlockThisGesture = YES;
        _unlockProgress = 1.0;
        [self.delegate lockPodWheelDidUpdateUnlockProgress:1.0 animated:NO];
        UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [haptic impactOccurred];
        AudioServicesPlaySystemSound(1104);
        [self.delegate lockPodWheelDidCompleteUnlock];
    }
}

- (void)handleWheelTouchEndedAt:(CGPoint)pt wasCancelled:(BOOL)cancelled {
    BOOL didScroll = _didScrollDuringTouch;
    BOOL unlocked = _didTriggerUnlockThisGesture;
    _hasLastAngle = NO;
    _accumulatedClickAngle = 0;
    _didScrollDuringTouch = NO;

    if (!unlocked) {
        if (_unlockProgress > 0.0) {
            _unlockProgress = 0.0;
            [self.delegate lockPodWheelDidUpdateUnlockProgress:0.0 animated:YES];
        }
    }

    if (cancelled || didScroll || unlocked) return;

    CGPoint c = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    CGFloat dx = pt.x - c.x;
    CGFloat dy = pt.y - c.y;
    CGFloat r = hypot(dx, dy);
    CGFloat maxR = MIN(self.bounds.size.width, self.bounds.size.height) / 2.0;
    if (r > maxR || [self isPointInCenterButton:pt]) return;

    AudioServicesPlaySystemSound(1104);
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

static void LockPodCleanupTransitionWindow(void);

@interface LockPodLockScreenView : UIView <LockPodWheelDelegate>
@property (nonatomic, copy) void (^onUnlockRequest)(void);
@property (nonatomic, readonly) UIView *screenView;
- (void)activateOnLockScreen;
- (void)deactivateFromLockScreen;
- (void)refreshNowPlayingMedia;
@end

@implementation LockPodLockScreenView {
    CAGradientLayer *_bodyGradient;
    UIImageView *_ambientGlowImageView;
    UIView *_mirrorContainerView;
    UIImageView *_mirrorReflectionImageView;
    UIImageView *_mirrorMaskView;
    CGSize _lastGlowSize;
    CGSize _lastMirrorSize;

    UIView *_screenView;
    UIView *_headerBar;
    CAGradientLayer *_headerSubtleTint;
    UILabel *_headerLeftLabel;
    UILabel *_headerClockLabel;
    UILabel *_headerClockAccentLabel;
    CAShapeLayer *_headerClockMaskLayer;
    LockPodPlayStateView *_playStateView;
    LockPodLockIconView *_lockIconView;
    LockPodWiFiView *_wifiView;
    UIStackView *_rightIconsStack;
    LockPodCircularBatteryView *_batteryView;
    UIView *_lcdStageView;

    // Idle Center Clock (when no music playing)
    UIView *_idleClockContainer;
    UILabel *_bigClockLabel;
    UILabel *_bigClockAccentLabel;
    CAShapeLayer *_bigClockMaskLayer;
    UILabel *_bigDateLabel;

    // Now Playing View (exact match to IPodScreenView Now Playing)
    UIView *_nowPlayingContainer;
    UIImageView *_artworkImageView;
    UIView *_artworkReflectionClipView;
    UIImageView *_artworkReflectionImageView;
    CAGradientLayer *_artworkReflectionMask;
    UILabel *_trackTitleLabel;
    UILabel *_trackArtistLabel;
    UILabel *_trackIndexLabel;
    UILabel *_elapsedLabel;
    UILabel *_remainingLabel;
    UIView *_progressTrack;
    UIView *_progressFill;
    UIView *_progressKnob;
    NSLayoutConstraint *_progressFillWidthConstraint;
    NSLayoutConstraint *_artworkWidthConstraint;
    NSLayoutConstraint *_artworkHeightConstraint;
    NSLayoutConstraint *_reflectionWidthConstraint;
    NSLayoutConstraint *_reflectionImageWidthConstraint;
    NSLayoutConstraint *_reflectionImageHeightConstraint;

    LockPodWheelView *_clickWheel;
    NSLayoutConstraint *_screenTopConstraint;
    NSLayoutConstraint *_wheelBottomConstraint;

    LockPodTheme _theme;
    BOOL _isAmbientGlowEnabled;
    BOOL _hasActiveMedia;
    BOOL _isMediaPlaying;
    BOOL _isShowingNowPlayingPage;
    NSUInteger _pageTransitionSeq;
    UIImage *_currentArtwork;
    NSString *_lastTrackKey;
    NSData *_lastArtworkData;
    NSUInteger _mediaRefreshSeq;
    NSTimer *_tickTimer;
    NSDateFormatter *_timeFormatter;
    NSDateFormatter *_dateFormatter;
    NSDateFormatter *_headerDateFormatter;
    double _trackDuration;
    double _trackBaseElapsed;
    double _trackPlaybackRate;
    NSDate *_trackTimestamp;
    double _sleepTimerEndTimestamp;
    BOOL _isSleepTimerActive;
    CGFloat _currentUnlockProgress;
    BOOL _isUnlocking;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor blackColor];
        _theme = LockPodThemeObsidian;
        _isAmbientGlowEnabled = YES;

        _timeFormatter = [[NSDateFormatter alloc] init];
        _timeFormatter.dateFormat = @"HH:mm";
        _dateFormatter = [[NSDateFormatter alloc] init];
        _dateFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"id_ID"];
        _dateFormatter.dateFormat = @"EEEE, d MMMM";
        _headerDateFormatter = [[NSDateFormatter alloc] init];
        _headerDateFormatter.locale = [NSLocale localeWithLocaleIdentifier:@"id_ID"];
        _headerDateFormatter.dateFormat = @"EEE, d MMM";

        [self setupUI];
        [self registerNotifications];
        [self reloadThemeAndMedia];
    }
    return self;
}

- (void)dealloc {
    [_tickTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)setupUI {
    _bodyGradient = [CAGradientLayer layer];
    [self.layer insertSublayer:_bodyGradient atIndex:0];

    _mirrorContainerView = [[UIView alloc] init];
    _mirrorContainerView.clipsToBounds = YES;
    _mirrorContainerView.userInteractionEnabled = NO;
    _mirrorContainerView.translatesAutoresizingMaskIntoConstraints = NO;
    _mirrorMaskView = [[UIImageView alloc] init];
    _mirrorContainerView.maskView = _mirrorMaskView;
    [self addSubview:_mirrorContainerView];

    _mirrorReflectionImageView = [[UIImageView alloc] init];
    _mirrorReflectionImageView.contentMode = UIViewContentModeScaleAspectFill;
    _mirrorReflectionImageView.clipsToBounds = YES;
    _mirrorReflectionImageView.alpha = 0.36;
    _mirrorReflectionImageView.translatesAutoresizingMaskIntoConstraints = NO;
    [_mirrorContainerView addSubview:_mirrorReflectionImageView];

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

    _headerLeftLabel = [[UILabel alloc] init];
    _headerLeftLabel.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightBold];
    _headerLeftLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _headerLeftLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_headerBar addSubview:_headerLeftLabel];

    _headerClockLabel = [[UILabel alloc] init];
    _headerClockLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightSemibold];
    _headerClockLabel.textAlignment = NSTextAlignmentCenter;
    _headerClockLabel.hidden = YES;
    _headerClockLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_headerBar addSubview:_headerClockLabel];

    _headerClockAccentLabel = [[UILabel alloc] init];
    _headerClockAccentLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightSemibold];
    _headerClockAccentLabel.textAlignment = NSTextAlignmentCenter;
    _headerClockAccentLabel.hidden = YES;
    _headerClockAccentLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _headerClockMaskLayer = [CAShapeLayer layer];
    _headerClockAccentLabel.layer.mask = _headerClockMaskLayer;
    [_headerBar addSubview:_headerClockAccentLabel];

    _batteryView = [[LockPodCircularBatteryView alloc] init];
    _batteryView.translatesAutoresizingMaskIntoConstraints = NO;
    [_headerBar addSubview:_batteryView];

    _lockIconView = [[LockPodLockIconView alloc] init];
    _lockIconView.translatesAutoresizingMaskIntoConstraints = NO;

    _wifiView = [[LockPodWiFiView alloc] init];
    _wifiView.translatesAutoresizingMaskIntoConstraints = NO;

    _playStateView = [[LockPodPlayStateView alloc] init];
    _playStateView.translatesAutoresizingMaskIntoConstraints = NO;

    _rightIconsStack = [[UIStackView alloc] initWithArrangedSubviews:@[_lockIconView, _wifiView, _playStateView]];
    _rightIconsStack.axis = UILayoutConstraintAxisHorizontal;
    _rightIconsStack.alignment = UIStackViewAlignmentCenter;
    _rightIconsStack.distribution = UIStackViewDistributionFill;
    _rightIconsStack.spacing = 5.0;
    _rightIconsStack.translatesAutoresizingMaskIntoConstraints = NO;
    [_headerBar addSubview:_rightIconsStack];

    _lcdStageView = [[UIView alloc] init];
    _lcdStageView.clipsToBounds = YES;
    _lcdStageView.userInteractionEnabled = NO;
    _lcdStageView.translatesAutoresizingMaskIntoConstraints = NO;
    [_screenView insertSubview:_lcdStageView belowSubview:_headerBar];

    // Now Playing Container (revealed via upward curtain on center click when music is active)
    _nowPlayingContainer = [[UIView alloc] init];
    _nowPlayingContainer.hidden = YES;
    _nowPlayingContainer.userInteractionEnabled = NO;
    _nowPlayingContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [_lcdStageView addSubview:_nowPlayingContainer];

    // Idle Center Clock Container (always shown initially, acts as top curtain over Now Playing)
    _idleClockContainer = [[UIView alloc] init];
    _idleClockContainer.userInteractionEnabled = NO;
    _idleClockContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [_lcdStageView addSubview:_idleClockContainer];

    _bigClockLabel = [[UILabel alloc] init];
    _bigClockLabel.font = [UIFont monospacedDigitSystemFontOfSize:56.0 weight:UIFontWeightLight];
    _bigClockLabel.textAlignment = NSTextAlignmentCenter;
    _bigClockLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_idleClockContainer addSubview:_bigClockLabel];

    _bigClockAccentLabel = [[UILabel alloc] init];
    _bigClockAccentLabel.font = [UIFont monospacedDigitSystemFontOfSize:56.0 weight:UIFontWeightLight];
    _bigClockAccentLabel.textAlignment = NSTextAlignmentCenter;
    _bigClockAccentLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _bigClockMaskLayer = [CAShapeLayer layer];
    _bigClockAccentLabel.layer.mask = _bigClockMaskLayer;
    [_idleClockContainer addSubview:_bigClockAccentLabel];

    _bigDateLabel = [[UILabel alloc] init];
    _bigDateLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    _bigDateLabel.textAlignment = NSTextAlignmentCenter;
    _bigDateLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_idleClockContainer addSubview:_bigDateLabel];

    _artworkImageView = [[UIImageView alloc] init];
    _artworkImageView.contentMode = UIViewContentModeScaleAspectFill;
    _artworkImageView.clipsToBounds = YES;
    _artworkImageView.backgroundColor = [UIColor colorWithWhite:0.25 alpha:1.0];
    _artworkImageView.translatesAutoresizingMaskIntoConstraints = NO;
    [_nowPlayingContainer addSubview:_artworkImageView];

    _artworkReflectionClipView = [[UIView alloc] init];
    _artworkReflectionClipView.clipsToBounds = YES;
    _artworkReflectionClipView.userInteractionEnabled = NO;
    _artworkReflectionClipView.translatesAutoresizingMaskIntoConstraints = NO;
    [_nowPlayingContainer insertSubview:_artworkReflectionClipView belowSubview:_artworkImageView];

    _artworkReflectionImageView = [[UIImageView alloc] init];
    _artworkReflectionImageView.contentMode = UIViewContentModeScaleAspectFill;
    _artworkReflectionImageView.clipsToBounds = YES;
    _artworkReflectionImageView.alpha = 0.28;
    _artworkReflectionImageView.transform = CGAffineTransformMakeScale(1.0, -1.0);
    _artworkReflectionImageView.translatesAutoresizingMaskIntoConstraints = NO;
    [_artworkReflectionClipView addSubview:_artworkReflectionImageView];

    _artworkReflectionMask = [CAGradientLayer layer];
    _artworkReflectionMask.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.86].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.54].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.20].CGColor,
        (id)[UIColor clearColor].CGColor,
        (id)[UIColor clearColor].CGColor
    ];
    _artworkReflectionMask.locations = @[@0.0, @0.22, @0.58, @0.94, @1.0];
    _artworkReflectionClipView.layer.mask = _artworkReflectionMask;

    _trackTitleLabel = [[UILabel alloc] init];
    _trackTitleLabel.font = [UIFont systemFontOfSize:15.5 weight:UIFontWeightBold];
    _trackTitleLabel.numberOfLines = 2;
    _trackTitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _trackTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_nowPlayingContainer addSubview:_trackTitleLabel];

    _trackArtistLabel = [[UILabel alloc] init];
    _trackArtistLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightMedium];
    _trackArtistLabel.numberOfLines = 1;
    _trackArtistLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    _trackArtistLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_nowPlayingContainer addSubview:_trackArtistLabel];

    _trackIndexLabel = [[UILabel alloc] init];
    _trackIndexLabel.font = [UIFont monospacedDigitSystemFontOfSize:12.0 weight:UIFontWeightSemibold];
    _trackIndexLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_nowPlayingContainer addSubview:_trackIndexLabel];

    _elapsedLabel = [[UILabel alloc] init];
    _elapsedLabel.text = @"0:00";
    _elapsedLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
    _elapsedLabel.adjustsFontSizeToFitWidth = YES;
    _elapsedLabel.minimumScaleFactor = 0.72;
    _elapsedLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_nowPlayingContainer addSubview:_elapsedLabel];

    _remainingLabel = [[UILabel alloc] init];
    _remainingLabel.text = @"-0:00";
    _remainingLabel.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightSemibold];
    _remainingLabel.textAlignment = NSTextAlignmentRight;
    _remainingLabel.adjustsFontSizeToFitWidth = YES;
    _remainingLabel.minimumScaleFactor = 0.72;
    _remainingLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_nowPlayingContainer addSubview:_remainingLabel];

    _progressTrack = [[UIView alloc] init];
    _progressTrack.layer.cornerRadius = 1.5;
    _progressTrack.translatesAutoresizingMaskIntoConstraints = NO;
    [_nowPlayingContainer addSubview:_progressTrack];

    _progressFill = [[UIView alloc] init];
    _progressFill.layer.cornerRadius = 1.5;
    _progressFill.translatesAutoresizingMaskIntoConstraints = NO;
    [_progressTrack addSubview:_progressFill];
    _progressFillWidthConstraint = [_progressFill.widthAnchor constraintEqualToConstant:0];

    _progressKnob = [[UIView alloc] init];
    _progressKnob.backgroundColor = [UIColor whiteColor];
    _progressKnob.layer.cornerRadius = 5.0;
    _progressKnob.layer.shadowColor = [UIColor blackColor].CGColor;
    _progressKnob.layer.shadowOpacity = 0.35;
    _progressKnob.layer.shadowOffset = CGSizeMake(0, 1);
    _progressKnob.layer.shadowRadius = 2;
    _progressKnob.translatesAutoresizingMaskIntoConstraints = NO;
    [_nowPlayingContainer addSubview:_progressKnob];

    _clickWheel = [[LockPodWheelView alloc] init];
    _clickWheel.delegate = self;
    _clickWheel.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_clickWheel];

    _screenTopConstraint = [_screenView.topAnchor constraintEqualToAnchor:self.topAnchor constant:12];
    _wheelBottomConstraint = [_clickWheel.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-50];
    _artworkWidthConstraint = [_artworkImageView.widthAnchor constraintEqualToConstant:124];
    _artworkHeightConstraint = [_artworkImageView.heightAnchor constraintEqualToConstant:124];
    _reflectionWidthConstraint = [_artworkReflectionClipView.widthAnchor constraintEqualToConstant:124];
    _reflectionImageWidthConstraint = [_artworkReflectionImageView.widthAnchor constraintEqualToConstant:124];
    _reflectionImageHeightConstraint = [_artworkReflectionImageView.heightAnchor constraintEqualToConstant:124];

    NSLayoutConstraint *lockW = [_lockIconView.widthAnchor constraintEqualToConstant:9];
    lockW.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *wifiW = [_wifiView.widthAnchor constraintEqualToConstant:14];
    wifiW.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *playW = [_playStateView.widthAnchor constraintEqualToConstant:9];
    playW.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        _screenTopConstraint,
        [_screenView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:14],
        [_screenView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
        [_screenView.heightAnchor constraintEqualToAnchor:_screenView.widthAnchor multiplier:0.83],

        [_ambientGlowImageView.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_ambientGlowImageView.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_ambientGlowImageView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_ambientGlowImageView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],

        [_mirrorContainerView.topAnchor constraintEqualToAnchor:_screenView.bottomAnchor constant:-36],
        [_mirrorContainerView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_mirrorContainerView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_mirrorContainerView.bottomAnchor constraintEqualToAnchor:_clickWheel.centerYAnchor constant:14],

        [_mirrorReflectionImageView.topAnchor constraintEqualToAnchor:_mirrorContainerView.topAnchor constant:-16],
        [_mirrorReflectionImageView.leadingAnchor constraintEqualToAnchor:_mirrorContainerView.leadingAnchor],
        [_mirrorReflectionImageView.trailingAnchor constraintEqualToAnchor:_mirrorContainerView.trailingAnchor],
        [_mirrorReflectionImageView.bottomAnchor constraintEqualToAnchor:_mirrorContainerView.bottomAnchor],

        _wheelBottomConstraint,
        [_clickWheel.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_clickWheel.widthAnchor constraintEqualToAnchor:self.widthAnchor multiplier:0.70],
        [_clickWheel.heightAnchor constraintEqualToAnchor:_clickWheel.widthAnchor],

        [_headerBar.topAnchor constraintEqualToAnchor:_screenView.topAnchor],
        [_headerBar.leadingAnchor constraintEqualToAnchor:_screenView.leadingAnchor],
        [_headerBar.trailingAnchor constraintEqualToAnchor:_screenView.trailingAnchor],
        [_headerBar.heightAnchor constraintEqualToConstant:28],

        [_headerLeftLabel.leadingAnchor constraintEqualToAnchor:_headerBar.leadingAnchor constant:14],
        [_headerLeftLabel.centerYAnchor constraintEqualToAnchor:_headerBar.centerYAnchor],
        [_headerLeftLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_headerClockLabel.leadingAnchor constant:-6],

        [_headerClockLabel.centerXAnchor constraintEqualToAnchor:_headerBar.centerXAnchor],
        [_headerClockLabel.centerYAnchor constraintEqualToAnchor:_headerBar.centerYAnchor],

        [_headerClockAccentLabel.topAnchor constraintEqualToAnchor:_headerClockLabel.topAnchor],
        [_headerClockAccentLabel.bottomAnchor constraintEqualToAnchor:_headerClockLabel.bottomAnchor],
        [_headerClockAccentLabel.leadingAnchor constraintEqualToAnchor:_headerClockLabel.leadingAnchor],
        [_headerClockAccentLabel.trailingAnchor constraintEqualToAnchor:_headerClockLabel.trailingAnchor],

        [_batteryView.trailingAnchor constraintEqualToAnchor:_headerBar.trailingAnchor constant:-12],
        [_batteryView.centerYAnchor constraintEqualToAnchor:_headerBar.centerYAnchor],
        [_batteryView.widthAnchor constraintEqualToConstant:15],
        [_batteryView.heightAnchor constraintEqualToConstant:15],

        lockW,
        [_lockIconView.heightAnchor constraintEqualToConstant:11],
        wifiW,
        [_wifiView.heightAnchor constraintEqualToConstant:11],
        playW,
        [_playStateView.heightAnchor constraintEqualToConstant:11],

        [_rightIconsStack.trailingAnchor constraintEqualToAnchor:_batteryView.leadingAnchor constant:-6],
        [_rightIconsStack.centerYAnchor constraintEqualToAnchor:_headerBar.centerYAnchor],
        [_rightIconsStack.leadingAnchor constraintGreaterThanOrEqualToAnchor:_headerClockLabel.trailingAnchor constant:4],

        // Clipped LCD stage below header bar
        [_lcdStageView.topAnchor constraintEqualToAnchor:_headerBar.bottomAnchor],
        [_lcdStageView.leadingAnchor constraintEqualToAnchor:_screenView.leadingAnchor],
        [_lcdStageView.trailingAnchor constraintEqualToAnchor:_screenView.trailingAnchor],
        [_lcdStageView.bottomAnchor constraintEqualToAnchor:_screenView.bottomAnchor],

        // Idle Center Clock
        [_idleClockContainer.topAnchor constraintEqualToAnchor:_lcdStageView.topAnchor],
        [_idleClockContainer.leadingAnchor constraintEqualToAnchor:_lcdStageView.leadingAnchor],
        [_idleClockContainer.trailingAnchor constraintEqualToAnchor:_lcdStageView.trailingAnchor],
        [_idleClockContainer.bottomAnchor constraintEqualToAnchor:_lcdStageView.bottomAnchor],

        [_bigClockLabel.centerXAnchor constraintEqualToAnchor:_idleClockContainer.centerXAnchor],
        [_bigClockLabel.centerYAnchor constraintEqualToAnchor:_idleClockContainer.centerYAnchor constant:-12],

        [_bigClockAccentLabel.topAnchor constraintEqualToAnchor:_bigClockLabel.topAnchor],
        [_bigClockAccentLabel.bottomAnchor constraintEqualToAnchor:_bigClockLabel.bottomAnchor],
        [_bigClockAccentLabel.leadingAnchor constraintEqualToAnchor:_bigClockLabel.leadingAnchor],
        [_bigClockAccentLabel.trailingAnchor constraintEqualToAnchor:_bigClockLabel.trailingAnchor],

        [_bigDateLabel.topAnchor constraintEqualToAnchor:_bigClockLabel.bottomAnchor constant:4],
        [_bigDateLabel.centerXAnchor constraintEqualToAnchor:_idleClockContainer.centerXAnchor],
        [_bigDateLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:_idleClockContainer.leadingAnchor constant:16],
        [_bigDateLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_idleClockContainer.trailingAnchor constant:-16],

        // Now Playing (matching IPodScreenView)
        [_nowPlayingContainer.topAnchor constraintEqualToAnchor:_lcdStageView.topAnchor],
        [_nowPlayingContainer.leadingAnchor constraintEqualToAnchor:_lcdStageView.leadingAnchor],
        [_nowPlayingContainer.trailingAnchor constraintEqualToAnchor:_lcdStageView.trailingAnchor],
        [_nowPlayingContainer.bottomAnchor constraintEqualToAnchor:_lcdStageView.bottomAnchor],

        [_artworkImageView.topAnchor constraintEqualToAnchor:_nowPlayingContainer.topAnchor constant:12],
        [_artworkImageView.leadingAnchor constraintEqualToAnchor:_nowPlayingContainer.leadingAnchor constant:18],
        _artworkWidthConstraint,
        _artworkHeightConstraint,

        [_artworkReflectionClipView.topAnchor constraintEqualToAnchor:_artworkImageView.bottomAnchor constant:2],
        [_artworkReflectionClipView.centerXAnchor constraintEqualToAnchor:_artworkImageView.centerXAnchor],
        _reflectionWidthConstraint,
        [_artworkReflectionClipView.heightAnchor constraintEqualToConstant:46],

        [_artworkReflectionImageView.topAnchor constraintEqualToAnchor:_artworkReflectionClipView.topAnchor],
        [_artworkReflectionImageView.centerXAnchor constraintEqualToAnchor:_artworkReflectionClipView.centerXAnchor],
        _reflectionImageWidthConstraint,
        _reflectionImageHeightConstraint,

        [_trackTitleLabel.leadingAnchor constraintEqualToAnchor:_artworkImageView.trailingAnchor constant:14],
        [_trackTitleLabel.trailingAnchor constraintEqualToAnchor:_nowPlayingContainer.trailingAnchor constant:-18],
        [_trackTitleLabel.bottomAnchor constraintEqualToAnchor:_trackArtistLabel.topAnchor constant:-4],

        [_trackArtistLabel.leadingAnchor constraintEqualToAnchor:_trackTitleLabel.leadingAnchor],
        [_trackArtistLabel.trailingAnchor constraintEqualToAnchor:_trackTitleLabel.trailingAnchor],
        [_trackArtistLabel.bottomAnchor constraintEqualToAnchor:_artworkImageView.centerYAnchor constant:18],

        [_trackIndexLabel.leadingAnchor constraintEqualToAnchor:_artworkImageView.trailingAnchor constant:14],
        [_trackIndexLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_nowPlayingContainer.trailingAnchor constant:-18],
        [_trackIndexLabel.bottomAnchor constraintEqualToAnchor:_artworkImageView.bottomAnchor constant:-2],

        [_elapsedLabel.leadingAnchor constraintEqualToAnchor:_nowPlayingContainer.leadingAnchor constant:18],
        [_elapsedLabel.bottomAnchor constraintEqualToAnchor:_nowPlayingContainer.bottomAnchor constant:-16],
        [_elapsedLabel.widthAnchor constraintEqualToConstant:36],

        [_remainingLabel.trailingAnchor constraintEqualToAnchor:_nowPlayingContainer.trailingAnchor constant:-18],
        [_remainingLabel.centerYAnchor constraintEqualToAnchor:_elapsedLabel.centerYAnchor],
        [_remainingLabel.widthAnchor constraintEqualToConstant:40],

        [_progressTrack.leadingAnchor constraintEqualToAnchor:_nowPlayingContainer.leadingAnchor constant:66],
        [_progressTrack.trailingAnchor constraintEqualToAnchor:_nowPlayingContainer.trailingAnchor constant:-66],
        [_progressTrack.centerYAnchor constraintEqualToAnchor:_elapsedLabel.centerYAnchor],
        [_progressTrack.heightAnchor constraintEqualToConstant:2.5],

        [_progressFill.topAnchor constraintEqualToAnchor:_progressTrack.topAnchor],
        [_progressFill.bottomAnchor constraintEqualToAnchor:_progressTrack.bottomAnchor],
        [_progressFill.leadingAnchor constraintEqualToAnchor:_progressTrack.leadingAnchor],
        _progressFillWidthConstraint,

        [_progressKnob.centerYAnchor constraintEqualToAnchor:_progressTrack.centerYAnchor],
        [_progressKnob.centerXAnchor constraintEqualToAnchor:_progressFill.trailingAnchor],
        [_progressKnob.widthAnchor constraintEqualToConstant:10],
        [_progressKnob.heightAnchor constraintEqualToConstant:10]
    ]];
}

- (void)registerNotifications {
    [[UIDevice currentDevice] setBatteryMonitoringEnabled:YES];
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(updateBatteryStatus) name:UIDeviceBatteryLevelDidChangeNotification object:nil];
    [nc addObserver:self selector:@selector(updateBatteryStatus) name:UIDeviceBatteryStateDidChangeNotification object:nil];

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
    [nc addObserver:self selector:@selector(reloadSleepTimerFromPreferences) name:@"LockPodSleepTimerDidChangeNotification" object:nil];
    [nc addObserver:self selector:@selector(resetToClockOnScreenOff) name:@"SBLockScreenScreenTurnedOffNotification" object:nil];
    [nc addObserver:self selector:@selector(resetToClockOnScreenOff) name:@"SBBacklightWillTurnOffNotification" object:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w <= 1.0 || h <= 1.0) return;

    // Exact match to IPodViewController constraints: screen top +12pt, clickWheel bottom -50pt
    _screenTopConstraint.constant = 12.0;
    _wheelBottomConstraint.constant = -50.0;

    _artworkWidthConstraint.constant = 124.0;
    _artworkHeightConstraint.constant = 124.0;
    _reflectionWidthConstraint.constant = 124.0;
    _reflectionImageWidthConstraint.constant = 124.0;
    _reflectionImageHeightConstraint.constant = 124.0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _bodyGradient.frame = self.bounds;
    _headerSubtleTint.frame = _headerBar.bounds;
    _artworkReflectionMask.frame = CGRectMake(0, 0, 124.0, 46.0);
    [CATransaction commit];

    [self updateClockSweepMaskProgress:_currentUnlockProgress animated:NO];
    if (_hasActiveMedia && _progressTrack.bounds.size.width > 1.0) {
        [self updateClockAndProgress];
    }

    if (!CGSizeEqualToSize(_ambientGlowImageView.bounds.size, CGSizeZero) &&
        !CGSizeEqualToSize(_ambientGlowImageView.bounds.size, _lastGlowSize) &&
        !CGRectIsEmpty(_screenView.frame)) {
        _lastGlowSize = _ambientGlowImageView.bounds.size;
        _ambientGlowImageView.image = [self makeSmoothLcdAmbientImage:_lastGlowSize lcdRect:_screenView.frame];
    }

    if (!CGSizeEqualToSize(_mirrorContainerView.bounds.size, CGSizeZero) &&
        !CGSizeEqualToSize(_mirrorContainerView.bounds.size, _lastMirrorSize)) {
        _lastMirrorSize = _mirrorContainerView.bounds.size;
        _mirrorMaskView.frame = _mirrorContainerView.bounds;
        _mirrorMaskView.image = [self makeMirrorFadeMask:_lastMirrorSize];
    }
}

- (UIView *)screenView {
    return _screenView;
}

- (void)activateOnLockScreen {
    LockPodCleanupTransitionWindow();
    _isUnlocking = NO;
    _isShowingNowPlayingPage = NO;
    _currentUnlockProgress = 0.0;
    [_clickWheel resetUnlockProgress];
    [self updateClockSweepMaskProgress:0.0 animated:NO];
    [self syncActivePageAnimated:NO goingToNowPlaying:NO];
    LockPodSetSystemStatusBarHidden(YES);
    [self reloadThemeAndMedia];
    [self startClockTimer];
}

- (void)resetToClockOnScreenOff {
    _isShowingNowPlayingPage = NO;
    [self syncActivePageAnimated:NO goingToNowPlaying:NO];
}

- (void)deactivateFromLockScreen {
    [_tickTimer invalidate];
    _tickTimer = nil;
    _isUnlocking = NO;
    _isShowingNowPlayingPage = NO;
    _currentUnlockProgress = 0.0;
    [_clickWheel resetUnlockProgress];
    [self updateClockSweepMaskProgress:0.0 animated:NO];
    [self syncActivePageAnimated:NO goingToNowPlaying:NO];
    LockPodSetSystemStatusBarHidden(NO);
}

- (void)startClockTimer {
    [_tickTimer invalidate];
    __weak typeof(self) weakSelf = self;
    _tickTimer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer * _Nonnull timer) {
        [weakSelf updateClockAndProgress];
    }];
    [[NSRunLoop mainRunLoop] addTimer:_tickTimer forMode:NSRunLoopCommonModes];
    [self updateClockAndProgress];
}

- (void)reloadSleepTimerFromPreferences {
    double endTs = LockPodReadSleepTimerEndTimestamp();
    double now = [[NSDate date] timeIntervalSince1970];
    if (endTs > now + 0.5) {
        _sleepTimerEndTimestamp = endTs;
        _isSleepTimerActive = YES;
        NSInteger rem = (NSInteger)ceil(endTs - now);
        [_clickWheel updateSleepTimerRemainingSeconds:rem active:YES];
    } else {
        _sleepTimerEndTimestamp = 0.0;
        _isSleepTimerActive = NO;
        [_clickWheel updateSleepTimerRemainingSeconds:0 active:NO];
    }
}

- (void)reloadThemeAndMedia {
    _theme = LockPodCurrentTheme(&_isAmbientGlowEnabled);
    [self applyTheme];
    [self reloadSleepTimerFromPreferences];
    [self updateClockAndProgress];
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
    _nowPlayingContainer.backgroundColor = LockPodScreenBg(_theme);
    UIColor *pri = LockPodPrimaryText(_theme);
    UIColor *sec = LockPodSecondaryText(_theme);
    UIColor *accent = LockPodHighlightTop(_theme);

    _headerLeftLabel.textColor = pri;
    _headerClockLabel.textColor = pri;
    _headerClockAccentLabel.textColor = accent;
    _bigClockLabel.textColor = pri;
    _bigClockAccentLabel.textColor = accent;
    _bigDateLabel.textColor = sec;

    _trackTitleLabel.textColor = pri;
    _trackArtistLabel.textColor = sec;
    _trackIndexLabel.textColor = sec;
    _elapsedLabel.textColor = sec;
    _remainingLabel.textColor = sec;
    _progressTrack.backgroundColor = isObsidian ? [UIColor colorWithWhite:0.28 alpha:1.0] : [UIColor colorWithWhite:0.78 alpha:1.0];
    _progressFill.backgroundColor = isObsidian ? [UIColor whiteColor] : LockPodHighlightTop(_theme);
    _progressKnob.backgroundColor = isObsidian ? [UIColor whiteColor] : LockPodHighlightBottom(_theme);

    UIColor *statusIcon = isObsidian ? [UIColor whiteColor] : pri;
    _playStateView.iconColor = statusIcon;
    _lockIconView.iconColor = statusIcon;
    _wifiView.iconColor = statusIcon;
    UIColor *trackCol = isObsidian ? [UIColor colorWithWhite:1.0 alpha:0.24] : [pri colorWithAlphaComponent:0.20];
    [_batteryView applyColorsTrack:trackCol ring:statusIcon text:statusIcon];

    [self updateGlowAppearance];
}

- (void)updateGlowAppearance {
    if (!_isAmbientGlowEnabled) {
        _ambientGlowImageView.alpha = 0.0;
        _mirrorContainerView.alpha = 0.0;
        return;
    }
    BOOL isObsidian = (_theme == LockPodThemeObsidian);
    UIColor *glowColor = [self extractDominantColor:_currentArtwork] ?: LockPodHighlightTop(_theme);
    _ambientGlowImageView.tintColor = glowColor;
    _ambientGlowImageView.alpha = isObsidian ? 0.85 : 0.52;
    _mirrorContainerView.alpha = isObsidian ? 1.0 : 0.65;
    _mirrorReflectionImageView.image = _currentArtwork;
}

- (void)updateClockSweepMaskProgress:(CGFloat)progress animated:(BOOL)animated {
    CGFloat clamped = MIN(MAX(progress, 0.0), 1.0);
    _currentUnlockProgress = clamped;

    void (^applyMask)(CAShapeLayer *, UILabel *) = ^(CAShapeLayer *maskLayer, UILabel *label) {
        CGRect bounds = label.bounds;
        maskLayer.frame = bounds;
        CGRect targetRect = CGRectMake(0, 0, bounds.size.width * clamped, bounds.size.height);
        CGPathRef targetPath = [UIBezierPath bezierPathWithRect:targetRect].CGPath;
        if (animated) {
            CABasicAnimation *anim = [CABasicAnimation animationWithKeyPath:@"path"];
            anim.fromValue = (__bridge id)(maskLayer.presentationLayer ? ((CAShapeLayer *)maskLayer.presentationLayer).path : maskLayer.path);
            anim.toValue = (__bridge id)targetPath;
            anim.duration = 0.22;
            anim.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            [maskLayer addAnimation:anim forKey:@"sweepPath"];
        } else {
            [maskLayer removeAnimationForKey:@"sweepPath"];
        }
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        maskLayer.path = targetPath;
        [CATransaction commit];
    };

    applyMask(_bigClockMaskLayer, _bigClockAccentLabel);
    applyMask(_headerClockMaskLayer, _headerClockAccentLabel);
}

- (void)updateClockAndProgress {
    NSDate *now = [NSDate date];
    NSString *timeStr = [_timeFormatter stringFromDate:now];

    _bigClockLabel.text = timeStr;
    _bigClockAccentLabel.text = timeStr;
    _bigDateLabel.text = [_dateFormatter stringFromDate:now];

    _headerClockLabel.text = timeStr;
    _headerClockAccentLabel.text = timeStr;
    _headerLeftLabel.text = [_headerDateFormatter stringFromDate:now];

    if (_hasActiveMedia && _trackDuration > 0.0) {
        double elapsed = _trackBaseElapsed;
        if (_isMediaPlaying && _trackPlaybackRate > 0.0 && _trackTimestamp) {
            elapsed += [[NSDate date] timeIntervalSinceDate:_trackTimestamp] * _trackPlaybackRate;
        }
        elapsed = MIN(MAX(elapsed, 0.0), _trackDuration);
        double rem = MAX(0.0, _trackDuration - elapsed);
        _elapsedLabel.text = LockPodFormatDuration(elapsed);
        _remainingLabel.text = [NSString stringWithFormat:@"-%@", LockPodFormatDuration(rem)];

        CGFloat trackW = _progressTrack.bounds.size.width;
        if (trackW > 1.0) {
            _progressFillWidthConstraint.constant = trackW * (CGFloat)MIN(MAX(elapsed / _trackDuration, 0.0), 1.0);
        }
    } else if (_hasActiveMedia) {
        double elapsed = _trackBaseElapsed;
        if (_isMediaPlaying && _trackPlaybackRate > 0.0 && _trackTimestamp) {
            elapsed += [[NSDate date] timeIntervalSinceDate:_trackTimestamp] * _trackPlaybackRate;
        }
        _elapsedLabel.text = LockPodFormatDuration(MAX(0.0, elapsed));
        _remainingLabel.text = @"LIVE";
        _progressFillWidthConstraint.constant = _progressTrack.bounds.size.width;
    }

    if (_isSleepTimerActive) {
        double nowSec = [now timeIntervalSince1970];
        NSInteger rem = (NSInteger)ceil(_sleepTimerEndTimestamp - nowSec);
        if (rem > 0) {
            [_clickWheel updateSleepTimerRemainingSeconds:rem active:YES];
        } else {
            _isSleepTimerActive = NO;
            _sleepTimerEndTimestamp = 0.0;
            [_clickWheel updateSleepTimerRemainingSeconds:0 active:NO];
        }
    }
}

- (void)updateBatteryStatus {
    float raw = [UIDevice currentDevice].batteryLevel;
    double level = (raw >= 0.0f) ? (double)raw : 0.85;
    [_batteryView setBatteryLevel:level animated:YES];
}

- (void)updateWiFiStatus {
    BOOL wifiInterfaceUp = [self isWiFiInterfaceActive];
    if (!wifiInterfaceUp) {
        _wifiView.wifiState = LockPodWiFiStateOff;
        return;
    }
    SCNetworkReachabilityRef reach = SCNetworkReachabilityCreateWithName(NULL, "apple.com");
    if (!reach) {
        _wifiView.wifiState = LockPodWiFiStateConnected;
        return;
    }
    SCNetworkReachabilityFlags flags = 0;
    BOOL ok = SCNetworkReachabilityGetFlags(reach, &flags);
    CFRelease(reach);
    BOOL reachable = ok && ((flags & kSCNetworkReachabilityFlagsReachable) != 0);
    BOOL needsConn = (flags & kSCNetworkReachabilityFlagsConnectionRequired) != 0;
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

- (void)syncActivePageAnimated:(BOOL)animated goingToNowPlaying:(BOOL)toNowPlaying {
    BOOL showNP = (_hasActiveMedia && toNowPlaying);
    _headerLeftLabel.text = [_headerDateFormatter stringFromDate:[NSDate date]];
    NSUInteger pSeq = ++_pageTransitionSeq;

    if (!animated) {
        [_idleClockContainer.layer removeAllAnimations];
        [_nowPlayingContainer.layer removeAllAnimations];
        _idleClockContainer.transform = CGAffineTransformIdentity;
        _nowPlayingContainer.transform = CGAffineTransformIdentity;
        _idleClockContainer.hidden = showNP;
        _nowPlayingContainer.hidden = !showNP;
        _headerClockLabel.hidden = !showNP;
        _headerClockAccentLabel.hidden = !showNP;
        _headerClockLabel.alpha = showNP ? 1.0 : 0.0;
        _headerClockAccentLabel.alpha = showNP ? 1.0 : 0.0;
        [self setNeedsLayout];
        return;
    }

    [_screenView layoutIfNeeded];
    CGFloat stageH = (_lcdStageView.bounds.size.height > 1.0) ? _lcdStageView.bounds.size.height : 260.0;
    if (_hasActiveMedia && _progressTrack.bounds.size.width > 1.0) {
        [self updateClockAndProgress];
    }

    if (showNP) {
        // Curtain UP: Clock lifts upward to reveal Now Playing underneath
        [_lcdStageView insertSubview:_nowPlayingContainer belowSubview:_idleClockContainer];
        _nowPlayingContainer.hidden = NO;
        _nowPlayingContainer.transform = CGAffineTransformIdentity;
        _idleClockContainer.hidden = NO;
        _idleClockContainer.transform = CGAffineTransformIdentity;
        _headerClockLabel.hidden = NO;
        _headerClockAccentLabel.hidden = NO;
        _headerClockLabel.alpha = 0.0;
        _headerClockAccentLabel.alpha = 0.0;

        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:0.34 delay:0.0 usingSpringWithDamping:0.92 initialSpringVelocity:0.35 options:(UIViewAnimationOptions)(UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction) animations:^{
            LockPodLockScreenView *s = weakSelf;
            if (!s) return;
            s->_idleClockContainer.transform = CGAffineTransformMakeTranslation(0.0, -stageH);
            s->_headerClockLabel.alpha = 1.0;
            s->_headerClockAccentLabel.alpha = 1.0;
        } completion:^(BOOL finished) {
            LockPodLockScreenView *s = weakSelf;
            if (!s || s->_pageTransitionSeq != pSeq) return;
            s->_idleClockContainer.hidden = YES;
            s->_idleClockContainer.transform = CGAffineTransformIdentity;
            [s setNeedsLayout];
        }];
    } else {
        // Curtain DOWN: Clock descends from the top over Now Playing
        [_lcdStageView bringSubviewToFront:_idleClockContainer];
        _nowPlayingContainer.hidden = NO;
        _nowPlayingContainer.transform = CGAffineTransformIdentity;
        _idleClockContainer.hidden = NO;
        _idleClockContainer.transform = CGAffineTransformMakeTranslation(0.0, -stageH);

        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:0.34 delay:0.0 usingSpringWithDamping:0.92 initialSpringVelocity:0.35 options:(UIViewAnimationOptions)(UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionAllowUserInteraction) animations:^{
            LockPodLockScreenView *s = weakSelf;
            if (!s) return;
            s->_idleClockContainer.transform = CGAffineTransformIdentity;
            s->_headerClockLabel.alpha = 0.0;
            s->_headerClockAccentLabel.alpha = 0.0;
        } completion:^(BOOL finished) {
            LockPodLockScreenView *s = weakSelf;
            if (!s || s->_pageTransitionSeq != pSeq) return;
            s->_nowPlayingContainer.hidden = YES;
            s->_headerClockLabel.hidden = YES;
            s->_headerClockAccentLabel.hidden = YES;
            s->_headerClockLabel.alpha = 1.0;
            s->_headerClockAccentLabel.alpha = 1.0;
            [s setNeedsLayout];
        }];
    }
}

- (void)applyMediaDisplayMode:(BOOL)hasMedia {
    BOOL wasShowingNP = _isShowingNowPlayingPage;
    _hasActiveMedia = hasMedia;
    _playStateView.hasActiveMedia = hasMedia;
    if (!hasMedia) {
        _lastTrackKey = nil;
        _lastArtworkData = nil;
        if (wasShowingNP) {
            _isShowingNowPlayingPage = NO;
            [self syncActivePageAnimated:YES goingToNowPlaying:NO];
            return;
        }
    }
    [self syncActivePageAnimated:NO goingToNowPlaying:_isShowingNowPlayingPage];
}

- (void)refreshNowPlayingMedia {
    void *mr = LockPodMediaRemoteHandle();
    if (!mr) return;
    MRGetNowPlayingInfoFn getInfo = (MRGetNowPlayingInfoFn)dlsym(mr, "MRMediaRemoteGetNowPlayingInfo");
    MRGetIsPlayingFn getPlaying = (MRGetIsPlayingFn)dlsym(mr, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    if (!getInfo) return;

    NSUInteger seq = ++_mediaRefreshSeq;
    __weak typeof(self) weakSelf = self;

    void (^applyInfoWithPlayingState)(CFDictionaryRef, BOOL, BOOL) = ^(CFDictionaryRef infoRef, BOOL hasAuthoritativePlaying, BOOL isAuthoritativePlaying) {
        LockPodLockScreenView *strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_mediaRefreshSeq != seq) return;

        NSDictionary *info = (__bridge NSDictionary *)infoRef;
        NSString *title = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoTitle", @"kMRMediaRemoteNowPlayingInfoTitle")];
        if (!title || title.length == 0) {
            [strongSelf applyMediaDisplayMode:NO];
            strongSelf->_currentArtwork = nil;
            [strongSelf updateGlowAppearance];
            [strongSelf updateClockAndProgress];
            return;
        }

        NSString *artist = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoArtist", @"kMRMediaRemoteNowPlayingInfoArtist")];
        NSData *artData = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoArtworkData", @"kMRMediaRemoteNowPlayingInfoArtworkData")];
        NSNumber *durNum = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoDuration", @"kMRMediaRemoteNowPlayingInfoDuration")];
        NSNumber *elapsedNum = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoElapsedTime", @"kMRMediaRemoteNowPlayingInfoElapsedTime")];
        NSNumber *rateNum = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoPlaybackRate", @"kMRMediaRemoteNowPlayingInfoPlaybackRate")];
        NSDate *ts = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoTimestamp", @"kMRMediaRemoteNowPlayingInfoTimestamp")];
        NSNumber *qIdxNum = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoQueueIndex", @"kMRMediaRemoteNowPlayingInfoQueueIndex")];
        NSNumber *qCntNum = info[LockPodMRKey("kMRMediaRemoteNowPlayingInfoTotalQueueCount", @"kMRMediaRemoteNowPlayingInfoTotalQueueCount")];

        NSString *artistText = (artist.length > 0) ? artist : @"iPod";
        NSString *trackKey = [NSString stringWithFormat:@"%@||%@", title, artistText];
        BOOL isSameTrack = (strongSelf->_lastTrackKey != nil && [strongSelf->_lastTrackKey isEqualToString:trackKey]);
        strongSelf->_lastTrackKey = trackKey;

        double rawRate = rateNum ? rateNum.doubleValue : 0.0;
        BOOL effectivePlaying = (hasAuthoritativePlaying && isAuthoritativePlaying) || (rawRate > 0.01);

        [strongSelf applyMediaDisplayMode:YES];
        strongSelf->_trackTitleLabel.text = title;
        strongSelf->_trackArtistLabel.text = artistText;
        strongSelf->_trackDuration = durNum ? durNum.doubleValue : 0.0;
        strongSelf->_trackBaseElapsed = elapsedNum ? elapsedNum.doubleValue : 0.0;
        strongSelf->_isMediaPlaying = effectivePlaying;
        strongSelf->_playStateView.isPlayingState = effectivePlaying;
        strongSelf->_trackPlaybackRate = effectivePlaying ? ((rawRate > 0.01) ? rawRate : 1.0) : 0.0;
        strongSelf->_trackTimestamp = [ts isKindOfClass:[NSDate class]] ? ts : [NSDate date];

        if (strongSelf->_trackDuration <= 0.0) {
            strongSelf->_trackIndexLabel.text = @"Live Radio";
        } else if (qCntNum && qCntNum.integerValue > 0) {
            NSInteger idx = qIdxNum ? qIdxNum.integerValue : 0;
            strongSelf->_trackIndexLabel.text = [NSString stringWithFormat:@"%ld of %ld", (long)(idx + 1), (long)qCntNum.integerValue];
        } else {
            strongSelf->_trackIndexLabel.text = @"";
        }

        BOOL artworkChanged = !isSameTrack;
        // Preserve existing artwork for the same track when MediaRemote omits artwork data on pause/stop deltas
        if ([artData isKindOfClass:[NSData class]] && artData.length > 0) {
            BOOL sameBytes = (isSameTrack && strongSelf->_lastArtworkData && [strongSelf->_lastArtworkData isEqualToData:artData]);
            if (!sameBytes || !strongSelf->_currentArtwork) {
                UIImage *artImg = [UIImage imageWithData:artData];
                if (artImg) {
                    strongSelf->_lastArtworkData = artData;
                    strongSelf->_currentArtwork = artImg;
                    strongSelf->_artworkImageView.image = artImg;
                    strongSelf->_artworkReflectionImageView.image = artImg;
                    artworkChanged = YES;
                } else if (!isSameTrack || !strongSelf->_currentArtwork) {
                    strongSelf->_lastArtworkData = nil;
                    strongSelf->_currentArtwork = nil;
                    UIImage *defArt = [strongSelf makeDefaultArtwork];
                    strongSelf->_artworkImageView.image = defArt;
                    strongSelf->_artworkReflectionImageView.image = defArt;
                    artworkChanged = YES;
                }
            }
        } else if (!isSameTrack || (!strongSelf->_currentArtwork && !strongSelf->_artworkImageView.image)) {
            strongSelf->_lastArtworkData = nil;
            strongSelf->_currentArtwork = nil;
            UIImage *defArt = [strongSelf makeDefaultArtwork];
            strongSelf->_artworkImageView.image = defArt;
            strongSelf->_artworkReflectionImageView.image = defArt;
            artworkChanged = YES;
        }

        if (artworkChanged) {
            [strongSelf updateGlowAppearance];
        }
        [strongSelf updateClockAndProgress];
    };

    if (getPlaying) {
        getPlaying(dispatch_get_main_queue(), ^(Boolean isPlaying) {
            LockPodLockScreenView *strongSelf = weakSelf;
            if (!strongSelf || strongSelf->_mediaRefreshSeq != seq) return;
            BOOL authPlaying = (isPlaying != 0);
            strongSelf->_isMediaPlaying = authPlaying;
            strongSelf->_playStateView.isPlayingState = authPlaying;
            getInfo(dispatch_get_main_queue(), ^(CFDictionaryRef infoRef) {
                applyInfoWithPlayingState(infoRef, YES, authPlaying);
            });
        });
    } else {
        getInfo(dispatch_get_main_queue(), ^(CFDictionaryRef infoRef) {
            applyInfoWithPlayingState(infoRef, NO, NO);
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

- (void)lockPodWheelDidPressCenter {
    LockPodResetIdleTimer();
    if (!_hasActiveMedia) return;
    _isShowingNowPlayingPage = !_isShowingNowPlayingPage;
    [self syncActivePageAnimated:YES goingToNowPlaying:_isShowingNowPlayingPage];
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
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.16 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf refreshNowPlayingMedia];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf refreshNowPlayingMedia];
    });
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

- (UIImage *)makeDefaultArtwork {
    CGSize s = CGSizeMake(124, 124);
    UIGraphicsBeginImageContextWithOptions(s, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        [LockPodHighlightTop(_theme) setFill];
        CGContextFillRect(ctx, CGRectMake(0, 0, s.width, s.height));
        NSDictionary *attrs = @{
            NSFontAttributeName: [UIFont systemFontOfSize:44 weight:UIFontWeightBold],
            NSForegroundColorAttributeName: [UIColor colorWithWhite:1.0 alpha:0.9]
        };
        [@"♫" drawAtPoint:CGPointMake(42, 34) withAttributes:attrs];
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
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

- (UIImage *)makeMirrorFadeMask:(CGSize)size {
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) { UIGraphicsEndImageContext(); return nil; }
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    NSArray *colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.42].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.0].CGColor
    ];
    CGFloat locs[] = {0.0, 0.42, 1.0};
    CGGradientRef grad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)colors, locs);
    if (grad) {
        CGContextDrawLinearGradient(ctx, grad, CGPointZero, CGPointMake(0, size.height), 0);
        CGGradientRelease(grad);
    }
    CGColorSpaceRelease(cs);
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

@end

// MARK: - Instant SpringBoard Unlock + Smooth LCD Transition + Open iPod App

static UIWindow *gLockPodTransitionWindow = nil;

static void LockPodCleanupTransitionWindow(void) {
    if (gLockPodTransitionWindow) {
        gLockPodTransitionWindow.hidden = YES;
        gLockPodTransitionWindow = nil;
    }
}

static BOOL LockPodIsIPodFrontmost(NSString *targetBID) {
    UIApplication *springboardApp = [UIApplication sharedApplication];
    SEL frontAppSel = NSSelectorFromString(@"_accessibilityFrontMostApplication");
    if (springboardApp && [springboardApp respondsToSelector:frontAppSel]) {
        id frontApp = ((id (*)(id, SEL))objc_msgSend)(springboardApp, frontAppSel);
        SEL bidSel = NSSelectorFromString(@"bundleIdentifier");
        if (frontApp && [frontApp respondsToSelector:bidSel]) {
            NSString *bid = ((NSString *(*)(id, SEL))objc_msgSend)(frontApp, bidSel);
            if ([bid isEqualToString:targetBID] || [bid isEqualToString:@"com.local.ipod"]) {
                return YES;
            }
        }
    }
    return NO;
}

static void LockPodLaunchIPodAppNow(void) {
    NSString *targetBID = LockPodDiscoverIPodBundleID(NULL);
    if (LockPodIsIPodFrontmost(targetBID)) return;

    UIApplication *springboardApp = [UIApplication sharedApplication];
    BOOL activated = NO;
    SEL sbLaunchSel = NSSelectorFromString(@"launchApplicationWithIdentifier:suspended:");
    if (springboardApp && [springboardApp respondsToSelector:sbLaunchSel]) {
        activated = ((BOOL (*)(id, SEL, id, BOOL))objc_msgSend)(springboardApp, sbLaunchSel, targetBID, NO);
    }
    if (!activated && ![targetBID isEqualToString:@"com.local.ipod"] && springboardApp && [springboardApp respondsToSelector:sbLaunchSel]) {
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

static void LockPodUnlockAndOpenIPodApp(LockPodLockScreenView *overlay) {
    LockPodResetIdleTimer();
    LockPodSetSystemStatusBarHidden(NO);
    LockPodCleanupTransitionWindow();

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
        if (lcd && !CGRectIsEmpty(lcd.bounds)) {
            CGRect lcdFrame = [overlay convertRect:lcd.frame toView:nil];
            capturedLcdFrame = lcdFrame;

            if (fullSnap) {
                fullSnap.frame = win.bounds;
                // Punch an EvenOdd rounded-rect hole at lcdFrame so the live app LCD shows underneath as the curtain lifts
                UIBezierPath *outerPath = [UIBezierPath bezierPathWithRect:win.bounds];
                UIBezierPath *holePath = [UIBezierPath bezierPathWithRoundedRect:lcdFrame cornerRadius:8.0];
                [outerPath appendPath:holePath];
                outerPath.usesEvenOddFillRule = YES;

                CAShapeLayer *mask = [CAShapeLayer layer];
                mask.frame = win.bounds;
                mask.fillRule = kCAFillRuleEvenOdd;
                mask.path = outerPath.CGPath;
                fullSnap.layer.mask = mask;
                [win addSubview:fullSnap];
            }

            UIView *lcdClipContainer = [[UIView alloc] initWithFrame:lcdFrame];
            lcdClipContainer.layer.cornerRadius = 8.0;
            lcdClipContainer.clipsToBounds = YES;
            lcdClipContainer.backgroundColor = [UIColor clearColor];
            [win addSubview:lcdClipContainer];

            UIView *snap = [lcd snapshotViewAfterScreenUpdates:NO];
            if (snap) {
                snap.frame = lcdClipContainer.bounds;
                [lcdClipContainer addSubview:snap];
                lcdSnapshot = snap;
            }
        } else if (fullSnap) {
            fullSnap.frame = win.bounds;
            [win addSubview:fullSnap];
        }
        win.hidden = NO;
        gLockPodTransitionWindow = win;
    }

    __block BOOL didCompleteUnlock = NO;
    void (^runLCDUnlockCurtain)(void) = ^{
        UIWindow *win = gLockPodTransitionWindow;
        if (!win) return;
        CGFloat liftDistance = (capturedLcdFrame.size.height > 1.0) ? capturedLcdFrame.size.height : 280.0;
        if (lcdSnapshot) {
            [UIView animateWithDuration:0.32 delay:0.0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
                lcdSnapshot.transform = CGAffineTransformMakeTranslation(0.0, -liftDistance);
            } completion:^(BOOL finished) {
                [UIView animateWithDuration:0.10 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                    win.alpha = 0.0;
                } completion:^(BOOL done) {
                    if (gLockPodTransitionWindow == win) {
                        gLockPodTransitionWindow.hidden = YES;
                        gLockPodTransitionWindow = nil;
                    }
                }];
            }];
        } else {
            [UIView animateWithDuration:0.20 delay:0.0 options:UIViewAnimationOptionCurveEaseOut animations:^{
                win.alpha = 0.0;
            } completion:^(BOOL done) {
                if (gLockPodTransitionWindow == win) {
                    gLockPodTransitionWindow.hidden = YES;
                    gLockPodTransitionWindow = nil;
                }
            }];
        }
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

        LockPodLaunchIPodAppNow();
        // If CoverSheet settled one runloop tick later and deferred initial launch, retry once immediately via Workspace/FBS
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSString *targetBID = LockPodDiscoverIPodBundleID(NULL);
            if (!LockPodIsIPodFrontmost(targetBID)) {
                Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
                SEL defaultWsSel = NSSelectorFromString(@"defaultWorkspace");
                SEL openSel = NSSelectorFromString(@"openApplicationWithBundleID:");
                if (wsClass && [wsClass respondsToSelector:defaultWsSel]) {
                    id ws = ((id (*)(id, SEL))objc_msgSend)(wsClass, defaultWsSel);
                    if (ws && [ws respondsToSelector:openSel]) {
                        ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, openSel, targetBID);
                    }
                }
            }
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.10 * NSEC_PER_SEC)), dispatch_get_main_queue(), runLCDUnlockCurtain);
    };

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
        overlay = [[LockPodLockScreenView alloc] initWithFrame:hostView.bounds];
        overlay.tag = kLockPodOverlayTag;
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        __weak LockPodLockScreenView *weakOverlay = overlay;
        overlay.onUnlockRequest = ^{
            LockPodUnlockAndOpenIPodApp(weakOverlay);
        };
        [hostView addSubview:overlay];
    }
    overlay.frame = hostView.bounds;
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
    UIView *overlay = [self.view viewWithTag:kLockPodOverlayTag];
    if (overlay && self.view.subviews.lastObject != overlay) {
        overlay.frame = self.view.bounds;
        [self.view bringSubviewToFront:overlay];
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

static void LockPodDarwinThemeChangedCallback(CFNotificationCenterRef center, void *observer, CFNotificationName name, const void *object, CFDictionaryRef userInfo) {
    NSString *notifName = (__bridge NSString *)name;
    if ([notifName isEqualToString:@"com.local.ipod.sleepTimerDidChange"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:@"LockPodSleepTimerDidChangeNotification" object:nil];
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
        [[NSNotificationCenter defaultCenter] postNotificationName:@"LockPodAppThemeDidChangeNotification" object:nil];
    });
}

__attribute__((constructor))
static void LockPodInit(void) {
    @autoreleasepool {
        CFNotificationCenterRef darwinCenter = CFNotificationCenterGetDarwinNotifyCenter();
        NSArray<NSString *> *syncNames = @[
            @"com.local.ipod.themeDidChange",
            @"com.local.ipod.sleepTimerDidChange",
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
    }
}
