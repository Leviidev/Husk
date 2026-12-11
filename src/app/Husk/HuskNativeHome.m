// SPDX-License-Identifier: GPL-2.0-or-later

#import "HuskNativeHome.h"
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>

@implementation HuskNativeHomeTile
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title artwork:(UIImage *)artwork {
    if (!(self = [super init])) return nil;
    _identifier = [identifier copy];
    _title = [title copy];
    _artwork = artwork;
    return self;
}
@end

@interface NSObject (HuskNativeHome)
- (instancetype)initWithLeafIdentifier:(NSString *)identifier applicationBundleID:(NSString *)bundleID;
- (instancetype)initWithStore:(id)store applicationDataSource:(nullable id)source;
- (nullable id)applicationDataSource;
- (void)setIconModel:(id)model;
- (void)setContentVisibility:(NSUInteger)visibility;
- (UIViewController *)rootViewController;
- (id)rootFolder;
- (id)dock;
- (NSInteger)listCount;
- (id)listAtIndex:(NSInteger)index;
- (id)insertEmptyListAtIndex:(NSInteger)index;
- (void)removeLastList;
- (void)setRequiredTrailingEmptyListCount:(NSInteger)count;
- (NSArray *)icons;
- (id)addIcon:(id)icon;
- (void)removeIcon:(id)icon;
- (void)setTodayViewPageHidden:(BOOL)hidden;
- (void)setTrailingCustomViewPageHidden:(BOOL)hidden;
- (UIView *)dockView;
- (UIView *)dockListView;
- (CGFloat)dockHeight;
- (void)setCurrentPageIndexToListDirectlyContainingIcon:(id)icon animated:(BOOL)animated;
- (void)layoutIconsIfNeededUsingAnimator:(nullable id)animator options:(NSUInteger)options;
- (UIView *)iconImageView;
- (id)icon;
- (instancetype)initWithIconView:(UIView *)iconView location:(CGPoint)location;
- (void)setEditing:(BOOL)editing animated:(BOOL)animated;
- (BOOL)isEditing;
@end

typedef struct {
    CGSize size;
    CGFloat scale;
    CGFloat cornerRadius;
} HuskIconImageInfo;

static BOOL managerIsEditing(id manager);
static Class tileClass;
static Class managerClass;
static Class listClass;
static Class embeddedRootClass;
static Class embeddedDockClass;
static BOOL homeEditingAvailable;
static char tileKey;
static char homeKey;
static char tileHomeKey;
static char dockHeightKey;

static id iconForView(id view) {
    return [view respondsToSelector:@selector(icon)] ? [view icon] : nil;
}

static HuskNativeHomeTile *tileForView(id view) {
    id icon = iconForView(view);
    return icon ? objc_getAssociatedObject(icon, &tileKey) : nil;
}

static BOOL isFolderView(id view) {
    return [iconForView(view) isKindOfClass:NSClassFromString(@"SBFolderIcon")];
}

@interface HuskWeakHome : NSObject
@property (nonatomic, weak) HuskNativeHomeController *home;
@end

@implementation HuskWeakHome
@end

@interface HuskNativeHomeMenu : NSObject
@property (nonatomic, weak) HuskNativeHomeController *home;
- (CGRect)imageFrame:(UIView *)view;
- (BOOL)openIconView:(UIView *)view;
@end

@interface HuskNativeHomeController ()
@property (nonatomic, strong) id manager;
@property (nonatomic, strong) UIViewController *folder;
@property (nonatomic, strong) HuskNativeHomeMenu *menu;
@property (nonatomic, copy, nullable) NSArray<NSArray<HuskNativeHomeTile *> *> *pendingPages;
@property (nonatomic, copy) NSArray<HuskNativeHomeTile *> *pendingDock;
@property (nonatomic) BOOL updateScheduled;
@property (nonatomic) BOOL failed;
@property (nonatomic, copy) NSString *lastStatusBarReport;
@property (nonatomic, copy) NSString *lastLaunched;
@property (nonatomic) NSTimeInterval lastLaunchedAt;
- (BOOL)openTile:(HuskNativeHomeTile *)tile frame:(CGRect)frame;
- (void)setHomeEditing:(BOOL)editing;
@end

