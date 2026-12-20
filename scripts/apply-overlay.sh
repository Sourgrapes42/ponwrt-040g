#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 1 ]; then
	echo "Usage: $0 <ponwrt-dir> [pon-drivers-repo] [pon-drivers-ref]" >&2
	exit 1
fi

PONWRT_DIR="$(cd "$1" && pwd)"
PON_DRIVERS_REPO="${2:-https://github.com/Sourgrapes42/openwrt-pon-drivers.git}"
PON_DRIVERS_REF="${3:-040g-mbi-fix-v3}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OVERLAY_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "=== Applying XG-040G-MD overlay to $PONWRT_DIR ==="

# 1. Copy Airoha kernel patches (Group A stability + Group B PPE/bridge fixes)
PATCH_DST="$PONWRT_DIR/target/linux/airoha/patches-6.18"
echo "[1/6] Installing kernel patches into $PATCH_DST"
for p in "$OVERLAY_DIR"/patches/airoha/*.patch; do
	[ -e "$p" ] || continue
	base="$(basename "$p")"
	if [ -e "$PATCH_DST/$base" ] && ! cmp -s "$p" "$PATCH_DST/$base"; then
		echo "ERROR: patch collision with upstream PonWrt: $base" >&2
		exit 1
	fi
	cp -v "$p" "$PATCH_DST/$base"
done

# 2. Enable CONFIG_NET_AIROHA_FLOW_STATS=y for AN7581
KCFG="$PONWRT_DIR/target/linux/airoha/an7581/config-6.18"
echo "[2/6] Enabling CONFIG_NET_AIROHA_FLOW_STATS=y in $KCFG"
if grep -qE '^(# CONFIG_NET_AIROHA_FLOW_STATS is not set|CONFIG_NET_AIROHA_FLOW_STATS=m)$' "$KCFG"; then
	sed -i -E 's/^(# CONFIG_NET_AIROHA_FLOW_STATS is not set|CONFIG_NET_AIROHA_FLOW_STATS=m)$/CONFIG_NET_AIROHA_FLOW_STATS=y/' "$KCFG"
elif ! grep -q '^CONFIG_NET_AIROHA_FLOW_STATS=y$' "$KCFG"; then
	echo 'CONFIG_NET_AIROHA_FLOW_STATS=y' >> "$KCFG"
fi
grep 'CONFIG_NET_AIROHA_FLOW_STATS' "$KCFG"

# 3. Enable Nokia XG-040G-MD GSW PHY TX amp comp (994) & EN7572 BOSA CRC NVMEM cells
DTSI="$PONWRT_DIR/target/linux/airoha/dts/an7581-nokia_xg-040g-md-common.dtsi"
PARTS_DTSI="$PONWRT_DIR/target/linux/airoha/dts/an758x-nokia_xg-040g-ubi-parts.dtsi"
echo "[3/6] Updating XG-040G-MD DTS (gphy-tx-amp-comp + BOSA CRC cells)"
python3 - "$DTSI" "$PARTS_DTSI" <<'PY'
import sys

dtsi_path, parts_path = sys.argv[1], sys.argv[2]

with open(dtsi_path, 'r', encoding='utf-8') as f:
    dtsi = f.read()

if 'airoha,gphy-tx-amp-comp;' not in dtsi:
    old = '&switch {\n\tstatus = "okay";\n'
    new = '&switch {\n\tstatus = "okay";\n\tairoha,gphy-tx-amp-comp;\n'
    if old not in dtsi:
        raise SystemExit("ERROR: &switch block not found in " + dtsi_path)
    dtsi = dtsi.replace(old, new, 1)

if '"calibration-magic"' not in dtsi:
    old_nv = (
        '\t\tnvmem-cells = <&pon_calibration>;\n'
        '\t\tnvmem-cell-names = "calibration";\n'
    )
    new_nv = (
        '\t\tnvmem-cells = <&pon_calibration>, <&pon_calibration_magic>, <&pon_calibration_crc>;\n'
        '\t\tnvmem-cell-names = "calibration", "calibration-magic", "calibration-crc";\n'
    )
    if old_nv not in dtsi:
        raise SystemExit("ERROR: en7572 nvmem-cells block not found in " + dtsi_path)
    dtsi = dtsi.replace(old_nv, new_nv, 1)

with open(dtsi_path, 'w', encoding='utf-8', newline='\n') as f:
    f.write(dtsi)

with open(parts_path, 'r', encoding='utf-8') as f:
    parts = f.read()

if 'pon_calibration_magic:' not in parts:
    old_cell = (
        '\t\t\t\t\tpon_calibration: calibration@2 {\n'
        '\t\t\t\t\t\treg = <0x2 0x200>;\n'
        '\t\t\t\t\t};\n'
    )
    new_cell = (
        '\t\t\t\t\tpon_calibration_magic: calibration-magic@0 {\n'
        '\t\t\t\t\t\treg = <0x0 0x2>;\n'
        '\t\t\t\t\t};\n\n'
        '\t\t\t\t\tpon_calibration: calibration@2 {\n'
        '\t\t\t\t\t\treg = <0x2 0x200>;\n'
        '\t\t\t\t\t};\n\n'
        '\t\t\t\t\tpon_calibration_crc: calibration-crc@3fe {\n'
        '\t\t\t\t\t\treg = <0x3fe 0x2>;\n'
        '\t\t\t\t\t};\n'
    )
    if old_cell not in parts:
        raise SystemExit("ERROR: pon_calibration cell not found in " + parts_path)
    parts = parts.replace(old_cell, new_cell, 1)

with open(parts_path, 'w', encoding='utf-8', newline='\n') as f:
    f.write(parts)
PY
grep -n -C 1 'airoha,gphy-tx-amp-comp\|calibration-magic' "$DTSI" "$PARTS_DTSI"

# 4. Point pon_drivers feed to ported MBI-reset/EN7572-lock branch or commit SHA
FEEDS="$PONWRT_DIR/feeds.conf.default"
if [[ "$PON_DRIVERS_REF" =~ ^[0-9a-fA-F]{40}$ ]]; then
	FEED_SEP="^"
else
	FEED_SEP=";"
fi
EXPECTED_FEED="src-git pon_drivers ${PON_DRIVERS_REPO}${FEED_SEP}${PON_DRIVERS_REF}"
echo "[4/6] Updating pon_drivers feed in $FEEDS -> ${EXPECTED_FEED}"
python3 - "$FEEDS" "$EXPECTED_FEED" <<'PY'
import sys

path, expected = sys.argv[1], sys.argv[2]
with open(path, 'r', encoding='utf-8') as f:
    lines = f.readlines()

replaced = False
out = []
for line in lines:
    if line.startswith('src-git pon_drivers '):
        out.append(expected + '\n')
        replaced = True
    else:
        out.append(line)

if not replaced:
    raise SystemExit("ERROR: src-git pon_drivers entry not found in " + path)

with open(path, 'w', encoding='utf-8', newline='\n') as f:
    f.writelines(out)
PY
grep -Fq "$EXPECTED_FEED" "$FEEDS"
grep '^src-git pon_drivers ' "$FEEDS"

# 5. Set default LAN subnet to 192.168.86.0/24 (gateway 192.168.86.1)
CFG_GEN="$PONWRT_DIR/package/base-files/files/bin/config_generate"
echo "[5/6] Setting default LAN IP to 192.168.86.1/24 in $CFG_GEN"
sed -i 's|lan) ipad=${ipaddr:-"192\.168\.1\.1"} ;;|lan) ipad=${ipaddr:-"192.168.86.1"} ;;|' "$CFG_GEN"
grep -q 'lan) ipad=${ipaddr:-"192\.168\.86\.1"} ;;' "$CFG_GEN"
grep -n 'lan) ipad=' "$CFG_GEN"

# 6. Install zero-touch bridge PPPoE automation scripts & reference templates
ROOTFS_SRC="$OVERLAY_DIR/files/rootfs"
ROOTFS_DST="$PONWRT_DIR/package/base-files/files"
NFT_SRC="$OVERLAY_DIR/files/nftables-examples"
NFT_DST="$ROOTFS_DST/etc/ponwrt-040g/nftables-examples"
echo "[6/6] Installing bridge PPPoE automation rootfs & templates into $ROOTFS_DST"
if [ -d "$ROOTFS_SRC" ]; then
	cp -av "$ROOTFS_SRC"/. "$ROOTFS_DST"/
	chmod 0755 \
		"$ROOTFS_DST/usr/sbin/ponwrt-bridge-pppoe-offload" \
		"$ROOTFS_DST/etc/uci-defaults/95-ponwrt-040g-offload" \
		"$ROOTFS_DST/etc/hotplug.d/iface/25-ponwrt-bridge-pppoe" \
		"$ROOTFS_DST/etc/hotplug.d/net/25-ponwrt-bridge-pppoe"
fi
if [ -d "$NFT_SRC" ]; then
	mkdir -p "$NFT_DST"
	for f in "$NFT_SRC"/*.nft; do
		[ -e "$f" ] || continue
		cp -v "$f" "$NFT_DST/$(basename "$f")"
	done
	ls -la "$NFT_DST"
fi

echo "=== Overlay applied successfully ==="
