// SPDX-License-Identifier: GPL-2.0-or-later
//
// The device harness for the Kernarium runtime: one window, one MTKView, one guest.
//
// Husk itself cannot be built and signed for the iPad from this machine (the host and its two
// extensions need three App IDs, and the personal team's weekly quota is spent), so the first
// boot is proved in this standalone app instead. It compiles the same HuskKernarium.mm the app
// does, so what boots here is the app's own code path.
//
// Launch options, as launch arguments (NSUserDefaults):
//   -kernarium.release   the .kern release directory, relative to Documents (default below)
//   -kernarium.mib       guest RAM to ask for (default 3072)
//   -kernarium.cpus      guest vCPUs (default 4)
//   -kernarium.dataGiB   size of the created data disk (default 8)
//   -kernarium.capture   frames-per-second of the guest display to save as PNGs (default 1)
//
// Everything the run says lands in Documents/kernarium.log, the guest's own display is saved as
// Documents/frame-NNN.png, and the guest is on screen.
// With KERNARIUM_CONSOLE=1 in the environment the log is not redirected, so `devicectl device
// process launch --console` shows it instead.

#import <UIKit/UIKit.h>
#import <MetalKit/MetalKit.h>
#import <QuartzCore/QuartzCore.h>
#import <ImageIO/ImageIO.h>

#include <stdio.h>
#include <unistd.h>

#import "HuskKernarium.h"

static NSString *const ProbeRelease = @"Kernarium/lineage24-mainline6.18-4k-20261201-los24-r33";

@interface KernariumProbeSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@interface KernariumProbeAppDelegate : UIResponder <UIApplicationDelegate>
@end

@implementation KernariumProbeAppDelegate
@end

@implementation KernariumProbeSceneDelegate {
    MTKView *_view;
    UILabel *_status;
    NSURL *_frames;
    int _framesSaved;
}

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    UIWindow *window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window = window;
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.blackColor;
    window.rootViewController = root;

    _view = [[MTKView alloc] initWithFrame:root.view.bounds device:MTLCreateSystemDefaultDevice()];
    _view.colorPixelFormat = MTLPixelFormatBGRA8Unorm;
    _view.framebufferOnly = YES;
    _view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [root.view addSubview:_view];

    _status = [[UILabel alloc] initWithFrame:CGRectInset(root.view.bounds, 24, 80)];
    _status.numberOfLines = 0;
    _status.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
    _status.textColor = UIColor.whiteColor;
    _status.text = @"starting";
    [root.view addSubview:_status];

    [window makeKeyAndVisible];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self boot];
    });
}

- (void)say:(NSString *)line {
    fprintf(stderr, "%s\n", line.UTF8String);
    dispatch_async(dispatch_get_main_queue(), ^{ self->_status.text = line; });
}

/// Saves one guest frame. Called on a runtime thread, so the buffer is copied into a PNG here
/// rather than kept, and the sink keeps only the newest frames: a boot's first minute is enough
/// to prove the display came up.
static void saveFrame(void *context, void *buffer) {
    KernariumProbeSceneDelegate *self = (__bridge KernariumProbeSceneDelegate *)context;
    if (self->_framesSaved >= 12) return;
    CVPixelBufferRef pixels = (CVPixelBufferRef)buffer;
    if (CVPixelBufferLockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return;
    size_t width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels);
    CGBitmapInfo info = kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst;
    CGContextRef bitmap = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(pixels), width, height, 8,
                                                CVPixelBufferGetBytesPerRow(pixels), CGColorSpaceCreateDeviceRGB(), info);
    CGImageRef image = bitmap ? CGBitmapContextCreateImage(bitmap) : NULL;
    if (bitmap) CGContextRelease(bitmap);
    CVPixelBufferUnlockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly);
    if (!image) return;
    self->_framesSaved += 1;
    NSString *name = [NSString stringWithFormat:@"frame-%03d.png", self->_framesSaved];
    NSURL *url = [self->_frames URLByAppendingPathComponent:name];
    CGImageDestinationRef destination = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, NULL);
    if (destination) {
        CGImageDestinationAddImage(destination, image, NULL);
        CGImageDestinationFinalize(destination);
        CFRelease(destination);
    }
    CGImageRelease(image);
    fprintf(stderr, "saved %s (%zux%zu)\n", name.UTF8String, width, height);
}

