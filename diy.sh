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
    # 注意：上游 tag 带 v 前缀（v0.48.002），写成 0.48.002 会 clone 失败并静默回落 master。
    OC_TAG="${OC_TAG:-v0.48.002}"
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
    # PassWall2 已弃用（订阅是 Clash 格式，改用 OpenClash），故不再 pin。
    #
    # 注意一个容易踩的坑：只要 feeds.conf.default 里还留着
    #   src-git passwall2        ...openwrt-passwall2.git;main
    #   src-git passwall_packages ...openwrt-passwall-packages.git;main
    # 这两行，feeds update -a 就会真的把仓库拉下来，此处的 pin 也就真的会执行
    # ——它不是 no-op。我们选择直接不 pin，让 feed 跟随上游 main；
    # 未在 .config 中选中的包不会参与编译，因此对产物没有影响。
    #
    # 另外：passwall2 在 aarch64 上默认 select shadowsocks-rust-sslocal，
    # 而 rust 1.96 的 CI 预编译 LLVM 已过期（下载 404），会导致整个编译失败。
    # 改用 OpenClash 后不存在该依赖。
    echo "feeds stage: passwall2 no longer pinned (OpenClash build)"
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
