# Husk Home Probe

This standalone Debug scheme tests whether `SpringBoardHome.framework` can draw its icon list and artwork inside a normal app window. It is not embedded in Husk and has no native Husk dependencies or custom entitlements. It uses fixed Settings, Safari, and CarPlay bundle IDs and disables interactions on the imported view.

Build from `src/app` and run in a booted iOS 27 simulator:

```sh
xcodebuild -project Husk.xcodeproj -scheme HuskHomeProbe -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath /tmp/husk-home-probe \
  CODE_SIGNING_ALLOWED=NO build
xcrun simctl install booted /tmp/husk-home-probe/Build/Products/Debug-iphonesimulator/HuskHomeProbe.app
xcrun simctl launch --terminate-running-process booted com.husk.app.HomeProbe
```

Once the grid has drawn, capture it with `xcrun simctl io booted screenshot /tmp/husk-home-probe.png`. A pass shows actual artwork, not just labels or generic placeholders. For the physical-device check, select the same Debug scheme and sign it with a normal development profile. The app logs framework load, fixture construction, and list population separately so a blank frame can be traced to the failing step.
