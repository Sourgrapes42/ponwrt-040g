# XG-040G-MD overlay 迁移到 PonWrt `22ef18f`（Linux `6.18.67`）

> 迁移日期：2026-12-20（Asia/Shanghai）
> 旧固定基线：`pbs05/ponwrt` @ `f6977f2947eb355b106470354feae3d14868fbdd`（tag `snapshot-20261116`，Linux `6.18.60`）
> 新目标基线：`Sourgrapes42/ponwrt` `master` @ `22ef18f93797d21144bf9d47aac69e314372ee30`（拉取时最新；对应 `pbs05/ponwrt` `master` 2026-12-19，Linux `6.18.67`）
> 旧 overlay 分支：`feat/bridge-pppoe-offload-clean` @ `ccfd7e1`
> 新 overlay 分支：`migrate/ponwrt-22ef18f`（本文件所在分支）
> 旧 PON 驱动：`Sourgrapes42/openwrt-pon-drivers` `040g-mbi-fix-v2` @ `a50cc31`（基于旧 upstream main `47ad313`）
> 新 PON 驱动：`Sourgrapes42/openwrt-pon-drivers` `040g-mbi-fix-v3`（基于新 upstream main `bea1486`）

## 0. 结论摘要

- overlay 补丁由 **18 个减为 14 个**：
  - 删除 4 个已被上游覆盖/取代的补丁：`931`、`951-01`、`951-02`、`988`；
  - 保留/重做 10 个：`951-03`、`951-04`、`951-05`、`983`、`984`、`985`、`993`、`994`、`995`、`998-01`；
  - 4 个与上游后段补丁冲突的编号迁移并改名：`997-01 → 999-05`、`997-02 → 999-06`、`997-04 → 999-07`、`997-05 → 999-08`。
- 冲突取舍规则（用户指定）：**默认保留双方变更；双方解决同一问题时保留上游变更**；仅部分重叠时以上游实现为基线、把 overlay 独有语义嫁接到上游之上。
- 未修改 `configs/xg040g-md-clean.config`：119 条符号在新基线上全部仍可解析；新基线新增的 `NET_AIROHA_SOC_WED` / `NET_MEDIA_WED_COMMON` / `NVMEM_AIROHA_SMC_EFUSES` 等由 target 配置自动带入；无需 overlay 动作。
- `scripts/apply-overlay.sh` 的非补丁步骤（DTS 锚点、`CONFIG_NET_AIROHA_FLOW_STATS`、`feeds.conf.default`、`config_generate`、rootfs 覆盖）锚点在 `22ef18f` 上逐项验证仍匹配。

## 1. 上游已覆盖、从 overlay 删除的补丁

| 旧 overlay 补丁 | 上游 `22ef18f` 对应 | 处理 | 依据 / 差异 |
|---|---|---|---|
| `931-net-airoha-fix-wan-ipv6-pppoe-flow-offload.patch` | 上游同名 `931`（`4898 B`） | **删除 overlay 版，保留上游** | 上游版包含 overlay 的第 1、2 点，并额外包含 IPv6 `flow-stats` 豁免（第 3 点）和 WAN MTU0/MTU1、PPE egress `+16` 字节（第 4 点）。原 overlay 把 MTU 交给 `997-01`、stats 交给 `997-04`；迁移后 MTU 采用上游语义，`997-04 → 999-07` 只保留“unsupported stats setup 非致命”部分。 |
| `951-01-netfilter-preserve-bridge-fastpath-hop-limits.patch` | 上游同名 `951-01`（按 6.18.67 重写） | **删除 overlay 版，保留上游** | 两者解决同一问题（bridge fastpath 不扣 TTL / hop limit）。overlay 版基于旧 `915-01` DSCP 上下文；上游版已按 6.18.67 `nf_flow_table_ip.c` 重写，且包含 bridge 标记的 `is_bridge` 传播。 |
| `951-02-net-airoha-preserve-bridge-ttl.patch` | 上游同名 `951-02` | **删除 overlay 版** | 与上游逐字节相同（SHA256 一致）；删掉避免未来漂移。 |
| `988-net-airoha-init-lan-congestion-after-hfwd.patch` | 上游 `947`（LAN + WAN 两个补丁） | **删除 overlay 版，保留上游** | 两者解决同一问题：AN7581 16K SRAM pool 的 LAN/WAN 动态拥塞阈值初始化。上游 `947` 拆成 LAN `QDMA0`（`0x3ff0/0x3f00` 等 SDK 值）与 WAN `QDMA1`（`0x3999/0x2e00` 等 SDK 值）；overlay `988` 使用 XG-040G-MD 工厂 `qdma_lan.ko` 反汇编值（两个 QDMA 都用 total `0x3999/0x3000`、channel `0x3999/0x0400` 等）。按“同问题保留上游”，迁移不叠 `988`；**工厂值与 SDK 值的 A/B 实测仍列为硬件验证项**。 |

