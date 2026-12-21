#!/usr/bin/env bash
# Invoked only in the isolated transient build unit on s3-sh-builder.
set -euo pipefail
umask 077
[[ $PWD == /mnt/build/kernel-20* && -n ${INVOCATION_ID:-} && $EUID != 0 ]]
base=$PWD
src=$base/src
obj=$base/out
art=$base/results
tc=/mnt/build/lineage/prebuilts/gcc/linux-x86
cross=$tc/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-android-
export PATH="$(dirname "$cross"):$tc/arm/arm-linux-androideabi-4.9/bin:/usr/bin:/bin"
export HOME=$base/home LC_ALL=C ARCH=arm64 CROSS_COMPILE=$cross
mkdir -p "$HOME" "$src" "$obj" "$art"
for t in make bc openssl perl python3 gcc "${cross}gcc" "${cross}ld"; do command -v "$t"; done
"${cross}gcc" --version
[[ $("${cross}gcc" -dumpversion) == 4.9* ]]
[[ $(df -Pk . | awk 'END{print $4}') -ge 12582912 ]]
echo 'd37792b6032fa3aa4820ee1346f7130c9a204d8de0e12d2ef45719210d1df1ba  S3_S2014.tar.gz' | sha256sum -c -
tar --no-same-owner --no-same-permissions -xzf S3_S2014.tar.gz -C "$src" --strip-components=5 S3_S2014/LINUX/android/kernel/msm-3.18/
test -s "$src/arch/arm64/configs/qe44_defconfig"
# Use gcc directly instead of the old Python wrapper. Legacy dtc needs common symbols.
kmake() {
    make -C "$src" O="$obj" ARCH=arm64 CROSS_COMPILE="$cross" CC="${cross}gcc" \
        HOSTCC='gcc -fcommon' LOCALVERSION= "$@"
}
kmake qe44_defconfig
compare_config() {
    cp "$obj/.config" "$art/kernel.config"
    python3 - "$base/stock.config" "$art/kernel.config" >"$art/config.diff" <<'PY'
import re,sys
def parse(p):
    return {k:v or 'n' for k,v in re.findall(r'^(?:# )?(CONFIG_\w+)(?:=(.*)| is not set)$',open(p).read(),re.M)}
a,b=map(parse,sys.argv[1:])
for k in sorted(a.keys()|b.keys()):
    if a.get(k)!=b.get(k): print(k,a.get(k),b.get(k),sep='\t')
for k in ('ARCH_QE44','MODULE_SIG','MODULE_SIG_FORCE','MODULE_SIG_ALL','MODVERSIONS','DM_ANDROID_VERITY','DM_VERITY','BUILD_ARM64_APPENDED_DTB_IMAGE','TOUCHSCREEN_SYNAPTICS_TS_SPI_DEV'):
    if b.get('CONFIG_'+k)!='y': sys.exit('Missing critical config: '+k)
PY
    wc -l "$art/config.diff"
}
compare_config
# S2014 lacks sharp-shdisp-dsi-panel-andy-db-1080p-video.dtsi.
# Both S2019 and S2021 ship the same complete 102-DTB bundle.
echo 'c8a9a008b29ff33b5b361aa36a94a2ab212ab242e197b39e56748eb4477d03c6  stock.dtb' | sha256sum -c -
kmake -j16 Image.gz modules
cat "$obj/arch/arm64/boot/Image.gz" "$base/stock.dtb" > "$art/Image.gz-dtb"
compare_config
kmake INSTALL_MOD_PATH="$base/installed" modules_install
cp "$obj/Module.symvers" "$obj/include/config/kernel.release" "$obj/signing_key.x509" "$art/"
cd "$base/installed"
find . -type f -name '*.ko' -print0 | sort -z | tar --null -T - -czf "$art/modules.tar.gz"
cd "$art"
python3 "$base/check-kernel.py" . | tee check.log
sha256sum Image.gz-dtb kernel.config config.diff Module.symvers kernel.release signing_key.x509 modules.tar.gz check.log > SHA256SUMS
