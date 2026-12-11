#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
#
# Builds the standalone iPad harness for the Kernarium runtime, signs it with a development
# profile, and (with --install) puts it on the device and launches it. It compiles the app's
# own HuskKernarium.mm, so the code path that boots here is the one Husk uses.
#
# Husk cannot be built and signed for this device from this machine -- the host, its two
# extensions and the JIT helper need App IDs, and the personal team's weekly quota is spent --
# which is why the first boot is proved in this harness rather than in the app. Nothing here
# touches the Husk target: it is a tool, not a target of the project.
#
# Required environment:
#   KERNARIUM_FRAMEWORKS  directory holding KRuntime_Android_6_18_4K, UmlArm64Aot, MesaGallium,
#                         MesaEGL and KosmicKrisp .framework bundles
#                         (scripts/fetch_kernarium_frameworks.sh writes it)
#   PROFILE               a .mobileprovision whose application-identifier is BUNDLE_ID and
#                         whose ProvisionedDevices include the device
#   IDENTITY              the codesigning identity its DeveloperCertificates match, as
#                         `security find-identity -v -p codesigning` prints it; pass the SHA-1
#                         where two certificates share a name
# Optional:
#   BUNDLE_ID             default local.research.sysfuzz, the identity PROFILE names
#   DEVICE                the device identifier devicectl reports (--install)
#   UDID                  the device's UDID, for idevicescreenshot (--screenshot)
#   OUT                   build directory, default .build/kernarium-probe
#   --install             install on DEVICE and launch it
#   --screenshot PATH     with --install: save a device screenshot after the launch
#
# The guest's release and data disk are not built in: stage them into the app's Documents with
#   xcrun devicectl device copy to --device "$DEVICE" \
#     --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
#     --source guests/kernarium --destination Documents/Kernarium
# scripts/fetch_kernarium_release.sh produces guests/kernarium/<release>.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
OUT=${OUT:-"$ROOT/.build/kernarium-probe"}
BUNDLE_ID=${BUNDLE_ID:-local.research.sysfuzz}
APP="$OUT/KernariumProbe.app"
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
TARGET=arm64-apple-ios26.0

INSTALL=0
SCREENSHOT=
while [ "$#" -gt 0 ]; do
	case "$1" in
	--install) INSTALL=1; shift ;;
	--screenshot) SCREENSHOT=$2; shift 2 ;;
	*) echo "usage: build.sh [--install] [--screenshot PATH]" >&2; exit 2 ;;
	esac
done

: "${KERNARIUM_FRAMEWORKS:?set KERNARIUM_FRAMEWORKS to the directory of .framework bundles}"
: "${PROFILE:?set PROFILE to the .mobileprovision that names this bundle id}"
: "${IDENTITY:?set IDENTITY to the codesigning identity the profile matches}"

for framework in KRuntime_Android_6_18_4K UmlArm64Aot MesaGallium MesaEGL KosmicKrisp; do
	[ -d "$KERNARIUM_FRAMEWORKS/$framework.framework" ] ||
		{ echo "missing $framework.framework in $KERNARIUM_FRAMEWORKS" >&2; exit 1; }
done

rm -rf "$APP"
mkdir -p "$APP/Frameworks" "$OUT/objects"

clang -target $TARGET -isysroot "$SDK" -fobjc-arc -O2 -c "$ROOT/tools/kernarium-probe/main.m" \
	-I "$ROOT/src/app/Husk/Kernarium" -o "$OUT/objects/main.o"
clang++ -target $TARGET -isysroot "$SDK" -fobjc-arc -O2 -std=c++17 \
	-c "$ROOT/src/app/Husk/Kernarium/HuskKernarium.mm" \
	-I "$ROOT/src/app/Husk/Kernarium" -o "$OUT/objects/HuskKernarium.o"
clang++ -target $TARGET -isysroot "$SDK" -o "$APP/KernariumProbe" \
	"$OUT/objects/main.o" "$OUT/objects/HuskKernarium.o" \
	-framework UIKit -framework MetalKit -framework Metal -framework Foundation -framework QuartzCore \
	-framework CoreGraphics -framework CoreVideo -framework ImageIO -framework UniformTypeIdentifiers \
	-Wl,-rpath,@executable_path/Frameworks

cat >"$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key><string>KernariumProbe</string>
	<key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
	<key>CFBundleName</key><string>KernariumProbe</string>
	<key>CFBundleDisplayName</key><string>Kernarium Probe</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>MinimumOSVersion</key><string>26.0</string>
	<key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array>
	<key>UILaunchScreen</key><dict/>
	<key>UIApplicationSceneManifest</key>
	<dict>
		<key>UIApplicationSupportsMultipleScenes</key><false/>
		<key>UISceneConfigurations</key>
		<dict>
			<key>UIWindowSceneSessionRoleApplication</key>
			<array>
				<dict>
					<key>UISceneConfigurationName</key><string>Default</string>
					<key>UISceneDelegateClassName</key><string>KernariumProbeSceneDelegate</string>
				</dict>
			</array>
		</dict>
	</dict>
	<key>UISupportedInterfaceOrientations</key>
	<array><string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array>
</dict>
</plist>
PLIST

for framework in KRuntime_Android_6_18_4K UmlArm64Aot MesaGallium MesaEGL KosmicKrisp; do
	cp -R "$KERNARIUM_FRAMEWORKS/$framework.framework" "$APP/Frameworks/"
done

# The entitlements are the profile's own: signing may request exactly what the profile grants,
# and a key it does not carry fails the install.
security cms -D -i "$PROFILE" >"$OUT/profile.plist"
plutil -extract Entitlements xml1 -o "$OUT/entitlements.plist" "$OUT/profile.plist"
cp "$PROFILE" "$APP/embedded.mobileprovision"

# Every framework is signed with this identity: the release's carry another team's signature,
# and iOS loads only code signed by the app's own team.
for framework in "$APP"/Frameworks/*.framework; do
	codesign --force --sign "$IDENTITY" --timestamp=none "$framework"
done
codesign --force --sign "$IDENTITY" --timestamp=none \
	--entitlements "$OUT/entitlements.plist" --generate-entitlement-der "$APP"
codesign --verify --strict --deep "$APP"
echo "built $APP"

[ "$INSTALL" = 1 ] || exit 0

: "${DEVICE:?set DEVICE to the devicectl device identifier}"
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device process launch --device "$DEVICE" --terminate-existing "$BUNDLE_ID"

if [ -n "$SCREENSHOT" ]; then
	sleep 5
	: "${UDID:?set UDID to the UDID idevicescreenshot takes}"
	idevicescreenshot -u "$UDID" "$SCREENSHOT"
	echo "screenshot at $SCREENSHOT"
fi
