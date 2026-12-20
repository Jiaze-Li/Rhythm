#!/bin/bash
# Reject direct requests to take focus, capture input or inject events.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# == 1 ]]; then
    # Check the actual release executable, including code outside the delegate.
    selectors=$(LC_ALL=C strings -a "$1")
    if grep -Ex 'activateIgnoringOtherApps:|makeKeyWindow|makeKeyAndOrderFront:|addGlobalMonitorForEventsMatchingMask:handler:|addLocalMonitorForEventsMatchingMask:handler:' <<< "$selectors"; then
        echo "拒绝安装：程序包含强制激活或全局输入监控调用。" >&2
        exit 1
    fi
    imports=$(nm -u "$1")
    if grep -E '_(CGEventTapCreate|CGEventPost|CGDisplayCapture|CGCaptureAllDisplays|CGAssociateMouseAndMouseCursorPosition)' <<< "$imports"; then
        echo "拒绝安装：程序使用了输入或屏幕接管接口。" >&2
        exit 1
    fi
    exit 0
fi
Tests/Isolation/replay.sh
