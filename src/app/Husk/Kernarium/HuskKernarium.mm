// SPDX-License-Identifier: GPL-2.0-or-later
#import "HuskKernarium.h"

#include <dlfcn.h>
#include <mach/mach.h>
#include <math.h>
#include <atomic>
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

/// The hold last asked for, kept until there is a runtime to give it to.
static std::atomic<int> huskHold;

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
        if ([files fileExistsAtPath:path]) return path;
    }
    return nil;
}

BOOL HuskKernariumBundled(void) { return huskFrameworkPath() != nil; }

NSString *HuskKernariumSelect(void) {
    if (huskApi) return nil;
    NSString *path = huskFrameworkPath();
    if (!path) return @"this build carries no Kernarium runtime framework";
    void *handle = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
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
    HuskKernariumSetGPUHold(huskHold);
    return nil;
}

/// What upstream counts beside the guest's RAM when it sizes one: the application's own ceiling, the
/// engine's memory beyond its cache and the headroom left unused, in MiB (`launch_memory_set`,
/// darwin/runtime/guest_memory_budget.hpp). At zero a 4 GiB iPad plans a 3 GiB guest, which iOS
/// ends while Android starts.
static const uint32_t HuskApplicationMiB = 64;
static const uint32_t HuskEngineMiB = 320;
static const uint32_t HuskHeadroomMiB = 149;

uint32_t HuskKernariumGuestMemoryMiB(uint32_t wanted, uint32_t processors) {
    if (!huskApi || wanted < 1536) return 0;
    for (uint32_t mib = wanted - wanted % 512; mib >= 1536; mib -= 512) {
        kernarium_runtime_gpu_budget plan = {0};
        plan.struct_size = sizeof(plan);
        if (huskApi->plan_gpu_budget(mib, processors, HuskApplicationMiB, HuskEngineMiB,
                                     HuskHeadroomMiB, &plan) != 0) continue;
        fprintf(stderr, "kernarium: %u MiB guest: limit %llu MiB, %llu MiB left for the GPU%s\n", mib,
                plan.process_limit_bytes >> 20, plan.available_bytes >> 20,
                plan.short_of_floor ? ", too little" : "");
        if (plan.short_of_floor) continue;
        return mib;
    }
    return 0;
}

BOOL HuskKernariumHasRoom(void) {
    // The guest kernel's window, a little over 4 GiB, and the runtime's 1 GiB heap: one stretch has to hold both, because no
    // other in an iOS process is long enough for either.
    const uint64_t needed = 4295012352ull + (1ull << 30);
    task_vm_info_data_t task;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&task, &count) != KERN_SUCCESS) return YES;
    uint64_t longest = 0, end = task.min_address;
    vm_address_t address = task.min_address;
    while (address < task.max_address) {
        vm_size_t size = 0;
        natural_t depth = 0;
        vm_region_submap_info_data_64_t info;
        count = VM_REGION_SUBMAP_INFO_COUNT_64;
        if (vm_region_recurse_64(mach_task_self(), &address, &size, &depth, (vm_region_recurse_info_t)&info, &count)
            != KERN_SUCCESS) break;
        if (address > end && address - end > longest) longest = address - end;
        address += size;
        end = address;
    }
    if (task.max_address > end && task.max_address - end > longest) longest = task.max_address - end;
    fprintf(stderr, "kernarium: the longest free stretch of addresses is %llu MiB, and the guest needs %llu\n",
            longest >> 20, needed >> 20);
    return longest >= needed;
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
    boot.gpu_budget_application_mib = HuskApplicationMiB;
    boot.gpu_budget_engine_mib = HuskEngineMiB;
    boot.gpu_budget_headroom_mib = HuskHeadroomMiB;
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
    huskHold = held;
    if (huskApi && huskApi->set_gpu_hold) huskApi->set_gpu_hold(held);
}

void HuskKernariumTouch(uint32_t slot, double x, double y, int pressed) {
    if (!huskApi || !huskApi->send_touch) return;
    const double range = KERNARIUM_RUNTIME_TOUCH_MAXIMUM;
    huskApi->send_touch(slot, (uint32_t)(fmin(fmax(x, 0), 1) * range), (uint32_t)(fmin(fmax(y, 0), 1) * range),
                        pressed);
}

void HuskKernariumCancelTouch(uint32_t slot) {
    if (huskApi && huskApi->cancel_touch) huskApi->cancel_touch(slot);
}

void HuskKernariumRequestStop(void) {
    if (huskApi && huskApi->request_stop) huskApi->request_stop();
}

const int HuskKernariumMemoryRefused = KERNARIUM_RUNTIME_RESULT_MEMORY_REFUSED;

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