@implementation HuskNativeHomeMenu
- (CGRect)imageFrame:(UIView *)view {
    UIView *image = [view respondsToSelector:@selector(iconImageView)] ? [(id)view iconImageView] : view;
    return [image convertRect:image.bounds toView:nil];
}

- (BOOL)openIconView:(UIView *)view {
    HuskNativeHomeTile *tile = tileForView(view);
    if (!tile) return NO;
    [self.home openTile:tile frame:[self imageFrame:view]];
    return YES;
}

- (BOOL)iconViewShouldBeginContextMenuPresentation:(UIView *)view {
    return self.home != nil && !managerIsEditing(self.home.manager);
}

- (UIContextMenuConfiguration *)contextMenuConfigurationForIconView:(UIView *)view atLocation:(CGPoint)location {
    HuskNativeHomeTile *tile = tileForView(view);
    if (!tile) return nil;
    Class contextClass = NSClassFromString(@"SBIconViewContextMenuContext");
    Method initializer = class_getInstanceMethod(contextClass, @selector(initWithIconView:location:));
    if (!initializer || strcmp(method_getTypeEncoding(initializer), "@40@0:8@16{CGPoint=dd}24") != 0) return nil;
    id<NSCopying> context = [[contextClass alloc] initWithIconView:view location:location];
    if (![(id)context respondsToSelector:@selector(identifier)] ||
        ![(id)context conformsToProtocol:@protocol(NSCopying)]) return nil;
    CGRect frame = [self imageFrame:view];
    __weak HuskNativeHomeController *home = self.home;
    return [UIContextMenuConfiguration configurationWithIdentifier:context previewProvider:nil
        actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggestedActions) {
            HuskNativeHomeController *owner = home;
            if (!owner) return nil;
            NSMutableArray *actions = [NSMutableArray array];
            if (owner.menuItems) [actions addObjectsFromArray:owner.menuItems(tile.identifier, frame)];
            if (homeEditingAvailable) {
                [actions addObject:[UIAction actionWithTitle:NSLocalizedString(@"Edit Home Screen", nil)
                    image:[UIImage systemImageNamed:@"square.grid.2x2"] identifier:nil handler:^(__kindof UIAction *action) {
                        dispatch_async(dispatch_get_main_queue(), ^{ [home setHomeEditing:YES]; });
                    }]];
            }
            return actions.count ? [UIMenu menuWithChildren:actions] : nil;
        }];
}

- (UIView *)containerViewForPresentingContextMenuForIconView:(UIView *)view { return self.home.view; }
- (UIView *)previewTargetContainerViewForIconView:(UIView *)view { return self.home.view; }
@end

static id titleForTile(id icon, SEL selector) {
    return [objc_getAssociatedObject(icon, &tileKey) title];
}

static id titleAtLocation(id icon, SEL selector, id location) {
    return titleForTile(icon, selector);
}

static BOOL tileIsAvailable(id icon, SEL selector) { return YES; }
/// Where an icon's view is, so a launch can grow out of the tile that was tapped.
static UIView *viewForIcon(UIView *root, id icon) {
    id candidate = [root respondsToSelector:@selector(icon)] ? [(id)root icon] : nil;
    if (candidate == icon) return root;
    for (UIView *child in root.subviews) {
        UIView *match = viewForIcon(child, icon);
        if (match) return match;
    }
    return nil;
}

static void launchTile(id icon, SEL selector, id location, id context, BOOL performs) {
    HuskNativeHomeTile *tile = objc_getAssociatedObject(icon, &tileKey);
    HuskWeakHome *owner = tile ? objc_getAssociatedObject(icon, &tileHomeKey) : nil;
    HuskNativeHomeController *home = owner.home;
    if (!tile || !home) {
        NSLog(@"Husk native home: launch of an icon Husk does not own");
        return;
    }
    UIView *view = viewForIcon(home.view, icon);
    CGRect frame = view ? [view convertRect:view.bounds toView:nil] : CGRectZero;
    NSLog(@"Husk native home: %@ launch %@ frame %@", performs ? @"perform" : @"view", tile.identifier,
          NSStringFromCGRect(frame));
    [home openTile:tile frame:frame];
}

static BOOL performLaunchOfTile(id icon, SEL selector, id location, id context) {
    launchTile(icon, selector, location, context, YES);
    return YES;
}

