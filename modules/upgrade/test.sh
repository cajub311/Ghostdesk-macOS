#!/bin/zsh
# Tries the engine swap on a tiny fake project. No network, and nothing real is touched.
set -e
here=${0:A:h}
t=$(mktemp -d /tmp/gdesk-up.XXXX)
trap 'rm -rf $t' EXIT
mkdir -p $t/modules/upgrade $t/bin $t/kit/GhosttyKit.xcframework/{macos-x,ios-x}
cp $here/run $t/modules/upgrade/
cd $t
export PATH=$t/bin:$PATH
K=Vendor/GhosttyKit.xcframework

cat > kit/GhosttyKit.xcframework/Info.plist <<P
<plist version="1.0"><dict><key>AvailableLibraries</key><array><dict><key>LibraryIdentifier</key><string>macos-x</string></dict>
<dict><key>LibraryIdentifier</key><string>ios-x</string></dict></array></dict></plist>
P
echo new > kit/GhosttyKit.xcframework/macos-x/lib; touch kit/GhosttyKit.xcframework/ios-x/lib
tar -czf kit.tgz -C kit GhosttyKit.xcframework
sum=$(shasum -a 256 kit.tgz | cut -d' ' -f1)

# Stand-ins for GitHub, the download, the self-check and the build.
print '#!/bin/sh\ncat releases.json' > bin/gh
print '#!/bin/sh\nwhile [ "$1" != -o ]; do shift; done; cp kit.tgz "$2"' > bin/curl
print '#!/bin/sh\necho rebuilt >> built' > build.sh
chmod +x bin/* build.sh
release() { echo "[{\"tag_name\":\"xcframework-new\",\"draft\":false,\"prerelease\":false,\"published_at\":\"2026\",\"assets\":[{\"name\":\"GhosttyKit.xcframework.tar.gz\",\"digest\":\"sha256:$1\"}]}]" > releases.json; }
check() { print "#!/bin/sh\n$1" > check.sh; chmod +x check.sh; }
start() { rm -rf Vendor built; mkdir -p $K/macos-x; echo old > $K/macos-x/lib; echo '{"engine": "xcframework-old", "engine_sha256": "x"}' > modules/upgrade/seen.json; }
is() { # name, engine in use, engine written down
  [[ $(<$K/macos-x/lib) == $2 && $(<modules/upgrade/seen.json) == *xcframework-$3* && ! -e Vendor/trying ]] || { echo "WRONG $1"; exit 1; }
  echo "ok $1"
}
up() { modules/upgrade/run "$@" || true; }

start; release badsum; check 'exit 0'; up engine; is "bad checksum changes nothing" old old
[[ ! -e built ]]
start; release $sum; check 'exit 1'; up engine; is "failed check goes back" old old
[[ -e built ]]

start; check 'touch testing; exec sleep 20'; rm -f testing
modules/upgrade/run engine & run=$!
until [[ -e testing ]]; do sleep .05; done
[[ $(<$K/macos-x/lib) == new ]]
kill -TERM $run; wait $run || true; is "stopped halfway goes back" old old

start; rm -f testing; check 'echo $$ > testing; exec sleep 20'
modules/upgrade/run engine & run=$!
until [[ -s testing ]]; do sleep .05; done
kill -KILL $run; wait $run || true
kill $(<testing)
[[ -e Vendor/trying && $(<$K/macos-x/lib) == new ]]
up fetch; is "killed halfway goes back next time" old old

# The moments around the two renames.
start; touch Vendor/trying; up fetch; is "cut off before the swap" old old
start; touch Vendor/trying; mv $K $K.old; up fetch; is "cut off inside the swap" old old

check 'exit 0'; start; up engine; is "good engine stays" new new
[[ $(<$K.old/macos-x/lib) == old && ! -e $K/ios-x ]]
up engine | grep -q "already the newest"

rm -rf Vendor; up fetch; is "fresh clone gets the pinned engine" new new
rm -rf Vendor; sed -i '' "s/$sum/bad/" modules/upgrade/seen.json; up fetch
[[ ! -e $K ]]
echo all good
