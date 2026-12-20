# ponwrt-040g

Fork-based [Sourgrapes42/ponwrt](https://github.com/Sourgrapes42/ponwrt) overlay and GitHub Actions builder for **Nokia XG-040G-MD (Airoha AN7581 UBI)**. The fork mirrors upstream [pbs05/ponwrt](https://github.com/pbs05/ponwrt) on `master`; builds compile the fork's validated `040g` branch.

## Design Highlights

- **Base**: [Sourgrapes42/ponwrt](https://github.com/Sourgrapes42/ponwrt) `040g` branch, currently pinned to upstream `pbs05/ponwrt` `f6977f2` (Linux `6.18.60`, native `675-01~14` + `firewall4` bridge flowtable, upstream `182` RX ring growth, `708` bridge FDB roaming flow teardown, `925` PON PPE bearer metadata, `930` native L2B layout).
- **Zero-`br_netfilter` Bridged VLAN & PPPoE Hardware Offload**:
  - Uses native `nf_conntrack_bridge` (`675-02`) + `table bridge fw4` (`flowtable fb`) + `951-01~03` (no `kmod-br-netfilter`, no legacy `ip_tables`).
  - `951-03` fixes the two `675-09/11` gaps for bridged PPPoE (computes TCP `thoff` directly on `NFPROTO_BRIDGE`, masks 12-bit VID for non-zero 802.1p PCP, parses inline VLAN+PPPoE sequentially) and supports **both** VLAN-aware bridges (physical `pon0` + `lan1`) and VLAN subinterface bridge ports (`br-wan = { lan1, pon0.10 }`).
  - **Zero-touch automatic VLAN/PPPoE offload (any VLAN ID `1..4094`)**:
    - `/etc/uci-defaults/95-ponwrt-040g-offload` enables `flow_offloading=1` / `flow_offloading_hw=1` by default and registers `/usr/sbin/ponwrt-bridge-pppoe-offload` as a `fw4`-compatible `firewall` script include.
    - `/usr/sbin/ponwrt-bridge-pppoe-offload` (also triggered via `iface`/`net` hotplug) auto-discovers active PON bridges at runtime — supporting arbitrary VLAN IDs (`pon0.<VID>` subinterfaces, multiple WAN VLAN bridges, untagged PON bridges, and VLAN-aware `bridge-vlan` trunks/access/hybrid ports), skips `br-iptv` by default (configurable in `/etc/ponwrt-040g/bridge-pppoe.conf`, preserved across `sysupgrade`), and atomically installs `ct zone` + `flow add @fb` rules only when `flowtable fb` exists.
    - Inspect what rules will be applied at any time with `/usr/sbin/ponwrt-bridge-pppoe-offload --dry-run`. Reference static templates remain under `/etc/ponwrt-040g/nftables-examples/`.
- **PON Drivers**: Uses [Sourgrapes42/openwrt-pon-drivers](https://github.com/Sourgrapes42/openwrt-pon-drivers) (`040g-mbi-fix` branch) with O5 RX MBI FIFO overrun MAC reset/debounce, GDM2 `MBI_RX_TERMINATE` unlock, EN7572 locking + BOSA CRC validation (wired via DTS `calibration-magic`/`calibration-crc`), O7 default broadcast PIK restore, and `jiffies` underflow fixes.
- **Kernel Overlay Patches** (`patches/airoha/`):
  - **Group A (Stability & PHY)**:
    - `983`: Raise PPE CPU-reason RX queues 1 and 6 to 256 descriptors (complementing upstream `182`).
    - `984`: Bound `airoha_qdma_rx_process()` by `q->queued` and add `dma_rmb()` (without clearing `QDMA_DESC_LEN_MASK`).
    - `985`: Bind all 32 initialized QDMA RX queues to IRQ banks (`0xffffffff` coverage).
    - `988`: Initialize AN7581 16K SRAM HFWD dynamic congestion bounds.
    - `993`: EN8811H MCU reboot wait and Mode 1 readback verification.
    - `994`: AN7581 internal GSW PHY initialization & calibration (with `airoha,gphy-tx-amp-comp` enabled in XG-040G-MD DTS and MDIO read-error / TX-offset fallback guards).
    - `995`: Disable MAC EEE capabilities on AN7581 MT7530 GSW.
    - `998-01`: Export serialized, unbind-safe `airoha_eth_pon_mbi_rx_terminate()` with posted-MMIO flush.
  - **Group B (PPE & Bridge Offload)**:
    - `931`: Preserve IPv6 PPPoE session ID before `memcpy` on subflow commit; prevent routed L3 packets from falling into `l2_lookup`.
    - `951-01` / `951-02`: Preserve IPv4 TTL / IPv6 hop limit on native bridge flowtable fastpath & PPE.
    - `951-03`: Native bridge PPPoE/VLAN flow offload (`thoff` calculation, `pon0.10` VLAN subinterface bridge port support + `708` FDB GC metadata, 12-bit VID mask).
    - `997-01`: Account for `PPPOE_SES_HLEN` on uplink WAN and all PPE egress ports (including bridged downstream PPPoE on `lan1`) and program `REG_PPE_MTU` on all PPEs.
    - `997-02`: Dynamic PPE UPDMEM SMAC slot allocation for routed IPv6 flows (bridged IPv6 uses `smac_id = 0xf` at zero slot cost).
    - `997-04`: Gracefully tolerate unsupported NPU flow-stats setup when `CONFIG_NET_AIROHA_FLOW_STATS=y` is enabled.

## Source repository & upstream sync

The build compiles [Sourgrapes42/ponwrt](https://github.com/Sourgrapes42/ponwrt), not `pbs05/ponwrt` directly:

- Fork `master` mirrors upstream `pbs05/ponwrt` and is kept in sync.
- Fork branch `040g` is the validated build base (currently `f6977f2`, Linux `6.18.60`); the overlay patches target this base.
- Both GitHub Actions and the local checkout default to the fork. Push custom fixes to `040g` (or select another branch/commit in `ponwrt_ref`) and the next build picks them up.

The fork's `master` has moved ahead of `040g` (Linux `6.18.67` plus patches overlapping the overlay). Do not build `master` until the overlay has been rebased. To sync and rebase the build branch:

```sh
# Sync fork master with upstream (GitHub UI "Sync fork" or:)
gh repo sync Sourgrapes42/ponwrt --source pbs05/ponwrt --branch master

# Merge upstream into the validated build branch and resolve overlay conflicts
git -C ponwrt fetch upstream
git -C ponwrt switch 040g
git -C ponwrt merge upstream/master
git -C ponwrt push origin 040g
```

## Local Docker build

Use Docker Compose on an x86-64 Linux host with `ponwrt`, `ponwrt-040g` and `openwrt-pon-drivers` checked out side by side. Run these commands from `ponwrt-040g`. The Ubuntu 24.04 container runs as UID 1000 and needs write access to `out/local`.

```sh
mkdir -p out/local
docker compose run --rm --build builder check
docker compose run --rm builder patches
docker compose run --rm builder firmware
```

Each command can run independently once the image exists. `check` tests the local driver and checks host tools inside the container. `patches` also resolves the target configuration and prepares the patched kernel. `firmware` includes both stages and builds the recovery and sysupgrade images. It writes a new `out/local/firmware-*` directory with the images, build metadata and `sha256sums`. The default is eight build jobs. Use `JOBS=4 docker compose run --rm builder firmware` to lower it.

The three checkouts are mounted read-only. The base comes from `../ponwrt` at its current Git `HEAD` (check out the fork's `040g` branch). The overlay and local driver include working tree edits. The local build skips the unused `video` feed to avoid its Qt5 Kconfig cycle. External feeds and the four extra LuCI packages are fetched on first use. The project volume keeps them, downloads, ccache and build directories for subsequent runs.

Run `docker compose down --volumes` to discard this project's build tree and caches, including any generated package signing keys. Exported files in `out/local` stay on disk. To also remove the builder image, use `docker image rm ponwrt-040g-builder:24.04`. The Ubuntu base image and Docker's shared build cache may remain.

## GitHub Actions

Trigger **Actions → Build Nokia XG-040G-MD (PonWrt)** (`workflow_dispatch`):

- Source defaults to `https://github.com/Sourgrapes42/ponwrt.git` at `040g`; override `ponwrt_ref` (and optionally `ponwrt_repo`) to build another fork branch or commit.
- Set `patches_only: true` for a fast (~2–3 min) kernel patch application & assertion gate (`make target/linux/prepare V=s`).
- Set `patches_only: false` for a full single-target `nokia_xg-040g-md-ubi` firmware build producing `sysupgrade.itb`, `initramfs-recovery.itb`, and `sha256sums`.

## Safety & Privacy

This public repository contains **no device credentials, LOID/registration IDs, MAC addresses, or flash backups**.
