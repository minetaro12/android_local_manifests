#!/usr/bin/env bash
# From WSL. Only use the VM already created and approved. Never provision or start.
set -euo pipefail
umask 077
machine=e2-standard-8
target=recovery
case "${1:-}" in
    --system)
        machine=e2-standard-16
        target=system
        prepare='test -f /mnt/build/lineage/build/envsetup.sh'
        ;;
    "") prepare=$'bash setup-host.sh\nbash sync-source.sh' ;;
    --ramdisk-test) id=20261221-044809 ;;
    --resume) prepare='test -f /mnt/build/lineage/build/envsetup.sh' ;;
    --collect) [[ ${2:-} =~ ^[0-9]{8}-[0-9]{6}$ ]] || { echo "Expected UTC build ID" >&2; exit 2; } ;;
    *) echo "Usage: $0 [--system | --resume | --collect YYYYMMDD-HHMMSS | --ramdisk-test]" >&2; exit 2 ;;
esac
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
device=$root/android_device_sharp_rome_sprout
generated=$root/roms/s3-sh/chatgpt/generated
vm=s3-sh-builder
flags=(--project=gen-lang-client-0781928415 --zone=us-west4-a --quiet)
run=$(date -u +%Y%m%d-%H%M%S)
out=$generated/builds/$run
mkdir -p "$out"
exec > >(tee "$out/session.log") 2>&1
echo "Session: $out"
check_vm() {
    gcloud compute instances describe "$vm" "${flags[@]}" \
        --format='json(id,name,status,zone,machineType,scheduling,disks,terminationTimestamp)' > "$out/instance.json"
    python3 - "$generated/builder-created.json" "$out/instance.json" "$machine" <<'PY'
import json, sys
ref, = json.load(open(sys.argv[1]))
vm = json.load(open(sys.argv[2]))
s = vm["scheduling"]
print(vm["name"], vm["status"], vm.get("terminationTimestamp", ""))
if not (vm["id"] == ref["id"] and vm["status"] == "RUNNING"
        and vm["machineType"].endswith("/"+sys.argv[3])
        and s["provisioningModel"] == "SPOT" and s["instanceTerminationAction"] == "STOP"
        and int(s["maxRunDuration"]["seconds"]) in (21600, 43200)):
    sys.exit("Not the approved running VM")
disks = vm["disks"]
if not (len(disks) == 2 and all(not d["autoDelete"] for d in disks)
        and any(d["boot"] and int(d["diskSizeGb"]) == 30 for d in disks)
        and any(d["deviceName"] == "s3-sh-work" and int(d["diskSizeGb"]) == 450 for d in disks)):
    sys.exit("Unexpected disk configuration")
PY
}
remote() {
    gcloud compute ssh "$vm" "${flags[@]}" --ssh-flag=-T --ssh-flag=-oServerAliveInterval=30 --command="$1"
}
stop_vm() {
    check_vm
    gcloud compute instances stop "$vm" "${flags[@]}"
    gcloud compute instances describe "$vm" "${flags[@]}" --format='value(status)' | tee "$out/final-status.txt"
    grep -qx TERMINATED "$out/final-status.txt"
}
check_vm
remote "$(cat "$here/wait-build-disk.sh")"
if [[ ${1:-} == --ramdisk-test ]]; then
    baseline="$generated/builds/20261221-050407/$id/boot.img"
    tool="$device/tools/ramdisk_test.py"
    python3 "$tool" "$baseline"
    gcloud compute scp "${flags[@]}" "$tool" "$vm:."
    img="recovery-ramdisk-test-$run.img"
    remote "set -e; cd /mnt/build/artifacts; python3 ~/ramdisk_test.py $id/boot.img --create $img; sha256sum $img" | tee "$out/remote.log"
    gcloud compute scp "${flags[@]}" "$vm:/mnt/build/artifacts/$img" "$out/"
    cd "$out"
    tail -1 remote.log > SHA256SUMS
    sha256sum -c SHA256SUMS
    python3 "$tool" "$baseline" --verify "$img"
    echo "Verified temporary boot image: $PWD/$img"