> 上游本轮新增的 `#37` DSCP、`#65` TX 满环保帧、`#77` PSE selector、`#139` QDMA TX completion、`#48` PON classifier 异步回收、`#133` NPU mailbox、`#60` UBI 卷校验、`#146/#147` 初始化脚本等由新基线直接带入，overlay 不再需要重复实现。

## 2. overlay 保留/重做补丁逐项对照

| 旧 → 新文件 | 上游重叠/冲突 | 处理与说明 |
|---|---|---|
| `951-03-...bridge-pppoe-vlan-flow-offload.patch` → 同名 | 6.18.67 改了 `nft_flow_offload.c` include/上下文；上游 `951-01` 也改 `nft_flow_offload.c` / `nf_flow_table_ip.c` / `nf_flow_table_path.c` 邻近行 | 逻辑完整保留：`nft_flow_offload_bridge_thoff()`、`nft_bridge_real_dev()`、`flow_offload_bridge_init()` 对 VLAN 子接口/PPPoE/12-bit VID 的处理、708 bridge metadata 传播。按 6.18.67 头部布局重写 include 块，重新生成无 fuzz 补丁。 |
| `951-04-...bridge-encap-push-and-pppoe-vlan.patch` → 同名 | 6.18.67 的 `nf_flow_table_ip.c` 已在 IPv4/IPv6 forward 路径内设置 `skb_set_transport_header()`；旧 overlay 有两个冗余 hunk 再设一次，导致 hunk 7/9 失败 | 去掉这 2 个已被上游等价覆盖的 hunk；保留全部核心逻辑：多层 VLAN/PPPoE 解析、`nf_flow_vlan_push()` / `nf_flow_pppoe_push()` / `nf_flow_encap_push()`、GSO 分段、NFPROTO_BRIDGE DIRECT 出口的 VLAN subif 解包与 encap push。重新生成补丁。 |
| `951-05-...flush-offload-before-block-unbind.patch` → 同名 | 上游无等价补丁；与 6.18.67 只在 `nf_flow_table_core.c` / `_offload.c` 行号有偏移 | 语义不变；按新基线重新生成上下文（`synchronize_rcu()`、`nf_flow_table_gc_cleanup()`、`nf_flow_table_offload_flush_cleanup()`、FLOW_BLOCK_UNBIND 前清理、teardown/refresh 拦截等全部保留）。 |
| `983-...grow-ppe-cpu-reason-rx-rings.patch` → 同名 | 上游 `182` 仍只做 16→32 / ring4→128 | 保留；仍将队列 1/6 扩到 256（`RX_DSCP_NUM` 见 `1 → 256`, `6 → 256`）。新基线上无 fuzz、无 offset。 |
| `984-...prevent-qdma-rx-ring-overconsumption-and-stall.patch` → 同名 | 上游 `999-*` 只改 TX/PSE；无等价 RX 越界修复 | 保留；`while (q->queued && done < budget)` + `dma_rmb()`，未加 `WRITE_ONCE(desc->ctrl, 0)`。在 6.18.67 栈上仅有 6 行 offset，语义经 fuzz 复核。 |
| `985-...bind-all-initialized-qdma-rx-queues-to-irq.patch` → 同名 | 上游无等价；上游 `182` 不改 IRQ bank mask | 保留；32 个 RX 队列全部绑定 IRQ（覆盖 `RX_IRQ*_BANK_PIN_MASK`）；新栈仅 offset。 |
| `993-...en8811h-wait-for-mcu-reboot-in-restart.patch` → 同名 | 上游同编号 `993` 是 NPU/WLAN 补丁，文件完全不同；无等价 EN8811H 修复 | 保留；无 offset/fuzz。 |
| `994-...init-and-calibrate-AN7581-gphys.patch` → 同名 | 上游同编号 `994` 是 MT7916 98K RX 补丁，文件完全不同；无等价 GPHY 校准 | 保留；无 offset/fuzz。 |
| `995-...mt7530-disable-eee-on-AN7581.patch` → 同名 | 上游同编号 `995` 是 NPU mailbox 补丁；`mt7530.c` 无等价 EEE 修复 | 保留；仅 30 行 offset。 |
| `998-01-...export-pon-mbi-rx-terminate.patch` → 同名 | 上游 `998-03/04/10..13` 是不同功能，不导出 `airoha_eth_pon_mbi_rx_terminate()` | 保留；仅 offset（`airoha_eth.c` -401 行）；作为 fork PON 驱动 `MBI_RX_TERMINATE` 解锁 API，继续保留。 |
| `997-01-net-airoha-pppoe-mtu-and-program-all-ppes.patch` → **`999-05-net-airoha-program-all-ppe-mtu.patch`** | 上游 `931` 已覆盖 WAN MTU0/1 + PPE egress 的 `+16` 字节；旧 `997-01` 还改了 MTU 算术 | **部分被覆盖，部分保留**：MTU 算术改用上游 `931`；保留两个独有语义——① 聚合同一 GDM 口全部运行 netdev 的最大 MTU（去掉按当前 QDMA 过滤）；② 遍历 `eth->soc->num_ppe` 给所有 PPE 编程 `REG_PPE_MTU`。改号 `999-05` 以排在上游 `998-xx/999-xx` 之后；header 更新为说明上游覆盖范围。 |
| `997-02-net-airoha-dynamic-ppe-updmem-smac-table.patch` → **`999-06-net-airoha-dynamic-ppe-updmem-smac-table.patch`** | 上游 `931` 改 IPv6 subflow SMAC/PPPoE 保留；`941-02` 是 debugfs；`998-10/11/12` 新增 intra-BSS `airoha_intra_template()` 调用 | 保留动态 UPDMEM SMAC 槽分配（静态 0..4、动态 5..14、引用计数、`-ENOSPC` 回退、`airoha_ppe_replay_upd_mem()`）。**适配**：给新出现的 `airoha_intra_template()` 调用补 `false, &smac_slot`；`spin_lock_init(&ppe->smac_lock)` 放在新 WED 初始化之后的 `INIT_LIST_HEAD(&ppe->wed_block_cb_list);` 旁；`flow_offload_replace()` 所有新增错误路径补 `put_smac`。改号 `999-06`。 |
| `997-04-net-airoha-ppe-tolerate-unsupported-flow-stats.patch` → **`999-07-net-airoha-ppe-tolerate-unsupported-flow-stats.patch`** | 上游 `931` 对 AN7581 bridge/IPv6 项豁免 NPU stats 更新，但 `airoha_ppe_offload_setup()` 的 `ppe_init_stats()` 失败仍是致命错误 | 保留：stats setup 失败只告警并 `err = 0`；`stats_reset` / `stats_update` / `get_stats` 增加 `!npu->stats` 保护；`flow_offload_setup` 的 reset 加 `if (npu->stats)`。适配到新 `airoha_ppe_offload_setup()`（保留新增 `airoha_ppe_an7581_hw_init` 路径）；改号 `999-07`。 |
| `997-05-net-airoha-offload-bridge-flowtable-to-native-l2b.patch` → **`999-08-net-airoha-offload-bridge-flowtable-to-native-l2b.patch`** | 上游 `998-03`（重绑前重置缓存）、`998-04`（FIN 重验）、`999-03`（按方向学习 DSCP）、`932`（bridge slave 出口解析）、`998-10..12`（intra-BSS）、`990-993/996/998-13`（WED/QDMA）改了同一批 PPE 生命周期代码 | **工作量最大的重做**，保留全部 L2B 语义并适配新基线：① 原生 L2B ingress-key 保留移入新拆出的 `airoha_ppe_foe_write_entry()`（上游把原 `commit_entry` 拆成 `write_entry`/`commit_entry`）；② `l2_lookup` MAC 校验追加在上游 `931` 的 non-BRIDGE 早退之后；③ `FLOW_TYPE_L2_PROXY` 分发、模板 `l2_parent/l2_refcnt`、`airoha_ppe_l2_proxy_peer_uses_dev()` 强拆反向流、`/sys/kernel/debug/ppe/l2_flows` 全部保留；④ `flow_offload_replace` 在保留 `932` bridge slave 解析、`951-01/02` TTL、`999-03` DSCP 学到的前提下，增加 `bridge_l2b` 映射、`ingress_ifindex`、`smac_slot` 传递和 `commit_entry` 标签；⑤ `foe_flow_remove_entry` 把 L2_PROXY 模板释放与 `999-06` 的 `smac_slot` 释放合并；⑥ 改号 `999-08`，排在上游 `998/999` 之后。 |

