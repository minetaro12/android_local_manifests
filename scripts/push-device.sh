#!/usr/bin/env bash
source "$(dirname "$0")/local.sh"
for file in verity_key recovery-kernel.gz-dtb synaptics_ts.ko kernel.gz-dtb stock-ramdisk.cpio.gz stock-header.bin; do
    test -s "$device/prebuilt/$file"
done
# Only a dedicated, disposable staging directory is mirrored.
ssh "$BUILD_HOST" 'mkdir -p ~/s3-sh/scripts ~/s3-sh/device'
rsync -ac "$scripts/" "$BUILD_HOST:s3-sh/scripts/"
rsync -ac --delete --delete-excluded \
    --include='/*.mk' --include='/normal/***' --include='/recovery.fstab' --include='/recovery/***' \
    --include='/tools/' --include='/tools/boot.py' --include='/prebuilt/' \
    --include='/tools/recovery.py' --include='/tools/usb_ffs_test.py' --include='/tools/ramdisk_test.py' \
    --include='/prebuilt/recovery-kernel.gz-dtb' --include='/prebuilt/synaptics_ts.ko' \
    --include='/prebuilt/verity_key' --include='/prebuilt/kernel.gz-dtb' --include='/prebuilt/stock-ramdisk.cpio.gz' \
    --include='/prebuilt/stock-header.bin' --exclude='*' \
    "$device/" "$BUILD_HOST:s3-sh/device/"