- (void)boot {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *release = [defaults stringForKey:@"kernarium.release"] ?: ProbeRelease;
    NSUInteger mib = [defaults objectForKey:@"kernarium.mib"] ? [defaults integerForKey:@"kernarium.mib"] : 3072;
    NSUInteger cpus = [defaults objectForKey:@"kernarium.cpus"] ? [defaults integerForKey:@"kernarium.cpus"] : 4;
    NSUInteger dataGiB = [defaults objectForKey:@"kernarium.dataGiB"] ? [defaults integerForKey:@"kernarium.dataGiB"] : 8;
    NSUInteger capture = [defaults objectForKey:@"kernarium.capture"] ? [defaults integerForKey:@"kernarium.capture"] : 1;

    NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask][0];
    NSString *releasePath = [documents.path stringByAppendingPathComponent:release];
    NSString *dataPath = [[documents.path stringByAppendingPathComponent:@"Kernarium"] stringByAppendingPathComponent:@"guest-data.img"];
    _frames = documents;

    [self say:[NSString stringWithFormat:@"release: %@", releasePath]];
    [self say:[NSString stringWithFormat:@"data: %@", dataPath]];
    [self say:[NSString stringWithFormat:@"sizes: %lu MiB, %lu vCPUs, %lu GiB data", (unsigned long)mib, (unsigned long)cpus, (unsigned long)dataGiB]];

    if (![NSFileManager.defaultManager fileExistsAtPath:[releasePath stringByAppendingPathComponent:@"release-manifest.json"]]) {
        [self say:@"no release staged: nothing to boot"];
        return;
    }

    NSString *why = HuskKernariumSelect();
    if (why) {
        [self say:[NSString stringWithFormat:@"the runtime did not load: %@", why]];
        return;
    }
    [self say:@"the runtime loaded (API 57, guest Android)"];

    uint32_t admitted = HuskKernariumGuestMemoryMiB((uint32_t)mib, (uint32_t)cpus);
    [self say:[NSString stringWithFormat:@"admitted guest memory: %u MiB", admitted]];
    if (admitted == 0) {
        [self say:@"nothing is admitted at this vCPU count"];
        return;
    }

    MTKView *view = _view;
    CGRect bounds = view.bounds;
    if (capture > 0) {
        // A zero width is refused, and the mirror is only ever a second view of the display,
        // so it is asked for at the display's own width.
        int result = HuskKernariumMirrorFrames(saveFrame, (__bridge void *)self,
                                               (uint32_t)(bounds.size.width * view.contentScaleFactor),
                                               (uint32_t)capture);
        [self say:[NSString stringWithFormat:@"frame mirror: %d", result]];
    }
    HuskKernariumRequest request = {
        .releasePath = releasePath.fileSystemRepresentation,
        .dataDiskPath = dataPath.fileSystemRepresentation,
        .width = (uint32_t)(bounds.size.width * view.contentScaleFactor),
        .height = (uint32_t)(bounds.size.height * view.contentScaleFactor),
        .dotsPerInch = 320,
        .guestMemoryMiB = admitted,
        .guestProcessors = (uint32_t)cpus,
        .dataGiB = (uint32_t)dataGiB,
    };
    [self say:[NSString stringWithFormat:@"booting at %ux%u", request.width, request.height]];
    int result = HuskKernariumRun(view, request);
    [self say:[NSString stringWithFormat:@"the guest ended: %@", HuskKernariumDescribe(result)]];
}

@end

int main(int argc, char *argv[]) {
    if (!getenv("KERNARIUM_CONSOLE")) {
        NSURL *documents = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask][0];
        NSString *log = [documents.path stringByAppendingPathComponent:@"kernarium.log"];
        freopen(log.fileSystemRepresentation, "a", stderr);
        freopen(log.fileSystemRepresentation, "a", stdout);
        setvbuf(stderr, NULL, _IOLBF, 0);
    }
    fprintf(stderr, "=== kernarium probe launch %s ===\n", [[NSDate date].description UTF8String]);
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(KernariumProbeAppDelegate.class));
    }
}
