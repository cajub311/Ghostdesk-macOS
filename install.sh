#!/bin/zsh
# Builds, then puts Ghostdesk in ~/Applications. Open chats keep running in the old copy until it is reopened.
set -e
cd ${0:A:h}
./build.sh
to=~/Applications/Ghostdesk.app new=~/Applications/.Ghostdesk-new.app old=~/Applications/.Ghostdesk-old.app
mkdir -p ~/Applications
rm -rf $new $old
cp -Rc dist/Ghostdesk.app $new
[[ ! -d $to ]] || mv $to $old
mv $new $to
rm -rf $old
echo "installed $to"
