set -e
cd "$(dirname "$0")"; SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false
xcrun simctl list runtimes | grep iOS
mk() { mkdir -p out/$1/T.app; cp $2 out/$1/IMEHelper.swift; xcrun swiftc -swift-version 5 $3 -sdk $SDK -target $(uname -m)-apple-ios17.0-simulator main.swift out/$1/IMEHelper.swift -o out/$1/T.app/T
cat > out/$1/T.app/Info.plist <<P
<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.sim.$1</string><key>CFBundleExecutable</key><string>T</string><key>CFBundleName</key><string>T</string><key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1</string><key>CFBundlePackageType</key><string>APPL</string><key>UILaunchScreen</key><dict/><key>UIDeviceFamily</key><array><integer>1</integer><integer>2</integer></array><key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict><key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationLandscapeRight</string></array></dict></plist>
P
codesign -s - out/$1/T.app; }
mk old IMEHelper.old.swift ""; mk new ../VoidLink/Input/IMEHelper.swift "-D FIXED"
for kind in 'iPhone' 'iPad'; do
  U=$(xcrun simctl list devices available | grep "$kind" | grep -oE '[0-9A-F-]{36}' | head -1)
  xcrun simctl boot $U; xcrun simctl bootstatus $U >/dev/null; open -a Simulator --args -CurrentDeviceUDID $U || true; sleep 60
  for v in old new; do echo "=== $kind $v"; xcrun simctl install $U out/$v/T.app; ( xcrun simctl launch --console-pty $U test.sim.$v & P=$!; for i in $(seq 180); do kill -0 $P 2>/dev/null || break; sleep 1; done; kill $P 2>/dev/null ) | grep SIM || true; done
  [ "$kind" = iPhone ] && bash ui.sh $U || true
  xcrun simctl shutdown $U || true
done
