#!/usr/bin/env bash
set -euo pipefail

config=$(realpath "$(dirname "$0")/../configs/aliyun-ap8220.config")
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
grep -Fq 'qcom,smem-flash-id = <1>;' "$board_dts"
grep -Fxq 'CONFIG_MTD_QCOMSMEM_PARTS=y' target/linux/qualcommax/config-6.18
test -f target/linux/generic/pending-6.18/403-mtd-parsers-qcomsmem-support-multiple-flash-devices.patch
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
nss_config=package/qca-nss/nss-wifi-drv/files/nss-wifi.config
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
if [[ ${AP8220_OFFLINE_FEEDS:-0} != 1 ]]; then
    ./scripts/feeds update -a
fi
# Keep the upstream LuCI collection and replace its theme dependency.
luci_light=feeds/luci/collections/luci-light/Makefile
sed -i 's/+luci-theme-bootstrap/+luci-theme-carbon/g' "$luci_light"
grep -Fq '+luci-theme-carbon' "$luci_light"
./scripts/feeds update -i luci
./scripts/feeds install -a
# The feed update refreshes an existing .config before feed packages are installed.
cp "$config" .config
make defconfig

while IFS= read -r setting; do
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
