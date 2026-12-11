// SPDX-License-Identifier: GPL-2.0-or-later

#import <UIKit/UIKit.h>
#include <dlfcn.h>

@interface NSObject (HuskHomeProbe)
- (instancetype)initWithApplicationWithBundleIdentifier:(NSString *)identifier;
- (void)setIconModel:(id)model;
- (UIViewController *)rootViewController;
- (void)setContentVisibility:(NSUInteger)visibility;
- (void)setCurrentPageIndexToListDirectlyContainingIcon:(id)icon animated:(BOOL)animated;
- (id)model;
- (NSArray *)icons;
- (void)addIcon:(id)icon;
- (void)removeIcon:(id)icon;
- (void)layoutIconsIfNeededUsingAnimator:(id)animator options:(NSUInteger)options;
@end

static void showFailure(UIViewController *host, NSString *failure) {
    NSLog(@"HuskHomeProbe: %@", failure);
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectInset(host.view.bounds, 24, 0)];
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    label.text = failure;
    label.textColor = UIColor.whiteColor;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    [host.view addSubview:label];
}

static void collectLists(UIView *view, Class listClass, NSMutableArray<UIView *> *lists) {
    if ([view isKindOfClass:listClass]) [lists addObject:view];
    for (UIView *child in view.subviews) collectLists(child, listClass, lists);
}

@interface ProbeSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) id iconManager;
@end

@implementation ProbeSceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    UIViewController *host = [UIViewController new];
    host.view.backgroundColor = [UIColor colorWithRed:0.05 green:0.06 blue:0.10 alpha:1];
    self.window.rootViewController = host;
    [self.window makeKeyAndVisible];

    const char *path = "/System/Library/PrivateFrameworks/SpringBoardHome.framework/SpringBoardHome";
    NSLog(@"HuskHomeProbe: loading SpringBoardHome");
    if (!dlopen(path, RTLD_NOW | RTLD_LOCAL)) {
        showFailure(host, [NSString stringWithFormat:@"SpringBoardHome did not load: %s", dlerror()]);
        return;
    }
    NSLog(@"HuskHomeProbe: loaded SpringBoardHome");
    Class iconClass = NSClassFromString(@"SBHApplicationIcon");
    Class listClass = NSClassFromString(@"SBIconListView");
    id model = [NSClassFromString(@"SBHIconModel") new];
    id manager = [NSClassFromString(@"SBHIconManager") new];
    if (!model || !listClass || ![manager respondsToSelector:@selector(setIconModel:)] ||
        ![manager respondsToSelector:@selector(rootViewController)] ||
        ![manager respondsToSelector:@selector(setContentVisibility:)] ||
        ![iconClass instancesRespondToSelector:@selector(initWithApplicationWithBundleIdentifier:)]) {
        showFailure(host, @"SpringBoardHome loaded, but the expected icon APIs are unavailable.");
        return;
    }
    self.iconManager = manager;
    [manager setIconModel:model];
    [manager setContentVisibility:1];
    UIViewController *folder = [manager rootViewController];
    if (![folder respondsToSelector:@selector(setCurrentPageIndexToListDirectlyContainingIcon:animated:)]) {
        showFailure(host, @"The root folder controller could not select an icon page.");
        return;
    }

    NSMutableArray *fixtures = [NSMutableArray array];
    for (NSString *identifier in @[@"com.apple.Preferences", @"com.apple.mobilesafari", @"com.apple.CarPlayApp"]) {
        id icon = [[iconClass alloc] initWithApplicationWithBundleIdentifier:identifier];
        if (icon) [fixtures addObject:icon];
    }
    NSLog(@"HuskHomeProbe: constructed %lu of 3 fixture icons", (unsigned long)fixtures.count);
    if (fixtures.count == 0) {
        showFailure(host, @"No fixed bundle IDs returned an application icon.");
        return;
    }

    [host addChildViewController:folder];
    folder.view.frame = host.view.bounds;
    folder.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    folder.view.userInteractionEnabled = NO;
    folder.view.alpha = 0;
    [host.view addSubview:folder.view];
    [folder didMoveToParentViewController:host];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSMutableArray<UIView *> *lists = [NSMutableArray array];
        collectLists(folder.view, listClass, lists);
        UIView *page = nil;
        for (UIView *list in lists) {
            if (![list respondsToSelector:@selector(model)]) continue;
            id listModel = [(id)list model];
            if (![listModel respondsToSelector:@selector(icons)] ||
                ![listModel respondsToSelector:@selector(addIcon:)] ||
                ![listModel respondsToSelector:@selector(removeIcon:)]) continue;
            if ([list.superview isKindOfClass:UIScrollView.class] && !page) page = list;
            for (id previous in [[listModel icons] copy]) [listModel removeIcon:previous];
        }
        if (![page respondsToSelector:@selector(setContentVisibility:)] ||
            ![page respondsToSelector:@selector(layoutIconsIfNeededUsingAnimator:options:)]) {
            showFailure(host, @"SpringBoardHome did not provide a usable icon list view.");
            return;
        }

        id pageModel = [(id)page model];
        for (id icon in fixtures) [pageModel addIcon:icon];
        [folder setCurrentPageIndexToListDirectlyContainingIcon:fixtures.firstObject animated:NO];
        [(id)page setContentVisibility:1];
        [(id)page layoutIconsIfNeededUsingAnimator:nil options:0];
        folder.view.alpha = 1;
        NSLog(@"HuskHomeProbe: %@ has %lu fixture icons and %lu immediate subviews",
              NSStringFromClass(page.class), (unsigned long)[[pageModel icons] count],
              (unsigned long)page.subviews.count);
    });
}
@end

@interface ProbeAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation ProbeAppDelegate
- (UISceneConfiguration *)application:(UIApplication *)application configurationForConnectingSceneSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    UISceneConfiguration *configuration = [[UISceneConfiguration alloc] initWithName:nil sessionRole:session.role];
    configuration.delegateClass = ProbeSceneDelegate.class;
    return configuration;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(ProbeAppDelegate.class));
    }
}
