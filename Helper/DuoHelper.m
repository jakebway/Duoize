// DuoHelper: a small library Duoize adds to apps that need more than a new version label. It does up to two jobs,
// switched on in the app's Info.plist under "Duoize":
//
//   Scenes  iOS refuses to launch an app that says it was built for iOS 27 but doesn't use "scenes" (Apple's newer way of
//           owning windows). This gives an older app one scene, puts its windows in it, and passes on every event the
//           app used to get directly (opened, closed, links, shortcuts).
//   Screen  Older code asks UIScreen how big the screen is, and on an open iPhone Duo that still answers with the small
//           outer screen. This answers with the size the app really has. Only the app's own code gets the new answer;
//           Apple's frameworks keep the original.
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

static BOOL scenesOn;                               // we are providing the scene
static __weak UIWindowScene *theScene;
static NSMutableOrderedSet<UIWindow *> *waiting;            // windows shown before the scene existed, in order of appearance
static __weak UIWindow *waitingKey;                 // the one that asked to be the key window
static UIWindow *storyboardWindow;                  // the main storyboard's window (iOS used to make it)
static CGRect (*screenBounds)(id, SEL);

#define LOG(...) NSLog(@"[DuoHelper] " __VA_ARGS__)

#pragma mark - Small tools

static IMP swap(Class cls, SEL sel, IMP replacement) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NULL;
    IMP original = method_getImplementation(m);
    // An inherited method is overridden in this class only, so the parent class keeps its own.
    class_replaceMethod(cls, sel, replacement, method_getTypeEncoding(m));
    return original;
}

/// True for code that ships with iOS.
static BOOL systemPath(const char *path) {
    return path && (strncmp(path, "/System/", 8) == 0 || strncmp(path, "/usr/lib/", 9) == 0 || strstr(path, "/RuntimeRoot/"));
}

/// The app's own windows, not the ones iOS makes for the keyboard and so on.
static BOOL isAppWindow(UIWindow *w) {
    return [w class] == [UIWindow class] || !systemPath(class_getImageName([w class]));
}

static id<UIApplicationDelegate> appDelegate(void) { return UIApplication.sharedApplication.delegate; }

#pragma mark - Windows

static char fillsKey;

/// Windows made as big as the screen follow the scene's size from then on.
static void fit(UIWindow *w, UIWindowScene *scene) {
    if (objc_getAssociatedObject(w, &fillsKey)) w.frame = scene.coordinateSpace.bounds;
}