### 2.1 为什么把 `997-xx` 改号为 `999-05..08`

`target/linux/airoha/patches-6.18` 按文件名字典序应用。上游新基线在 `997` 之后还有 `998-03/04/10..13`、`999-01..04`、`999-net` 等会改同一批 PPE 函数的补丁；如果 overlay 继续叫 `997-xx`，它们会先于上游 `998/999` 应用，必须反过来修改/重基上游补丁，或让上游补丁在 overlay 之上失败。按“尽量保持上游补丁原样、overlay 适配上游”的原则，把 4 个受影响补丁改到 `999-05..08`，确保：上游 `998/999-01..04` 先应用 → overlay `999-05..08` 适配其最终代码 → 最后上游 `999-net`（只改 `airoha_eth.c`，与这 4 个仅改 `airoha_ppe.c/.h/debugfs.c` 的补丁无冲突）。实测组合顺序通过。

## 3. 非补丁改动

| 文件 | 改动 |
|---|---|
| `.github/workflows/build-040g.yml` | `ponwrt_ref` 默认值由 `040g` 改为 `22ef18f93797d21144bf9d47aac69e314372ee30`（已验证 GitHub 可按 SHA `fetch --depth 1`）；`pon_drivers_ref` 默认值改为 `040g-mbi-fix-v3`；断言补丁清单由 `997-05` 更新为 `999-05..08`，并加 `smac_table` 断言；验证脚本标题中的 `997-05` 改为 `999-08`。 |
| `scripts/apply-overlay.sh` | 默认 `PON_DRIVERS_REF` 改为 `040g-mbi-fix-v3`。其余 6 步无需改动：DTS 锚点、`CONFIG_NET_AIROHA_FLOW_STATS`、`feeds.conf.default`、`config_generate`、rootfs 覆盖均在新基线匹配。 |
| `configs/xg040g-md-clean.config` | **未改**。逐符号审计 119 行：全部仍存在；target 新增符号由 target 配置带入；工作流 `REQUIRED_SYMS` 20 项和禁用项（`kmod-br-netfilter`、`DROPBEAR_ECDSA`）均无冲突。 |
| `README.md` / `docs/TODO.md` | 更新基线、分支、补丁清单、编号映射与已完成项；旧 `040g`/`f6977f2` 保留为回滚说明。 |

