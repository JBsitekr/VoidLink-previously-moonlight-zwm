# Taps the real iOS Korean keyboard with XCUITest
U=$1; brew install xcodegen >/dev/null 2>&1; xcodegen --version
xcrun simctl spawn $U defaults write -g AppleKeyboards -array "ko_KR@sw=Korean;hw=Automatic" "en_US@sw=QWERTY;hw=Automatic"
xcrun simctl spawn $U defaults write -g AppleLanguages -array ko-KR; xcrun simctl spawn $U defaults write -g AppleLocale ko_KR
xcrun simctl spawn $U defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
xcrun simctl shutdown $U; xcrun simctl boot $U; xcrun simctl bootstatus $U >/dev/null; sleep 40
for v in old new; do
  rm -rf ui-$v; mkdir -p ui-$v/App ui-$v/Tests; cp main.swift out/$v/IMEHelper.swift ui-$v/App/; cp UITests.swift ui-$v/Tests/
  F=""; [ $v = new ] && F=FIXED
  cat > ui-$v/project.yml <<Y
name: K
options: { bundleIdPrefix: test.k }
settings: { SWIFT_VERSION: "5", CODE_SIGNING_ALLOWED: "NO", GENERATE_INFOPLIST_FILE: "YES", INFOPLIST_KEY_UILaunchScreen_Generation: "YES", INFOPLIST_KEY_UIApplicationSceneManifest_Generation: "YES", SWIFT_ACTIVE_COMPILATION_CONDITIONS: "DEBUG $F" }
targets:
  KApp: { type: application, platform: iOS, deploymentTarget: "17.0", sources: [App] }
  KTests: { type: bundle.ui-testing, platform: iOS, deploymentTarget: "17.0", sources: [Tests], dependencies: [{ target: KApp }], settings: { TEST_TARGET_NAME: KApp } }
schemes:
  K: { build: { targets: { KApp: all, KTests: [test] } }, test: { targets: [KTests] } }
Y
  echo "=== REAL KEYBOARD $v"
  ( cd ui-$v && xcodegen -q && xcodebuild test -project K.xcodeproj -scheme K -destination "id=$U" 2>&1 | grep -E 'SIMUI|error:|TEST (SUCC|FAIL)|passed|failed' )
  xcrun simctl io $U screenshot out/shot-$v.png >/dev/null 2>&1
done
