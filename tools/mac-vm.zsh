# Helpers for driving a Mac app in a terrarium macOS VM, sourced by each
# app's tools/screenshots.sh and by agents' copies of it; README.md says
# how. The caller sets, before sourcing it, `tmp` (its scratch
# directory, holding the guest tool `windows` and the host's `frame`, both
# built from the app's tools/screenshots/), `terrarium` (the command), and
# `app` (the app's process and window owner, `Phonotheque`).
# KEEP_VM=DIR keeps the VM running as the script ends, its ID and what's
# been copied into it in DIR, and reuses it, if it's still running, the
# next time; else the VM is stopped as the script ends.

# terrarium, its standard input closed: some verbs read it, swallowing
# the rest of a script fed to zsh on its standard input.
tm() { $terrarium "$@" < /dev/null }
guest() { tm exec $vm -- /bin/zsh -c $1 }
shoot() { tm shot $vm > $1 }

# What's in the VM: its ID (`vm`), and a sum a file copied in (`sums/`).
vm_state=${KEEP_VM:-$tmp/vm}
vm=

# Starts the VM, or takes the kept one if it's still running: from the
# developer's `ferry-macos` if there is one (its privacy prompts
# answered), else `macos-27.2-quiet`; ephemeral either way, left as it
# was; 4 GB, as more pushes the host into swap; Retina; once booted, its
# display 1440×900 points at 2×, the guest tool `windows` in it, and the
# shot's pixels a point in `scale`. `vm_up BY`, BY labeling it in
# `terrarium ps`. Not booted during a build: the two slow each other
# (xcodebuild 35 seconds to 80, the boot no faster).
vm_up() {
    mkdir -p $vm_state/sums
    if [[ -n ${KEEP_VM:-} && -s $vm_state/vm ]]; then
        vm=$(<$vm_state/vm)
        tm ps | grep -qw -- $vm || vm=
    else
        vm=
    fi
    if [[ -z $vm ]]; then
        rm -rf $vm_state/sums
        mkdir -p $vm_state/sums
        local layer=macos-27.2-quiet
        if tm layers | awk '$1 == "ferry-macos" {found = 1} END {exit !found}'; then layer=ferry-macos; fi
        vm=$(tm start $layer --ephemeral --memory 4096 --retina --by $1)
        print -r -- $vm > $vm_state/vm
    fi
    tm wait $vm > /dev/null
    # Named `hal`, as the mock library's device is, so no shot shows the
    # VM's own name (a Mac's served folders are its Local Hostname's).
    guest 'for k in LocalHostName ComputerName HostName; do sudo -n scutil --set $k hal; done'
    tm resize $vm 2880x1800 > /dev/null 2>&1 || true
    # A recording a failed run left going, which would refuse `still`'s.
    tm record $vm --stop > /dev/null 2>&1 || true
    if vm_put $tmp/windows /tmp/windows; then guest 'chmod +x /tmp/windows'; fi
    guest /tmp/windows > $tmp/windows.txt
    local points=(${=$(awk -F'\t' '$1 == "screen" {print $2}' $tmp/windows.txt)})
    local pixels=(${=$(awk -F'\t' '$1 == "pixels" {print $2}' $tmp/windows.txt)})
    scale=$(( pixels[1] / points[1] ))
}

