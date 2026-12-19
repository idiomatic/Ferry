#!/bin/zsh
# Makes a mock library of audiobooks in DIRECTORY, for screenshots and
# demos: made-up books by made-up authors, each a folder of silent AAC
# tracks (a chapter each) tagged as Music tags them, with a generated
# cover beside them, two with a transcript. With --data and --serve, also
# a data directory whose library has looked through it, served by another
# device's data directory, with places in some books. The same every run.
# See README.md.
set -eu

# The mock library's devices announce and look for their own service type,
# never seeing a person's own devices nor theirs them (see discover.zig).
export PHONOTHEQUE_DNSSD=_pqmock._tcp PHONOTHEQUE_DNSSD_PAIR=_pqmock-pair._tcp
here=${0:A:h}
script=$0
pq=$here/../zig-out/bin/phonotheque
# Written in every directory this script makes, so only those are cleared.
mark=.phonotheque-mock

usage() {
    echo "usage: $script [--data DATA --serve SERVE] DIRECTORY" >&2
    exit 2
}

dir= data= serve=
while (( $# )); do
    case $1 in
        --data) (( $# >= 2 )) || usage; data=${2:A}; shift 2 ;;
        --serve) (( $# >= 2 )) || usage; serve=${2:A}; shift 2 ;;
        -*) usage ;;
        *) [[ -z $dir ]] || usage; dir=${1:A}; shift ;;
    esac
done
[[ -n $dir && -z $data$serve || -n $dir && -n $data && -n $serve ]] || usage
whence ffmpeg > /dev/null || { echo "error: no ffmpeg: install it (brew install ffmpeg)" >&2; exit 1 }
whence swiftc > /dev/null || { echo "error: no swiftc: install Xcode or its command-line tools" >&2; exit 1 }

# Empties a directory this script made, or makes it; refuses any other.
claim() {
    if [[ -n $(ls -A -- $1 2> /dev/null) && ! -e $1/$mark ]]; then
        echo "error: refusing to overwrite $1: it isn't empty, and this script didn't make it" >&2
        exit 1
    fi
    rm -rf -- $1
    mkdir -p -- $1
    : > $1/$mark
}

claim $dir
[[ -z $data ]] || { claim $data; claim $serve }
tmp=$(mktemp -d)
serve_pid=
cleanup() {
    [[ -z $serve_pid ]] || kill $serve_pid 2> /dev/null || true
    serve_pid=
    rm -rf -- $tmp
}
# On a failure too: zsh skips the EXIT trap when `set -e` stops it within
# a function.
trap cleanup EXIT
trap 'cleanup; exit 1' ZERR

swiftc -O $here/mock-covers.swift -o $tmp/mock-covers
swiftc -O $here/mock-tracks.swift -o $tmp/mock-tracks
# An hour of silence, which each track is cut from.
ffmpeg -v error -nostdin -y -f lavfi -i anullsrc=r=22050:cl=mono -t 3600 -c:a aac -b:a 64k $tmp/silence.m4a

# Dates a file as of a day, so what sorts by date is the same every run.
stamp() { TZ=UTC touch -t ${2}01011200 -- $1 }

# A chapter's length in seconds, 18 to 43 minutes, from its book and
# number: `length TITLE N`.
length() {
    local h=0 c
    for c in ${(s::)1}; do (( h = (h * 31 + #c) % 9973 )); done
    print -- $(( 1080 + (h * 7 + $2 * 613) % 1500 ))
}

# Numbers as words, for chapters called by them.
words=(One Two Three Four Five Six Seven Eight Nine Ten Eleven Twelve Thirteen Fourteen Fifteen Sixteen Seventeen Eighteen Nineteen Twenty)

# Chapters' titles where a book names them, by its title; else "Chapter
# One" and on.
typeset -A named
named=(
    "The Ninth Meridian" "Opening Credits|Harrowgate|The Meridian Stone|Saltmere|A Ledger in the Rain|The Drowned Survey|Oren's Question|What the Farmers Kept|The Bent Line|Ashfall|The Cartographers' Hall|Bearings|The Quiet Province|Northward|The Ice Road|The Stone Speaks|Ninth|End Credits"
    "Night Ferry to Corvane" "The Last Crossing|Lantern|The House at the Top|Don't Open the Tower|Low Tide|The Chapel Without Glass|The Keeper's Daughter|Equinox|What the Light Was|Home Water"
    "The Copper Orchard" "Prologue|Seedlings|The Grafting|A Dry Summer|Copper|The Auction|Rootstock|Windfall|The Long Frost|Harvest|Epilogue"
)

# A book: `book FORMAT AUTHOR TITLE NARRATOR YEAR GENRE SERIES PLACE
# CHAPTERS MOTIF TOP BOTTOM [PROSE]`, its tracks under FORMAT/AUTHOR/
# [SERIES/PLACE. ]TITLE, a chapter each, with its cover (cover.jpg), and
# from PROSE (a file of mock-library/), its transcript.
book() {
    local format=$1 author=$2 title=$3 narrator=$4 year=$5 genre=$6 series=$7 place=$8 count=$9 motif=$10 top=$11 bottom=$12 prose=${13:-}
    local folder=$dir/$format/$author
    [[ -z $series ]] && folder+=/$title || folder+="/$series/$place. $title"
    mkdir -p -- $folder
    local over=
    [[ -z $series ]] || over="$series · Book $place"
    print -r -- "$folder/cover.jpg"$'\t'800$'\t'$top$'\t'$bottom$'\t'$motif$'\t'$title$'\t'$author$'\t'$over >> $tmp/covers.tsv
    local titles=() lengths=() i name n
    [[ -n ${named[$title]-} ]] && titles=("${(@s:|:)named[$title]}")
    (( ${#titles} )) && count=${#titles}
    for i in {1..$count}; do
        name=${titles[i]:-Chapter ${words[i]}}
        n=$(length $title $i)
        # Credits are short.
        [[ $name == *Credits ]] && n=$(( 40 + i % 30 ))
        lengths+=($n)
        local file=$folder/$(printf %02d $i)\ $name.m4a
        ffmpeg -v error -nostdin -y -i $tmp/silence.m4a -t $n -c copy -movflags +faststart \
            -metadata title=$name -metadata album=$title -metadata album_artist=$author -metadata artist=$author \
            -metadata composer=$narrator -metadata track=$i/$count -metadata date=$year -metadata genre=$genre \
            -metadata copyright="℗ $year Mock Audio" $file
        $tmp/mock-tracks pad $file 64 $n
        stamp $file $year
    done
    if [[ -n $prose ]]; then
        $tmp/mock-tracks transcript $here/mock-library/$prose $lengths | gzip -9n > $folder/$title.vtt.gz
        stamp $folder/$title.vtt.gz $year
    fi
}

# The catalog: a few authors, two series, and standalones, every name
# made up.
book AAC "Imogen Valdry" "The Ninth Meridian" "Bastian Leclair" 2020 Fantasy "Cartographers of Ash" 1 0 meridians 3d5a6b 13232b the-ninth-meridian.txt
book AAC "Imogen Valdry" "Ashfall Survey" "Bastian Leclair" 2023 Fantasy "Cartographers of Ash" 2 17 meridians 7a4a3a 2a1712
book AAC "Wren Castellane" "The Lantern Tide" "Odile Marchetti" 2017 Fantasy "The Saltglass Chronicles" 1 14 waves 2b6f8f 0c2233
book AAC "Wren Castellane" "A Harbor of Moths" "Odile Marchetti" 2019 Fantasy "The Saltglass Chronicles" 2 16 waves 6b5b95 1e1838
book AAC "Wren Castellane" "The Drowned Bell" "Odile Marchetti" 2022 Fantasy "The Saltglass Chronicles" 3 15 waves 2f7a6a 0b2620
book AAC "Marisol Teague" "Night Ferry to Corvane" "Junie Fairweather" 2018 Mystery "" "" 0 lighthouse 4a6a8a 101826 night-ferry-to-corvane.txt
book AAC "Marisol Teague" "Paper Lighthouses" "Junie Fairweather" 2024 Mystery "" "" 12 lighthouse c46a4a 3a1410
book AAC "Tobias Quillfeather" "The Copper Orchard" "Hollis Adeyemi" 2021 Fiction "" "" 0 orchard b8733a 3b200c
book AAC "Anselm Holloway" "The Clockmaker's Almanac" "Perrin Achterberg" 2016 Fiction "" "" 13 gears 8a7a5a 2a2418
book AAC "Casimir Dray" "The Long Quiet of Hollow Station" "Maren Osei" 2023 "Science Fiction" "Hollow Station" 1 19 stars 2a2a5a 07071a
book AAC "Casimir Dray" "Orbit of Small Hours" "Maren Osei" 2025 "Science Fiction" "Hollow Station" 2 20 stars 5a2a5a 12071a
book AAC "Ottoline Fairbairn" "Weather for Beginners" "Ottoline Fairbairn" 2025 Nonfiction "" "" 11 sun e0a030 8a3a10
book AAC "Desmond Okafor-Lind" "Small Engines of the Sea" "Desmond Okafor-Lind" 2022 Nonfiction "" "" 14 rings 2a7a8a 0a2a30

$tmp/mock-covers < $tmp/covers.tsv
for f in $dir/**/cover.jpg; do stamp $f 2016; done

[[ -n $data ]] || exit 0

# The library: a device serving DIRECTORY (SERVE, keeping its port, so
# serving it again serves it at the source's address), and the person's
# own device (DATA), which looks through it and has listened to a few.
[[ -x $pq ]] || (cd $here/.. && zig build)
$pq --data $serve library create Mock > /dev/null
$pq --data $serve serve --media $dir > $tmp/serve.log 2>&1 &
serve_pid=$!
port=
for i in {1..100}; do
    port=$(grep -oE 'on port [0-9]+, at /media/' $tmp/serve.log | grep -oE '[0-9]+' || true)
    [[ -z $port ]] || break
    sleep 0.1
done
[[ -n $port ]] || { echo "error: the mock library isn't served:" >&2; cat $tmp/serve.log >&2; exit 1 }
$pq --data $data library create Home > /dev/null
$pq --data $data person set --name Avery > /dev/null
$pq --data $data device set --name hal > /dev/null
$pq --data $data source add http://127.0.0.1:$port/media/ > /dev/null
$pq --data $data crawl > /dev/null
# Places, the latest played last: one finished, three partway, the rest
# untouched.
$pq --data $data progress set "a/wren-castellane/the-lantern-tide" --finished > /dev/null
$pq --data $data progress set "a/tobias-quillfeather/the-copper-orchard" 13870 > /dev/null
$pq --data $data progress set "a/wren-castellane/a-harbor-of-moths" 21400 > /dev/null
$pq --data $data progress set "a/marisol-teague/night-ferry-to-corvane" 150 > /dev/null
$pq --data $data progress set "a/imogen-valdry/the-ninth-meridian" 6680 > /dev/null
kill $serve_pid
wait $serve_pid 2> /dev/null || true
serve_pid=
print "Served at http://127.0.0.1:$port/media/ by:"
print "  PHONOTHEQUE_DNSSD=$PHONOTHEQUE_DNSSD PHONOTHEQUE_DNSSD_PAIR=$PHONOTHEQUE_DNSSD_PAIR $pq --data ${(q)serve} serve --media ${(q)dir}"
