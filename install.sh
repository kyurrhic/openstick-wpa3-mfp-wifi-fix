#!/usr/bin/env bash
set -euo pipefail

KVER="$(uname -r)"
EXPECTED="6.6.0-msm8916"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_KO="$SCRIPT_DIR/prebuilt/$EXPECTED/wcn36xx.ko"
DST_KO="/lib/modules/$KVER/kernel/drivers/net/wireless/ath/wcn36xx/wcn36xx.ko"
BACKUP_KO="/root/wcn36xx.ko.orig"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "Please run as root (e.g. sudo $0)." >&2
    exit 1
fi

if [[ "$KVER" != "$EXPECTED" ]]; then
    echo "Error: running kernel is '$KVER', but prebuilt module is for '$EXPECTED'." >&2
    echo "Please build from patches/wcn36xx-mfp-wpa3.patch instead." >&2
    exit 1
fi

if [[ ! -f "$SRC_KO" ]]; then
    echo "Error: prebuilt module not found at $SRC_KO" >&2
    exit 1
fi

if [[ ! -f "$BACKUP_KO" && -f "$DST_KO" ]]; then
    echo "Backing up original wcn36xx.ko to $BACKUP_KO"
    cp "$DST_KO" "$BACKUP_KO"
fi

echo "Installing patched wcn36xx.ko to $DST_KO"
install -m 644 "$SRC_KO" "$DST_KO"
depmod -a

echo "Reloading wcn36xx module..."
if command -v nmcli >/dev/null 2>&1; then
    nmcli dev disconnect wlan0 2>/dev/null || true
fi
sleep 1
modprobe -r wcn36xx 2>/dev/null || true
sleep 1
modprobe wcn36xx

echo "Done! Patched wcn36xx module loaded with WPA3/MFP (802.11w) support."
