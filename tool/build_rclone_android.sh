#!/usr/bin/env bash
# 仅 CI 使用：交叉编译 rclone 可执行为 Android 动态库位置文件。
# 用法: tool/build_rclone_android.sh <arm64-v8a|armeabi-v7a>
set -euo pipefail

ABI="${1:?用法: $0 <arm64-v8a|armeabi-v7a>}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/lib_rclone-1.76.0"
NDK="${ANDROID_NDK_HOME:?未设置 ANDROID_NDK_HOME}"
TOOLCHAIN="$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin"

case "$ABI" in
  arm64-v8a)
    GOARCH=arm64
    GOARM=""
    CC="$TOOLCHAIN/aarch64-linux-android25-clang"
    ;;
  armeabi-v7a)
    GOARCH=arm
    GOARM=7
    CC="$TOOLCHAIN/armv7a-linux-androideabi25-clang"
    ;;
  *)
    echo "不支持的 ABI: $ABI" >&2
    exit 2
    ;;
esac

OUT="$ROOT/android/app/src/main/jniLibs/$ABI/librclone.so"
mkdir -p "$(dirname "$OUT")"

cd "$SRC"
CGO_ENABLED=1 GOOS=android GOARCH="$GOARCH" GOARM="$GOARM" CC="$CC" \
  go build -tags "android noselfupdate" -trimpath \
  -ldflags "-s -w -X github.com/rclone/rclone/fs.Version=v1.76.0-qb" \
  -o "$OUT" .

if command -v sha256sum >/dev/null 2>&1; then
  sha256sum "$OUT" | tee "$OUT.sha256"
fi

echo "已生成: $OUT"
