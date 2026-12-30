#!/usr/bin/env bash
set -euo pipefail

project=$(realpath "$(dirname "$0")/..")
profile=${5:-aliyun-ap8220}
case "$profile" in
    aliyun-ap8220|aliyun-ap8220-7.3) ;;
    *) printf 'Unknown AP8220 profile: %s\n' "$profile" >&2; exit 1 ;;
esac
config="$project/configs/$profile.config"
excluded=$(realpath "$(dirname "$config")/aliyun-ap8220-excluded.txt")
source_tree=$(realpath "${1:?firmware source path required}")
zwrt=$(realpath "${2:?ZWRT source path required}")
carbon=$(realpath "${3:?Carbon source path required}")
release_repo=${4:?GitHub release repository required}
[[ $release_repo =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]

# Capture the package trees before replacing any pre-existing copies.
packages=$(mktemp -d)
trap 'rm -rf "$packages"' EXIT
zwrt_packages=(fxfall/zmesh fxfall/zmesh-agent fxfall/zmesh-backhaul utils/fwupdate utils/luci-app-fwupdate)
for package in "${zwrt_packages[@]}"; do
    test -d "$zwrt/package/$package"
    mkdir -p "$packages/${package%/*}"
    cp -a "$zwrt/package/$package" "$packages/$package"
done
test -f "$carbon/Makefile"
mkdir -p "$packages/utils/luci-theme-carbon"
tar --exclude=.git -C "$carbon" -cf - . | tar -C "$packages/utils/luci-theme-carbon" -xf -

cd "$source_tree"
board_dts=target/linux/qualcommax/dts/ipq8071-ap8220.dts
kernel=6.18
nss_config=package/qca-nss/nss-wifi-drv/files/nss-wifi.config
if [[ $profile == aliyun-ap8220-7.3 ]]; then
    kernel=7.3
    nss_config=package/kernel/nss-wifi-drv/files/nss-wifi.config
    patch="$project/patches/ap8220-7.3-board.patch"
    if ! git apply --reverse --check "$patch" 2>/dev/null; then
        git apply "$patch"
    fi
    install -m644 "$project/patches/ap8220-7.3-smem.patch" \
        target/linux/generic/pending-7.3/403-mtd-parsers-qcomsmem-support-multiple-flash-devices.patch
    install -m644 "$project/patches/ap8220-7.3-ath11k-peer.patch" \
        package/kernel/mac80211/patches/ath11k/9933-wifi-ath11k-avoid-duplicate-peers-on-one-pdev.patch
fi
grep -Fq 'qcom,smem-flash-id = <1>;' "$board_dts"
grep -Fxq 'CONFIG_MTD_QCOMSMEM_PARTS=y' "target/linux/qualcommax/config-$kernel"
test -f "target/linux/generic/pending-$kernel/403-mtd-parsers-qcomsmem-support-multiple-flash-devices.patch"
for package in "${zwrt_packages[@]}" utils/luci-theme-carbon; do
    rm -rf "package/$package"
    mkdir -p "package/${package%/*}"
    mv "$packages/$package" "package/$package"
done

sed -i -E "s@^([[:space:]]*option repo )'[^']*'\$@\\1'$release_repo'@" package/utils/fwupdate/files/fwupdate.config
sed -i -E "s@^const DEFAULT_REPO = '[^']*';\$@const DEFAULT_REPO = '$release_repo';@" package/utils/fwupdate/files/fwupdate.uc
grep -Fq "option repo '$release_repo'" package/utils/fwupdate/files/fwupdate.config
grep -Fxq "const DEFAULT_REPO = '$release_repo';" package/utils/fwupdate/files/fwupdate.uc

agent_config=package/fxfall/zmesh/zmesh/files/zmesh.config
sed -i -E "s@^([[:space:]]*option role )'controller'\$@\\1'agent'@; s@^([[:space:]]*option fttr_auto_enroll )'1'\$@\\1'0'@" "$agent_config"
grep -Eq "^[[:space:]]*option role 'agent'$" "$agent_config"

# The board uses the generic OpenWrt backend. ZTE FTTR adoption is opt-in.
sed -i "/^[[:space:]]*option fttr_auto_enroll /a\\\toption auto_adopt_fttr '0'" "$agent_config"
grep -Eq "^[[:space:]]*option auto_adopt_fttr '0'$" "$agent_config"

# NSS 12.5 rejects 802.11s interfaces. Keep offload using the upstream 11.4 line.
sed -i "s/option firmware '12.5'/option firmware '11.4'/" "$nss_config"
grep -Fq "option firmware '11.4'" "$nss_config"

install -Dm755 /dev/stdin files/etc/uci-defaults/zz-ap8220-carbon <<'UCI'
#!/bin/sh
set -e
uci -q delete luci.themes || true
uci set luci.themes=internal
uci set luci.themes.Carbon=/luci-static/carbon
uci set luci.main.mediaurlbase=/luci-static/carbon
uci commit luci
UCI

install -Dm755 /dev/stdin files/etc/uci-defaults/zz-ap8220-fwupdate <<UCI
#!/bin/sh
set -e
case "\$(uci -q get fwupdate.main.repo || true)" in
    ''|cnjn/immortalwrt)
        uci set fwupdate.main.repo='$release_repo'
        uci commit fwupdate
        ;;
