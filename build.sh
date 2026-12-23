#!/bin/zsh
# Builds dist/Ghostdesk.app. Needs only Apple's command line tools (xcode-select --install).
set -e -o pipefail
cd ${0:A:h}
# A fresh clone has no engine. An upgrade that was cut off left one that never passed its check.
if [[ -z $GHOSTDESK_TRYING && ( ! -d Vendor/GhosttyKit.xcframework || -e Vendor/trying ) ]]; then
  python3 modules/upgrade/run fetch
fi
# One build at a time on this Mac.
[[ -n $GHOSTDESK_LOCKED ]] || GHOSTDESK_LOCKED=1 exec lockf -k /tmp/ghostdesk-build.lock ./build.sh

log=.build/log; mkdir -p .build dist
# What is being built: the commit, then a line for each local edit. Nothing in a folder without git.
made_of() { [[ -e .git ]] && git rev-parse HEAD 2>/dev/null && git status --porcelain --untracked-files=all }
was=$(made_of) || was=
swift build -c release >$log 2>&1 || {
  { grep 'error:' $log | cut -c1-300 | sort -u | head -20; echo "Build failed. dist/Ghostdesk.app was not changed. Full log: $PWD/$log" } >&2
  exit 1
}
grep 'warning:' $log | grep -v 'search path' | sort -u || true

APP=dist/Ghostdesk.app NEW=dist/new.app OLD=dist/old.app
rm -rf $NEW $OLD
A=$NEW/Contents
mkdir -p $A/MacOS $A/Resources
cp .build/release/Ghostdesk $A/MacOS/
cp -R web Ghostdesk.icns NOTICE.md LICENSE $A/Resources/
# Themes and shell setup come from the installed Ghostty, so the app still works if that is ever removed.
for from in /Applications/Ghostty.app $APP; do
  [[ -d $from/Contents/Resources/ghostty ]] || continue
  cp -Rc $from/Contents/Resources/{ghostty,terminfo} $A/Resources/
  break
done
[[ -d $A/Resources/ghostty ]] || echo "Ghostty is not installed, so themes and shell setup are left out. Get it from https://ghostty.org and build again."
cat > $A/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleName</key><string>Ghostdesk</string><key>CFBundleExecutable</key><string>Ghostdesk</string>
<key>CFBundleIdentifier</key><string>local.ghostdesk</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string><key>CFBundleIconFile</key><string>Ghostdesk</string>
<key>LSMinimumSystemVersion</key><string>14.0</string><key>NSHighResolutionCapable</key><true/>
<key>NSAppleEventsUsageDescription</key><string>Lets you find and message the chats in your regular Ghostty windows.</string>
<key>NSMicrophoneUsageDescription</key><string>Programs you run in a chat may use the microphone.</string>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoadsInWebContent</key><true/></dict>
</dict></plist>
P
# Where the add-ons live. plutil copes with any characters in the path.
plutil -insert GhostdeskProject -string "$PWD" $A/Info.plist
plutil -insert GhostdeskBuilt -string "$(date -u +%Y-%m-%dT%H:%M:%SZ)" $A/Info.plist
# The commit it was made from, for `gdesk copies`. Left out if the files changed during the build.
if [[ -n $was && $was == "$(made_of)" ]]; then
  plutil -insert GhostdeskCommit -string ${was%%$'\n'*} $A/Info.plist
  plutil -insert GhostdeskEdits -integer $(( $(print -r -- $was | wc -l) - 1 )) $A/Info.plist
fi
codesign --force --sign - $NEW 2>>$log
# Swap whole apps. Writing into a running app's file would make macOS kill it.
[[ ! -d $APP ]] || mv $APP $OLD
mv $NEW $APP
rm -rf $OLD
echo built $APP
