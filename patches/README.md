# Patches

## `husk-qemu-ios-jit.patch`

Husk's own. Diverts `tcg/region.c`'s split-W^X allocator to
`alloc_code_gen_buffer_splitwx_husk_ios()` on iOS, which sources the executable
half from StikDebug rather than allocating it locally (TXM forbids the latter).
Applied by `scripts/integrate_husk.sh` along with copying `src/ios-jit/*` into the
QEMU tree.

GPL-2.0-or-later, same as the file it patches.

## `husk-spirv-cross-zero-init-stride.patch`

Husk's own, against SPIRV-Cross at the revision MoltenVK pins. When a compute shader's
shared memory has a zero initializer (DXVK's groupshared variables), the MSL backend
zeroes it in a loop whose stride it wrote as `gl_WorkGroupSize`, which is only declared
when the shader uses the WorkgroupSize builtin. The Metal compile then failed and the
pipeline was dropped. The stride now comes from LocalSize / LocalSizeId when there is no
such builtin. Applied by `scripts/build_moltenvk_ios.sh`.

Apache-2.0, same as the file it patches.

## `stikjit-full-page-address.patch`

Husk's own, against StikJIT at tag 1.9.0 (`Sources/ScriptRunner.swift`). StikJIT
makes a region executable by having the debugger write a byte at the start of each
16 KiB page, one `$M<address>,1:69` packet per page, and it wrote 9 hex digits of
the address. At or above `0x1000000000` (64 GiB) the top digit is lost: the packets
go to other addresses, the writes land in the app's own memory there, and the real
pages are never made executable. On an iPhone 17 Pro with iOS 27.3 the kernel put
the region at `0x7100000000` on most launches, so Husk crashed as soon as it tried
its region. The patch writes all 16 digits. Applied by hand when the vendored
XCFramework was built. The same report and fix were turned away upstream
([StikDebug/StikJIT#6](https://github.com/StikDebug/StikJIT/issues/6),
[#5](https://github.com/StikDebug/StikJIT/pull/5)).

MPL-2.0, same as the file it patches.

## `qemu-10.0.12-utm.patch`, `pixman-0.38.0.patch`, `libslirp-v4.9.1.patch`

Not ours. Taken verbatim from UTM's `patches/` directory
(https://github.com/utmapp/UTM), vendored so the build is reproducible without
cloning UTM.

These are patches against QEMU, pixman and libslirp, so they carry those
projects' licences rather than UTM's own Apache-2.0 — the QEMU patch is
GPL-2.0. This distinction matters: UTM's *application* code is Apache-2.0, which
is incompatible with GPLv2 and must not be copied into Husk. See
`docs/01-licensing.md`.

UTM's build script (`scripts/build_dependencies.sh`), which Husk's
`scripts/build_ios.sh` borrows its toolchain setup from, is ISC-licensed
(credited to Angelo Haller, 2014) and therefore permissive.