esac
UCI

# Follow the upstream GENERAL profile's feed selection for Qualcomm builds.
awk '$2 !~ /^(video|pon_drivers|pon_userspace)$/' feeds.conf.default > feeds.conf
if [[ $profile == aliyun-ap8220-7.3 ]]; then
    sed -i \
        -e '/^src-git packages /s/$/^7c6afe490aa4b6ca8402c700da242d56f94e1f00/' \
        -e '/^src-git luci /c\src-git luci https://github.com/JuliusBairaktaris/luci.git^f097decc5cf848c81b28db5ffd3f1470847d0004' \
        -e '/^src-git routing /s/$/^519acc39b13a55272937b13dee6c837c9dba1a8d/' \
        -e '/^src-git telephony /s/$/^bbaeee9aa6d420e2767ceae73c2bdc0772a8d549/' feeds.conf
    printf '%s\n' 'src-git nss https://github.com/JuliusBairaktaris/nss-packages.git^3cf39b41220e1a0a8a414f42a8822bc36f73ca00' >> feeds.conf
    sed -i "s/option auto_check '1'/option auto_check '0'/" package/utils/fwupdate/files/fwupdate.config
    install -Dm755 /dev/stdin files/etc/uci-defaults/zz-ap8220-ppe <<'UCI'
#!/bin/sh
set -e
uci set 'firewall.@defaults[0].flow_offloading=1'
uci set 'firewall.@defaults[0].flow_offloading_hw=1'
uci commit firewall
UCI
fi
if [[ ${AP8220_OFFLINE_FEEDS:-0} != 1 ]]; then
    ./scripts/feeds update -a
fi
# Keep the upstream LuCI collection and replace its theme dependency.
luci_light=feeds/luci/collections/luci-light/Makefile
sed -i 's/+luci-theme-bootstrap/+luci-theme-carbon/g' "$luci_light"
grep -Fq '+luci-theme-carbon' "$luci_light"
./scripts/feeds update -i luci
./scripts/feeds install -a
if [[ $profile == aliyun-ap8220-7.3 ]]; then
    # Netatalk is unused here and its feed Kconfig contains a dependency cycle.
    if [[ -L package/feeds/packages/netatalk ]]; then
        unlink package/feeds/packages/netatalk
    fi
fi
# The feed update refreshes an existing .config before feed packages are installed.
cp "$config" .config
make defconfig

while IFS= read -r setting; do
    [[ -z $setting || $setting == \#* ]] && continue
    if ! grep -Fxq "$setting" .config; then
        printf 'Missing AP8220 config setting: %s\n' "$setting" >&2
        exit 1
    fi
done < "$config"

if grep -E '^CONFIG_PACKAGE_luci-theme-[^=]+=[ym]$' .config | grep -vx 'CONFIG_PACKAGE_luci-theme-carbon=y'; then
    printf 'Unexpected LuCI theme selected\n' >&2
    exit 1
fi

if sed -n 's/^CONFIG_PACKAGE_\(.*\)=[ym]$/\1/p' .config | grep -E -f "$excluded"; then
    printf 'Unexpected package selected for AP8220\n' >&2
    exit 1
fi
