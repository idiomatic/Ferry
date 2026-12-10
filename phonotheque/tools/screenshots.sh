#!/bin/zsh
# Takes the README's screenshots of the apps, on the mock library
# (mock-library.sh), in dark and light appearance, into docs/screenshots:
# the Mac's library and player windows in a terrarium VM, the iPhone's
# player and a book's page in its simulator; with both, the hero. With
# names (mac, iphone), only those. See README.md.
set -eu

# The mock library's devices announce and look for their own service type,
# never seeing a person's own devices nor theirs them (see discover.zig).
export PHONOTHEQUE_DNSSD=_pqmock._tcp
here=${0:A:h}
root=${here:h}
out=$root/docs/screenshots
# terrarium: $TERRARIUM, else on the PATH, else a checkout of it built in
# place (~/src/terrarium), as its MCP server is often run from there.
terrarium=${TERRARIUM:-}
if [[ -z $terrarium ]]; then
    terrarium=${commands[terrarium]:-$HOME/src/terrarium/zig-out/bin/terrarium}
fi
which=($@)
(( $# )) || which=(mac iphone)
for w in $which; do
    [[ $w == (mac|iphone) ]] || { echo "usage: $0 [mac] [iphone]" >&2; exit 2 }
done
appearances=(dark light)
bundle=com.rbrian.phonotheque
# What each shows: the Mac's Books shelf, a book partway through
# selected, its page in the inspector; the Mac's player on that book, its
# transcript showing; the iPhone's full player on another, its transcript
# showing, beside that book's page.
shelf=Books
mac_book=a/imogen-valdry/the-ninth-meridian
phone_book=a/marisol-teague/night-ferry-to-corvane

lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
tmp=$(mktemp -d)
pids=()
vm=
cleanup() {
    (( ${#pids} )) && kill $pids 2> /dev/null || true
    pids=()
    [[ -z $vm ]] || $terrarium stop $vm > /dev/null 2>&1 || true
    vm=
    # Every app built here unregistered, as building one registers it
    # with Launch Services, which would offer it after $tmp is gone.
    local app
    for app in $tmp/dd/Build/Products/*/*.app(N); do
        $lsregister -u $app 2> /dev/null || true
    done
    rm -rf -- $tmp
}
# On a failure too: zsh skips the EXIT trap when `set -e` stops it within
# a function.
trap cleanup EXIT
trap 'cleanup; exit 1' ZERR
mkdir -p $out
if (( ${which[(Ie)mac]} )) && [[ ! -x ${terrarium:c} ]]; then
    echo "error: no terrarium: set TERRARIUM to its command, or put it on the PATH" >&2
    exit 1
fi

pq=$root/zig-out/bin/phonotheque
(cd $root && zig build)
zsh $here/mock-library.sh --data $tmp/data --serve $tmp/serve $tmp/media > /dev/null

# A tool of tools/screenshots/, built once.
tool() {
    [[ -x $tmp/$1 ]] || swiftc -O $here/screenshots/$1.swift -o $tmp/$1 ${@:2}
}

# Builds the app, Debug, as its launch options are debug builds' alone.
build() {
    xcodebuild -project $root/apple/Phonotheque.xcodeproj -scheme Phonotheque -configuration Debug \
        -destination $1 -derivedDataPath $tmp/dd build -quiet
}

# Squeezes a PNG: to a palette by pngquant (a quarter the bytes, alike at
# a README's sizes), then losslessly by oxipng, each if there is one.
squeeze() {
    if whence pngquant > /dev/null; then pngquant --quality 70-95 --speed 1 --strip --skip-if-larger --force --output $1 $1 || true; fi
    if whence oxipng > /dev/null; then oxipng -q -o 4 --strip safe $1; fi
}

# Waits for the screen to hold still: `$1 FILE` takes a shot into FILE,
# and three alike in a row, half a second apart, is still (covers have
# loaded, the transcript's glided), giving up after a minute.
settle() {
    local take=$1 dest=$2 same=0 i
    ${=take} $tmp/prev.png
    for i in {1..120}; do
        sleep 0.5
        ${=take} $tmp/next.png
        if cmp -s $tmp/prev.png $tmp/next.png; then
            (( ++same < 2 )) || { mv $tmp/next.png $dest; return }
        else
            same=0
        fi
        mv $tmp/next.png $tmp/prev.png
    done
    echo "error: the screen didn't settle" >&2
    exit 1
}

# The iPhone's two screens side by side (the full player, its transcript
# showing, and the book's page, the mini player along its foot, as the
# book's loaded), each with the iPhone 17's rounded corners (55 points, at
# 3×), as a screenshot of one has none. Its appearance system-wide, the
# status bar's too; its status bar at 9:41. The mock library served from
# here, as the simulator shares this Mac's network.
if (( ${which[(Ie)iphone]} )); then
    tool side
    $pq --data $tmp/serve serve --media $tmp/media > $tmp/serve.log 2>&1 &
    pids+=($!)
    name="Mockup iPhone 17"
    id=$(xcrun simctl list devices available | grep -F "    $name (" | tail -1 | grep -oE '[0-9A-F-]{36}')
    [[ -n $id ]] || { echo "error: no $name simulator: add one in Xcode" >&2; exit 1 }
    build "id=$id"
    xcrun simctl boot $id 2> /dev/null || true
    xcrun simctl bootstatus $id > /dev/null
    xcrun simctl status_bar $id override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
    xcrun simctl install $id $tmp/dd/Build/Products/Debug-iphonesimulator/Phonotheque.app
    # A screenshot, quietly.
    simshot() { xcrun simctl io $id screenshot $1 > /dev/null 2>&1 }
    # A screen of the app, launched on a fresh copy of the data with
    # those launch options (`NAME=VALUE...`).
    screen() {
        local shot=$1
        shift
        xcrun simctl terminate $id $bundle 2> /dev/null || true
        rm -rf $tmp/run && cp -R $tmp/data $tmp/run
        env SIMCTL_CHILD_PHONOTHEQUE_DNSSD=$PHONOTHEQUE_DNSSD SIMCTL_CHILD_PHONOTHEQUE_DATA=$tmp/run ${@/#/SIMCTL_CHILD_} xcrun simctl launch $id $bundle > /dev/null
        settle simshot $shot
        xcrun simctl terminate $id $bundle
    }
    for a in $appearances; do
        xcrun simctl ui $id appearance $a
        # The player first, which loads the book, so its page has the
        # mini player.
        screen $tmp/player.png PHONOTHEQUE_TRANSCRIPT=$phone_book
        screen $tmp/page.png PHONOTHEQUE_SELECT=$phone_book
        $tmp/side $out/iphone-$a.png 60 165 $tmp/player.png $tmp/page.png
        squeeze $out/iphone-$a.png
        # The player alone, for the hero.
        cp $tmp/player.png $tmp/phone-$a.png
    done
    xcrun simctl status_bar $id clear 2> /dev/null || true
    xcrun simctl shutdown $id 2> /dev/null || true
    kill $pids[-1]
fi

# The Mac's, in a VM from the layer ferry-macos (its privacy prompts
# answered), discarded as it stops: the app and the mock library in it, its
# media served as on the host.
guest() { $terrarium exec $vm -- /bin/zsh -c $1 }
shoot() { $terrarium shot $vm > $1 }
mac_vm() {
    tool frame
    tool windows -target arm64-apple-macos14
    build 'platform=macOS,arch=arm64'
    (cd $tmp/dd/Build/Products/Debug && ditto -c -k --keepParent Phonotheque.app $tmp/app.zip)
    # Its tracks sparse, mostly holes, as mock-library.sh pads them.
    tar -czf $tmp/mock.tgz -C $tmp media data serve
    # 4 GB, as more pushes the host into swap; Retina, 1440×900 points.
    vm=$($terrarium start ferry-macos --ephemeral --memory 4096 --retina --by phonotheque-screenshots)
    $terrarium wait $vm > /dev/null
    $terrarium resize $vm 2880x1800 > /dev/null 2>&1 || true
    for f in app.zip mock.tgz windows; do $terrarium put $vm $tmp/$f /tmp/$f > /dev/null; done
    $terrarium put $vm $pq /tmp/phonotheque > /dev/null
    guest "cd /tmp && ditto -x -k app.zip /Applications && mkdir m && tar -xSzf mock.tgz -C m && chmod +x phonotheque windows
        (PHONOTHEQUE_DNSSD=$PHONOTHEQUE_DNSSD nohup ./phonotheque --data /tmp/m/serve serve --media /tmp/m/media > /tmp/serve.log 2>&1 &)"
    # The shot's pixels a point.
    shoot $tmp/mac.png
    guest /tmp/windows > $tmp/windows.txt
    screen=(${=$(awk -F'\t' '$1 == "screen" {print $2}' $tmp/windows.txt)})
    scale=$(( $(sips -g pixelWidth $tmp/mac.png | awk '/pixelWidth/ {print $2}') / screen[1] ))
}
# Launches the app on a fresh copy of the mock library's data, its
# settings and windows' places forgotten but for `defaults write`'s KEY
# VALUE pairs, in APPEARANCE (`PHONOTHEQUE_APPEARANCE`, whatever the
# system's), with `open`'s options (`--env NAME=VALUE`): `launch
# APPEARANCE KEY VALUE... -- OPTION...`.
launch() {
    local a=$1 writes=()
    shift
    while [[ $1 != -- ]]; do writes+=("defaults write $bundle ${(q)1} ${(q)2}"); shift 2; done
    shift
    guest "pkill -x Phonotheque; sleep 1; rm -rf /tmp/m/run; cp -R /tmp/m/data /tmp/m/run
        defaults delete $bundle 2> /dev/null; rm -rf ~/Library/Saved\ Application\ State/$bundle.savedState
        ${(j:; :)writes}
        open --env PHONOTHEQUE_DATA=/tmp/m/run --env PHONOTHEQUE_DNSSD=$PHONOTHEQUE_DNSSD --env PHONOTHEQUE_APPEARANCE=$a ${(j: :)${(q)@}} -a /Applications/Phonotheque.app"
}
# Its window's bounds, once it's there, in `win`.
window() {
    win=
    for i in {1..60}; do
        guest /tmp/windows > $tmp/windows.txt
        win=$(awk -F'\t' '$2 == "Phonotheque" && $3 == 0 {print $4; exit}' $tmp/windows.txt)
        [[ -z $win ]] || return 0
        sleep 1
    done
    echo "error: the Mac app's window didn't appear" >&2
    exit 1
}
# Sizes the window as a person would, as SwiftUI sizes it again after the
# app could: dragged by its title bar's empty middle (GRAB points from its
# left) to X,Y, then by its corner to W×H: `place GRAB X Y W H`, in
# points. The corner is taken 1 point in: past macOS 27's rounded corner,
# in the resize area AppKit keeps around it, so it never lands on the
# content (the transcript's scroller, which runs to the window's foot,
# and which 8 points in did, paging the text instead); and taken again, the
# Local Network prompt answered first, until the window's that size
# (within a few points), as while the prompt is up, which it may be at any
# moment of a launch, the window moves but doesn't resize.
place() {
    local grab=$1
    shift
    window
    allow
    b=(${=win})
    $terrarium click $vm $(( (b[1] + grab) * scale )),$(( (b[2] + 14) * scale )) --drag-to $(( ($1 + grab) * scale )),$(( ($2 + 14) * scale )) --duration 600 > /dev/null
    for i in {1..5}; do
        window
        b=(${=win})
        (( b[3] - $3 <= 4 && $3 - b[3] <= 4 && b[4] - $4 <= 4 && $4 - b[4] <= 4 )) && return
        allow
        $terrarium click $vm $(( (b[1] + b[3] - 1) * scale )),$(( (b[2] + b[4] - 1) * scale )) --drag-to $(( (b[1] + $3 - 1) * scale )),$(( (b[2] + $4 - 1) * scale )) --duration 600 > /dev/null
    done
    echo "error: the Mac app's window didn't size to $3×$4 (it's ${b[3]}×${b[4]})" >&2
    exit 1
}
# Answers macOS's Local Network prompt if it's up, as it comes when it
# will in a launch, until a build has been allowed: Allow, at its foot's
# right, inside its shadow, until it's gone (a click as it slides in is
# lost). Whether it was up, in `asked`.
allow() {
    asked=
    for i in {1..30}; do
        guest /tmp/windows > $tmp/windows.txt
        prompt=$(awk -F'\t' '$2 == "UserNotificationCenter" {print $4}' $tmp/windows.txt)
        [[ -n $prompt ]] || return 0
        asked=1
        local p=(${=prompt})
        $terrarium click $vm $(( (p[1] + p[3] - 146) * scale )),$(( (p[2] + p[4] - 105) * scale )) > /dev/null
        sleep 1
    done
}
# The pointer off to the desktop's left, out of a shot, and off the Dock,
# whose names it shows.
park() { $terrarium move $vm $(( 20 * scale )),$(( 450 * scale )) > /dev/null }
# The window, once still and with no prompt up, cropped to OUT, its
# corners' radius RADIUS: `take OUT RADIUS [X Y]`, the pointer parked, or
# at X,Y, points from the window's corner (hovering at the library's foot
# holds its status bar, which fades a few seconds after it changes).
take() {
    window
    b=(${=win})
    if (( $# == 4 )); then
        $terrarium move $vm $(( (b[1] + $3) * scale )),$(( (b[2] + $4) * scale )) > /dev/null
    else
        park
    fi
    for i in {1..5}; do
        allow
        settle shoot $tmp/mac.png
        allow
        [[ -n $asked ]] || break
    done
    window
    $tmp/frame $tmp/mac.png $1 ${=win} $2 $scale
    # Unsqueezed, for the hero.
    cp $1 $tmp/$1:t
}

if (( ${which[(Ie)mac]} )); then
    mac_vm
    for a in $appearances; do
        # The library: its window at 80,124 (below the menu bar's
        # notices), 1280×700 (above the Dock), the shelf and book chosen.
        launch $a shelf $shelf -- --env PHONOTHEQUE_SELECT=$mac_book
        place 640 80 124 1280 700
        take $out/mac-library-$a.png 24 430 688
        squeeze $out/mac-library-$a.png
        # The player, loaded as it was last time, its transcript shown.
        launch $a playing $mac_book -- --env PHONOTHEQUE_TRANSCRIPT=$mac_book
        # Grabbed just past its traffic lights, as its title bar's
        # trailing end holds its buttons; moved up first, as its corner
        # opens under the Dock (720 points and its toolbar's title bar).
        place 80 360 40 720 720
        take $out/mac-player-$a.png 16
        squeeze $out/mac-player-$a.png
    done
fi

# The hero, at the README's top: the Mac's library window, and in front of
# it, the iPhone's player, by hero.swift, once both are taken.
if (( ${which[(Ie)mac]} && ${which[(Ie)iphone]} )); then
    tool hero
    for a in $appearances; do
        $tmp/hero $out/hero-$a.png $tmp/mac-library-$a.png $tmp/phone-$a.png
        squeeze $out/hero-$a.png
    done
fi

ls -l $out
