#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 1 ]; then
	echo "Usage: $0 <ponwrt-dir> [pon-drivers-repo] [pon-drivers-ref]" >&2
	exit 1
fi

PONWRT_DIR="$(cd "$1" && pwd)"
PON_DRIVERS_REPO="${2:-https://github.com/Sourgrapes42/openwrt-pon-drivers.git}"
PON_DRIVERS_REF="${3:-040g-mbi-fix}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OVERLAY_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "=== Applying XG-040G-MD overlay to $PONWRT_DIR ==="

# 1. Copy Airoha kernel patches (Group A stability + Group B PPE/bridge fixes)
PATCH_DST="$PONWRT_DIR/target/linux/airoha/patches-6.18"
echo "[1/5] Installing kernel patches into $PATCH_DST"
for p in "$OVERLAY_DIR"/patches/airoha/*.patch; do
	base="$(basename "$p")"
	if [ -e "$PATCH_DST/$base" ]; then
		echo "ERROR: patch collision with upstream PonWrt: $base" >&2
		exit 1
	fi
	cp -v "$p" "$PATCH_DST/$base"
done

# 2. Enable CONFIG_NET_AIROHA_FLOW_STATS=y for AN7581
KCFG="$PONWRT_DIR/target/linux/airoha/an7581/config-6.18"
echo "[2/5] Enabling CONFIG_NET_AIROHA_FLOW_STATS=y in $KCFG"
if grep -qE '^(# CONFIG_NET_AIROHA_FLOW_STATS is not set|CONFIG_NET_AIROHA_FLOW_STATS=m)$' "$KCFG"; then
	sed -i -E 's/^(# CONFIG_NET_AIROHA_FLOW_STATS is not set|CONFIG_NET_AIROHA_FLOW_STATS=m)$/CONFIG_NET_AIROHA_FLOW_STATS=y/' "$KCFG"
elif ! grep -q '^CONFIG_NET_AIROHA_FLOW_STATS=y$' "$KCFG"; then
	echo 'CONFIG_NET_AIROHA_FLOW_STATS=y' >> "$KCFG"
fi
grep 'CONFIG_NET_AIROHA_FLOW_STATS' "$KCFG"

# 3. Enable Nokia XG-040G-MD GSW PHY TX amplitude compensation in DTS (used by 994)
DTSI="$PONWRT_DIR/target/linux/airoha/dts/an7581-nokia_xg-040g-md-common.dtsi"
echo "[3/5] Enabling airoha,gphy-tx-amp-comp in $DTSI"
if ! grep -q 'airoha,gphy-tx-amp-comp;' "$DTSI"; then
	python3 - "$DTSI" <<'PY'
import sys
path = sys.argv[1]
with open(path, 'r', encoding='utf-8') as f:
    text = f.read()
old = '&switch {\n\tstatus = "okay";\n'
new = '&switch {\n\tstatus = "okay";\n\tairoha,gphy-tx-amp-comp;\n'
if old not in text:
    raise SystemExit("ERROR: &switch block not found in " + path)
with open(path, 'w', encoding='utf-8', newline='\n') as f:
    f.write(text.replace(old, new, 1))
PY
fi
grep -n -C 2 'airoha,gphy-tx-amp-comp' "$DTSI"

# 4. Point pon_drivers feed to ported MBI-reset/EN7572-lock branch
FEEDS="$PONWRT_DIR/feeds.conf.default"
echo "[4/5] Updating pon_drivers feed in $FEEDS -> ${PON_DRIVERS_REPO};${PON_DRIVERS_REF}"
sed -i "s|^src-git pon_drivers .*|src-git pon_drivers ${PON_DRIVERS_REPO};${PON_DRIVERS_REF}|" "$FEEDS"
grep '^src-git pon_drivers ' "$FEEDS"

# 5. Set default LAN subnet to 192.168.86.0/24 (gateway 192.168.86.1)
CFG_GEN="$PONWRT_DIR/package/base-files/files/bin/config_generate"
echo "[5/5] Setting default LAN IP to 192.168.86.1/24 in $CFG_GEN"
sed -i 's|lan) ipad=${ipaddr:-"192\.168\.1\.1"} ;;|lan) ipad=${ipaddr:-"192.168.86.1"} ;;|' "$CFG_GEN"
grep -q 'lan) ipad=${ipaddr:-"192\.168\.86\.1"} ;;' "$CFG_GEN"
grep -n 'lan) ipad=' "$CFG_GEN"

# 6. Install default /etc/sysctl.d files from overlay/files/
SYSCTL_SRC="$OVERLAY_DIR/files"
SYSCTL_DST="$PONWRT_DIR/package/base-files/files/etc/sysctl.d"
echo "[6/6] Installing sysctl.d defaults into $SYSCTL_DST"
if [ -d "$SYSCTL_SRC" ]; then
	mkdir -p "$SYSCTL_DST"
	for f in "$SYSCTL_SRC"/*.conf; do
		[ -e "$f" ] || continue
		cp -v "$f" "$SYSCTL_DST/$(basename "$f")"
	done
	ls -la "$SYSCTL_DST"
fi

echo "=== Overlay applied successfully ==="
