# ponwrt-040g

Upstream-first [pbs05/ponwrt](https://github.com/pbs05/ponwrt) overlay and GitHub Actions builder for **Nokia XG-040G-MD (Airoha AN7581 UBI)**.

## Design Highlights

- **Base**: Pinned [pbs05/ponwrt](https://github.com/pbs05/ponwrt) (Linux `6.18.60`, native `675-01~14` + `firewall4` bridge flowtable, upstream `182` RX ring growth, `708` bridge FDB roaming flow teardown, `925` PON PPE bearer metadata, `930` native L2B layout).
- **Zero-`br_netfilter` Bridged VLAN & PPPoE Hardware Offload**:
  - Uses native `nf_conntrack_bridge` (`675-02`) + `table bridge fw4` (`flowtable fb`) + `951-01~03` (no `kmod-br-netfilter`, no legacy `ip_tables`).
  - `951-03` fixes the two `675-09/11` gaps for bridged PPPoE (computes TCP `thoff` directly on `NFPROTO_BRIDGE`, masks 12-bit VID for non-zero 802.1p PCP, parses inline VLAN+PPPoE sequentially) and supports **both** VLAN-aware bridges (physical `pon0` + `lan1`) and VLAN subinterface bridge ports (`br-wan = { lan1, pon0.10 }`).
  - Ready-to-use two-stage nftables templates are installed to `/etc/ponwrt-040g/nftables-examples/` (`98-bridge-pppoe-zones.nft` & `99-bridge-pppoe-offload.nft`). After enabling `flow_offloading=1` and `flow_offloading_hw=1` and confirming `nft list flowtable bridge fw4 fb` exists, copy them to `/usr/share/nftables.d/ruleset-post/`, adjust interface/VLAN names, and run `fw4 check && fw4 reload`.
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

## Usage

Trigger **Actions → Build Nokia XG-040G-MD (PonWrt)** (`workflow_dispatch`):

- Set `patches_only: true` for a fast (~2–3 min) kernel patch application & assertion gate (`make target/linux/prepare V=s`).
- Set `patches_only: false` for a full single-target `nokia_xg-040g-md-ubi` firmware build producing `sysupgrade.itb`, `initramfs-recovery.itb`, and `sha256sums`.

## Safety & Privacy

This public repository contains **no device credentials, LOID/registration IDs, MAC addresses, or flash backups**.
