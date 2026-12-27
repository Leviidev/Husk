// SPDX-License-Identifier: GPL-2.0-or-later
#import <Foundation/Foundation.h>
#import <MetalKit/MetalKit.h>

NS_ASSUME_NONNULL_BEGIN

// The app reaches these from Swift through the bridging header and the probe from Objective-C;
// the implementation is Objective-C++ and C++ would mangle every name without this.
#ifdef __cplusplus
extern "C" {
#endif

/// One boot request: the release directory to boot and the writable disk to boot it with.
///
/// This is the subset of `kernarium_runtime_boot` a first boot needs. The rest (adb key,
/// time zone, cameras, host features, the session record) stays unstated, which the runtime
/// reads as "none".
typedef struct HuskKernariumRequest {
    /// The release directory: `release-manifest.json`, `boot/kernel-command-line.txt`,
    /// `guest/system.img` and `guest/partition-layout.json`.
    const char *_Nonnull releasePath;
    /// The instance's writable disk. Created at the first boot, grown and never shrunk after.
    const char *_Nonnull dataDiskPath;
    uint32_t width;
    uint32_t height;
    uint32_t dotsPerInch;
    uint32_t guestMemoryMiB;
    uint32_t guestProcessors;
    uint32_t dataGiB;
} HuskKernariumRequest;

/// Whether this build carries the runtime. Loads nothing.
BOOL HuskKernariumBundled(void);

/// Why the runtime is not loaded. Nil once it is.
///
/// Loads and validates the Android runtime, if this process has not done so yet; the runtime
/// is loaded once for the life of the process and cannot be replaced by another flavour.
/// Blocks while `dlopen` maps the frameworks, so call it away from the main thread.
NSString *_Nullable HuskKernariumSelect(void);

/// The largest guest size at or below `wanted` that this host admits, or zero for none.
///
/// The runtime's own GPU-budget evaluation is the test: the size has to plan without coming
/// up short of the budget's floor, because a run that is short is the one the system ends.
uint32_t HuskKernariumGuestMemoryMiB(uint32_t wanted, uint32_t processors);

/// Boots the guest into `view` and returns when the guest is over.
///
/// Blocks for the whole session, so call it on a thread of its own. The view must be an
/// `MTKView`: the runtime refuses anything else and configures the view itself. Returns the
/// guest's own status, a negated emulator error, or one of the `KERNARIUM_RUNTIME_RESULT_`
/// values; `HuskKernariumDescribe` says what a value means.
int HuskKernariumRun(MTKView *view, HuskKernariumRequest request);

/// Receives one copy of the guest's display as a `CVPixelBufferRef`: an IOSurface-backed 32BGRA
/// buffer, borrowed for the call, turned the way the guest's display is, no wider than the width
/// asked for. It runs on a runtime thread and must return promptly.
typedef void (*HuskKernariumFrameCallback)(void *context, void *pixelBuffer);

/// Mirrors the guest's display to `callback` at up to `framesPerSecond` frames a second, for a
/// second view of it or a capture; `maximumWidth` is zero for whatever width the display has.
/// Nothing is mirrored while no callback is set, and a static display arrives again about once a
/// second. Returns 0, or a negative value for a width or rate of zero.
int HuskKernariumMirrorFrames(HuskKernariumFrameCallback callback, void *context,
                              uint32_t maximumWidth, uint32_t framesPerSecond);

/// Holds (nonzero) or releases (zero) every GPU request the guest makes.
///
/// iOS revokes the host GPU within seconds of the app leaving the foreground, so the screen
/// holds before it becomes inactive and releases when it is active again. A hold of 1 is the
/// ordinary one; it waits, two seconds at most, for a running camera video to stop.
void HuskKernariumSetGPUHold(int held);

/// Moves (`pressed` nonzero) or lifts the contact in `slot`, 0 through 9, on the guest's touchscreen.
/// `x` and `y` are fractions of the guest's display.
void HuskKernariumTouch(uint32_t slot, double x, double y, int pressed);

/// Withdraws a contact iOS took over, so the guest sees a cancelled touch and not a tap.
void HuskKernariumCancelTouch(uint32_t slot);

/// Asks the running guest to stop. The `HuskKernariumRun` call returns shortly after.
void HuskKernariumRequestStop(void);

/// Whether this process still has the unbroken addresses a guest needs. JIT and a loaded game take them until Husk closes.
BOOL HuskKernariumHasRoom(void);

/// The `HuskKernariumRun` result for a guest that never started because this process has no room for it.
extern const int HuskKernariumMemoryRefused;

/// A sentence for a `HuskKernariumRun` result, for a log or a screen.
NSString *HuskKernariumDescribe(int result);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
