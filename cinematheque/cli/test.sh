#!/bin/zsh
# The command-line app, end to end: device A founds a library, serves a generated source as
# media, and crawls it; device B pairs to join, syncs, and must match A
# exactly; a change on A reaches B through discovery, and one on B reaches
# A by push; C, paired then removed, is told so, signed; and B's progress reaches
# B's other device, B2 (paired to be B's), only directly.
set -eu

# The mock library's devices announce and look for their own service type,
# never seeing a person's own devices nor theirs them (see discover.zig).
export CINEMATHEQUE_DNSSD=_cinemock._tcp CINEMATHEQUE_DNSSD_PAIR=_cinemock-pair._tcp
here=${0:A:h}
work=${1:-/tmp/cinematheque-cli-test}
cq=$here/../zig-out/bin/cinematheque
gen=$here/../zig-out/bin/gen

(cd $here/.. && zig build cli --release=safe && zig build gen --release=fast)
# Only a directory this test could have made is cleared.
if [[ -e $work && -n $(ls -A $work 2> /dev/null) && ${work:t} != cinematheque-cli-test* ]]; then
    echo "refusing to clear $work: not named cinematheque-cli-test..." >&2
    exit 1
fi
rm -rf $work
mkdir -p $work

$gen $work/media 10
a=(--data $work/a)
b=(--data $work/b)
b2=(--data $work/b2)
c=(--data $work/c)
a_pid=
b_pid=
d_pid=
c1_pid=
c2_pid=
cleanup() {
    kill ${a_pid:-} ${b_pid:-} ${c1_pid:-} ${c2_pid:-} ${d_pid:-} 2> /dev/null || true
}
trap cleanup EXIT
digest() { $cq "$@" library show | awk '/^digest/ { print $2 }' }
# Pairs a new device ($1, a data directory) offering by $2 (`person pair` or `library
# join`) with a member's ($3), which sends the code by $4 (`person pair` or
# `member pair`), at the port the offer prints.
pair() {
    local log=$work/pair.log
    $cq --data $1 ${=2} > $log 2>&1 &
    local offer_pid=$!
    for _ in {1..100}; do grep -q "on port" $log && break; sleep 0.1; done
    local code=$(grep -o 'code [0-9]\{6\}' $log | grep -o '[0-9]*$')
    local port=$(grep -o 'on port [0-9]*' $log | grep -o '[0-9]*$')
    $cq --data $3 ${=4} $code http://127.0.0.1:$port/pair
    wait $offer_pid
}