## 4. 校验

### 4.1 本地补丁栈模拟

- 方法：从 Linux `6.18.67`（`18432203`）种子文件出发，按 OpenWrt 实际顺序应用 `target/linux/generic/{backport,pending,hack}-6.18` + `target/linux/airoha/patches-6.18` 全部上游补丁，再把 overlay 14 个补丁按文件名合并排序应用（`migration_20261220/kernsim.py --combined`）。
- 结果：**全部上游补丁 + 全部 14 个 overlay 补丁应用成功，0 失败、0 fuzz**；`upstream_fail=false`。overlay 侧：
  - `951-03`、`951-04`、`951-05`、`983`、`993`、`994`：无 fuzz/offset；
  - `985`、`995`、`998-01`、`984`：仅 offset；
  - `999-06`、`999-07`、`999-08`：仅 offset（因在 `999-net` 之前的上下文生成；无 fuzz）；
  - 上游 `999-net` 在 overlay `999-05..08` 之后仍能干净应用。
- 工作流补丁门禁的 grep 断言在模拟产物上逐条演练通过（`while (q->queued && done < budget)`、`RX_DSCP_NUM`、`nft_flow_offload_bridge_thoff`、`nf_flow_encap_push`、`FLOW_TYPE_L2_PROXY`、`smac_table`、无裸 `rhashtable_lookup(` 等）。
- 局限：模拟只覆盖目标文件，不能替代内核编译和真机行为；`kernsim` 的种子/上游补丁 fuzz 是模拟脚本的已知限制（不影响 overlay 结果判断）。

