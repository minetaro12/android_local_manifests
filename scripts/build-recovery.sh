#!/usr/bin/env bash
source "$(dirname "$0")/host.sh"
cd "$tree"
id=$(date -u +%Y%m%d-%H%M%S)
out=$base/artifacts/$id
mkdir "$out"
echo "Build ID: $id"
exec > >(tee "$base/logs/$id.log") 2>&1
src=$HOME/s3-sh/device
dev=device/sharp/rome_sprout
test -s "$src/AndroidProducts.mk"
if [[ ! -e $dev ]]; then
    mkdir -p "$dev"
    touch "$dev/.s3-sh-staging"
fi
[[ -f $dev/.s3-sh-staging && ! -L $dev && ! -e $dev/.git ]] || {
    echo "Refusing to replace an existing checkout: $dev" >&2
    exit 1
}
rsync -ac --delete --exclude=.s3-sh-staging "$src/" "$dev/"
(cd "$dev" && find . -type f -print0 | sort -z | xargs -0 sha256sum) > "$out/device.sha256"
repo manifest -r -o "$out/manifest.xml"

case "${1:-recovery}" in
system)
    # A separate output tree keeps the known Recovery build intact.
    export OUT_DIR=out-s3sh-system
    check_renderscript_clang
    check_webview_apk
    key="$PWD/$dev/prebuilt/verity_key"
    echo "b71362eb96fa27427025644c973ab79cb86796ff3b8578589eedbd71fa02bfd2  $key" | sha256sum -c -
    # Keep the platform's single root/verity_key install rule. The temporary
    # patch only affects this product. A Spot interruption can leave it applied.
    patch_file="$PWD/$dev/normal/verity-key.patch"
    make_tree="$PWD/build/make"
    if git -C "$make_tree" apply --check "$patch_file" 2>/dev/null; then
        git -C "$make_tree" apply "$patch_file"
        trap 'git -C "$make_tree" apply -R "$patch_file"' EXIT
    elif git -C "$make_tree" apply -R --check "$patch_file" 2>/dev/null; then
        echo "S3-SH verity_key rule already present"
    else
        echo "Unexpected Android.mk; check verity_key rule" >&2
        exit 1
    fi
    df -h "$base"
    source build/envsetup.sh
    lunch lineage_rome_sprout_system-userdebug
    [[ $(get_build_var BOARD_BUILD_SYSTEM_ROOT_IMAGE) == true ]]
    [[ $(get_build_var TARGET_COPY_OUT_VENDOR) == vendor ]]
    [[ " $(get_build_var PRODUCT_EXTRA_VNDK_VERSIONS) " == *" 29 "* ]]
    [[ $(get_build_var BOARD_SYSTEMIMAGE_PARTITION_SIZE) == 2854055936 ]]
    m -j"${JOBS:-16}" systemimage checkvintf
    test -s "$ANDROID_PRODUCT_OUT/system.img"
    cmp "$key" "$ANDROID_PRODUCT_OUT/root/verity_key"
    cp "$ANDROID_PRODUCT_OUT/system.img" "$out/"
    for abi in lib lib64; do
        test -s "$ANDROID_PRODUCT_OUT/system/$abi/android.hardware.audio.common@2.0-util.so"
    done
    validation="$HOME/s3-sh/scripts/validation"
    # Keep the image and diagnostics even when libvintf reports incompatibility.
    verdict=PASS
    CHECKVINTF="$ANDROID_HOST_OUT/bin/checkvintf" bash "$validation/run-checkvintf.sh" \
        "$validation" "$ANDROID_PRODUCT_OUT/system" > "$out/checkvintf.log" 2>&1 || verdict=FAIL
    echo "checkvintf: $verdict" | tee -a "$out/checkvintf.log"
    cd "$out"
    sha256sum system.img device.sha256 manifest.xml checkvintf.log > SHA256SUMS
    echo "Verified: $id"
    exit 0
    ;;
recovery) ;;
*) echo "Unknown target" >&2; exit 2 ;;
esac

# Reproduce the original payload only. The stock trailer is never copied.
p=$dev/prebuilt
cmd=$(python3 -c 'import sys; b=open(sys.argv[1],"rb").read(); print((b[64:576]+b[608:1632]).rstrip(b"\0").decode())' "$p/stock-header.bin")
python3 system/tools/mkbootimg/mkbootimg.py --kernel "$p/kernel.gz-dtb" \
    --ramdisk "$p/stock-ramdisk.cpio.gz" --header_version 0 --pagesize 2048 \
    --base 0x80000000 --kernel_offset 0x8000 --ramdisk_offset 0x01000000 \
    --second_offset 0xf00000 --tags_offset 0x100 --cmdline "$cmd" \
    --os_version 10.0.0 --os_patch_level 2020-12 --output "$out/stock-payload.bin"
python3 "$dev/tools/boot.py" adapt-unsigned "$out/stock-payload.bin"
sha256sum "$out/stock-payload.bin"
echo "f6b2bf463a187d1892c83a5ca1b4782e34017aec25587f9e788c3ad15369eab8  $out/stock-payload.bin" | sha256sum -c -
rm "$out/stock-payload.bin"

source build/envsetup.sh
lunch lineage_rome_sprout-userdebug
m -j"${JOBS:-$(nproc)}" bootimage
python3 -B "$dev/tools/recovery.py" export "$ANDROID_PRODUCT_OUT/boot.img" "$out/boot.img"
python3 "$dev/tools/boot.py" check "$out/boot.img"
cd "$out"
sha256sum boot.img device.sha256 manifest.xml > SHA256SUMS
echo "Verified: $id"