static void viewLaunchOfTile(id icon, SEL selector, id location, id context) {
    launchTile(icon, selector, location, context, NO);
}

static CALayer *layerForTile(id icon, SEL selector, HuskIconImageInfo info, id traits, id context, NSUInteger options) {
    UIImage *image = [objc_getAssociatedObject(icon, &tileKey) artwork];
    CALayer *layer = [CALayer layer];
    layer.contents = (__bridge id)image.CGImage;
    layer.contentsScale = image.scale;
    layer.contentsGravity = kCAGravityResizeAspectFill;
    layer.frame = (CGRect){CGPointZero, info.size};
    return layer;
}

/// The same launch funnel, reached through the icon manager: it is the icon
/// model's delegate, so a tap Apple hands to the model arrives here.
static void launchIconFromModel(id manager, SEL selector, id model, id icon, id location, id context) {
    HuskNativeHomeTile *tile = objc_getAssociatedObject(icon, &tileKey);
    HuskWeakHome *owner = tile ? objc_getAssociatedObject(icon, &tileHomeKey) : nil;
    if (tile && owner.home) {
        [owner.home openTile:tile frame:CGRectZero];
        return;
    }
    struct objc_super parent = { manager, class_getSuperclass(managerClass) };
    ((void (*)(struct objc_super *, SEL, id, id, id, id))objc_msgSendSuper)(&parent, selector, model, icon, location, context);
}

static void openTile(id manager, SEL selector, UIView *view) {
    HuskNativeHomeMenu *menu = objc_getAssociatedObject(manager, &homeKey);
    if ([menu openIconView:view] || !isFolderView(view)) return;
    struct objc_super parent = { manager, class_getSuperclass(managerClass) };
    ((void (*)(struct objc_super *, SEL, UIView *))objc_msgSendSuper)(&parent, selector, view);
}

static void openTileWithModifiers(id manager, SEL selector, UIView *view, NSInteger flags) {
    HuskNativeHomeMenu *menu = objc_getAssociatedObject(manager, &homeKey);
    if ([menu openIconView:view] || !isFolderView(view)) return;
    struct objc_super parent = { manager, class_getSuperclass(managerClass) };
    ((void (*)(struct objc_super *, SEL, UIView *, NSInteger))objc_msgSendSuper)(&parent, selector, view, flags);
}

static id menuForTile(id manager, SEL selector, id view) {
    if (tileForView(view)) return objc_getAssociatedObject(manager, &homeKey);
    if (!isFolderView(view)) return nil;
    struct objc_super parent = { manager, class_getSuperclass(managerClass) };
    return ((id (*)(struct objc_super *, SEL, id))objc_msgSendSuper)(&parent, selector, view);
}

static BOOL showCloseBox(id manager, SEL selector, id view) { return NO; }

static void keepExistingPages(id root, NSInteger pageCount) {
    if ([root respondsToSelector:@selector(setRequiredTrailingEmptyListCount:)])
        [root setRequiredTrailingEmptyListCount:0];
    if (![root respondsToSelector:@selector(listAtIndex:)] || ![root respondsToSelector:@selector(removeLastList)]) return;
    for (NSInteger count = [root listCount]; count > pageCount; count = [root listCount]) {
        id list = [root listAtIndex:count - 1];
        if (![list respondsToSelector:@selector(icons)] || [[list icons] count] != 0) break;
        [root removeLastList];
        if ([root listCount] >= count) break;
    }
}

static void setEditing(id manager, SEL selector, BOOL editing, BOOL animated) {
    HuskNativeHomeMenu *menu = objc_getAssociatedObject(manager, &homeKey);
    id root = editing && menu.home ? [manager rootFolder] : nil;
    NSInteger pageCount = [root respondsToSelector:@selector(listCount)] ? [root listCount] : 0;
    struct objc_super parent = { manager, class_getSuperclass(managerClass) };
    ((void (*)(struct objc_super *, SEL, BOOL, BOOL))objc_msgSendSuper)(&parent, selector, editing, animated);
    if (pageCount > 0) keepExistingPages(root, pageCount);
}