### 4.2 GitHub Actions 补丁门禁

- 运行：[`50588012918`](https://github.com/Sourgrapes42/ponwrt-040g/actions/runs/50588012918)（`workflow_dispatch`，`patches_only=true`，ref `migrate/ponwrt-22ef18f`；为验证补丁栈先临时指定 `pon_drivers_ref=040g-mbi-fix-v2`，默认已改 `040g-mbi-fix-v3`）。
- 状态：**成功**。关键步骤全部通过：
  - `Apply XG-040G-MD overlay`：6 步全部完成（无补丁碰撞；DTS 锚点、`CONFIG_NET_AIROHA_FLOW_STATS`、feeds、`config_generate`、rootfs 均成功）；
  - `Configure single-target XG-040G-MD`：`make defconfig` 与 20 项 `REQUIRED_SYMS`、零 `kmod-br-netfilter`、零 `CONFIG_DROPBEAR_ECDSA` 全部通过；
  - `Fast gate — verify kernel patches apply cleanly`：`make target/linux/prepare V=s` 成功（上游全补丁栈 + overlay 14 个补丁，无失败）；
  - `Verify patched QDMA RX & bridge PPPoE offload paths`：QDMA RX 有界循环、`RX_DSCP_NUM`、`951-03/04/05`、`999-08`、`999-06`、`FLOW_TYPE_L2_PROXY`、`smac_table`、无裸 `rhashtable_lookup(` 等断言全部通过。

### 4.3 全量固件构建

- 运行：[`50589362032`](https://github.com/Sourgrapes42/ponwrt-040g/actions/runs/50589362032)（`workflow_dispatch`，`patches_only=false`，ref `migrate/ponwrt-22ef18f`，代码提交 `f33df78`；默认 `ponwrt_ref=22ef18f937...`、`pon_drivers_ref=040g-mbi-fix-v3`）。
- 状态：**成功**，耗时约 169 分钟（含全新工具链/包构建）；`Build firmware`、`Collect artifacts and checksums`、`Upload firmware artifacts` 全部成功。
- 产物：GitHub Actions artifact **`ponwrt-xg040g-md-26`**（29,238,676 字节），含 `sysupgrade.itb`、`initramfs-recovery.itb`、`sha256sums` 等。
- 说明：后续提交 `cd32c9c` 与本文件更新仅改文档，不改变任何构建输入；代码内容与 `f33df78` 一致。

### 4.4 未做的验证

- 未做真机刷写/实机回归；`999-06/999-08` 的 PPPoE/VLAN、L2B、SMAC 槽生命周期仍需硬件验证。
- 上游 `947`（SDK 阈值）与旧 `988`（工厂阈值）的吞吐/丢包 A/B 对比未做。
- 上游 `#140` 共享补丁在 040G（16K SRAM、无 WiFi）上的行为未做真机长跑。

## 5. 后续硬件回归清单（与旧版相同 + 新增关注点）

1. `lan1 ↔ pon0.10` 桥接 PPPoE IPv4/IPv6：`table bridge fw4` fastpath、`BND L2B`、2.5G 吞吐、0% `sirq`。
2. 路由 IPv6 PPPoE WAN 与 AN7581 IPv6 SMAC 动态槽（`999-06`）/ flow stats（`999-07`）。
3. PON 长跑断流与 O5 MBI 恢复；配合 PON 驱动 `040g-mbi-fix-v3` 的 MBI 复位/去抖逻辑。
4. 2.5G `lan1`/EN8811H、AN7581 GPHY 校准、MT7530 EEE 回归。
5. 上游 `947` SRAM 拥挤阈值在 2.5G→1G 突发下的表现；与旧 `988` 值做 A/B。
6. 新基线 init 脚本（`airoha-irq-affinity`、`ponwrt-net-tune`）、`/etc/profile` 迁移、sysupgrade UBI 卷校验、Dropbear 新版本与 ECDSA 禁用策略。
7. 回滚预案：保留旧 `f6977f2` 固件与 U-Boot Web Recovery；旧 overlay 分支 `feat/bridge-pppoe-offload-clean` 和旧 `040g` 分支仍在。

## 6. 配套 PON 驱动迁移（`040g-mbi-fix-v3`）

### 6.1 结果

- 仓库：`Sourgrapes42/openwrt-pon-drivers`，分支 **`040g-mbi-fix-v3`**，已推送到 `fork` 远端；最终提交 **`d915482d759d2d3473ea933aa9a2f0770b3e87ee`**。
- 基线：`origin/main` = **`bea1486`**（旧 `040g-mbi-fix-v2` 基线为 `47ad313`）；新分支为 `d4a4085` + 22 个 cherry-pick，共 23 个自定义提交；`main` / `040g-mbi-fix` / `040g-mbi-fix-v2` 未动，未强推。
- 旧分支的 25 项自定义改动中：1 项被上游完全取代删除（`1611723`），1 项折入（`a50cc31`），其余逐项迁移并按上游新代码适配。

### 6.2 上游 5 个新提交的交互

| 上游提交 | 取舍 |
|---|---|
| `30b300f` XGS-PON profiles/broadcast/ranging | 保留原样；**完整取代我们的 `1611723`**（逐 diff 核对：rate-bit 过滤、XGS-PON whole-octet repeat、`RSP_TIME 0x551/0x1600`、EqD ×4 及 `U32_MAX/4` 保护均等价或更完善）。我们的 `airoha_xpon_ploam_broadcast()` 由上游 `airoha_xpon_is_broadcast()` 取代；EqD 辅助函数由上游 `xpon->eqd` + `check_add_overflow()` 取代。 |
| `977981a` rate-limited MAC recovery (#21) | 保留原样（`rx_mbi_threshold` 默认 0 的 opt-in 路径、`count_mbi_overrun()`、`RX_MBI_OVERRUN_MASK`、重启枚举）。我们的 O5 overrun debounce/persist 路径与它**共存**：上游计数在 `INT_FIFO_ERROR` mask 前执行；两条路径最终都通过同一个 `AIROHA_XPON_RESTART_MBI_OVERRUN` 与 `link_work` 单一路径重启；无重复定时器。 |
| `bea1486` ranging/default Alloc-ID ACK | 保留；`c9e2621` 的 PLOAM 改造适配其上（保留 `ENOENT→0` 释放 `0xff`、未知类型不 ACK、`ACK_PROCESS_ERROR=0x05`、directed `eqd==0` ACK、在 default Alloc-ID 早退前完成类型校验）；并修正了部分合并中的两个继承 bug（未初始化 `step` 读、`accept_alloc_id` 多余 `}`）。 |
| `4c1aa29` AN7583 BWmap | 保留原样；它引用了被旧提交 `3e0a6f4` 当作“未使用”删掉的 `AIROHA_XGPON_DBG_BWM_CHK_CTRL`，因此恢复该宏（提交标题调整为 *seven unreferenced macros*）。 |
| `88ae06e` FiberHome paged-bosa | 无代码重叠（我们只改 `airoha-en7572.c`）；仅 `PKG_RELEASE` 递增（frontends 15，基于上游 14）。 |

### 6.3 我们的提交（`47ad313..a50cc31` → `040g-mbi-fix-v3`）

| 旧提交 | 新提交 | 处理 | 说明 |
|---|---|---|---|
| `3b86708` LED replay | `d4a4085` | 保留 | 上一代理已完成 |
| `1611723` XGS-PON profiles/EqD | — | **删除** | 被上游 `30b300f` 完整覆盖 |
| `c9e2621` PLOAMd ACK | `7c0072e` | 适配 | 上游 enum/helper 命名；修复 2 个继承合并 bug |
| `f7bbab7` Disable_SN/O7 | `706859c` | 适配 | enum 名、上游 `is_broadcast` |
| `fd3714c` TO1 | `09bc4dc` | 保留 | 无冲突 |
| `b3418c8` MBI overrun/TX stall | `8d827db` | 适配 | 复用上游 enum/mask；保留 O5-only、SGL/burst 排除、TX-stall |
| `b8ca072` idle XGEM | `b246e97` | 适配 | mode 判断内联 |
| `5b2cfd0` drop counters | `a52a9ec` | 保留 | 保留上游 BWmap debugfs 输出 |
| `3e0a6f4` drop macros | `09e6c64` | 适配 | 因上游 `4c1aa29` 恢复 1 个宏 |
| `cd7bb13` / `0bf6192` | `dfc59f9` / `ac68b50` | 保留 | 无冲突 |
| `5018179` / `2b23983` (EN7572) | `b485bb8` / `53b98e5` | 保留 | 无冲突 |
| `00e2977` PLOAM IK switch | `32726a0` | 保留 | 无冲突 |
| `b0a3e7d` quiesce IRQ | `515bd58` | 保留 | 无冲突 |
| `d314f65` mask FIFO + GDM2 terminate | `d1f92a4` | 适配 | enum/mask 命名；`PKG_RELEASE` 75→73 |
| `edfb260` EN7572 lock | `1291303` | 适配 | `PKG_RELEASE` 15 |
| `286f8b3` LED serialize | `3bbde13` | 保留 | 无冲突 |
| `08478d1` O5 debounce | `0159220` | 适配 | 取代 `b3418c8` 的即时 O5 reset；保留上游计数；宏重命名 |
| `a230926` MAC in O7 / IK / bounds | `40da7c1` | 适配 | 删除重复的 `U32_MAX` 饱和与 `write_eqd` clamp，改用上游 `-ERANGE` |
| `502b594` proto helpers | `3a255e2` | 适配 | 删除与上游重复的 `eqd_to_reg`/`compute_eqd`；保留 debounce/O7/ACK/Alloc-ID/CUR_KIDX |
| `f930739` O5 debounce/IRQ order/MIC | `2826d2c` | 适配 | 直接写 EQD；折入 `a50cc31` 的宏名修复 |
| `509a64a` EN7572 stale work | `4f4a7da` | 保留 | 无冲突 |
| `0d65f5f` host PON recovery tests | `d915482` | 适配 + 修复 | 见 6.4 |
| `a50cc31` macro name | — | 折入 | 并入 `2826d2c` |

### 6.4 验证与遗留风险

- 本机使用 `zig cc 0.17.1`（仅解压到 `%TEMP%`，未安装/未写入仓库）实际编译并运行：
  - `tests/pon-recovery/build.sh`：**30 PASS，exit 0**；
  - `tests/test_pon_recovery.py --source . -v`：**6/6 OK**（含 5 个负向 mutant）；
  - 上游 `tests/test_xgspon_ploam.py --source .`：**7/7 OK**。
- 修复了旧 `0d65f5f` 测试脚本本身从未可编译的问题：`link_work` 调用 `airoha_xpon_restart_reason()`，旧 harness 未提取该 helper / enum，`-Werror` 下隐式声明失败；现已从 production source 提取并断言所有重启原因标签。
- 未做内核交叉编译与真机验证；由 overlay 的 `patches_only`/全量 CI 与本机测试分别覆盖应用性与宿主逻辑。
- 需关注：
  1. `airoha_eth_pon_mbi_rx_terminate()` 依赖 overlay `998-01` 导出（未使用 overlay 的 vanilla 内核会链接失败）；这是既有设计，置顶保留。
  2. 当手动设置 `rx_mbi_threshold > 1` 时，我们的 `INT_FIFO_ERROR` masking 会把上游计数限制到约 1 次 / 100 ms 窗口，因此“10 秒 N 次”实际按 overrun 窗口计；默认 0 时只有我们的 debounce 路径生效。该“保留双方”取舍已在此标注，后续可按实测调整。
  3. EqD 溢出改为上游的 `-ERANGE`（不再饱和到最大值）；仅极端边界。
  4. `d4a4085` 缺少 `cherry picked from` trailer；不影响功能。
