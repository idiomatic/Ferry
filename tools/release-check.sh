#!/bin/sh
# Checks that an app's tree is ready to be released as VERSION, and prints
# the version's section of its changelog, without its heading or the blank
# lines around it, for the release's notes:
#   tools/release-check.sh PART VERSION
# Run from the monorepo's top, as the release workflows do at the tag's
# checkout. PART is the app's directory (cinematheque); VERSION is as
# released, a zero patch dropped (0.2, 0.2.1). Fails, saying why, unless
# VERSION is MAJOR.MINOR or MAJOR.MINOR.PATCH in digits, PART/build.zig.zon's
# version as released is VERSION, PART/apple/Version.xcconfig's
# MARKETING_VERSION is VERSION, and PART/CHANGELOG.md has a `## VERSION`
# section that isn't empty, each file there. Exits 0 when ready, 1 when not
# (a file missing too), and 2 on a usage error. Tested by
# tools/release-check-test.zig, in the root's `zig build test`.
set -eu
usage="usage: tools/release-check.sh PART VERSION"
if [ $# -ne 2 ]; then
    echo "$usage" >&2
    exit 2
fi
part=$1
version=$2
case $part in
    "" | . | .. | */*)
        echo "$usage" >&2
        exit 2
        ;;
esac
if ! printf '%s\n' "$version" | grep -qE '^[0-9]+\.[0-9]+(\.[0-9]+)?$' || [ "$(printf '%s\n' "$version" | wc -l)" -ne 1 ]; then
    echo "error: \"$version\" isn't a version (MAJOR.MINOR or MAJOR.MINOR.PATCH)" >&2
    exit 1
fi
for file in build.zig.zon apple/Version.xcconfig CHANGELOG.md; do
    if [ ! -f "$part/$file" ]; then
        echo "error: $part/$file is missing" >&2
        exit 1
    fi
done

# build.zig.zon's version is semantic (0.2.0); a release's drops a zero
# patch (0.2), as Cinematheque's build.zig's `released` does.
zon=$(sed -n 's/^[[:space:]]*\.version[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' "$part/build.zig.zon")
released=$zon
if printf '%s\n' "$released" | grep -qE '^[0-9]+\.[0-9]+\.0$'; then released=${released%.0}; fi
if [ "$released" != "$version" ]; then
    echo "error: $part/build.zig.zon's version is $zon, released as $released, not $version" >&2
    exit 1
fi

xcconfig=$(sed -n 's/^[[:space:]]*MARKETING_VERSION[[:space:]]*=[[:space:]]*\([^[:space:]]*\).*/\1/p' "$part/apple/Version.xcconfig")
if [ "$xcconfig" != "$version" ]; then
    echo "error: $part/apple/Version.xcconfig's MARKETING_VERSION is $xcconfig, not $version" >&2
    exit 1
fi

awk -v heading="## $version" -v changelog="$part/CHANGELOG.md" '
    $0 == heading { found = 1; inside = 1; next }
    inside && /^## / { inside = 0 }
    inside {
        if ($0 ~ /^[[:space:]]*$/) { blanks++; next }
        if (printed) for (; blanks > 0; blanks--) print ""
        blanks = 0
        print
        printed = 1
    }
    END {
        if (!found) { print "error: " changelog " has no section \"" heading "\"" > "/dev/stderr"; exit 1 }
        if (!printed) { print "error: " changelog "'"'"'s section \"" heading "\" is empty" > "/dev/stderr"; exit 1 }
    }
' "$part/CHANGELOG.md"
