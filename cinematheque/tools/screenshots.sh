#!/bin/zsh
# Takes the README's screenshots of the apps, on the mock library
# (mock-library.sh), in dark and light appearance, into docs/screenshots:
# the Mac in a terrarium VM, the Apple TV and the iPhone in their
# simulators, and the web client by WebKit; with the Mac's and the Apple
# TV's, the hero; and the Mac's Settings, its panes in a grid. With names
# (mac, tv, iphone, web, settings), only those; `video`,
# not among them unless named, also records the loop. Options (PREBUILT,
# CINEMATHEQUE_MOCK, KEEP_VM, APPEARANCES) are README.md's.
set -eu

# The mock library's devices announce and look for their own service type,
# never seeing a person's own devices nor theirs them (see discover.zig).
export CINEMATHEQUE_DNSSD=_cinemock._tcp CINEMATHEQUE_DNSSD_PAIR=_cinemock-pair._tcp
here=${0:A:h}
root=${here:h}
out=$root/docs/screenshots
terrarium=${TERRARIUM:-terrarium}
# The mock library's own port, apart from the 8642 a developer may serve
# it on (README.md), the web client's, and the video's Mac device's
# web client (its syncs on a port of Ferry's).
port=8649
web_port=8650
video_port=8651
which=($@)
(( $# )) || which=(mac tv iphone web settings)
for w in $which; do
    [[ $w == (mac|tv|iphone|web|settings|video) ]] || { echo "usage: $0 [mac] [tv] [iphone] [web] [settings] [video]" >&2; exit 2 }
done
appearances=(${=APPEARANCES:-dark light})
bundle=com.rbrian.cinematheque
app=Cinematheque
# What each shows: the Mac's Series shelf, its band open on a season
# partway through, in the inspector; the Apple TV's page of that season,
# opened by its Top Shelf link, as a person's press opens it (Play focused
# first; pushed by CINEMATHEQUE_SELECT at launch, focus went to Start
# Over); the iPhone's Home, Series, and that season's page, side by side;
# the web client's Movies, wide.
season='t/s/the-rise-and-fall-of-sanctuary-moon/-#2'

lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
tmp=$(mktemp -d)
pids=()
# The VM's helpers, shared with Phonotheque's script.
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

cq=$root/zig-out/bin/cinematheque
(cd $root && zig build cli)
# The mock library, made anew, or copied from CINEMATHEQUE_MOCK (a
# directory holding the `media` and `data` mock-library.sh made with
# `--port 8649`; made there first if it's not there yet), as making it
# takes a quarter of an hour; its files' times kept, so the VM's copy is
# reused while they're unchanged.
if [[ -n ${CINEMATHEQUE_MOCK:-} ]]; then
    [[ -d $CINEMATHEQUE_MOCK/data ]] || zsh $here/mock-library.sh --port $port --data $CINEMATHEQUE_MOCK/data $CINEMATHEQUE_MOCK/media > /dev/null
    cp -Rpc $CINEMATHEQUE_MOCK/media $CINEMATHEQUE_MOCK/data $tmp/
else
    zsh $here/mock-library.sh --port $port --data $tmp/data $tmp/media > /dev/null
fi
$cq --data $tmp/serve library create > /dev/null
$cq --data $tmp/serve serve --port $port --media $tmp/media > $tmp/serve.log 2>&1 &
pids+=($!)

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
    xcodebuild -project $root/apple/Cinematheque.xcodeproj -scheme Cinematheque -configuration Debug \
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
# loaded), giving up after a minute.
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

# A simulator's screenshot, quietly.
simshot() {
    xcrun simctl io $1 screenshot $2 > /dev/null 2>&1
}

# A simulator's UDID by its name, the newest runtime's.
udid() {
    xcrun simctl list devices available | grep -F "    $1 (" | tail -1 | grep -oE '[0-9A-F-]{36}'
}

# Readies a simulator by name for screens (`screen`), the app built and
# installed, its UDID in `id`.
simulator() {
    local name=$1 platform=$2 product=$3
    id=$(udid $name)
    [[ -n $id ]] || { echo "error: no $name simulator: add one in Xcode" >&2; exit 1 }
    build "id=$id"
    xcrun simctl boot $id 2> /dev/null || true
    xcrun simctl bootstatus $id > /dev/null
    [[ $platform == tvOS ]] || xcrun simctl status_bar $id override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
    xcrun simctl install $id $tmp/dd/Build/Products/Debug-$product/Cinematheque.app
}

# A screen of the app in `id`'s simulator: `screen APPEARANCE OUT [URL]
# [NAME=VALUE...]`, launched on a fresh copy of the data with those launch
# options, opening URL (if not empty) once it's launched.
screen() {
    local a=$1 shot=$2 link=$3
    shift 3
    xcrun simctl terminate $id $bundle 2> /dev/null || true
    rm -rf $tmp/run && cp -R $tmp/data $tmp/run
    env SIMCTL_CHILD_CINEMATHEQUE_DNSSD=$CINEMATHEQUE_DNSSD SIMCTL_CHILD_CINEMATHEQUE_DNSSD_PAIR=$CINEMATHEQUE_DNSSD_PAIR SIMCTL_CHILD_CINEMATHEQUE_DATA=$tmp/run SIMCTL_CHILD_CINEMATHEQUE_APPEARANCE=$a ${@/#/SIMCTL_CHILD_} xcrun simctl launch $id $bundle > /dev/null
    [[ -z $link ]] || xcrun simctl openurl $id $link
    settle "simshot $id" $shot
    xcrun simctl terminate $id $bundle
}

# The iPhone's three screens side by side (Home, the Series tab, and that
# season's page), as one tall screen alone stood far taller than the
# others in a row; each with the iPhone 17's rounded corners (55 points,
# at 3×), as a screenshot of one has none. Its appearance system-wide, the
# status bar's too.
if (( ${which[(Ie)iphone]} )); then
    tool side
    simulator "Mockup iPhone 17" iOS iphonesimulator
    for a in $appearances; do
        xcrun simctl ui $id appearance $a
        screen $a $tmp/home.png ""
        screen $a $tmp/series.png "" CINEMATHEQUE_TAB=series
        screen $a $tmp/season.png "" CINEMATHEQUE_TAB=home CINEMATHEQUE_SELECT=$season
        $tmp/side $out/iphone-$a.png 60 165 $tmp/home.png $tmp/series.png $tmp/season.png
        squeeze $out/iphone-$a.png
    done
    xcrun simctl status_bar $id clear 2> /dev/null || true
fi
# The Apple TV's appearance the app's alone, as its simulator's can't be
# set; at 1080p, as its 4K shot is four times the bytes.
if (( ${which[(Ie)tv]} )); then
    simulator "Mockup Apple TV 4K" tvOS appletvsimulator
    for a in $appearances; do
        screen $a $out/tv-$a.png "cinematheque://title?tile=${season/\#/%23}"
        sips -Z 1920 $out/tv-$a.png > /dev/null
        squeeze $out/tv-$a.png
        # Home, for the hero.
        screen $a $tmp/tv-home-$a.png ""
        sips -Z 1920 $tmp/tv-home-$a.png > /dev/null
    done
fi

if (( ${which[(Ie)web]} )); then
    tool web
    cp -R $tmp/data $tmp/web-data
    $cq --data $tmp/web-data serve --port $web_port > $tmp/web.log 2>&1 &
    pids+=($!)
    for i in {1..100}; do curl -sf -o /dev/null http://127.0.0.1:$web_port/ && break; sleep 0.1; done
    for a in $appearances; do
        $tmp/web "http://127.0.0.1:$web_port/#movies" 960x720 $a $out/web-$a.png
        squeeze $out/web-$a.png
    done
fi

# The VM (mac-vm.zsh), readied once for its shots and the video: the app
# and the mock library packed and copied in unless they're there already
# (a kept VM's), the library's media served as on the host, its server
# started again only if the mock library or the command-line app changed
# (as a run's new screenshots change the latter's stamp) or it's not
# running, then Settings' NAS made again too. The app built here, or
# PREBUILT's (a Debug build).
mac_vm() {
    [[ -z ${scale:-} ]] || return 0
    tool frame
    tool windows -target arm64-apple-macos14
    local built=${PREBUILT:-$tmp/dd/Build/Products/Debug/Cinematheque.app}
    [[ -n ${PREBUILT:-} ]] || build 'platform=macOS,arch=arm64'
    vm_up screenshots
    local sum=$(cd ${built:h} && listing ${built:t})
    if vm_lacks $box/app.zip $sum; then
        (cd ${built:h} && ditto -c -k --keepParent ${built:t} $tmp/app.zip)
        vm_put $tmp/app.zip $box/app.zip $sum
        guest "$quitting; rm -rf /Applications/Cinematheque.app; ditto -x -k $box/app.zip /Applications"
    fi
    serving="(CINEMATHEQUE_DNSSD=$CINEMATHEQUE_DNSSD CINEMATHEQUE_DNSSD_PAIR=$CINEMATHEQUE_DNSSD_PAIR nohup /tmp/cinematheque --data $box/serve serve --port $port --media $box/media > $box/serve.log 2>&1 &)"
    local stopping="pkill -f '^/tmp/cinematheque .* serve '; for i in {1..50}; do pgrep -f '^/tmp/cinematheque .* serve ' > /dev/null || break; sleep 0.1; done"
    local cli= up=
    if vm_put $cq /tmp/cinematheque; then cli=1; fi
    sum=$(cd $tmp && listing media data)
    if vm_lacks $box/mock.tgz $sum; then
        tar -czf $tmp/mock.tgz -C $tmp media data
        vm_put $tmp/mock.tgz $box/mock.tgz $sum
        guest "$stopping; cd $box && rm -rf media data serve && tar -xzf mock.tgz && chmod +x /tmp/cinematheque
            /tmp/cinematheque --data $box/serve library create > /dev/null; $serving"
    elif [[ -n $cli ]]; then
        guest "$stopping; chmod +x /tmp/cinematheque; $serving"
    else
        up=$(guest "pgrep -f '^/tmp/cinematheque .* serve ' > /dev/null && print up || $serving")
    fi
    [[ -n $up ]] || vm_unmark $box/settings
    # A kept VM's caches gone, as a new VM's are, for the same shots.
    guest "rm -rf ~/Library/Caches/$bundle"
}
# Launches the app on a fresh copy of the guest's data directory DATA (in
# $box), its windows' places and downloads forgotten, with `open`'s
# options (`--env NAME=VALUE`); with a free-space floor of 1 GB, as the
# VM's small disk (some 5 GB free) would have the inspector say there's
# no room for downloads under the 20 GB one, and Settings › Downloads
# says the floor.
launch() {
    local data=$1
    shift
    guest "$quitting; D=~/Library/Application\ Support/Cinematheque; rm -rf \$D ~/Movies/Cinematheque; mkdir -p \${D:h}; cp -R $box/$data \$D
        defaults delete $bundle 2> /dev/null; rm -rf ~/Library/Saved\ Application\ State/$bundle.savedState
        open --env CINEMATHEQUE_DNSSD=$CINEMATHEQUE_DNSSD --env CINEMATHEQUE_DNSSD_PAIR=$CINEMATHEQUE_DNSSD_PAIR --env CINEMATHEQUE_DOWNLOAD_FLOOR=1000000000 ${(j: :)${(q)@}} -a /Applications/Cinematheque.app"
}
# Its window placed: dragged by its toolbar over the grid, 400 points in
# (past the sidebar and the shelf's title, and short of the inspector's
# part, which doesn't move the window, at any width it comes back at), to
# X,Y, sized W×H, by mac-vm.zsh's `place`: `place_window X Y W H`.
place_window() { place 400 25 "$@" }

if (( ${which[(Ie)mac]} )); then
    mac_vm
    for a in $appearances; do
        launch data --env CINEMATHEQUE_SELECT=$season --env CINEMATHEQUE_APPEARANCE=$a
        # At 80,124 (below the menu bar's notices), 1280×700 (above the
        # Dock).
        place_window 80 124 1280 700
        take $out/mac-$a.png 24
        squeeze $out/mac-$a.png
    done
fi

# Settings, each pane shot in its window, then all in their tabs' order
# in a grid by grid.swift, 2 by 2, at most 2400 pixels wide; on a copy of
# the mock library, its person and device named, its server named as a
# NAS (mediaunit), a new device offering to pair (perihelion), wanting a
# season and two movies, which the app downloads from the VM's server as it opens. Each
# tab clicked in the window's toolbar, at its center, measured in points
# from the window's corner; Sources' first, as the window opens on People
# with its name field focused, and comes back to it with none; People's
# before the offer starts, so it's still looking, and Devices' after, its
# row waiting to pair. The copy and its NAS made once in a kept VM, while
# its library and server are as they were (mac_vm).
if (( ${which[(Ie)settings]} )); then
    mac_vm
    tool grid
    mkdir -p $tmp/panes
    making="rm -rf $box/settings; cp -R $box/data $box/settings; c='/tmp/cinematheque --data $box/settings'
        \$=c person set --name Avery > /dev/null; \$=c device set --name hal > /dev/null
        for t in t/s/worldhoppers/-/e/s01 t/m/the-last-gate-station/2019 t/m/quiet-orbit/2022; do \$=c download want \$t > /dev/null; done"
    made="$app mediaunit $(print -r -- $making | shasum -a 256)"
    if vm_lacks $box/settings $made; then
        guest $making
        nas mediaunit /tmp/cinematheque $box/settings
        vm_mark $box/settings $made
    fi
    typeset -A tabs=(
        people 228
        devices 284
        sources 340
        downloads 404
    )
    for a in $appearances; do
        launch settings --env CINEMATHEQUE_APPEARANCE=$a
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
        offer /tmp/cinematheque "CINEMATHEQUE_DNSSD=$CINEMATHEQUE_DNSSD CINEMATHEQUE_DNSSD_PAIR=$CINEMATHEQUE_DNSSD_PAIR"
        tab $tabs[devices] 57
        take $tmp/panes/devices.png 24
        tab $tabs[downloads] 57
        take $tmp/panes/downloads.png 24
        offer_stop /tmp/cinematheque
        $tmp/grid $out/mac-settings-$a.png 2 40 2400 $tmp/panes/{people,devices,sources,downloads}.png
        squeeze $out/mac-settings-$a.png
    done
fi

# The loop, in the README's How it works: a movie stopped partway on the
# Mac, then resumed on the Apple TV, which the Mac's change reached by
# syncing; driven at a person's pace, recorded, and made a silent animated
# WebP, each half fading in from black and out to it, in dark appearance.
if (( ${which[(Ie)video]} )); then
    movie=t/m/hold-the-corridor/2020
    # The VM first, for the host's address on its network, by which the
    # Mac reaches the host.
    mac_vm
    host=$(guest "route -n get default | awk '/gateway/ {print \$2}'")
    # The Mac's device and the Apple TV's: the mock library's, and another
    # of its person's, paired by the command-line app and caught up. The
    # library's media moved to the host's address on the VM's network, a
    # private one, which both reach, as Freight reaches a loopback source
    # (the mock's http://127.0.0.1:$port/media/) only from the device that
    # wrote it.
    cp -R $tmp/data $tmp/va
    $cq --data $tmp/va source move http://127.0.0.1:$port/media/ http://$host:$port/media/ > /dev/null
    # The Apple TV's side done, joined, once it exits.
    $cq --data $tmp/vb person pair > $tmp/pair.log 2>&1 &
    pairing=$!
    pids+=($pairing)
    for i in {1..100}; do grep -q '^listening' $tmp/pair.log && break; sleep 0.1; done
    $cq --data $tmp/va person pair $(grep -oE 'code [0-9]+' $tmp/pair.log | cut -d' ' -f2) \
        http://127.0.0.1:$(grep -oE 'port [0-9]+' $tmp/pair.log | cut -d' ' -f2)/pair > /dev/null
    wait $pairing
    # Synced at Ferry's port, which serve prints, as its --port is the
    # web client's alone.
    $cq --data $tmp/va serve --port $video_port > $tmp/va.log 2>&1 &
    pids+=($!)
    sync_port=
    for i in {1..100}; do
        sync_port=$(grep -oE 'syncing library [0-9a-f]+ on port [0-9]+' $tmp/va.log 2> /dev/null | grep -oE '[0-9]+$' || true)
        [[ -z $sync_port ]] || break
        sleep 0.1
    done
    [[ -n $sync_port ]] || { echo "error: the Mac's device isn't syncing" >&2; exit 1 }
    $cq --data $tmp/vb sync http://127.0.0.1:$sync_port/ > /dev/null
    kill $pids[-1]

    # The Apple TV, on Home, and the port it serves on, for the Mac.
    simulator "Mockup Apple TV 4K" tvOS appletvsimulator
    xcrun simctl terminate $id $bundle 2> /dev/null || true
    tv=$(SIMCTL_CHILD_CINEMATHEQUE_DNSSD=$CINEMATHEQUE_DNSSD SIMCTL_CHILD_CINEMATHEQUE_DNSSD_PAIR=$CINEMATHEQUE_DNSSD_PAIR SIMCTL_CHILD_CINEMATHEQUE_DATA=$tmp/vb SIMCTL_CHILD_CINEMATHEQUE_APPEARANCE=dark xcrun simctl launch $id $bundle | awk '{print $NF}')
    tv_port=
    for i in {1..100}; do
        tv_port=$(lsof -nP -a -p $tv -iTCP -sTCP:LISTEN -Fn 2> /dev/null | awk -F: '/^n/ {print $NF; exit}')
        [[ -z $tv_port ]] || break
        sleep 0.2
    done
    [[ -n $tv_port ]] || { echo "error: the Apple TV app isn't serving" >&2; exit 1 }

    # The Mac, which reaches the Apple TV by the host's address on its
    # network, added, as DNS-SD doesn't cross the VM's NAT.
    tar -czf $tmp/va.tgz -C $tmp va
    tm put $vm $tmp/va.tgz $box/va.tgz > /dev/null
    guest "rm -rf $box/va && tar -xzf $box/va.tgz -C $box && /tmp/cinematheque --data $box/va device add http://$host:$tv_port/ > /dev/null"
    launch va --env CINEMATHEQUE_APPEARANCE=dark
    # 16:9, as the Apple TV's screen, above the Dock, where the Mac's
    # shot left it, as the app may come back there (and dragged a little
    # upward, a window this wide stays put).
    place_window 80 124 1244 700
    park
    for i in {1..5}; do allow; still $tmp/mac.png; allow; [[ -n $asked ]] || break; done
    # Movies in the sidebar, its second row (Watching's below, 32 points
    # a row, as measured in the VM), then the movie's tile, first there,
    # in points from the window's corner; Return plays it, as
    # double-clicking does (the inspector's Play is below the window's
    # foot, under the movie's tall cover). Its sleeps are the loop's pace,
    # a person's, not waits for the app.
    at() { print -- $(( (b[1] + $1) * scale )),$(( (b[2] + $2) * scale )) }
    tm record $vm $tmp/mac.mp4 --fps 30 --crop $(( b[1] * scale )),$(( b[2] * scale )),$(( b[3] * scale )),$(( b[4] * scale )) > /dev/null
    sleep 1
    tm click $vm $(at 67 100) --duration 700 > /dev/null
    sleep 0.8
    tm click $vm $(at 274 182) --duration 700 > /dev/null
    sleep 1.2
    tm key $vm return > /dev/null
    sleep 3.5
    # Ahead 30 seconds, as a person skips past what they've seen, then
    # back to the library, the position saved and synced.
    for i in 1 2 3; do tm key $vm right > /dev/null; sleep 0.5; done
    sleep 1
    tm key $vm escape > /dev/null
    sleep 2
    tm record $vm --stop > /dev/null

    # Once the Apple TV has it: Home, then the movie played as its Top
    # Shelf item plays it, resuming.
    for i in {1..150}; do
        $cq --data $tmp/vb progress list $movie 2> /dev/null | grep -q ' at ' && break
        sleep 0.2
    done
    xcrun simctl io $id recordVideo --codec=h264 --force $tmp/tv.mov > /dev/null 2>&1 &
    rec=$!
    sleep 2
    xcrun simctl openurl $id "cinematheque://title?tile=$movie&play=1"
    sleep 5.5
    kill -INT $rec
    wait $rec || true
    xcrun simctl terminate $id $bundle

    # Each half 1280×720 at 15 frames a second, fading in from black and
    # out to it (half a second, as the apps fade playing), one after the
    # other, then a looping WebP.
    clip() {
        local d=$(ffprobe -v error -show_entries format=duration -of csv=p=0 $1 < /dev/null)
        ffmpeg -v error -nostdin -y -i $1 -an -vf "scale=1280:720,fps=15,format=yuv420p,fade=t=in:d=0.5,fade=t=out:st=$(( d - 0.5 )):d=0.5" $2
    }
    clip $tmp/mac.mp4 $tmp/a.mp4
    clip $tmp/tv.mov $tmp/b.mp4
    mkdir $tmp/frames
    ffmpeg -v error -nostdin -y -i $tmp/a.mp4 -i $tmp/b.mp4 -filter_complex concat=n=2:v=1 $tmp/frames/%04d.png
    # At quality 85, as at lower qualities img2webp takes a fade's small
    # changes for none, leaving blocks of the frames before.
    img2webp -loop 0 -lossy -q 85 -d 67 $tmp/frames/*.png -o $out/loop.webp > /dev/null
fi

# The hero, at the README's top: the Mac's window, and in front of it, the
# Apple TV's Home, by hero.swift, once both are taken.
if (( ${which[(Ie)mac]} && ${which[(Ie)tv]} )); then
    tool hero
    for a in $appearances; do
        $tmp/hero $out/hero-$a.png $out/mac-$a.png $tmp/tv-home-$a.png
        squeeze $out/hero-$a.png
    done
fi

ls -l $out
