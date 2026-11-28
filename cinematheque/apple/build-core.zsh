#!/bin/zsh
# Builds the core's static library for each architecture Xcode is building,
# for the platform it's building for (macOS, tvOS, iOS, or their simulators), and
# combines them, since Zig builds one target at a time. Each is linked, with
# the stamp object beside it (the build's version and revision, apart so a
# commit recompiles nothing else), into
# one object exporting only the C interfaces (cq_*, and Ferry's ferry_* and
# ferry_freight_*), so the compiler runtime
# Zig bundles stays private and can't clash with Xcode's.
set -eu
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
case $PLATFORM_NAME in
    macosx) os=macos; platform=macos; version=$MACOSX_DEPLOYMENT_TARGET; abi= ;;
    appletvos) os=tvos; platform=tvos; version=$TVOS_DEPLOYMENT_TARGET; abi= ;;
    appletvsimulator) os=tvos; platform=tvos-simulator; version=$TVOS_DEPLOYMENT_TARGET; abi=-simulator ;;
    iphoneos) os=ios; platform=ios; version=$IPHONEOS_DEPLOYMENT_TARGET; abi= ;;
    iphonesimulator) os=ios; platform=ios-simulator; version=$IPHONEOS_DEPLOYMENT_TARGET; abi=-simulator ;;
    *) print -u2 "error: no core for $PLATFORM_NAME"; exit 1 ;;
esac
# Debug builds' core is Zig's Debug, compiling several times faster (Ferry
# connects around Zig 0.17.1's panic on an interrupted connect, which once
# kept them ReleaseSafe: Ferry's ferry/net/connecting.zig); every other's
# ReleaseSafe, as releases' are.
if [[ $CONFIGURATION == Debug ]]; then
    optimize=(-Doptimize=Debug)
else
    optimize=(--release=safe)
fi
out="$DERIVED_FILE_DIR/core"
libs=()
cd "$SRCROOT/../core"
for arch in ${=ARCHS}; do
    case $arch in
        arm64) zig_arch=aarch64 ;;
        *) zig_arch=$arch ;;
    esac
    zig build $optimize -Dversion=$MARKETING_VERSION -Dtarget=$zig_arch-$os.$version$abi --sysroot "$SDKROOT" --prefix "$out/$arch"
    xcrun ld -r -arch $arch -platform_version $platform $version $version -exported_symbol '_cq_*' -exported_symbol '_ferry_*' -all_load "$out/$arch/lib/libcinematheque.a" "$out/$arch/lib/stamp.o" -o "$out/$arch/core.o"
    rm -f "$out/$arch/libcore.a"
    xcrun libtool -static -o "$out/$arch/libcore.a" "$out/$arch/core.o"
    libs+=("$out/$arch/libcore.a")
done
mkdir -p "$out/lib"
lipo -create $libs -output "$out/lib/libcinematheque.a"
