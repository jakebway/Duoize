// A stand-in for apps written before scenes: the app delegate owns the window and gets every event.
// Built in three versions: CODE (window made in code), STORY (main storyboard), SCENE (has a scene delegate, but asks UIScreen for sizes).
#import <UIKit/UIKit.h>

static NSString *reportPath(void) { return [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES)[0] stringByAppendingPathComponent:@"report.txt"]; }
static void report(NSString *line) {
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:reportPath()];
    if (!h) { [NSFileManager.defaultManager createFileAtPath:reportPath() contents:nil attributes:nil]; h = [NSFileHandle fileHandleForWritingAtPath:reportPath()]; }
    [h seekToEndOfFile]; [h writeData:[[line stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding]]; [h closeFile];
}

@interface OldController : UIViewController @end
@implementation OldController { UIView *box; UILabel *label; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemIndigoColor;
    box = [UIView new]; box.backgroundColor = UIColor.systemTealColor; [self.view addSubview:box];
    label = [UILabel new]; label.numberOfLines = 0; label.font = [UIFont boldSystemFontOfSize:22]; label.textColor = UIColor.blackColor; [box addSubview:label];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect s = UIScreen.mainScreen.bounds;                                  // the old way: lay out from the screen's size
    box.frame = CGRectInset(s, 14, 14);
    label.frame = CGRectInset(box.bounds, 20, 90);
    NSString *line = [NSString stringWithFormat:@"layout view=%.0fx%.0f screen=%.0fx%.0f safe=%@ key=%d", self.view.bounds.size.width, self.view.bounds.size.height,
                      s.size.width, s.size.height, NSStringFromUIEdgeInsets(self.view.safeAreaInsets), self.view.window.isKeyWindow];
    label.text = [NSString stringWithFormat:@"%@\n%@", NSBundle.mainBundle.bundleIdentifier, line];
    report(line);
}
@end

@interface OldDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation OldDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
    report([NSString stringWithFormat:@"event didFinish window=%d", self.window != nil]);
#ifdef CODE
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [OldController new];
    [self.window makeKeyAndVisible];
#endif
    return YES;
}
- (void)applicationDidBecomeActive:(UIApplication *)a { report(@"event active"); }
- (void)applicationWillResignActive:(UIApplication *)a { report(@"event resign"); }
- (void)applicationDidEnterBackground:(UIApplication *)a { report(@"event background"); }
- (void)applicationWillEnterForeground:(UIApplication *)a { report(@"event foreground"); }
- (BOOL)application:(UIApplication *)a openURL:(NSURL *)u options:(NSDictionary *)o { report([@"event url " stringByAppendingString:u.absoluteString]); return YES; }
@end

#ifdef SCENE
@interface OldSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation OldSceneDelegate
- (void)scene:(UIScene *)s willConnectToSession:(UISceneSession *)x options:(UISceneConnectionOptions *)o {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)s];
    self.window.rootViewController = [OldController new];
    [self.window makeKeyAndVisible];
}
@end
#endif

int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"OldDelegate"); } }