# Copies a file into the VM unless the same is there already: `vm_put
# HOST GUEST [SUM]`, SUM what identifies it (its SHA-256 if not given);
# fails, copying nothing, if it's there.
vm_put() {
    local sum=${3:-$(shasum -a 256 < $1)} key=$vm_state/sums/${2//\//%}
    if [[ -f $key && $(<$key) == $sum ]]; then return 1; fi
    tm put $vm $1 $2 > /dev/null
    print -r -- $sum > $key
}

# What the directories DIR... hold, for vm_put's SUM: each file's path,
# size, and time, summed.
listing() { find "$@" -type f -print0 | sort -z | xargs -0 stat -f '%N %z %m' | shasum -a 256 }

# The guest's server of the mock library named as a NAS, NAME, so
# Settings › Sources shows "NAME › media": NAME.local in /etc/hosts, at the
# guest's own addresses on its network, as a NAS is on a LAN (an IPv6 one
# too, else each lookup of a `.local` name there stalls 5 seconds); the
# server (`serving`, the guest's command starting it) started again while
# the guest's host name is NAME, as it answers only a `Host` of an
# address or its own name, taken as it starts; and the sources at
# loopback in the guest's data directory DATA moved there, each crawled
# anew: `nas NAME CLI DATA`, CLI the app's command-line app in the guest.
nas() {
    guest "sudo -n sed -i '' '/ $1[.]local\$/d' /etc/hosts
        for a in \$(ipconfig getifaddr en0) \$(ifconfig en0 | awk '/inet6/ && !/fe80/ {print \$2; exit}'); do print \$a $1.local; done | sudo -n tee -a /etc/hosts > /dev/null
        moves=(\$($2 --data $3 source list | sed -nE 's|^([0-9a-f]+)  http://127[.]0[.]0[.]1(:[0-9]+/[^ ]*) .*|\1 http://$1.local\2|p'))
        sudo -n scutil --set HostName $1; pkill -f '^$2 .* serve '
        for i in {1..50}; do pgrep -f '^$2 .* serve ' > /dev/null || break; sleep 0.1; done
        $serving
        for i in {1..50}; do curl -sf -o /dev/null \$moves[2] && break; sleep 0.1; done
        sudo -n scutil --set HostName hal
        for id url in \$moves; do $2 --data $3 source move \$id \$url > /dev/null; done"
}

# A new device offering to pair, named perihelion (an offer is named by
# its computer's host name, the guest's for the moment it starts), on
# the mock library's service, never paired: `offer CLI DNSSD`, CLI the
# app's command-line app in the guest, DNSSD its `NAME=VALUE`; `offer_stop
# CLI` ends it.
offer() {
    offer_stop $1
    guest "rm -rf /tmp/offer; sudo -n scutil --set HostName perihelion
        ($2 nohup $1 --data /tmp/offer person pair > /tmp/offer.log 2>&1 &)
        for i in {1..50}; do grep -q '^listening' /tmp/offer.log && break; sleep 0.1; done
        sudo -n scutil --set HostName hal; grep -q '^listening' /tmp/offer.log"
}
offer_stop() { guest "pkill -f '^$1 --data /tmp/offer ' || true" }

# The VM stopped unless it's kept; `vm_forget` first, on a failure, so a
# kept one has everything copied again.
vm_end() {
    if [[ -n $vm && -z ${KEEP_VM:-} ]]; then
        tm stop $vm > /dev/null 2>&1 || true
        rm -f $vm_state/vm
    fi
    vm=
}
vm_forget() { rm -rf $vm_state/sums }

# A guest command quitting the app and waiting for it to go, up to 10
# seconds, for a launch's fresh start.
quitting="pkill -x $app; for i in {1..100}; do pgrep -x $app > /dev/null || break; sleep 0.1; done"

# The app's frontmost window's bounds in `win`, the guest's windows in
# $tmp/windows.txt: `opened [COUNT]`, once COUNT (1 if not given) of its
# windows are there and holding still for half a second; `window`, now.
opened() {
    guest "/tmp/windows --wait $app ${1:-1}" > $tmp/windows.txt || { echo "error: the Mac app's window didn't appear" >&2; exit 1 }
    win=$(awk -F'\t' -v app=$app '$2 == app && $3 == 0 {print $4; exit}' $tmp/windows.txt)
}
window() {
    guest /tmp/windows > $tmp/windows.txt
    win=$(awk -F'\t' -v app=$app '$2 == app && $3 == 0 {print $4; exit}' $tmp/windows.txt)
    [[ -n $win ]] || { echo "error: the Mac app has no window" >&2; exit 1 }
}

# Answers macOS's Local Network prompt if it's up (UserNotificationCenter's
# window, layer 8, over the app's window's top), as it comes when it will
# in a launch, until a build has been allowed: Allow, at its foot's right,
# inside its shadow, once it's stopped sliding in (a click before is
# lost), until it's gone. Whether it was up, in `asked`.
allow() {
    asked=
    local prompt last= i
    for i in {1..100}; do
        guest /tmp/windows > $tmp/windows.txt
        prompt=$(awk -F'\t' '$2 == "UserNotificationCenter" {print $4; exit}' $tmp/windows.txt)
        [[ -n $prompt ]] || return 0
        asked=1
        if [[ $prompt == $last ]]; then
            local p=(${=prompt})
            tm click $vm $(( (p[1] + p[3] - 146) * scale )),$(( (p[2] + p[4] - 105) * scale )) > /dev/null
            # Its fade out, before it's taken as still up.
            sleep 0.5
            last=
        else
            last=$prompt
            sleep 0.2
        fi
    done
}

# Sizes the window as a person would, as SwiftUI sizes it again after the
# app could, and AppKit keeps a frame set by defaults (`NSWindow Frame`)
# above the Dock, where the shots' windows reach: dragged by the point
# GX,GY in it (its title bar's or toolbar's empty part) to X,Y, then by
# its corner to W×H: `place GX GY X Y W H [COUNT]`, in points, once
# COUNT of the app's windows are open (1 if not given; the frontmost
# placed, as a launch may open one, then another in front of it); neither
# drag if it's there already. The corner is taken 1 point in: past macOS 27's rounded
# corner, in the resize area AppKit keeps around it, so it never lands on
# the content (a scroller at the window's foot, which 8 points in did,
# paging it instead); and taken again, the Local Network prompt answered
# first, until the window's that size (within a few points), as while the
# prompt is up, which it may be at any moment of a launch, the window
# moves but doesn't resize.
place() {
    local gx=$1 gy=$2 i
    shift 2
    opened ${5:-1}
    allow
    b=(${=win})
    if (( b[1] != $1 || b[2] - $2 > 1 || $2 - b[2] > 1 )); then
        tm click $vm $(( (b[1] + gx) * scale )),$(( (b[2] + gy) * scale )) --drag-to $(( ($1 + gx) * scale )),$(( ($2 + gy) * scale )) --duration 600 > /dev/null
    fi
    for i in {1..5}; do
        window
        b=(${=win})
        (( b[3] - $3 <= 4 && $3 - b[3] <= 4 && b[4] - $4 <= 4 && $4 - b[4] <= 4 )) && return
        allow
        tm click $vm $(( (b[1] + b[3] - 1) * scale )),$(( (b[2] + b[4] - 1) * scale )) --drag-to $(( (b[1] + $3 - 1) * scale )),$(( (b[2] + $4 - 1) * scale )) --duration 600 > /dev/null
    done
    echo "error: the Mac app's window didn't size to $3×$4 at $1,$2 (it's ${b[3]}×${b[4]} at ${b[1]},${b[2]})" >&2
    exit 1
}

# The pointer off to the desktop's left, out of a shot, and off the Dock,
# whose names it shows.
park() { tm move $vm $(( 20 * scale )),$(( 450 * scale )) > /dev/null }

# Waits for the app's window to hold still, then shoots the screen into
# FILE: recorded, cropped to the window, for 1.5 seconds, and still if
# that took no frame past its first (a still screen adds none), as a shot
# takes 1.5 seconds and a recording's start and stop half one; giving up
# after a minute.
still() {
    local i frames
    window
    local b=(${=win})
    for i in {1..30}; do
        rm -f $tmp/still.mp4
        tm record $vm $tmp/still.mp4 --fps 30 --crop $(( b[1] * scale )),$(( b[2] * scale )),$(( b[3] * scale )),$(( b[4] * scale )) > /dev/null
        sleep 1.5
        frames=$(tm record $vm --stop | sed -nE 's/.*, ([0-9]+) frames?$/\1/p')
        if (( ${frames:-2} <= 1 )); then
            shoot $1
            return
        fi
    done
    echo "error: the Mac app's window didn't hold still" >&2
    exit 1
}

# Clicks the point X,Y of the app's frontmost window, in points from its
# corner: `poke X Y`.
poke() {
    window
    local b=(${=win})
    tm click $vm $(( (b[1] + $1) * scale )),$(( (b[2] + $2) * scale )) > /dev/null
}

# The window, now, cropped to OUT as `take` crops it: `glance OUT
# RADIUS`, for a window that never holds still (a spinner's), once the
# caller's waited for the rest of it.
glance() {
    park
    allow
    window
    shoot $tmp/mac.png
    $tmp/frame $tmp/mac.png $1 ${=win} $2 $scale
    cp $1 $tmp/$1:t
}

# The window, once still and with no prompt up, cropped to OUT by
# `frame`, its corners' radius RADIUS: `take OUT RADIUS`, the
# pointer parked; kept unsqueezed in $tmp too.
take() {
    local i
    park
    for i in {1..5}; do
        allow
        still $tmp/mac.png
        allow
        [[ -n $asked ]] || break
    done
    $tmp/frame $tmp/mac.png $1 ${=win} $2 $scale
    cp $1 $tmp/$1:t
}
