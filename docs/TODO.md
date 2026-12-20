# Nokia XG-040G-MD (PonWrt) 待办与技术改进清单

> **代码基线**：`ponwrt-040g` 分支 `migrate/ponwrt-22ef18f`（源码 `Sourgrapes42/ponwrt` `master` @ `22ef18f937`，基于 upstream `pbs05/ponwrt`，Linux `6.18.67`；驱动 `Sourgrapes42/openwrt-pon-drivers` @ `040g-mbi-fix-v3`；旧固定基线 `f6977f2` / 旧 overlay 分支 `feat/bridge-pppoe-offload-clean`）  
> **迁移对照**：[`docs/MIGRATION_22ef18f.md`](MIGRATION_22ef18f.md)
> **最新构建**：GitHub Actions Run [`50589362032`](https://github.com/Sourgrapes42/ponwrt-040g/actions/runs/50589362032)（`migrate/ponwrt-22ef18f` @ `f33df78`，base `22ef18f937`，driver `040g-mbi-fix-v3`；旧基线构建为 Run [`50323497417`](https://github.com/Sourgrapes42/ponwrt-040g/actions/runs/50323497417)）  
> **当前已验证能力**：
> - `lan1 ↔ pon0.10` 桥接 PPPoE 透传走 AN7581 原生双向 `BND L2B` 硬件转发（实测 **2298 Mbps / 0% CPU `sirq`**）；
> - 桥接 IPv4 与 IPv6 在硬件 L2B 与 Netfilter `table bridge fw4` fastpath 均已接通；
> - 已加固 `951-05`（`flow_offload_refresh()` / `flow_offload_work_add()` teardown 拦截）与 `999-08`（原 `997-05`，`rhashtable_lookup_fast()` RCU 保护 + `/sys/kernel/debug/ppe/l2_flows` 观测视图）；
> - 已禁用 Dropbear ECDSA（CVE-2026-146431）并集成 `luci-app-pon-status` 概览卡片。

---

## 一、近期实机验证项（刷入 `50323497417` 后执行）

### V1：长跑引用计数与删表清理回归
- **目的**：确认 `7f5132c` 修复 `flow_offload_refresh()` 竞态后，长时间带流量运行不再泄漏 `FLOW_TYPE_L2_PROXY` / `l2_refcnt`。
- **验证命令（040G 上执行）**：
  ```sh
  # 1. 运行并高负载测速一段时间后查看模板引用计数与绑定表
  cat /sys/kernel/debug/ppe/l2_flows
  cat /sys/kernel/debug/ppe/bind

  # 2. 删表后确认立即完全清空（最后重启防火墙恢复）
  nft delete table bridge fw4 && sleep 1
  cat /sys/kernel/debug/ppe/bind
  cat /sys/kernel/debug/ppe/l2_flows
  /etc/init.d/firewall restart
  ```
- **预期结果**：删表 1 秒后 `/sys/kernel/debug/ppe/bind` 为空，`/sys/kernel/debug/ppe/l2_flows` 显示 `l2_proxy=0` 且无残留 L2 模板。

### V2：端到端纯 IPv6 硬件加速核验
- **目的**：确认纯 IPv6 流量在 040G 桥接段与下游 OWRT 路由段的实际卸载情况（排查代理/TUN 之外的路由瓶颈）。
- **验证命令（关闭代理/TUN 后跑纯 IPv6 测速期间执行）**：
  - **040G 侧**：
    ```sh
    cat /sys/kernel/debug/ppe/bind
    top -bn1 | head -n 8
    ```
    预期：存在双向 `BND L2B` 且 `sirq ≈ 0%`。
  - **OWRT 侧**：
    ```sh
    conntrack -L -f ipv6 2>/dev/null | grep -i OFFLOAD | head -n 10
    top -bn1 | head -n 8
    ```
    预期：核对 IPv6 PPPoE 转发是否成功打上 `[HW_OFFLOAD]`。

---

## 二、P1 高优先级代码待办（下次改动优先合入，改动小、无副作用）

### P1-1：`951-05` 封死 `nf_flow_table_offload_flush_cleanup()` 尾窗 + 空匹配跳过重同步
- **目标文件**：`patches/airoha/951-05-netfilter-flowtable-flush-offload-before-block-unbind.patch`
- **问题描述**：
  1. `nf_flow_table_offload_flush_cleanup()` 末尾执行 `nf_flow_table_gc_run()` 时，若有其他流恰好到期或进入 teardown，会通过 `nf_flow_offload_del()` 向 `nf_flow_offload_del_wq` 排入新的 `FLOW_CLS_DESTROY`，但函数直接返回而未再次 flush，紧接着 `FLOW_BLOCK_UNBIND` 就会摘掉 `flowtable->flow_block.cb_list`，形成极窄尾窗（`nf_flow_table_free()` 同样受此顺序影响）。
  2. 任意无关网口 `down` 时，`nf_flow_table_cleanup(dev)` 会对所有 flowtable 无条件执行 `synchronize_rcu()` + `flush_delayed_work()` + workqueue flush。
- **实施方案**：
  1. 在 `nf_flow_table_offload_flush_cleanup()` 末尾 `nf_flow_table_gc_run(flowtable);` 之后补一次 `flush_workqueue(nf_flow_offload_del_wq);`（若需彻底收敛可按 `gc_run → flush(add/del)` 确保无新 del work）；
  2. 在 `nf_flow_table_gc_cleanup()` 中统计 `nf_flow_table_do_cleanup` 命中数：若 `dev != NULL` 且没有任何 flow 匹配该 `dev`，直接提前返回；
  3. **保留** `nf_flow_table_offload_setup(..., FLOW_BLOCK_UNBIND)` 中 `do_cleanup` 前的 `synchronize_rcu()`（排空刚注销 hook 上的新建流 `flow_offload_add()`）以及 `do_cleanup` 后的 `synchronize_rcu()`（排空对端仍挂载 hook 上的 `flow_offload_refresh()`），两者职责不同，**不得删除**。

### P1-2：`951-03` 检查 `nft_dev_path_info()` 返回值与空指针
- **目标文件**：`patches/airoha/951-03-netfilter-fix-bridge-pppoe-vlan-flow-offload.patch`
- **问题描述**：`nft_dev_fill_bridge_path()` 直接调用 `nft_dev_path_info(&stack, &info, dst_ha, &ft->data)` 而未检查返回值（继承自上游 `675-11`）。当 `encap` 溢出或 `DEV_PATH_BR_VLAN_UNTAG && num_encaps == 0` 时该函数会提前 `return -1`，导致 `info.outdev` / `info.hw_outdev` 未被赋值，复杂拓扑下存在潜在空指针风险。
- **实施方案**：检查 `if (nft_dev_path_info(&stack, &info, dst_ha, &ft->data) < 0) return -1;`，并显式校验 `!info.indev || !info.outdev || !info.hw_outdev || info.indev != nft_bridge_real_dev(dst_dev)`。

### P1-3：`999-08` 阻止 `FLOW_TYPE_L2` 路径覆写活跃 `FLOW_TYPE_L2_PROXY` 模板
- **目标文件**：`patches/airoha/999-08-net-airoha-offload-bridge-flowtable-to-native-l2b.patch`
- **问题描述**：若同时存在 TC 纯 L2 flower 规则（`addr_type == 0`，走 `FLOW_TYPE_L2`）与桥接 flowtable（走 `FLOW_TYPE_L2_PROXY`）并命中同一 `{SMAC, DMAC}`，`airoha_ppe_foe_l2_flow_commit_entry()` 中的 `rhashtable_replace_fast()` 会用新节点替换掉正被 proxy 引用的模板节点，导致原有 proxy 持有悬空 `l2_parent` 指针。
- **实施方案**：在 `airoha_ppe_foe_l2_flow_commit_entry()` 查找命中 `prev` 时增加保护：若 `prev->l2_refcnt` 非 0，直接返回 `-EEXIST`。

---

## 三、P2 中优先级重构与工程优化（既定规划 + 审查收敛项）

### P2-1：将 `ponwrt-bridge-pppoe-offload` 迁移为 `firewall4` 原生 ucode 模板
- **目标文件**：
  - `files/rootfs/usr/sbin/ponwrt-bridge-pppoe-offload`
  - `files/rootfs/etc/hotplug.d/iface/25-ponwrt-bridge-pppoe`
  - `files/rootfs/etc/hotplug.d/net/25-ponwrt-bridge-pppoe`
  - `files/rootfs/etc/uci-defaults/95-ponwrt-040g-offload`
  - `firewall4` ucode 模板 / include 补丁
- **价值与方案**：
  - 消除当前 shell 脚本 + `fw4 include` + 双 hotplug 的异步重载与多次 `awk` 扫描 `bridge vlan show` 的开销；
  - 改由 `fw4` ucode 原生渲染 `table bridge fw4` 的 `prerouting_pppoe_zones` 与 `forward_pppoe_offload`（VLAN-aware 场景用单次 `bridge -j vlan show` 读取并用 nft map 表达 `iifname[.vlan] -> ct zone`），实现 `fw4 reload` / `firewall restart` 原子生成、零额外 shell 进程与统一排障体验。

### P2-2：封装解析收敛 + 修复 `nf_flow_rule_route_common()` 的 `ETH_P_8021AD` 动作缺陷
- **目标文件**：
  - `patches/airoha/951-03-netfilter-fix-bridge-pppoe-vlan-flow-offload.patch`
  - `patches/airoha/951-04-netfilter-flowtable-bridge-encap-push-and-pppoe-vlan.patch`
  - `net/netfilter/nf_flow_table_offload.c`（必要时在 951 系列增补/合并）
- **实施方案**：
  1. 将 `flow_offload_bridge_init()`、`nft_flow_offload_bridge_thoff()`、`nf_flow_skb_encap_protocol()`、`nf_flow_tuple_encap()` 中重复的四处封装头解析抽取为统一内部 helper（统一支持最多 `NF_FLOW_TABLE_ENCAP_MAX = 2` 层 `802.1Q / 802.1AD` + `PPP_SES` 解析与 IP 偏移计算）；
  2. 修复 `nf_flow_rule_route_common()`（`nf_flow_table_offload.c`）在封装 push 循环中先调用 `flow_action_entry_next(flow_rule)` 再 `switch` 导致遇到 `ETH_P_8021AD` 遗留空 `FLOW_ACTION_ACCEPT` 动作的问题（仅对受支持协议分配 entry，并补齐 `ETH_P_8021AD`）；
  3. 在 `README.md` 与文档中明确内核结构上限 `NF_FLOW_TABLE_ENCAP_MAX = 2`：支持“单层 VLAN + PPPoE”与“双层 VLAN (QinQ)”，**不支持 3 层同时叠加（QinQ + PPPoE）**。

### P2-3（已完成）：同步 CI workflow 默认 `pon_drivers_ref`
- **目标文件**：`.github/workflows/build-040g.yml`
- **处理**：迁移到 `22ef18f` 后，workflow 与 `scripts/apply-overlay.sh` 默认值已统一为 `040g-mbi-fix-v3`（基于上游 `openwrt-pon-drivers` main 迁移的分支），避免 Web UI 误选旧分支。

---

## 四、P3 低优先级 / 按需观察项（当前无需动手）

- **P3-1 (`951-04`)**：软件 fastpath 保留 802.1p PCP（当前仅影响硬件绑定前约 30 个数据包；仅当未来遇到运营商对上行控制/数据帧强制校验非 0 PCP 时，再将“匹配用 12-bit VID”与“转发还原完整 16-bit TCI”拆开，避免无谓改动 `flow_offload_tuple` ABI）。
- **P3-2 (`999-06`，原 `997-02`)**：将 `airoha_ppe_get_smac_id()` 中对 `REG_UPDMEM_CTRL` 的 `read_poll_timeout_atomic` 轮询移出 `spin_lock_bh` 或改为 `mutex`（桥接模式使用 `smac_id=0xf` 不经过该路径，仅路由 IPv6 新 MAC 首次建表触发）。
- **P3-3（LuCI 可视化）**：按需在 `luci-app-pon-status` 或 `luci-app-airoha-npu` 面板展示 `/sys/kernel/debug/ppe/l2_flows` 统计摘要。

---

## 五、已评估明确不采纳项与踩坑红线（备忘）

1. **红线 1 — 禁止在 `999-08` 桥接 L2B 下行强设 `IB1_BIND_PPPOE` 或 `l2b.etype = ETH_P_PPP_SES`**
   - *来源*：DeepSeek 审查 #1（误报）。
   - *事实依据*：AN7581 的 `IB1_BIND_PPPOE` 用于**三层路由模式**在出口改写/插入 8 字节 PPPoE 头；`930` 定义的硬件 `struct airoha_foe_l2b` 并无 `pppoe_id` 字段，原生 L2B 是二层原样透传 PPPoE 帧。`l2b.etype` 在 AN7581 上是 PON GEM Port-ID / DSA special tag 字段，直连 `lan1`（GDM4）时 `etype=0000 ib1=6400025b` 为正确硬件行为，且已实测稳定跑满 2298 Mbps / 0% CPU。强改会破坏下行 PPPoE 帧。
2. **红线 2 — 禁止删除 `951-05` `FLOW_BLOCK_UNBIND` 前的 `synchronize_rcu()`**
   - 两个 `synchronize_rcu()` 分别负责排空“已注销 hook 上的新建流”和“仍在挂载的对端 hook 上的旧流 refresh”，不可精简掉前者。
3. **红线 3 — 不改用 bridge FDB 事件直接驱动 L2B（DeepSeek 架构建议 2）**
   - 040G `lan1` 上同时混载了 `pon0.10` 桥接 PPPoE 与 `wan.86` 本地管理流量，FDB 事件无四层连接状态也不受 `table bridge fw4` 规则边界保护，极易误把控制帧或本地管理流量直接硬转走导致管理失联；保留当前 5-tuple `ct zone` 驱动模型安全边界更清晰。
4. **红线 4 — 不改为纯光猫拨号路由模式替代桥接卸载（DeepSeek 架构建议 1）**
   - 违背当前既定组网需求（OWRT 拨 `pon0.10` 桥接业务 + 040G 拨 `pon0.20` 业务）。
5. **红线 5 — 其余不改动项**：
   - 不收紧 PPE 出口 MTU 保护：上游 `931` 已统一提供 `VLAN_ETH_HLEN + 16` 头寸，`999-05`（原 `997-01`）只保留“聚合 GDM 口最大 MTU + 编程全部 PPE”的补充逻辑（防 RFC 4638 1500B PPPoE 帧被 FE/PPE 截断，且协议栈接口 MTU 仍生效）；
   - 不把 `ppe->l2_flows` 12 字节 `{DMAC, SMAC}` key 扩展为含 VLAN/egress（会破坏 `930` NAPI 硬件查表匹配路径）；
   - 不将 `/sys/kernel/debug/ppe/l2_flows` 降级为无锁遍历（PPE L2 模板通常仅 2 条且仅人工排查读取，安全性优先）。
6. **已核实证伪的审查误报归档**：
   - `ponwrt-bridge-pppoe-offload` 的 `alloc_zone()` 已通过 `USED_ZONES` 判重并回退 `4096+`，不会出现多桥同 VID 共用 zone 串扰；
   - `999-07`（原 `997-04`）已通过 `dev_warn(eth->dev, "PPE flow stats unavailable: %d\n", err)` 明确打印告警日志；
   - `951-04` 软件 GSO 仅作用于硬件 L2B 绑定前的前 ~30 个包，且 `skb_gso_segment(skb, 0)` 在 push 之前由内核软件完成分段与校验和计算，不会发生硬件 checksum engine 错位。