static void place(UIWindow *w, UIWindowScene *scene) {
    if (w.windowScene) return;
    CGSize size = w.bounds.size, screen = screenBounds ? screenBounds(UIScreen.mainScreen, @selector(bounds)).size : UIScreen.mainScreen.bounds.size;
    CGSize now = scene.coordinateSpace.bounds.size;
    BOOL fills = CGSizeEqualToSize(size, CGSizeZero) || CGSizeEqualToSize(size, screen) || CGSizeEqualToSize(size, now)
              || CGSizeEqualToSize(size, CGSizeMake(screen.height, screen.width));
    if (fills) objc_setAssociatedObject(w, &fillsKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    w.windowScene = scene;
    fit(w, scene);
}

static void (*setHidden)(id, SEL, BOOL);
static void windowSetHidden(UIWindow *w, SEL sel, BOOL hidden) {
    if (scenesOn && !w.windowScene && isAppWindow(w)) {
        if (theScene && !hidden) place(w, theScene);
        else if (!theScene) { if (hidden) [waiting removeObject:w]; else [waiting addObject:w]; }
    }
    setHidden(w, sel, hidden);
}

static void (*makeKeyAndVisible)(id, SEL);
static void windowMakeKeyAndVisible(UIWindow *w, SEL sel) {
    if (scenesOn && !w.windowScene && isAppWindow(w)) {
        if (theScene) place(w, theScene);
        else { [waiting addObject:w]; waitingKey = w; }
    }
    makeKeyAndVisible(w, sel);
}

#pragma mark - Launch

/// What iOS did for older apps before calling didFinishLaunching: load the main storyboard (or nib) into a window.
static void loadMainInterface(id<UIApplicationDelegate> delegate) {
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    NSString *storyboard = info[@"UIMainStoryboardFile"], *nib = info[@"NSMainNibFile"];
    if (storyboard.length) {
        UIViewController *root = [[UIStoryboard storyboardWithName:storyboard bundle:nil] instantiateInitialViewController];
        if (!root) return;
        UIWindow *w = [delegate respondsToSelector:@selector(window)] ? delegate.window : nil;
        if (!w) w = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
        w.rootViewController = root;
        if ([delegate respondsToSelector:@selector(setWindow:)]) delegate.window = w;
        storyboardWindow = w;
    } else if (nib.length && [NSBundle.mainBundle pathForResource:nib ofType:@"nib"]) {
        [NSBundle.mainBundle loadNibNamed:nib owner:UIApplication.sharedApplication options:nil];
    }
}

static void prepareDelegate(id delegate) {
    static NSMutableSet *done;
    if (!done) done = [NSMutableSet set];
    Class cls = object_getClass(delegate);
    if (!delegate || [done containsObject:NSStringFromClass(cls)]) return;
    [done addObject:NSStringFromClass(cls)];

    // An app that sets up scenes in code doesn't need us.
    if ([delegate respondsToSelector:@selector(application:configurationForConnectingSceneSession:options:)]) {
        scenesOn = NO;
        LOG("the app brings its own scenes, standing aside");
        return;
    }
    SEL sel = @selector(application:didFinishLaunchingWithOptions:);
    Method m = class_getInstanceMethod(cls, sel);
    BOOL (*original)(id, SEL, UIApplication *, NSDictionary *) = m ? (void *)method_getImplementation(m) : NULL;
    IMP replacement = imp_implementationWithBlock(^BOOL(id self, UIApplication *app, NSDictionary *options) {
        static BOOL loaded;
        if (!loaded) { loaded = YES; loadMainInterface(self); }
        return original ? original(self, sel, app, options) : YES;
    });
    class_replaceMethod(cls, sel, replacement, m ? method_getTypeEncoding(m) : "B32@0:8@16@24");
}

static void (*setDelegate)(id, SEL, id);
static void applicationSetDelegate(UIApplication *app, SEL sel, id delegate) {
    if (scenesOn) prepareDelegate(delegate);
    setDelegate(app, sel, delegate);
}

#pragma mark - The scene

@interface DuoHelperSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation DuoHelperSceneDelegate {
    BOOL launched;
}

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    UIWindowScene *ws = (UIWindowScene *)scene;
    theScene = ws;

    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    if (storyboardWindow && ![waiting containsObject:storyboardWindow]) [windows addObject:storyboardWindow];
    [windows addObjectsFromArray:waiting.array];
    UIWindow *main = [appDelegate() respondsToSelector:@selector(window)] ? appDelegate().window : nil;
    if (main && ![windows containsObject:main] && main.rootViewController) [windows addObject:main];
    UIWindow *key = waitingKey ?: storyboardWindow ?: main ?: windows.firstObject;
    // After its scene goes away and comes back (iOS can do that in the background), the windows need placing again.
    for (UIWindow *w in windows) {
        if (w.windowScene && w.windowScene != ws) w.windowScene = nil;
        place(w, ws);
        setHidden(w, @selector(setHidden:), YES);
        setHidden(w, @selector(setHidden:), NO);
    }
    if (key) makeKeyAndVisible(key, @selector(makeKeyAndVisible));
    [waiting removeAllObjects];
    waitingKey = nil;
    storyboardWindow = nil;
    self.window = key;
    LOG("scene ready, %lu window(s), %@", (unsigned long)windows.count, NSStringFromCGSize(ws.coordinateSpace.bounds.size));

    // Things the app was opened with.
    if (options.URLContexts.count) [self scene:scene openURLContexts:options.URLContexts];
    for (NSUserActivity *a in options.userActivities) [self scene:scene continueUserActivity:a];
    if (options.shortcutItem) [self windowScene:ws performActionForShortcutItem:options.shortcutItem completionHandler:^(BOOL ok) {}];
}

- (void)windowScene:(UIWindowScene *)scene didUpdateCoordinateSpace:(id<UICoordinateSpace>)old
    interfaceOrientation:(UIInterfaceOrientation)orientation traitCollection:(UITraitCollection *)traits {
    for (UIWindow *w in scene.windows) fit(w, scene);
}

- (void)sceneDidDisconnect:(UIScene *)scene {
    if (scene != theScene) return;
    for (UIWindow *w in theScene.windows) if (isAppWindow(w)) [waiting addObject:w];
    waitingKey = self.window;
    theScene = nil;
}

// Events iOS now sends to the scene instead of the app.

- (void)sceneDidBecomeActive:(UIScene *)scene {
    if ([appDelegate() respondsToSelector:@selector(applicationDidBecomeActive:)]) [appDelegate() applicationDidBecomeActive:UIApplication.sharedApplication];
}

- (void)sceneWillResignActive:(UIScene *)scene {
    if ([appDelegate() respondsToSelector:@selector(applicationWillResignActive:)]) [appDelegate() applicationWillResignActive:UIApplication.sharedApplication];
}

- (void)sceneWillEnterForeground:(UIScene *)scene {
    if (!launched) { launched = YES; return; }            // older apps never got this one at launch
    if ([appDelegate() respondsToSelector:@selector(applicationWillEnterForeground:)]) [appDelegate() applicationWillEnterForeground:UIApplication.sharedApplication];
}

- (void)sceneDidEnterBackground:(UIScene *)scene {
    if ([appDelegate() respondsToSelector:@selector(applicationDidEnterBackground:)]) [appDelegate() applicationDidEnterBackground:UIApplication.sharedApplication];
}

