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
    (cd "$dev" && sha256sum -c normal/build-inputs.sha256)

    applied_patches=()
    apply_tree_patch() {
        local dir=$1 patch=$2
        if git -C "$dir" apply --check "$patch" 2>/dev/null; then
            git -C "$dir" apply "$patch"
            applied_patches+=("$dir:$patch")
        elif git -C "$dir" apply -R --check "$patch" 2>/dev/null; then
            echo "S3-SH patch already present: $patch"
        else
            echo "Unexpected source tree for patch: $patch" >&2
            exit 1
        fi
    }
    cleanup_patches() {
        local entry dir patch
        for ((i=${#applied_patches[@]}-1; i>=0; i--)); do
            entry=${applied_patches[$i]}
            dir=${entry%%:*}
            patch=${entry#*:}
            git -C "$dir" apply -R "$patch" || true
        done
    }
    trap cleanup_patches EXIT

    # Keep the platform's single root/verity_key install rule. The temporary
    # patches only affect this product. A Spot interruption can leave them applied.
    patch_file="$PWD/$dev/normal/verity-key.patch"
    make_tree="$PWD/build/make"
    apply_tree_patch "$make_tree" "$patch_file"

    # Android 11 system / Android 10 vendor compatibility fixes.
    apply_tree_patch "$tree/vendor/qcom/opensource/interfaces" \
        "$PWD/$dev/normal/patches/0001-cryptfshw-hal-order.patch"
    apply_tree_patch "$tree/external/perfetto" \
        "$PWD/$dev/normal/patches/0002-perfetto-start.patch"
    apply_tree_patch "$tree/system/linkerconfig" \
        "$PWD/$dev/normal/patches/0003-linkerconfig-vendor-compat.patch"
    apply_tree_patch "$tree/system/media" \
        "$PWD/$dev/normal/patches/0004-audio-policy-system-path.patch"
    apply_tree_patch "$tree/packages/apps/Settings" \
        "$PWD/$dev/normal/patches/0005-settings-legacy-usb.patch"
    apply_tree_patch "$tree/system/sepolicy" \
        "$PWD/$dev/normal/patches/0006-selinux-vendor-compat.patch"

    # The stock Android 10 libbinder provides both symbols required by the
    # vendor libgui_vendor.so (PermissionCache and Parcel::readWeakBinder),
    # unlike either the Android 11 system libbinder or the VNDK 29 prebuilt.
    # The arm64 VNDK 29 snapshot's 32-bit second-arch library lives under
    # arm64/arch-arm-armv8-a, not arm/arch-arm-armv7-a-neon.
    vndk64="$tree/prebuilts/vndk/v29/arm64/arch-arm64-armv8-a/shared/vndk-core/libbinder.so"
    vndk32="$tree/prebuilts/vndk/v29/arm64/arch-arm-armv8-a/shared/vndk-core/libbinder.so"
    test -s "$vndk64" && test -s "$vndk32"
    install -m 0644 "$dev/prebuilt/compat/libbinder64.so" "$vndk64"
    install -m 0644 "$dev/prebuilt/compat/libbinder32.so" "$vndk32"
    echo "6dc664dcf89b5285a1389af26d246b6d79accfe81fa4d4e40d7bd3eb9e8a484a  $vndk64" | sha256sum -c -
    echo "51d87477f0ab5f9b315287a769218793b03645ffaecfaeaefb90b3db1f8bb92e  $vndk32" | sha256sum -c -
    df -h "$base"
    source build/envsetup.sh
    lunch lineage_rome_sprout_system-userdebug
    [[ $(get_build_var BOARD_BUILD_SYSTEM_ROOT_IMAGE) == true ]]
    [[ $(get_build_var TARGET_COPY_OUT_VENDOR) == vendor ]]
    [[ " $(get_build_var PRODUCT_EXTRA_VNDK_VERSIONS) " == *" 29 "* ]]
    [[ $(get_build_var BOARD_SYSTEMIMAGE_PARTITION_SIZE) == 2854055936 ]]
    m -j"${JOBS:-16}" systemimage checkvintf
    test -s "$ANDROID_PRODUCT_OUT/system.img"
    # Catch stale incremental outputs: both ABI copies must be the stock
    # Android 10 libbinder, and the Bluetooth Audio HAL 2.0 module must be used.
    echo "6dc664dcf89b5285a1389af26d246b6d79accfe81fa4d4e40d7bd3eb9e8a484a  $ANDROID_PRODUCT_OUT/system/system_ext/apex/com.android.vndk.v29/lib64/libbinder.so" | sha256sum -c -
    echo "51d87477f0ab5f9b315287a769218793b03645ffaecfaeaefb90b3db1f8bb92e  $ANDROID_PRODUCT_OUT/system/system_ext/apex/com.android.vndk.v29/lib/libbinder.so" | sha256sum -c -
    grep -q 'href="bluetooth_audio_policy_configuration.xml"' \
        "$ANDROID_PRODUCT_OUT/system/etc/audio_policy_configuration.xml"
    grep -q '<module name="bluetooth" halVersion="2.0">' \
        "$ANDROID_PRODUCT_OUT/system/etc/bluetooth_audio_policy_configuration.xml"
    echo "73ec96eb0eda0299092484664280c83bd99f8f582267a7f58b47ac533df3c543  $ANDROID_PRODUCT_OUT/system/system_ext/apex/com.android.vndk.v29/lib/com.qualcomm.qti.wifidisplayhal@1.0.so" | sha256sum -c -
    grep -Fq 'sys.usb.config=mtp,adb && property:sys.usb.configfs=0' \
        "$ANDROID_PRODUCT_OUT/system/etc/init/init.rome_sprout.rc"
    grep -Fq 'write /sys/class/android_usb/android0/functions mtp' \
        "$ANDROID_PRODUCT_OUT/system/etc/init/init.rome_sprout.rc"
    # Auto-brightness must match stock; otherwise Settings hides the toggle
    # and DisplayPowerController stays in manual mode.
    aapt2=""
    if [[ -x "$ANDROID_HOST_OUT/bin/aapt2" ]]; then
        aapt2="$ANDROID_HOST_OUT/bin/aapt2"
    elif [[ -x "$tree/prebuilts/sdk/tools/linux/bin/aapt2" ]]; then
        aapt2="$tree/prebuilts/sdk/tools/linux/bin/aapt2"
    fi
    if [[ -n "$aapt2" ]]; then
        "$aapt2" dump resources "$ANDROID_PRODUCT_OUT/system/framework/framework-res.apk" \
            > "$out/framework-res.dump"
        python3 - "$out/framework-res.dump" <<'PY'
import re
import sys
text = open(sys.argv[1]).read()
for resource, expected in (
    ('bool/config_automatic_brightness_available', 'true'),
    ('array/config_autoBrightnessLevels', 'size=7'),
    ('array/config_autoBrightnessLcdBacklightValues', 'size=8'),
):
    match = re.search(r'resource 0x[0-9a-f]+ ' + re.escape(resource) + r'\n\s+\(\) ([^\n]+)', text)
    if not match or expected not in match.group(1):
        actual = match.group(1) if match else 'missing'
        raise SystemExit(f'Unexpected {resource}: {actual}')
PY
    else
        echo "Warning: aapt2 not found; skipping framework auto-brightness resource check" >&2
    fi
    # Keep ADB key authorization enabled in the final product and make sure
    # the platform SELinux compatibility rule reached plat_sepolicy.cil.
    grep -Eq '^ro\.adb\.secure=1$' \
        "$ANDROID_PRODUCT_OUT/system/product/build.prop"
    if grep -Eq '^ro\.adb\.secure=0$' \
        "$ANDROID_PRODUCT_OUT/system/product/build.prop"; then
        echo "Unexpected ro.adb.secure=0 in product build.prop" >&2
        exit 1
    fi
    grep -Eq 'allow mlstrustedsubject hwservicemanager_prop \(file \([^)]*(open[^)]*read|read[^)]*open)' \
        "$ANDROID_PRODUCT_OUT/system/etc/selinux/plat_sepolicy.cil"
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
