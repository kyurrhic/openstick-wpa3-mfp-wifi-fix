# openstick-wpa3-mfp-wifi-fix

WPA3-SAE / 802.11w Management Frame Protection (MFP) kernel driver fix for Qualcomm Snapdragon 410 (MSM8916) OpenStick devices using the `wcn36xx` Wi-Fi driver (`Linux 6.6.0-msm8916`).

## Problem

On stock OpenStick / MSM8916 6.6 kernels, connecting to a pure WPA3-SAE network succeeds through SAE authentication and association, then fails during the 4-way handshake:

```text
nl80211: kernel reports: key setting validation failed
wlan0: WPA: Failed to configure IGTK to the driver
wlan0: RSN: Failed to configure IGTK
```

WPA3 mandates 802.11w Protected Management Frames (PMF/MFP), which requires configuring an Integrity Group Temporal Key (IGTK, e.g. `WLAN_CIPHER_SUITE_AES_CMAC`). Stock `wcn36xx` in Linux 6.6 does not advertise `IEEE80211_HW_MFP_CAPABLE` or BIP cipher suites, causing `cfg80211` to reject the IGTK with `-EINVAL`.

## Fix (`patches/wcn36xx-mfp-wpa3.patch`)

1. **Advertise MFP and BIP cipher suites** in `wcn36xx_init_ieee80211()`:
   - Sets `IEEE80211_HW_MFP_CAPABLE`.
   - Adds `WLAN_CIPHER_SUITE_AES_CMAC`, `WLAN_CIPHER_SUITE_BIP_CMAC_256`, `WLAN_CIPHER_SUITE_BIP_GMAC_128`, and `WLAN_CIPHER_SUITE_BIP_GMAC_256` to `cipher_suites[]`.
2. **Handle BIP/IGTK and TX protected management frames via `mac80211` software crypto** in `wcn36xx_set_key()`:
   - Returns `-EOPNOTSUPP` for BIP ciphers so `mac80211` performs IGTK signing/verification in software (using built-in `CONFIG_CRYPTO_CMAC` / `CONFIG_CRYPTO_GCM`).
   - Sets `IEEE80211_KEY_FLAG_SW_MGMT_TX` on `WLAN_CIPHER_SUITE_CCMP` keys so `mac80211` software-encrypts TX unicast protected management frames (matching `wcn36xx_set_tx_mgmt()`'s `bd->dpu_ne = 1`).
3. **Restrict RX hardware-decryption flags to encrypted data frames** in `wcn36xx_rx_skb()`:
   - Only sets `RX_FLAG_IV_STRIPPED | RX_FLAG_MMIC_STRIPPED | RX_FLAG_DECRYPTED` when `ieee80211_is_data(hdr->frame_control) && ieee80211_has_protected(hdr->frame_control)`.
   - Prevents `mac80211` from skipping BIP verification or CCMP software decryption on management frames.
4. **Skip WoWLAN GTK offload when MFP/IGTK is active**:
   - Tracks `vif_priv->has_igtk` and checks `vif_priv->rekey_data.valid && !vif_priv->has_igtk` during suspend/resume, resetting both on disassociation.

## Contents

- `patches/wcn36xx-mfp-wpa3.patch` — Unified kernel patch targeting `msm8916-mainline/linux` (`msm8916/6.6`).
- `prebuilt/6.6.0-msm8916/wcn36xx.ko` — Prebuilt module for `6.6.0-msm8916 SMP preempt mod_unload aarch64` (built with `CONFIG_MODVERSIONS` disabled and `CONFIG_MODULE_SIG` disabled).
- `install.sh` — Helper script to back up the stock module, install the patched `wcn36xx.ko`, run `depmod -a`, and reload `wcn36xx`.

## Quick Install (Prebuilt `6.6.0-msm8916`)

Verify your running kernel matches:

```bash
uname -r
# Expected: 6.6.0-msm8916
```

Run as root on the OpenStick device:

```bash
sudo ./install.sh
```

To connect to a WPA3 network via NetworkManager:

```bash
sudo nmcli dev wifi connect '<SSID>' password '<PASSWORD>'
```

## Building from Source

```bash
# On an x86_64 Debian/Ubuntu host with aarch64 cross-compiler:
sudo apt-get install gcc gcc-aarch64-linux-gnu make bc bison flex libssl-dev libelf-dev

git clone --depth=1 --branch msm8916/6.6 https://github.com/msm8916-mainline/linux.git
cd linux
patch -p1 < /path/to/patches/wcn36xx-mfp-wpa3.patch

# Copy /proc/config.gz from your OpenStick device as .config
zcat /path/to/config.gz > .config
make ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- olddefconfig
make -j$(nproc) ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- modules_prepare

# Provide wcnss_ctrl symbol entry so modpost records `depends: wcnss_ctrl`
printf "0x00000000\tqcom_wcnss_open_channel\tdrivers/soc/qcom/wcnss_ctrl\tEXPORT_SYMBOL_GPL\t\n" > Module.symvers
make -j$(nproc) ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KBUILD_MODPOST_WARN=1 M=drivers/net/wireless/ath/wcn36xx modules
```

## Rollback

If you installed with `install.sh`, the original module is backed up at `/root/wcn36xx.ko.orig`:

```bash
sudo cp /root/wcn36xx.ko.orig /lib/modules/6.6.0-msm8916/kernel/drivers/net/wireless/ath/wcn36xx/wcn36xx.ko
sudo depmod -a
sudo modprobe -r wcn36xx && sudo modprobe wcn36xx
```