else
    if [[ ${1:-} == --collect ]]; then
        id=$2
        # A failed post-build check can leave a complete image without SHA256SUMS.
        remote "cd /mnt/build/artifacts/$id && sha256sum boot.img device.sha256 manifest.xml" > "$out/transfer.sha256"
    else
    tar -czf "$out/inputs.tgz" -C "$device" AndroidProducts.mk BoardConfig.mk Android.mk device.mk lineage_rome_sprout{,_system}.mk \
        normal/{BoardConfigSystem.mk,system.mk,init.rome_sprout.rc,verity-key.patch,build-inputs.sha256,sepolicy/file_contexts,overlay,audio,patches} prebuilt/verity_key \
        prebuilt/{ModuleMetadataGooglePrebuilt.apk,compat/libbinder64.so,compat/libbinder32.so,compat/com.qualcomm.qti.wifidisplayhal@1.0.so} recovery/modules.mk \
        recovery.fstab recovery/root/init.recovery.qcom.rc recovery/usb.rc recovery/modules/{modules.dep,modules.load} tools/{boot,ramdisk_test,usb_ffs_test,recovery}.py prebuilt/{recovery-kernel.gz-dtb,synaptics_ts.ko,kernel.gz-dtb,stock-header.bin,stock-ramdisk.cpio.gz}
    tar -czf "$out/scripts.tgz" -C "$here" host.sh setup-host.sh sync-source.sh build-recovery.sh
    if [[ $target == system ]]; then
        # Transfer only the stock XML/config inputs, never raw partitions.
        mkdir -p "$out/validation"
        cp -r "$generated/phase5/checkvintf/"{vendor,odm,kernel.config} "$out/validation/"
        cp "$generated/../tools/run-checkvintf.sh" "$out/validation/"
        tar -czf "$out/scripts.tgz" -C "$here" host.sh setup-host.sh sync-source.sh build-recovery.sh \
            -C "$out" validation
    fi
    gcloud compute scp "${flags[@]}" "$out/inputs.tgz" "$out/scripts.tgz" "$vm:."
    remote 'set -e
    mkdir -p ~/s3-sh/{device,scripts}
    exec 9>~/s3-sh/build.lock
    flock -n 9 || exit 75
    tar xzf inputs.tgz -C ~/s3-sh/device
    tar xzf scripts.tgz -C ~/s3-sh/scripts
    cd ~/s3-sh/scripts
    '"$prepare"'
    bash build-recovery.sh '"$target"' || { echo "Remote build failed"; exit 1; }' | tee "$out/remote.log" || {
        echo "Build failed; leaving $vm running for inspection" >&2
        exit 1
    }
    id=$(sed -nE 's/^Verified: ([0-9]{8}-[0-9]{6})$/\1/p' "$out/remote.log" | tail -1)
    [[ $id =~ ^[0-9]{8}-[0-9]{6}$ ]] || { echo 'No verified result' >&2; exit 1; }
    fi
    gcloud compute scp "${flags[@]}" --recurse "$vm:/mnt/build/artifacts/$id" "$out/"
    cd "$out/$id"
    if [[ ${1:-} == --collect ]]; then
        sha256sum -c "$out/transfer.sha256"
        cp "$out/transfer.sha256" SHA256SUMS
    else
        sha256sum -c SHA256SUMS
    fi
    if [[ $target == system ]]; then
        test -s system.img
        echo "Verified systemimage transfer: $PWD/system.img"
    else
        python3 "$device/tools/boot.py" check boot.img
        echo "Verified local image: $PWD/boot.img"
    fi
fi
stop_vm
if [[ $target == system ]]; then
    grep -Fx 'checkvintf: PASS' "$out/$id/checkvintf.log" || {
        echo "VINTF validation failed. See $out/$id/checkvintf.log" >&2
        exit 1
    }
fi
