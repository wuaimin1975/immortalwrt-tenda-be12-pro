#!/bin/bash
#
# Merged DIY script for OpenWrt build pipeline.
# Usage:
#   ./diy.sh pre   # before feeds update/install
#   ./diy.sh feeds # after feeds update, before feeds install
#   ./diy.sh post  # after feeds install, before build

set -euo pipefail

STAGE="${1:-pre}"

case "$STAGE" in
  pre)
    # ---- OAF (OpenAppFilter) ----
    # 不是 feed，上游要求直接放进 package/。
    # 固定提交保证可复现；想跟最新就改 OAF_REF（当前 = master 2026-10-28）。
    OAF_REF="${OAF_REF:-0814b87f57181ef238b9a21604c999e98de73cf2}"
    if [ ! -d package/OpenAppFilter ]; then
      git clone --depth=1 https://github.com/destan19/OpenAppFilter.git package/OpenAppFilter
    fi
    if [ -d package/OpenAppFilter/.git ]; then
      git -C package/OpenAppFilter fetch --depth=1 origin "$OAF_REF" || true
      git -C package/OpenAppFilter checkout -q --detach "$OAF_REF" \
        || echo "WARN: 未能切到 OAF_REF=$OAF_REF，沿用当前 master"
      echo "OAF at: $(git -C package/OpenAppFilter rev-parse --short HEAD)"
    else
      echo "Missing OAF source: package/OpenAppFilter" >&2
      exit 1
    fi

    # ---- OpenClash ----
    # 同样不在官方 feed 里。仓库根目录下就是 luci-app-openclash/，直接放 package/ 即可。
    # 锁定 release tag，避免 master 每天变动导致构建不可复现。
    OC_TAG="${OC_TAG:-0.48.002}"
    if [ ! -d package/OpenClash ]; then
      git clone --depth=1 --branch "$OC_TAG" \
        https://github.com/vernesong/OpenClash.git package/OpenClash \
        || git clone --depth=1 \
        https://github.com/vernesong/OpenClash.git package/OpenClash
    fi
    if [ -f package/OpenClash/luci-app-openclash/Makefile ]; then
      echo "OpenClash: $(grep -m1 '^PKG_VERSION' package/OpenClash/luci-app-openclash/Makefile)"
    else
      echo "Missing OpenClash package: package/OpenClash/luci-app-openclash/Makefile" >&2
      exit 1
    fi

    # luci-app-oaf 与 luci-app-openclash 都依赖 luci-compat（老式 Lua 视图）。
    if [ -d feeds/luci ]; then
      [ -d feeds/luci/luci-compat ] || echo "WARN: feeds/luci 中暂未看到 luci-compat（feeds install 后再检查）"
    fi
    ;;

  feeds)
    # PassWall2 已不再使用（订阅是 Clash 格式，改用 OpenClash）。
    # 下面两个 pin 保留但只在对应 feed 存在时才执行，实际为 no-op。
    PASSWALL2_REF="${PASSWALL2_REF:-cc074ed776579849ae68aec303eb85867b4dc4ee}"
    PASSWALL_PACKAGES_REF="${PASSWALL_PACKAGES_REF:-e13e4631699ef9f0e826d36d3be56a67a82924c9}"

    if [ -d feeds/passwall2/.git ]; then
      git -C feeds/passwall2 fetch --depth=1 origin "$PASSWALL2_REF"
      git -C feeds/passwall2 checkout --detach "$PASSWALL2_REF"
    fi
    if [ -d feeds/passwall_packages/.git ]; then
      git -C feeds/passwall_packages fetch --depth=1 origin "$PASSWALL_PACKAGES_REF"
      git -C feeds/passwall_packages checkout --detach "$PASSWALL_PACKAGES_REF"
    fi
    ;;

  post)
    # Base config: upstream's official MT7987+MT7992 Wi-Fi 7 defconfig.
    # It carries the whole closed-source MTK wifi7 driver stack (kmod-mt_wifi7,
    # kmod-mt_hwifi, kmod-mt7992, warp, wifi-profile/l1profile) and — critically —
    # selects DRIVER_11BE_SUPPORT, without which hostapd fails to build against
    # the tree's MLO patches. Our .config is layered on top as a delta.
    base="defconfig/low-mem-512m/mt7987-mt7992-be7200.config"
    if [ ! -f "$base" ]; then
      echo "Missing upstream base defconfig: $base" >&2
      exit 1
    fi
    # Drop the co-built Routerich device; keep BE12 Pro only.
    # Also strip packages we deliberately remove from the base (UPnP, Easy QoS).
    sed -e '/routerich_be7200/d' \
        -e '/CONFIG_PACKAGE_luci-app-upnp/d' \
        -e '/CONFIG_PACKAGE_miniupnpd-nftables/d' \
        -e '/CONFIG_PACKAGE_luci-i18n-upnp-zh-cn/d' \
        -e '/CONFIG_PACKAGE_luci-app-eqos-mtk/d' \
        "$base" > .config.base
    cat .config.base .config.delta > .config
    rm -f .config.base

    # 默认 LAN IP 192.168.1.1 -> 192.168.31.1（本机现有网段）
    cfg_file="package/base-files/files/bin/config_generate"
    if [ -f "$cfg_file" ]; then
      sed -i 's/192\.168\.1\.1/192.168.31.1/g' "$cfg_file"
    else
      echo "Missing file: $cfg_file" >&2
      exit 1
    fi
    ;;

  *)
    echo "Unknown stage: $STAGE (expected: pre|feeds|post)" >&2
    exit 1
    ;;
esac