static BOOL addOverride(Class child, Class base, NSString *name, const char *encoding, IMP imp) {
    SEL selector = NSSelectorFromString(name);
    Method method = class_getInstanceMethod(base, selector);
    if (!method) {
        NSLog(@"Husk native home: %@ is no longer on %@", name, NSStringFromClass(base));
        return NO;
    }
    const char *actual = method_getTypeEncoding(method);
    if (strcmp(actual, encoding) != 0) {
        NSLog(@"Husk native home: refusing %@ with ABI %s; expected %s",
              name, actual, encoding);
        return NO;
    }
    if (!class_addMethod(child, selector, imp, actual)) {
        NSLog(@"Husk native home: %@ could not be overridden", name);
        return NO;
    }
    return YES;
}

/// An override Apple may simply not have on this OS. Its absence is fine and is
/// reported; a signature that changed shape is not, because the compiled
/// callback would then be called with arguments it does not understand.
static BOOL addOptionalOverrideForExisting(Class child, Class base, NSString *name, const char *encoding, IMP imp) {
    SEL selector = NSSelectorFromString(name);
    Method method = class_getInstanceMethod(base, selector);
    if (!method) {
        NSLog(@"Husk native home: %@ is absent from %@", name, NSStringFromClass(base));
        return YES;
    }
    return addOverride(child, base, name, encoding, imp);
}

static BOOL managerIsEditing(id manager) {
    return [manager respondsToSelector:@selector(isEditing)] && [manager isEditing];
}

static CGFloat embeddedDockHeight(UIView *view, SEL selector) {
    struct objc_super parent = { view, class_getSuperclass(object_getClass(view)) };
    CGFloat height = ((CGFloat (*)(struct objc_super *, SEL))objc_msgSendSuper)(&parent, selector);
    return height > 0 ? height : [objc_getAssociatedObject(view, &dockHeightKey) doubleValue];
}

static void layoutEmbeddedDock(UIView *view, SEL selector) {
    struct objc_super parent = { view, class_getSuperclass(embeddedDockClass) };
    ((void (*)(struct objc_super *, SEL))objc_msgSendSuper)(&parent, selector);
    UIView *list = [(id)view dockListView];
    CGRect frame = list.frame;
    CGRect safe = view.safeAreaLayoutGuide.layoutFrame;
    if (CGRectGetHeight(frame) <= 0 && CGRectGetHeight(safe) > 0) {
        frame.origin.y = CGRectGetMinY(safe);
        frame.size.height = CGRectGetHeight(safe);
        list.frame = frame;
        [(id)list layoutIconsIfNeededUsingAnimator:nil options:0];
    }
}

static UIView *descendantOfClass(UIView *view, Class type) {
    if ([view isKindOfClass:type]) return view;
    for (UIView *child in view.subviews) {
        UIView *match = descendantOfClass(child, type);
        if (match) return match;
    }
    return nil;
}

