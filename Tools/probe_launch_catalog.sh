#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/LaunchProbe.app"
mkdir -p "$app" "$work/Assets.xcassets/YTKACELaunchLogo.imageset"
image_set="$work/Assets.xcassets/YTKACELaunchLogo.imageset"
cp "$1/YTKACELaunchLogo@3x.png" "$image_set/logo.png"
printf '%s\n' '{"info":{"version":1,"author":"xcode"}}' > "$work/Assets.xcassets/Contents.json"
printf '%s\n' '{"images":[{"filename":"logo.png","idiom":"universal","scale":"3x"}],"info":{"version":1,"author":"xcode"}}' > "$image_set/Contents.json"
sed 's/YTKACELaunchLogo.png/YTKACELaunchLogo/g' "$root/Resources/YTKACEOLEDLaunch.storyboard" > "$work/LaunchScreen.storyboard"
xcrun --sdk iphonesimulator actool --compile "$app" --platform iphonesimulator \
    --target-device iphone --minimum-deployment-target 16.0 "$work/Assets.xcassets"
xcrun --sdk iphonesimulator ibtool --target-device iphone --minimum-deployment-target 16.0 \
    --compile "$app/LaunchScreen.storyboardc" "$work/LaunchScreen.storyboard"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.ytkace.launchprobe</string>
<key>CFBundleName</key><string>LaunchProbe</string>
<key>CFBundleExecutable</key><string>LaunchProbe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>MinimumOSVersion</key><string>16.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer></array>
<key>UILaunchStoryboardName</key><string>LaunchScreen</string>
</dict></plist>
PLIST
cat > "$work/main.swift" <<'SWIFT'
import UIKit
final class Delegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        Thread.sleep(forTimeInterval: 8)
        let window = UIWindow(frame: UIScreen.main.bounds)
        let controller = UIViewController()
        controller.view.backgroundColor = .white
        window.rootViewController = controller
        self.window = window
        window.makeKeyAndVisible()
        return true
    }
}
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(Delegate.self))
SWIFT
xcrun --sdk iphonesimulator swiftc -sdk "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
    -target "$(uname -m)-apple-ios16.0-simulator" "$work/main.swift" -o "$app/LaunchProbe"
codesign --force --sign - "$app"
device="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; print(next(d["udid"] for group in json.load(sys.stdin)["devices"].values() for d in group if d["name"].startswith("iPhone")))' )"
xcrun simctl bootstatus "$device" -b
xcrun simctl ui "$device" appearance light
xcrun simctl install "$device" "$app"
xcrun simctl launch "$device" org.ytkace.launchprobe &
for attempt in 1 2 3 4 5; do
    sleep 1
    xcrun simctl io "$device" screenshot "$work/screen-$attempt.png"
done
cat > "$work/check.swift" <<'SWIFT'
import AppKit
let matched = CommandLine.arguments.dropFirst().contains { path in
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
          let image = NSBitmapImageRep(data: data) else { return false }
    let w = image.pixelsWide, h = image.pixelsHigh
    var red = 0
    for y in stride(from: h * 45 / 100, to: h * 55 / 100, by: 6) {
        for x in stride(from: w * 35 / 100, to: w * 65 / 100, by: 6) {
            if let c = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
               c.redComponent > 0.6, c.greenComponent < 0.3, c.blueComponent < 0.3 { red += 1 }
        }
    }
    let bg = image.colorAt(x: w / 4, y: h / 4)?.usingColorSpace(.deviceRGB)
    return red > 30 && (bg.map { max($0.redComponent, $0.greenComponent, $0.blueComponent) < 0.03 } ?? false)
}
if !matched { exit(1) }
print("Simulator launch screenshot shows a red logo on black in light mode")
SWIFT
xcrun swift "$work/check.swift" "$work"/screen-*.png
