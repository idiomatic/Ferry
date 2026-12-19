#!/bin/zsh
# Takes the README's screenshots of the apps, on the mock library
# (mock-library.sh), in dark and light appearance, into docs/screenshots:
# the Mac's library and player windows in a terrarium VM, the iPhone's
# player and a book's page in its simulator; with both, the hero; and the
# Mac's Settings, its panes in a grid. With names (mac, iphone,
# settings), only those. Options (PREBUILT, PHONOTHEQUE_MOCK, KEEP_VM,
# APPEARANCES) are README.md's.
set -eu

# The mock library's devices announce and look for their own service type,
# never seeing a person's own devices nor theirs them (see discover.zig).
export PHONOTHEQUE_DNSSD=_pqmock._tcp PHONOTHEQUE_DNSSD_PAIR=_pqmock-pair._tcp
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
(( $# )) || which=(mac iphone settings)
for w in $which; do
    [[ $w == (mac|iphone|settings) ]] || { echo "usage: $0 [mac] [iphone] [settings]" >&2; exit 2 }
done
appearances=(${=APPEARANCES:-dark light})
bundle=com.rbrian.phonotheque
app=Phonotheque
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
# The VM's helpers, shared with Cinematheque's script.
source ${root:h}/tools/mac-vm.zsh
cleanup() {
    (( ${#pids} )) && kill $pids 2> /dev/null || true
    pids=()
    vm_end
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
trap 'vm_forget; cleanup; exit 1' ZERR
mkdir -p $out
if (( ${which[(Ie)mac]} || ${which[(Ie)settings]} )) && [[ ! -x ${terrarium:c} ]]; then
    echo "error: no terrarium: set TERRARIUM to its command, or put it on the PATH" >&2
    exit 1
fi

pq=$root/zig-out/bin/phonotheque
(cd $root && zig build)
# The mock library, made anew, or copied from PHONOTHEQUE_MOCK (made there
# first if it's not there yet), as making it takes about a minute; its
# files' times kept, so the VM's copy is reused while they're unchanged.
if [[ -n ${PHONOTHEQUE_MOCK:-} ]]; then
    [[ -d $PHONOTHEQUE_MOCK/data ]] || zsh $here/mock-library.sh --data $PHONOTHEQUE_MOCK/data --serve $PHONOTHEQUE_MOCK/serve $PHONOTHEQUE_MOCK/media > /dev/null
    cp -Rpc $PHONOTHEQUE_MOCK/media $PHONOTHEQUE_MOCK/data $PHONOTHEQUE_MOCK/serve $tmp/
else
    zsh $here/mock-library.sh --data $tmp/data --serve $tmp/serve $tmp/media > /dev/null
fi

# A tool of tools/screenshots/ in $tmp, built once, and kept in KEEP_VM's
# directory (mac-vm.zsh) for the next run, unless its source is newer.
tool() {
    local src=$here/screenshots/$1.swift built=$vm_state/tools/$1
    if [[ ! -x $built || $src -nt $built ]]; then
        mkdir -p $built:h
        swiftc -O $src -o $built ${@:2}
    fi
    cp $built $tmp/$1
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
        env SIMCTL_CHILD_PHONOTHEQUE_DNSSD=$PHONOTHEQUE_DNSSD SIMCTL_CHILD_PHONOTHEQUE_DNSSD_PAIR=$PHONOTHEQUE_DNSSD_PAIR SIMCTL_CHILD_PHONOTHEQUE_DATA=$tmp/run ${@/#/SIMCTL_CHILD_} xcrun simctl launch $id $bundle > /dev/null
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

# The Mac's, in the VM (mac-vm.zsh), the app and the mock library packed
# and copied in unless they're there already (a kept VM's), its media
# served as on the host, its server started again only if the mock
# library or the command-line app changed or it's not running, then
# Settings' NAS made again too. The app built here, or PREBUILT's (a
# Debug build).
mac_vm() {
    [[ -z ${scale:-} ]] || return 0
    tool frame
    tool windows -target arm64-apple-macos14
    local built=${PREBUILT:-$tmp/dd/Build/Products/Debug/Phonotheque.app}
    [[ -n ${PREBUILT:-} ]] || build 'platform=macOS,arch=arm64'
    vm_up phonotheque-screenshots
    local sum=$(cd ${built:h} && listing ${built:t})
    if vm_lacks $box/app.zip $sum; then
        (cd ${built:h} && ditto -c -k --keepParent ${built:t} $tmp/app.zip)
        vm_put $tmp/app.zip $box/app.zip $sum
        guest "$quitting; rm -rf /Applications/Phonotheque.app; ditto -x -k $box/app.zip /Applications"
    fi
    serving="(PHONOTHEQUE_DNSSD=$PHONOTHEQUE_DNSSD PHONOTHEQUE_DNSSD_PAIR=$PHONOTHEQUE_DNSSD_PAIR nohup /tmp/phonotheque --data $box/serve serve --media $box/media > $box/serve.log 2>&1 &)"
    local stopping="pkill -f '^/tmp/phonotheque .* serve '; for i in {1..50}; do pgrep -f '^/tmp/phonotheque .* serve ' > /dev/null || break; sleep 0.1; done"
    local cli= up=
    if vm_put $pq /tmp/phonotheque; then cli=1; fi
    sum=$(cd $tmp && listing media data serve)
    if vm_lacks $box/mock.tgz $sum; then
        # Its tracks sparse, mostly holes, as mock-library.sh pads them.
        tar -czf $tmp/mock.tgz -C $tmp media data serve
        vm_put $tmp/mock.tgz $box/mock.tgz $sum
        guest "$stopping; cd $box && rm -rf media data serve && tar -xSzf mock.tgz && chmod +x /tmp/phonotheque; $serving"
    elif [[ -n $cli ]]; then
        guest "$stopping; chmod +x /tmp/phonotheque; $serving"
    else
        up=$(guest "pgrep -f '^/tmp/phonotheque .* serve ' > /dev/null && print up || $serving")
    fi
    [[ -n $up ]] || vm_unmark $box/settings
    # A kept VM's caches gone, as a new VM's are, for the same shots.
    guest "rm -rf ~/Library/Caches/$bundle"
}
# Launches the app on a fresh copy of the mock library's data (the
# guest's $box/$mock), its settings, windows' places, and downloads
# forgotten but for `defaults write`'s KEY VALUE pairs, in APPEARANCE (`PHONOTHEQUE_APPEARANCE`, whatever the
# system's), with `open`'s options (`--env NAME=VALUE`): `launch
# APPEARANCE KEY VALUE... -- OPTION...`.
mock=data
launch() {
    local a=$1 writes=()
    shift
    while [[ $1 != -- ]]; do writes+=("defaults write $bundle ${(q)1} ${(q)2}"); shift 2; done
    shift
    guest "$quitting; rm -rf $box/run ~/Music/Phonotheque/Downloads; cp -R $box/$mock $box/run
        defaults delete $bundle 2> /dev/null; rm -rf ~/Library/Saved\ Application\ State/$bundle.savedState
        ${(j:; :)writes}
        open --env PHONOTHEQUE_DATA=$box/run --env PHONOTHEQUE_DNSSD=$PHONOTHEQUE_DNSSD --env PHONOTHEQUE_DNSSD_PAIR=$PHONOTHEQUE_DNSSD_PAIR --env PHONOTHEQUE_APPEARANCE=$a ${(j: :)${(q)@}} -a /Applications/Phonotheque.app"
}

if (( ${which[(Ie)mac]} )); then
    mac_vm
    for a in $appearances; do
        # The library: its window at 80,124 (below the menu bar's
        # notices), 1280×700 (above the Dock), the shelf and book chosen.
        launch $a shelf $shelf -- --env PHONOTHEQUE_SELECT=$mac_book
        place 640 14 80 124 1280 700
        take $out/mac-library-$a.png 24
        squeeze $out/mac-library-$a.png
        # The player, loaded as it was last time, its transcript shown.
        launch $a playing $mac_book -- --env PHONOTHEQUE_TRANSCRIPT=$mac_book
        # Grabbed just past its traffic lights, as its title bar's
        # trailing end holds its buttons; moved up first, as its corner
        # opens under the Dock (720 points and its toolbar's title bar).
        # Once it's in front of the library window, which opens first,
        # most of a second before it.
        place 80 14 360 40 720 720 2
        take $out/mac-player-$a.png 16
        squeeze $out/mac-player-$a.png
    done
fi

# Settings, each pane shot in its window, then all in their tabs' order
# in a grid by grid.swift, 3 and 2, at most 2400 pixels wide; on a copy of
# the mock library, its server named as a NAS (mediaunit), a new device
# offering to pair (perihelion), wanting three books, which the app downloads from the
# VM's server as it opens, with a floor of 1 GB, as the VM's disk has
# less free than the 20 GB one. Each tab clicked in the window's toolbar,
# at its center, measured in points from the window's corner; Sources'
# first, as the window opens on People with its name field focused, and
# comes back to it with none; People's before the offer starts, so it's
# still looking, and Devices' after, its row waiting to pair. The copy and
# its NAS made once in a kept VM, while its library and server are as
# they were (mac_vm).
if (( ${which[(Ie)settings]} )); then
    mac_vm
    tool grid
    mkdir -p $tmp/panes
    wanting="for b in a/marisol-teague/night-ferry-to-corvane a/ottoline-fairbairn/weather-for-beginners a/tobias-quillfeather/the-copper-orchard; do
            /tmp/phonotheque --data $box/settings download want \$b > /dev/null; done"
    made="$app mediaunit $(print -r -- $wanting | shasum -a 256)"
    if vm_lacks $box/settings $made; then
        guest "rm -rf $box/settings; cp -R $box/data $box/settings"
        nas mediaunit /tmp/phonotheque $box/settings
        guest $wanting
        vm_mark $box/settings $made
    fi
    mock=settings
    typeset -A tabs=(
        people 192
        devices 248
        sources 304
        downloads 368
        transcripts 439
    )
    for a in $appearances; do
        launch $a shelf $shelf -- --env PHONOTHEQUE_DOWNLOAD_FLOOR=1000000000
        opened
        allow
        tm key $vm 'cmd+,' > /dev/null
        opened 2
        tab $tabs[sources] 57
        take $tmp/panes/sources.png 24
        # Still looking: its spinner never holds still, so `glance`, which
        # shoots it at once.
        tab $tabs[people] 57
        glance $tmp/panes/people.png 24
        # Devices once perihelion's listed: still only once its row
        # replaces the spinner.
        offer /tmp/phonotheque "PHONOTHEQUE_DNSSD=$PHONOTHEQUE_DNSSD PHONOTHEQUE_DNSSD_PAIR=$PHONOTHEQUE_DNSSD_PAIR"
        tab $tabs[devices] 57
        take $tmp/panes/devices.png 24
        for p in downloads transcripts; do
            tab $tabs[$p] 57
            take $tmp/panes/$p.png 24
        done
        offer_stop /tmp/phonotheque
        $tmp/grid $out/mac-settings-$a.png 3 40 2400 $tmp/panes/{people,devices,sources,downloads,transcripts}.png
        squeeze $out/mac-settings-$a.png
    done
    mock=data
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