static BOOL fitEmbeddedDock(UIView *root, CGFloat height) {
    root = descendantOfClass(root, NSClassFromString(@"SBRootFolderView"));
    if (height <= 0 || ![root respondsToSelector:@selector(dockView)]) return NO;
    UIView *dock = [(id)root dockView];
    if (object_getClass(root) == embeddedRootClass && object_getClass(dock) == embeddedDockClass) return YES;
    if (![dock isKindOfClass:NSClassFromString(@"SBDockView")] || ![dock respondsToSelector:@selector(dockHeight)]) return NO;
    if (CGRectGetHeight(dock.bounds) > 0 && [(id)dock dockHeight] > 0) return YES;
    if (![dock respondsToSelector:@selector(dockListView)]) return NO;
    Class dockBase = object_getClass(dock);
    Class rootBase = object_getClass(root);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Class rootView = objc_allocateClassPair(rootBase, "HuskHomeRootFolderView", 0);
        Class dockView = objc_allocateClassPair(dockBase, "HuskHomeDockView", 0);
        if (rootView && dockView &&
            addOverride(rootView, rootBase, @"dockHeight", "d16@0:8", (IMP)embeddedDockHeight) &&
            addOverride(rootView, rootBase, @"maxDockHeight", "d16@0:8", (IMP)embeddedDockHeight) &&
            addOverride(dockView, dockBase, @"dockHeight", "d16@0:8", (IMP)embeddedDockHeight) &&
            addOverride(dockView, dockBase, @"layoutSubviews", "v16@0:8", (IMP)layoutEmbeddedDock)) {
            objc_registerClassPair(rootView);
            objc_registerClassPair(dockView);
            embeddedRootClass = rootView;
            embeddedDockClass = dockView;
        } else {
            if (rootView) objc_disposeClassPair(rootView);
            if (dockView) objc_disposeClassPair(dockView);
        }
    });
    if (!embeddedRootClass || class_getSuperclass(embeddedRootClass) != rootBase ||
        class_getSuperclass(embeddedDockClass) != dockBase) return NO;
    objc_setAssociatedObject(root, &dockHeightKey, @(height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(dock, &dockHeightKey, @(height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    object_setClass(root, embeddedRootClass);
    object_setClass(dock, embeddedDockClass);
    [dock setNeedsLayout];
    [root setNeedsLayout];
    [root layoutIfNeeded];
    return YES;
}

static void huskNil(NSString *why) {
    NSLog(@"Husk native home unavailable: %@", why);
}

static BOOL loadNativeHome(void) {
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    if (os.majorVersion < 24) { huskNil(@"iOS before 24"); return NO; }
    if (!dlopen("/System/Library/PrivateFrameworks/SpringBoardHome.framework/SpringBoardHome", RTLD_NOW | RTLD_LOCAL)) {
        huskNil(@"SpringBoardHome.framework did not load");
        return NO;
    }
    Class baseTile = NSClassFromString(@"SBHApplicationIcon");
    Class baseManager = NSClassFromString(@"SBHIconManager");
    listClass = NSClassFromString(@"SBIconListView");
    if (!baseTile || !baseManager || !listClass || !NSClassFromString(@"SBHIconModel") ||
        ![baseTile instancesRespondToSelector:@selector(initWithLeafIdentifier:applicationBundleID:)] ||
        ![listClass instancesRespondToSelector:@selector(layoutIconsIfNeededUsingAnimator:options:)] ||
        ![listClass instancesRespondToSelector:@selector(setContentVisibility:)]) {
        huskNil([NSString stringWithFormat:@"SpringBoardHome classes or selectors missing (SBHApplicationIcon=%@ SBHIconManager=%@ SBIconListView=%@ SBHIconModel=%@)",
                 baseTile, baseManager, listClass, NSClassFromString(@"SBHIconModel")]);
        return NO;
    }

    Class tile = objc_allocateClassPair(baseTile, "HuskHomeLibraryIcon", 0);
    Class manager = objc_allocateClassPair(baseManager, "HuskHomeIconManager", 0);
    BOOL canEdit = class_getInstanceMethod(baseManager, @selector(setEditing:animated:)) != NULL;
    if (!canEdit) NSLog(@"Husk native home: setEditing:animated: is absent; edit mode is off");
    if (!tile || !manager ||
        !addOverride(tile, baseTile, @"displayName", "@16@0:8", (IMP)titleForTile) ||
        !addOverride(tile, baseTile, @"displayNameForLocation:", "@24@0:8@16", (IMP)titleAtLocation) ||
        !addOverride(tile, baseTile, @"hasIconImage", "B16@0:8", (IMP)tileIsAvailable) ||
        !addOverride(tile, baseTile, @"isLaunchEnabled", "B16@0:8", (IMP)tileIsAvailable) ||
        !addOverride(tile, baseTile, @"performLaunchFromLocation:context:", "B32@0:8@16@24", (IMP)performLaunchOfTile) ||
        !addOverride(tile, baseTile, @"makeIconLayerNativelyOrFromImageIfNecessaryWithInfo:traitCollection:context:options:",
                     "@72@0:8{SBIconImageInfo={CGSize=dd}dd}16@48@56Q64", (IMP)layerForTile) ||
        !addOptionalOverrideForExisting(manager, baseManager, @"iconModel:launchIcon:fromLocation:context:",
                                        "v48@0:8@16@24@32@40", (IMP)launchIconFromModel) ||
        !addOptionalOverrideForExisting(tile, baseTile, @"launchFromLocation:context:",
                                        "v32@0:8@16@24", (IMP)viewLaunchOfTile) ||
        !addOverride(manager, baseManager, @"iconTapped:", "v24@0:8@16", (IMP)openTile) ||
        !addOverride(manager, baseManager, @"iconTapped:modifierFlags:", "v32@0:8@16q24", (IMP)openTileWithModifiers) ||
        !addOverride(manager, baseManager, @"contextMenuDelegateForIconView:", "@24@0:8@16", (IMP)menuForTile) ||
        !addOverride(manager, baseManager, @"iconShouldAllowCloseBoxTap:", "B24@0:8@16", (IMP)showCloseBox) ||
        (canEdit && !addOverride(manager, baseManager, @"setEditing:animated:", "v24@0:8B16B20", (IMP)setEditing))) {
        if (tile) objc_disposeClassPair(tile);
        if (manager) objc_disposeClassPair(manager);
        huskNil(@"a SpringBoardHome method could not be overridden");
        return NO;
    }
    objc_registerClassPair(tile);
    objc_registerClassPair(manager);
    tileClass = tile;
    managerClass = manager;
    homeEditingAvailable = canEdit;
    return YES;
}

static BOOL replaceIcons(id list, NSArray<HuskNativeHomeTile *> *tiles, HuskNativeHomeController *home) {
    if (![list respondsToSelector:@selector(icons)] || ![list respondsToSelector:@selector(removeIcon:)] ||
        ![list respondsToSelector:@selector(addIcon:)]) return NO;
    for (id icon in [[list icons] copy]) [list removeIcon:icon];
    for (HuskNativeHomeTile *tile in tiles) {
        NSString *identifier = [@"org.husk.home." stringByAppendingString:tile.identifier];
        id icon = [[tileClass alloc] initWithLeafIdentifier:identifier applicationBundleID:identifier];
        if (!icon) return NO;
        objc_setAssociatedObject(icon, &tileKey, tile, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        HuskWeakHome *owner = [HuskWeakHome new];
        owner.home = home;
        objc_setAssociatedObject(icon, &tileHomeKey, owner, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [list addIcon:icon];
    }
    return [[list icons] count] == tiles.count;
}

static void updateListViews(UIView *view) {
    if ([view isKindOfClass:listClass]) {
        [(id)view setContentVisibility:1];
        [(id)view layoutIconsIfNeededUsingAnimator:nil options:0];
    }
    for (UIView *child in [view.subviews copy]) updateListViews(child);
}

static UIImage *applicationIcon(NSString *bundleIdentifier, CGFloat scale) {
    SEL selector = NSSelectorFromString(@"_applicationIconImageForBundleIdentifier:format:scale:");
    NSMethodSignature *signature = [UIImage methodSignatureForSelector:selector];
    if (signature.numberOfArguments != 5 || signature.methodReturnType[0] != '@' ||
        [signature getArgumentTypeAtIndex:2][0] != '@') return nil;
    char formatType = [signature getArgumentTypeAtIndex:3][0];
    char scaleType = [signature getArgumentTypeAtIndex:4][0];
    if (!strchr("iIqQ", formatType) || !strchr("fd", scaleType)) return nil;
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:signature];
    invocation.target = UIImage.class;
    invocation.selector = selector;
    NSInteger format = 2;
    int compactFormat = (int)format;
    float compactScale = (float)scale;
    [invocation setArgument:&bundleIdentifier atIndex:2];
    [invocation setArgument:formatType == 'i' || formatType == 'I' ? (void *)&compactFormat : (void *)&format atIndex:3];
    [invocation setArgument:scaleType == 'f' ? (void *)&compactScale : (void *)&scale atIndex:4];
    [invocation invoke];
    __unsafe_unretained id value = nil;
    [invocation getReturnValue:&value];
    return [value isKindOfClass:UIImage.class] ? value : nil;
}

@implementation HuskNativeHomeController
+ (UIImage *)systemArtworkForBundleIdentifier:(NSString *)bundleIdentifier pointSize:(CGFloat)pointSize scale:(CGFloat)scale {
    @try {
        UIImage *image = applicationIcon(bundleIdentifier, scale);
        CGImageRef pixels = image.CGImage;
        if (!pixels || !CGImageGetWidth(pixels) || !CGImageGetHeight(pixels)) return nil;
        UIImage *placeholder = applicationIcon(@"org.husk.missing-system-icon", scale);
        if (placeholder && [UIImagePNGRepresentation(image) isEqualToData:UIImagePNGRepresentation(placeholder)]) return nil;
        CGSize size = CGSizeMake(pointSize, pointSize);
        UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
        format.scale = scale;
        return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format]
            imageWithActions:^(UIGraphicsImageRendererContext *context) {
                [image drawInRect:(CGRect){CGPointZero, size}];
            }];
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (instancetype)makeController {
    static BOOL available;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        @try {
            available = loadNativeHome();
        } @catch (NSException *exception) {
            available = NO;
        }
    });
    if (!available) { huskNil(@"SpringBoardHome unusable"); return nil; }
    @try {
        Class modelClass = NSClassFromString(@"SBHIconModel");
        Class storeClass = NSClassFromString(@"SBIconModelMemoryStore");
        if (!storeClass || ![modelClass instancesRespondToSelector:@selector(initWithStore:applicationDataSource:)] ||
            ![modelClass instancesRespondToSelector:@selector(applicationDataSource)]) {
            huskNil([NSString stringWithFormat:@"SBHIconModel/SBIconModelMemoryStore mismatch (store=%@ model=%@)", storeClass, modelClass]);
            return nil;
        }
        id model = [[modelClass alloc] initWithStore:[storeClass new] applicationDataSource:nil];
        if (!model || [model applicationDataSource]) { huskNil(@"SBHIconModel could not be made without an application data source"); return nil; }
        id manager = [managerClass new];
        if (![manager respondsToSelector:@selector(setIconModel:)] || ![manager respondsToSelector:@selector(rootViewController)] ||
            ![manager respondsToSelector:@selector(setContentVisibility:)] || ![manager respondsToSelector:@selector(rootFolder)]) {
            huskNil([NSString stringWithFormat:@"SBHIconManager is missing an expected method (iconModel=%d rootViewController=%d contentVisibility=%d rootFolder=%d)",
                     [manager respondsToSelector:@selector(setIconModel:)], [manager respondsToSelector:@selector(rootViewController)],
                     [manager respondsToSelector:@selector(setContentVisibility:)], [manager respondsToSelector:@selector(rootFolder)]]);
            return nil;
        }
        [manager setIconModel:model];
        [manager setContentVisibility:1];
        UIViewController *folder = [manager rootViewController];
        if (![folder respondsToSelector:@selector(setCurrentPageIndexToListDirectlyContainingIcon:animated:)]) { huskNil(@"the root view controller cannot be paged"); return nil; }
        HuskNativeHomeController *home = [HuskNativeHomeController new];
        home.manager = manager;
        home.folder = folder;
        home.menu = [HuskNativeHomeMenu new];
        home.menu.home = home;
        objc_setAssociatedObject(manager, &homeKey, home.menu, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return home;
    } @catch (NSException *exception) {
        huskNil([NSString stringWithFormat:@"%@ raised %@", exception.name, exception.reason]);
        return nil;
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    [self addChildViewController:self.folder];
    self.folder.view.frame = self.view.bounds;
    self.folder.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.folder.view.hidden = YES;
    [self.view addSubview:self.folder.view];
    [self.folder didMoveToParentViewController:self];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self scheduleUpdate];
    [self reportSystemStatusBarSettled:NO];
}

- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    [self reportSystemStatusBarSettled:NO];
}

- (void)reportSystemStatusBarSettled:(BOOL)settled {
    if (!self.folder.viewIfLoaded || self.folder.viewIfLoaded.hidden) return;
    UIWindow *window = self.viewIfLoaded.window;
    UIStatusBarManager *bar = window.windowScene.statusBarManager;
    if (!bar) return;
    NSString *report = [NSString stringWithFormat:@"hidden=%d style=%ld frame=%@ rootPrefersHidden=%d",
        bar.statusBarHidden, (long)bar.statusBarStyle, NSStringFromCGRect(bar.statusBarFrame),
        window.rootViewController.prefersStatusBarHidden];
    if (settled || ![report isEqualToString:self.lastStatusBarReport]) {
        self.lastStatusBarReport = report;
        NSLog(@"Husk native home: iOS status bar %@%@", report, settled ? @" (settled)" : @"");
    }
}

- (BOOL)openTile:(HuskNativeHomeTile *)tile frame:(CGRect)frame {
    if (!tile) return NO;
    if (managerIsEditing(self.manager)) return NO;
    NSString *last = self.lastLaunched;
    NSTimeInterval since = CACurrentMediaTime() - self.lastLaunchedAt;
    if ([tile.identifier isEqualToString:last] && since < 0.4) return NO;
    self.lastLaunched = tile.identifier;
    self.lastLaunchedAt = CACurrentMediaTime();
    NSLog(@"Husk native home: opening %@", tile.identifier);
    if (!self.onOpen) {
        NSLog(@"Husk native home: no opener for %@", tile.identifier);
        return NO;
    }
    self.onOpen(tile.identifier, frame);
    return YES;
}

- (void)replacePages:(NSArray<NSArray<HuskNativeHomeTile *> *> *)pages dock:(NSArray<HuskNativeHomeTile *> *)dock {
    self.pendingPages = pages;
    self.pendingDock = dock;
    [self scheduleUpdate];
}

- (void)scheduleUpdate {
    if (self.failed || self.updateScheduled || !self.pendingPages || !self.viewIfLoaded.window ||
        CGRectIsEmpty(self.view.bounds)) return;
    self.updateScheduled = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf applyUpdate]; });
}