$cq $a library create
$cq $a serve --port 8191 --media $work/media > $work/a.log 2>&1 &
a_pid=$!
sleep 1
# Devices sync on Ferry's port, any free one, as serving prints it.
syncing() { grep -o 'syncing library [0-9a-f]* on port [0-9]*' $1 | grep -o '[0-9]*$' }
a_sync=$(syncing $work/a.log)
file=$(curl -sf http://127.0.0.1:8191/media/INDEX | awk -F'\t' 'NF > 1 { print $1; exit }' | sed 's|^\./||; s| |%20|g')
[[ $(curl -s -r 0-0 -o /dev/null -w "%{http_code}" "http://127.0.0.1:8191/media/$file") == 206 ]] || { echo "FAIL: no byte ranges from $file"; exit 1; }
$cq $a source add http://127.0.0.1:8191/media/
$cq $a crawl

pair $work/b "library join" $work/a "member pair"
$cq $b sync http://127.0.0.1:$a_sync
[[ $(digest $a) == $(digest $b) ]] || { echo "FAIL: B differs from A after sync"; exit 1; }

$cq $a library set --crawl 168
# Discovery reaches A by this computer's own .local name, as DNS-SD
# advertises it. On a Mac, DNS-SD resolves it, but mDNS sometimes stops
# answering for it (as after VMs come and go); elsewhere the system's
# resolver does, as the app does, which can't without nss-mdns (as in a
# container installed without it, or on musl, which has no NSS). Then
# discovery is skipped, saying why, and B syncs by A's address instead (and
# B2, leaving, is given B's).
own_name_resolves() {
    if [[ $(uname) == Darwin ]]; then
        own_name=$(scutil --get LocalHostName).local
        dns-sd -G v4 $own_name > $work/mdns.log 2>&1 &
        local pid=$!
        sleep 2
        kill $pid 2> /dev/null || true
        wait $pid 2> /dev/null || true
        grep -q " Add " $work/mdns.log
    else
        own_name=$(uname -n).local
        getent hosts $own_name > /dev/null
    fi
}
discovery=1
if own_name_resolves; then
    $cq $b sync
else
    discovery=
    echo "SKIP: discovery: this computer's own name, $own_name, doesn't resolve$([[ $(uname) == Darwin ]] && echo " by mDNS" || echo " by the system's resolver (nss-mdns)")"
    $cq $b sync http://127.0.0.1:$a_sync
fi
[[ $(digest $a) == $(digest $b) ]] || { echo "FAIL: B differs from A after a change"; exit 1; }
$cq $b ls "Movie 0001"
# Help: a shortcut's alone; a bad command line exits with status 2.
[[ $($cq ls -h | grep -c '^  ') -gt 0 && -z $($cq ls -h | grep '^  title show') ]] || { echo "FAIL: ls -h"; exit 1; }
[[ -n $($cq show -h | grep '^  title show') && -z $($cq show -h | grep '^  title list') ]] || { echo "FAIL: show -h"; exit 1; }
$cq -h | grep -q "^Usage:" || { echo "FAIL: -h"; exit 1; }
set +e
$cq $b nonsense > /dev/null 2>&1
[[ $? -eq 2 ]] || { echo "FAIL: a bad command line didn't exit with status 2"; exit 1; }
# A source skips one prefix: --skip given twice isn't a command line.
$cq $b source add http://127.0.0.1:1/twice/ --skip a --skip b > /dev/null 2>&1
[[ $? -eq 2 ]] || { echo "FAIL: a repeated --skip didn't exit with status 2"; exit 1; }
set -e
$cq $b source list | grep -q twice && { echo "FAIL: a repeated --skip added a source"; exit 1; }
$cq $b library show | grep -q "every 168 hours" || { echo "FAIL: library set didn't reach B"; exit 1; }
[[ $($cq $b member list | wc -l) -eq 2 ]] || { echo "FAIL: member list"; exit 1; }
# B's change reaches A by B's push, A pulling nothing.
$cq $b library set --crawl 24
$cq $b sync http://127.0.0.1:$a_sync | grep -q " [1-9][0-9]* pushed" || { echo "FAIL: B pushed nothing"; exit 1; }
$cq $a library show | grep -q "every 24 hours" || { echo "FAIL: B's push didn't reach A"; exit 1; }
# A placeholder on a list, listed by its key, then taken off.
$cq $a want add Watchlist "Movie 9999" --year 2030 --note soon > /dev/null
$cq $a want list | grep -q "t/m/movie-9999/2030	Movie 9999	soon" || { echo "FAIL: want add"; exit 1; }
$cq $a want remove Watchlist t/m/movie-9999/2030 > /dev/null
$cq $a want list | grep -q . && { echo "FAIL: want remove"; exit 1; }

pair $work/c "library join" $work/a "member pair"
$cq $a member remove $($cq $c person show)
$cq $c sync http://127.0.0.1:$a_sync 2>&1 | grep -q "was removed from the library" || { echo "FAIL: a removed member wasn't told"; exit 1; }

item=t/m/movie-0003/1923/v/-
pair $work/b2 "person pair" $work/b "person pair"
$cq $b progress set $item 600 6000
$cq $b progress set $item --watched
$cq $b progress list | grep -q "$item" || { echo "FAIL: progress set --watched"; exit 1; }
$cq $b progress set $item 600 6000
# B's pushes to A, another person's device, leave out B's progress.
$cq $b sync http://127.0.0.1:$a_sync
$cq $a show ${item%/v/-} | grep -q " at " && { echo "FAIL: B pushed its progress to another person"; exit 1; }
$cq $b serve --port 8192 > $work/b.log 2>&1 &
b_pid=$!
sleep 1
b_sync=$(syncing $work/b.log)
$cq $a sync http://127.0.0.1:$b_sync
$cq $a show ${item%/v/-} | grep -q " at " && { echo "FAIL: another person got B's progress"; exit 1; }
$cq $b2 sync http://127.0.0.1:$a_sync
$cq $b2 show ${item%/v/-} | grep -q " at " && { echo "FAIL: B2 got B's progress through A"; exit 1; }
$cq $b2 sync http://127.0.0.1:$b_sync
$cq $b2 show ${item%/v/-} | grep " at " || { echo "FAIL: B2 didn't get B's progress from B"; exit 1; }
$cq $b2 progress remove $item
$cq $b2 progress list | grep -q . && { echo "FAIL: progress remove"; exit 1; }
# B removes B2, which is told so, signed, when it next syncs; it leaves,
# and could pair again as a new device.
$cq $b2 sync http://127.0.0.1:$b_sync > /dev/null
b2_device=$($cq $b device list | grep -E '^[0-9a-f]{64}  ' | grep -v "this device" | awk '{ print $1 }' | head -1)
$cq $b device remove $b2_device
$cq $b2 sync http://127.0.0.1:$b_sync 2>&1 | grep -q "was removed from the library" || { echo "FAIL: a removed device wasn't told"; exit 1; }
# Leaving syncs with every device B2 finds or was given, so it hears again
# that it's removed (a new process, it hasn't); without discovery, it's
# given B's address.
[[ -n $discovery ]] || $cq $b2 device add http://127.0.0.1:$b_sync
$cq $b2 library leave
$cq $b2 library show 2>&1 | grep -q "has no library" || { echo "FAIL: library leave"; exit 1; }

source=$($cq $a source list | cut -d" " -f1)
$cq $a source set $source --quality "Test 720p"
$cq $a crawl $source --workers 4
$cq $a source show $source | grep -q 'quality    "Test 720p"' || { echo "FAIL: source set"; exit 1; }
$cq $a show t/m/movie-0003/1923 | grep -q test-720p || { echo "FAIL: source set didn't move copies"; exit 1; }
# Two devices without --port: the first may get 8008 (unless something else
# holds it); the second is refused, exiting 1, never serving on another port
# that a bookmarked localhost:8008 wouldn't reach. New ones, in setup,
# syncing nothing (C, removed, would leave as it synced).
$cq --data $work/e1 serve > $work/c1.log 2>&1 &
c1_pid=$!
sleep 1
$cq --data $work/e2 serve > $work/c2.log 2>&1 &
c2_pid=$!
sleep 1
# Still serving (killed, so not 1), it wasn't refused.
kill $c1_pid $c2_pid 2> /dev/null || true
wait $c1_pid 2> /dev/null || true
refused=0
wait $c2_pid 2> /dev/null || refused=$?
grep -q "on port 8008" $work/c1.log || grep -q "port 8008 is in use" $work/c1.log || { echo "FAIL: the first serve"; cat $work/c1.log; exit 1; }
[[ $refused == 1 ]] && grep -q "^error: port 8008 is in use" $work/c2.log || { echo "FAIL: the second serve wasn't refused 8008 (exit $refused)"; cat $work/c2.log; exit 1; }

# Two drives' mount points under served media: one unplugged is unavailable (one
# marker), its copy kept, even over a restart; plugged back in, the marker
# goes; forgotten, its copy goes.
d=(--data $work/d)
mkdir -p $work/drives/archive0001 $work/drives/archive0002
cp "$work/media/$(cd $work/media && find . -name '*.mkv' | head -1)" "$work/drives/archive0001/Archive Movie (2001).mkv"
cp "$work/media/$(cd $work/media && find . -name '*.mkv' | head -1)" "$work/drives/archive0002/Other Movie (2002).mkv"
$cq $d library create
drives() {
    if [[ -n ${d_pid:-} ]]; then
        kill $d_pid 2> /dev/null || true
        wait $d_pid 2> /dev/null || true
    fi
    $cq $d serve --port 8194 --media $work/drives > $work/d.log 2>&1 &
    d_pid=$!
    sleep 1
}
drives
$cq $d source add http://127.0.0.1:8194/media/
$cq $d crawl > /dev/null
rm "$work/drives/archive0001/Archive Movie (2001).mkv"
drives
$cq $d crawl | grep -q "1 directories unavailable" || { echo "FAIL: an unplugged drive wasn't unavailable"; exit 1; }
$cq $d source show http://127.0.0.1:8194/media/ | grep -q "copies     2" || { echo "FAIL: an unplugged drive's copy went"; exit 1; }
$cq $d source show http://127.0.0.1:8194/media/ | grep -q "unavailable     /archive0001" || { echo "FAIL: source show"; exit 1; }
cp "$work/media/$(cd $work/media && find . -name '*.mkv' | head -1)" "$work/drives/archive0001/Archive Movie (2001).mkv"
drives
$cq $d crawl | grep -q "0 directories unavailable" || { echo "FAIL: a drive back stayed unavailable"; exit 1; }
rm "$work/drives/archive0001/Archive Movie (2001).mkv"
drives
$cq $d crawl > /dev/null
$cq $d source remove http://127.0.0.1:8194/media/ --unavailable /archive0001
$cq $d source show http://127.0.0.1:8194/media/ | grep -q "copies     1" || { echo "FAIL: source remove --unavailable"; exit 1; }
kill $d_pid

$cq $c device add http://127.0.0.1:8191
$cq $c device list | grep -q "8191  added" || { echo "FAIL: device add"; exit 1; }
$cq $c device forget http://127.0.0.1:8191
$cq $c device list | grep -q "  added" && { echo "FAIL: device forget"; exit 1; }

echo PASS
