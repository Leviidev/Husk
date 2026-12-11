// SPDX-License-Identifier: GPL-2.0-or-later
#import "HuskKernarium.h"

#include <dlfcn.h>
#include <stdio.h>
#include <string.h>

#include "KernariumRuntime.h"

/// The frameworks' names. The Android runtime is one framework and carries one guest flavour,
/// so the name is the flavour: `kernarium_runtime_loader_select` upstream picks the framework
/// by it, and with the runtime opened by hand this is what takes its place.
static NSString *const HuskKernariumAndroidFramework = @"KRuntime_Android_6_18_4K";

/// The API table, once loaded. The runtime is one per process: the getter names the ABI it
/// answers with, and the framework's own kernel carrier is fixed to the flavour it was built
/// for.
static const kernarium_runtime_api *huskApi;
static void *huskHandle;

/// The console's bytes go to stderr, which Husk already redirects into `husk.log`. A first
/// boot's whole diagnosis lives on this stream: the guest's init, and every refusal the
/// runtime makes before it starts one.
static void huskConsole(void *context, const void *buffer, size_t length) {
    (void)context;
    if (buffer && length) fwrite(buffer, 1, length, stderr);
}

/// The path of the framework's executable inside the app, or nil when this build carries none.
static NSString *huskFrameworkPath(void) {
    NSString *frameworks = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"Frameworks"];
    NSFileManager *files = NSFileManager.defaultManager;
    NSArray<NSString *> *names = @[HuskKernariumAndroidFramework];
    NSArray<NSString *> *shipped = [files contentsOfDirectoryAtPath:frameworks error:nil] ?: @[];
    for (NSString *name in shipped) {
        if ([name hasPrefix:@"KRuntime_Android_"] && [name hasSuffix:@"_4K.framework"]) {
            names = [names arrayByAddingObject:[name stringByDeletingPathExtension]];
        }
    }
    for (NSString *name in names) {
        NSString *path = [[frameworks stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"framework"]]
            stringByAppendingPathComponent:name];
        if ([files isExecutableFileAtPath:path]) return path;
    }
    return nil;
}

NSString *HuskKernariumSelect(void) {
    if (huskApi) return nil;
    NSString *path = huskFrameworkPath();
    if (!path) return @"this build carries no Kernarium runtime framework";
    void *handle = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    if (!handle) {
        const char *why = dlerror();
        return [NSString stringWithFormat:@"dlopen of %@ failed: %s", path.lastPathComponent,
                                          why ? why : "no reason given"];
    }
    const kernarium_runtime_api *(*get)(void) = (const kernarium_runtime_api *(*)(void))
        dlsym(handle, "kernarium_runtime_get_api_v28");
    if (!get) return @"the framework has no kernarium_runtime_get_api_v28";
    const kernarium_runtime_api *api = get();
    if (!api) return @"kernarium_runtime_get_api_v28 answered nothing";
    if (api->abi_version != KERNARIUM_RUNTIME_API_VERSION) {
        return [NSString stringWithFormat:@"the runtime's ABI is %u, not %u", api->abi_version,
                                          KERNARIUM_RUNTIME_API_VERSION];
    }
    if (api->guest_flavor != KERNARIUM_RUNTIME_GUEST_ANDROID) {
        return [NSString stringWithFormat:@"the runtime's guest flavour is %u, not Android",
                                          api->guest_flavor];
    }
    if (!api->run) return @"the runtime's table has no run function";
    api->set_console_output_callback(huskConsole, NULL);
    huskHandle = handle;
    huskApi = api;
    return nil;
}

uint32_t HuskKernariumGuestMemoryMiB(uint32_t wanted, uint32_t processors) {
    if (!huskApi || wanted < 1536) return 0;
    for (uint32_t mib = wanted - wanted % 512; mib >= 1536; mib -= 512) {
        kernarium_runtime_gpu_budget plan = {0};
        plan.struct_size = sizeof(plan);
        if (huskApi->plan_gpu_budget(mib, processors, 0, 0, 0, &plan) != 0) continue;
        if (plan.short_of_floor) continue;
        return mib;
    }
    return 0;
}

int HuskKernariumRun(MTKView *view, HuskKernariumRequest request) {
    if (!huskApi) return -1;
    kernarium_runtime_boot boot = {0};
    boot.struct_size = sizeof(boot);
    boot.width = request.width;
    boot.height = request.height;
    boot.dots_per_inch = request.dotsPerInch;
    boot.guest_memory_mib = request.guestMemoryMiB;
    boot.guest_processor_count = request.guestProcessors;
    boot.android_boot_mode = KERNARIUM_RUNTIME_ANDROID_BOOT_NORMAL;
    boot.auto_resize_guest = 1;
    boot.android_data_disk_path = request.dataDiskPath;
    boot.android_release_path = request.releasePath;
    boot.android_data_gib = request.dataGiB;
    boot.use_jit = KERNARIUM_RUNTIME_ENGINE_GADGETS;
    boot.android_camera_mode = KERNARIUM_RUNTIME_ANDROID_CAMERA_BLOCKED;
    return huskApi->run(view, &boot);
}

int HuskKernariumMirrorFrames(HuskKernariumFrameCallback callback, void *context,
                              uint32_t maximumWidth, uint32_t framesPerSecond) {
    if (!huskApi || !huskApi->set_frame_sink) return -1;
    return huskApi->set_frame_sink(callback, context, maximumWidth, framesPerSecond);
}

void HuskKernariumSetGPUHold(int held) {
    if (huskApi && huskApi->set_gpu_hold) huskApi->set_gpu_hold(held);
}

void HuskKernariumRequestStop(void) {
    if (huskApi && huskApi->request_stop) huskApi->request_stop();
}

NSString *HuskKernariumDescribe(int result) {
    switch (result) {
    case 0:
        return @"the guest powered off";
    case KERNARIUM_RUNTIME_RESULT_MEMORY_REFUSED:
        return @"the host could not give the guest its memory, so nothing started";
    case KERNARIUM_RUNTIME_RESULT_RESTART_LOOP:
        return @"the guest restarted too often in a row, so the runtime stopped booting it";
    default:
        return [NSString stringWithFormat:@"the run failed with %d", result];
    }
}
