# ponwrt-040g

Fork-based [Sourgrapes42/ponwrt](https://github.com/Sourgrapes42/ponwrt) overlay and GitHub Actions builder for **Nokia XG-040G-MD (Airoha AN7581 UBI)**. The fork mirrors upstream [pbs05/ponwrt](https://github.com/pbs05/ponwrt) on `master`; builds compile the fork's validated `040g` branch.

## Design Highlights

- **Base**: [Sourgrapes42/ponwrt](https://github.com/Sourgrapes42/ponwrt) `040g` branch, currently pinned to upstream `pbs05/ponwrt` `f6977f2` (Linux `6.18.60`, native `675-01~14` + `firewall4` bridge flowtable, upstream `182` RX ring growth, `708` bridge FDB roaming flow teardown, `930` native L2B layout).
- **Bridged PPPoE hardware offload**: `kmod-br-netfilter` + `kmod-nf-conntrack-bridge` + mainline sysctl
  `net.bridge.bridge-nf-filter-pppoe-tagged=1` (shipped as `/etc/sysctl.d/13-pppoe-offload.conf`).
  Without the sysctl, PPPoE-session frames (`0x8864`) never reach `nf_conntrack_bridge`, no bridge flow is
  created and forwarding stays on the CPU.
- **PON Drivers**: Uses [Sourgrapes42/openwrt-pon-drivers](https://github.com/Sourgrapes42/openwrt-pon-drivers) (`040g-mbi-fix` branch), porting the O5 RX MBI FIFO overrun MAC reset/debounce, GDM2 `MBI_RX_TERMINATE` unlock, EN7572 locking, and `jiffies` underflow fixes from `grislux55/nnrrwrt-drivers` onto `pbs05/openwrt-pon-drivers`.
- **Kernel Overlay Patches** (`patches/airoha/`):
  - **Group A (Stability & PHY)**:
    - `983`: Raise PPE CPU-reason RX queues 1 and 6 to 256 descriptors (complementing upstream `182`).
    - `984`: Bound `airoha_qdma_rx_process()` by `q->queued` and clear `QDMA_DESC_DONE_MASK` on consumed
      descriptors. Fixes the ring over-consumption that drives `REG_RX_CPU_IDX == REG_RX_DMA_IDX`, permanently
      stalls a QDMA RX ring and asserts backpressure up to the PON MBI RX FIFO — the source of the XG-PON
      `MAC error: int=0x00008000 fifo=0x00000180` downstream deadlock in O5. Data-path core of nnrrwrt `984`.
    - `985`: Bind all 32 initialized QDMA RX queues to IRQ banks (`0xffffffff` coverage).
    - `988`: Initialize AN7581 16K SRAM HFWD dynamic congestion bounds.
    - `993`: EN8811H MCU reboot wait and Mode 1 readback verification.
    - `994`: AN7581 internal GSW PHY initialization & calibration (with `airoha,gphy-tx-amp-comp` enabled in XG-040G-MD DTS).
    - `995`: Disable MAC EEE capabilities on AN7581 MT7530 GSW.
    - `998-01`: Export `airoha_eth_pon_mbi_rx_terminate()` for PON MAC reset unlock.
  - **Group B (PPE & Bridge Offload)**:
    - `931`: Prevent routed L3 packets from falling into `l2_lookup`; preserve IPv6 PPPoE session ID on subflow commit.
    - `951-01` / `951-02`: Preserve IPv4 TTL / IPv6 hop limit on native bridge flowtable fastpath & PPE.
    - `997-01`: Account for `PPPOE_SES_HLEN` on PON uplink GDM MTU and program `REG_PPE_MTU` on all PPEs.
    - `997-02`: Dynamic PPE UPDMEM SMAC slot allocation for IPv6 flows.
    - `997-03`: Bridge L2 cache-miss fallback with ingress VLAN context and local-packet guard (RCU-safe `pon_select_flow`).
    - `997-04`: Gracefully tolerate unsupported NPU flow-stats setup when `CONFIG_NET_AIROHA_FLOW_STATS=y` is enabled.

## Source repository & upstream sync

The build compiles [Sourgrapes42/ponwrt](https://github.com/Sourgrapes42/ponwrt), not `pbs05/ponwrt` directly:

- Fork `master` mirrors upstream `pbs05/ponwrt` and is kept in sync.
- Fork branch `040g` is the validated build base (currently `f6977f2`, Linux `6.18.60`); the overlay patches target this base.
- The GitHub Actions workflow defaults to `https://github.com/Sourgrapes42/ponwrt.git` + `040g`. Push custom fixes to `040g`, or select another fork branch/commit in `ponwrt_ref`, and the next build picks them up.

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

## Usage

Trigger **Actions → Build Nokia XG-040G-MD (PonWrt)** (`workflow_dispatch`):

- Source defaults to `https://github.com/Sourgrapes42/ponwrt.git` at `040g`; override `ponwrt_ref` (and optionally `ponwrt_repo`) to build another fork branch or commit.
- Set `patches_only: true` for a fast (~2–3 min) kernel patch application gate (`make target/linux/prepare V=s`).
- Set `patches_only: false` for a full single-target `nokia_xg-040g-md-ubi` firmware build producing `sysupgrade.itb`, `initramfs-recovery.itb`, and `sha256sums`.
- **CI Build Acceleration** (`use_toolchain_cache: true`, enabled by default): caches `dl/`, `.ccache` (`2G`), compiled host tools & cross-toolchain (`staging_dir/host` + `staging_dir/toolchain-*`), and compiled `rust/host` (`staging_dir/target-*/host` + stamps, keyed on `feeds/packages/lang/rust`). Kernel & target packages are never cached as staging trees so patch/DTS edits always rebuild cleanly.

## Safety & Privacy

This public repository contains **no device credentials, LOID/registration IDs, MAC addresses, or flash backups**.
