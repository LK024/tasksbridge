#!/bin/zsh
# Builds TasksBridge (Release), installs it in /Applications and leaves no second copy behind.
# A second registered copy (the build product) confuses LaunchServices: the widget system may then
# drop the widget extension "as a safeguard" and the widget shows its placeholder until the app is
# registered again.
set -e -o pipefail # a failed build stops here, before the installed app is touched
cd "${0:A:h}/.."
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
BUILT=build/DerivedData/Build/Products/Release/TasksBridge.app

xcodebuild -project TasksBridge.xcodeproj -scheme TasksBridge -configuration Release \
    -derivedDataPath build/DerivedData build 2>/dev/null | grep -E "error:|BUILD (SUCCEEDED|FAILED)"

osascript -e 'tell application id "com.luigiquitadamo.TasksBridge" to quit' 2>/dev/null || true
sleep 2
pkill -f "TasksBridgeWidgets.appex/Contents/MacOS/TasksBridgeWidgets" || true # else the old widget code keeps running
rm -rf /Applications/TasksBridge.app
ditto "$BUILT" /Applications/TasksBridge.app
$LSR -u "$BUILT" && rm -rf "$BUILT"
$LSR -f /Applications/TasksBridge.app
codesign --verify --deep --strict /Applications/TasksBridge.app
open /Applications/TasksBridge.app
echo "Installed. Registered copies:"
$LSR -dump | grep -E "^path: .*TasksBridge\.app( |$)" | sort -u
