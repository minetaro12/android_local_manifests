set -euo pipefail
: "${BUILD_HOST:?Set BUILD_HOST to the approved SSH host alias}"
[[ $BUILD_HOST =~ ^[a-zA-Z0-9_][a-zA-Z0-9_.@-]*$ ]] || exit 2
scripts=$(cd "$(dirname "$0")" && pwd)
workspace=$(cd "$scripts/../.." && pwd)
device=$workspace/android_device_sharp_rome_sprout
