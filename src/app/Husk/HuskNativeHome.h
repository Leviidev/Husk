// SPDX-License-Identifier: GPL-2.0-or-later

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface HuskNativeHomeTile : NSObject
@property (nonatomic, readonly) NSString *identifier;
@property (nonatomic, readonly) NSString *title;
@property (nonatomic, readonly) UIImage *artwork;
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title artwork:(UIImage *)artwork;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface HuskNativeHomeController : UIViewController
+ (nullable instancetype)makeController NS_SWIFT_NAME(make());
+ (nullable UIImage *)systemArtworkForBundleIdentifier:(NSString *)bundleIdentifier
                                             pointSize:(CGFloat)pointSize
                                                 scale:(CGFloat)scale NS_SWIFT_NAME(systemArtwork(bundleIdentifier:pointSize:scale:));
@property (nonatomic, copy, nullable) void (^onReady)(BOOL available);
@property (nonatomic) CGFloat dockMinimumHeight;
@property (nonatomic, copy, nullable) void (^onOpen)(NSString *identifier, CGRect imageFrame);
@property (nonatomic, copy, nullable) NSArray<UIMenuElement *> *(^menuItems)(NSString *identifier, CGRect imageFrame);
- (void)replacePages:(NSArray<NSArray<HuskNativeHomeTile *> *> *)pages dock:(NSArray<HuskNativeHomeTile *> *)dock;
@end

NS_ASSUME_NONNULL_END
