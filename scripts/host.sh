# Remote scripts require an SSH session (including tmux) and a mounted work disk.
set -eo pipefail
[[ -n ${SSH_CONNECTION:-} ]] && mountpoint -q /mnt/build || {
    echo 'Use SSH on the build host with a work disk mounted at /mnt/build' >&2
    exit 1
}
base=/mnt/build
tree=$base/lineage

# Android 11 still uses this older host clang for RenderScript bitcode.
check_renderscript_clang() {
    local clang="$tree/prebuilts/clang/host/linux-x86/clang-3289846/bin/clang.real"
    local result
    if [[ ! -x $clang ]]; then
        echo "Missing RenderScript compiler: $clang" >&2
        return 1
    fi
    if ! result=$("$clang" --version 2>&1); then
        echo "$result" >&2
        case "$result" in
            *libncurses.so.5*|*libtinfo.so.5*)
                sudo apt-get update
                sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends libncurses5 libtinfo5
                ;;
            *) return 1 ;;
        esac
    fi
    "$clang" --version
}

# The repo checkout may leave the Git LFS pointer instead of the ARM64 APK.
# Limit the fetch to the checked-out commit and never replace local edits.
check_webview_apk() (
    set -euo pipefail
    cd "$tree/external/chromium-webview/prebuilt/arm64"
    local oid size remote
    echo "WebView HEAD: $(git rev-parse HEAD)"
    git cat-file -e HEAD:webview.apk
    if [[ $(git cat-file -s HEAD:webview.apk) -le 1024 ]]; then
        oid=$(git cat-file blob HEAD:webview.apk | sed -n 's/^oid sha256://p')
        size=$(git cat-file blob HEAD:webview.apk | sed -n 's/^size //p')
        [[ $oid =~ ^[0-9a-f]{64}$ && $size =~ ^[0-9]+$ ]] || {
            echo 'Invalid WebView LFS metadata' >&2
            exit 1
        }
        if [[ ! -e webview.apk ]] || cmp -s webview.apk <(git cat-file blob HEAD:webview.apk); then
            echo "Fetching WebView LFS object ($size bytes) for this revision"
            remote=$(git remote)
            if git remote get-url github >/dev/null 2>&1; then
                remote=github
            elif [[ -z $remote || $remote == *$'\n'* ]]; then
                echo 'Ambiguous WebView remote' >&2
                exit 1
            fi
            unset GIT_LFS_SKIP_SMUDGE
            export GIT_TERMINAL_PROMPT=0
            git lfs fetch --include=webview.apk --exclude='' "$remote" HEAD
            git lfs checkout webview.apk
        fi
        echo "WebView APK bytes: $(stat -c %s webview.apk), expected $size"
        echo "$oid  webview.apk" | sha256sum -c -
        [[ $(stat -c %s webview.apk) == "$size" ]]
    else
        cmp webview.apk <(git cat-file blob HEAD:webview.apk)
    fi
    unzip -tq webview.apk
    unzip -p webview.apk AndroidManifest.xml >/dev/null
    echo 'WebView APK verified'
)