- (void)applyUpdate {
    self.updateScheduled = NO;
    BOOL wasReady = !self.folder.view.hidden;
    NSArray *pages = self.pendingPages;
    NSArray *dock = self.pendingDock;
    self.pendingPages = nil;
    BOOL ready = NO;
    @try {
        ready = [self setPages:pages dock:dock];
    } @catch (NSException *exception) {
        NSLog(@"Husk native home rejected by SpringBoardHome: %@", exception.name);
    }
    self.failed = !ready;
    self.folder.view.hidden = !ready;
    if (ready) [self.folder.view setNeedsLayout];
    if (self.onReady) self.onReady(ready);
    if (ready && !wasReady) {
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            [weakSelf reportSystemStatusBarSettled:YES];
        });
    }
}

- (BOOL)setPages:(NSArray<NSArray<HuskNativeHomeTile *> *> *)pages dock:(NSArray<HuskNativeHomeTile *> *)dock {
    id root = [self.manager rootFolder];
    if (![root respondsToSelector:@selector(listCount)] || ![root respondsToSelector:@selector(listAtIndex:)] ||
        ![root respondsToSelector:@selector(insertEmptyListAtIndex:)] || ![root respondsToSelector:@selector(removeLastList)] ||
        ![root respondsToSelector:@selector(dock)]) return NO;
    if ([self.folder respondsToSelector:@selector(setTodayViewPageHidden:)])
        [(id)self.folder setTodayViewPageHidden:YES];
    if ([self.folder respondsToSelector:@selector(setTrailingCustomViewPageHidden:)])
        [(id)self.folder setTrailingCustomViewPageHidden:YES];
    if ([root respondsToSelector:@selector(setRequiredTrailingEmptyListCount:)])
        [root setRequiredTrailingEmptyListCount:0];
    NSInteger count = [root listCount];
    NSInteger desired = MAX((NSInteger)pages.count, 1);
    for (NSInteger i = count; i > desired; i--) [root removeLastList];
    for (NSInteger i = count; i < desired; i++) if (![root insertEmptyListAtIndex:i]) return NO;
    if ([root listCount] != desired) return NO;

    id first = nil;
    for (NSInteger i = 0; i < desired; i++) {
        id list = [root listAtIndex:i];
        if (!replaceIcons(list, i < (NSInteger)pages.count ? pages[i] : @[], self)) return NO;
        if (!first) first = [[list icons] firstObject];
    }
    if (!replaceIcons([root dock], dock, self)) return NO;
    if (first) [(id)self.folder setCurrentPageIndexToListDirectlyContainingIcon:first animated:NO];
    [self.folder.view setNeedsLayout];
    [self.folder.view layoutIfNeeded];
    if (self.traitCollection.userInterfaceIdiom == UIUserInterfaceIdiomPad &&
        !fitEmbeddedDock(self.folder.view, self.dockMinimumHeight) && dock.count) return NO;
    updateListViews(self.folder.view);
    return YES;
}

- (void)setHomeEditing:(BOOL)editing {
    if (!homeEditingAvailable) return;
    @try {
        [self.manager setEditing:editing animated:YES];
    } @catch (NSException *exception) {
        self.failed = YES;
        self.folder.view.hidden = YES;
        if (self.onReady) self.onReady(NO);
    }
}
@end