- (void)scene:(UIScene *)scene openURLContexts:(NSSet<UIOpenURLContext *> *)contexts {
    id d = appDelegate();
    UIApplication *app = UIApplication.sharedApplication;
    for (UIOpenURLContext *c in contexts) {
        NSString *source = c.options.sourceApplication;
        if ([d respondsToSelector:@selector(application:openURL:options:)]) {
            NSMutableDictionary *o = [NSMutableDictionary dictionary];
            o[UIApplicationOpenURLOptionsSourceApplicationKey] = source;
            o[UIApplicationOpenURLOptionsAnnotationKey] = c.options.annotation;
            o[UIApplicationOpenURLOptionsOpenInPlaceKey] = @(c.options.openInPlace);
            [d application:app openURL:c.URL options:o];
            continue;
        }
        SEL older = NSSelectorFromString(@"application:openURL:sourceApplication:annotation:"), oldest = NSSelectorFromString(@"application:handleOpenURL:");
        if ([d respondsToSelector:older]) ((BOOL (*)(id, SEL, id, id, id, id))objc_msgSend)(d, older, app, c.URL, source, c.options.annotation);
        else if ([d respondsToSelector:oldest]) ((BOOL (*)(id, SEL, id, id))objc_msgSend)(d, oldest, app, c.URL);
    }
}

- (void)scene:(UIScene *)scene willContinueUserActivityWithType:(NSString *)type {
    if ([appDelegate() respondsToSelector:@selector(application:willContinueUserActivityWithType:)]) [appDelegate() application:UIApplication.sharedApplication willContinueUserActivityWithType:type];
}

- (void)scene:(UIScene *)scene continueUserActivity:(NSUserActivity *)activity {
    if ([appDelegate() respondsToSelector:@selector(application:continueUserActivity:restorationHandler:)])
        [appDelegate() application:UIApplication.sharedApplication continueUserActivity:activity restorationHandler:^(NSArray<id<UIUserActivityRestoring>> *objects) {}];
}

- (void)scene:(UIScene *)scene didFailToContinueUserActivityWithType:(NSString *)type error:(NSError *)error {
    if ([appDelegate() respondsToSelector:@selector(application:didFailToContinueUserActivityWithType:error:)])
        [appDelegate() application:UIApplication.sharedApplication didFailToContinueUserActivityWithType:type error:error];
}

- (void)windowScene:(UIWindowScene *)scene performActionForShortcutItem:(UIApplicationShortcutItem *)item completionHandler:(void (^)(BOOL))done {
    if ([appDelegate() respondsToSelector:@selector(application:performActionForShortcutItem:completionHandler:)])
        [appDelegate() application:UIApplication.sharedApplication performActionForShortcutItem:item completionHandler:done];
    else done(NO);
}

@end

#pragma mark - Screen size

static CGRect lastBounds;

static CGRect appScreenBounds(UIScreen *screen, SEL sel) {
    void *caller = __builtin_return_address(0);
    CGRect real = screenBounds(screen, sel);
    Dl_info where;
    if (dladdr(caller, &where) && systemPath(where.dli_fname)) return real;
    if (![NSThread isMainThread]) return CGRectIsEmpty(lastBounds) ? real : lastBounds;
    UIWindowScene *scene = theScene;
    if (!scene) {
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if (![s isKindOfClass:UIWindowScene.class] || ![s.session.role isEqualToString:UIWindowSceneSessionRoleApplication]) continue;
            if (!scene || s.activationState == UISceneActivationStateForegroundActive) scene = (UIWindowScene *)s;
        }
    }
    CGRect now = scene ? scene.coordinateSpace.bounds : CGRectZero;
    if (CGRectIsEmpty(now)) return real;
    return lastBounds = (CGRect){CGPointZero, now.size};
}

#pragma mark - Start

__attribute__((constructor)) static void start(void) {
    @autoreleasepool {
        NSDictionary *jobs = [NSBundle.mainBundle objectForInfoDictionaryKey:@"Duoize"];
        if (![jobs isKindOfClass:NSDictionary.class]) return;
        if ([jobs[@"Screen"] boolValue]) screenBounds = (void *)swap(UIScreen.class, @selector(bounds), (IMP)appScreenBounds);
        if ([jobs[@"Scenes"] boolValue]) {
            scenesOn = YES;
            waiting = [NSMutableOrderedSet orderedSet];
            setDelegate = (void *)swap(UIApplication.class, @selector(setDelegate:), (IMP)applicationSetDelegate);
            setHidden = (void *)swap(UIWindow.class, @selector(setHidden:), (IMP)windowSetHidden);
            makeKeyAndVisible = (void *)swap(UIWindow.class, @selector(makeKeyAndVisible), (IMP)windowMakeKeyAndVisible);
        }
    }
}
