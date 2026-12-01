#!/usr/bin/env bash
# 批量触发 GitHub Actions、跟踪进度，成功即下载产物到 D:/Download，结束后通知 + 声音。
# 用法: tool/ci_workflows.sh [工作流显示名...]（缺省执行全部 5 个）
set -u

OUT="D:/Download"
names=("构建 Windows x64 ZIP" "构建 Android arm64-v8a APK" "构建 Android armeabi-v7a APK" "单元测试" "项目分析")
if [ $# -gt 0 ]; then
  names=("$@")
fi

outdir() {
  case "$1" in
    "构建 Windows x64 ZIP") echo "windows-x64" ;;
    "构建 Android arm64-v8a APK") echo "android-arm64" ;;
    "构建 Android armeabi-v7a APK") echo "android-v7a" ;;
    "单元测试") echo "unit-test" ;;
    *) echo "" ;;
  esac
}

ok=0
fail=0
failed=()

for wf in "${names[@]}"; do
  echo "==> 触发: $wf"
  if ! gh workflow run "$wf"; then
    fail=$((fail + 1))
    failed+=("$wf:trigger")
    continue
  fi
  sleep 5
  rid=$(gh run list --workflow="$wf" --limit=1 --json databaseId -q '.[0].databaseId')
  if [ -z "$rid" ]; then
    fail=$((fail + 1))
    failed+=("$wf:no-run-id")
    continue
  fi
  echo "==> 跟踪: $wf (run $rid)"
  if ! gh run watch "$rid" --exit-status; then
    fail=$((fail + 1))
    failed+=("$wf")
    echo "---- $wf 失败日志（末尾 200 行）----"
    gh run view "$rid" --log-failed | tail -n 200
    continue
  fi
  ok=$((ok + 1))
  dir=$(outdir "$wf")
  if [ -n "$dir" ]; then
    gh run download "$rid" -D "$OUT/$dir" || echo "!! 下载失败: $wf (run $rid)"
  fi
done

summary="成功 $ok 个，失败 $fail 个"
if [ ${#failed[@]} -gt 0 ]; then
  summary="$summary：${failed[*]}"
fi
echo "$summary"

powershell.exe -NoProfile -Command "Add-Type -AssemblyName System.Windows.Forms; [System.Windows.Forms.MessageBox]::Show('QBackup CI 完成：$summary。产物位于 $OUT','QBackup CI') | Out-Null; [console]::beep(880,200); [console]::beep(1174,300)" >/dev/null 2>&1 || true
