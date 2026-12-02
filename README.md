# 华为昇腾（Ascend NPU）本地 AI 环境优化指南

> 本套资料专注于**环境层的性能优化与配置调优**，不涉及模型算法、推理逻辑或具体模型部署。
> 目标是让昇腾硬件（Atlas 800I A2 / 910B / 310P 等）在运行大模型推理/训练框架（vLLM-Ascend、MindIE、MindSpore、PyTorch-NPU、kTransformers 等）时，获得更稳定的通信、更高的显存利用率与更低的延迟抖动。

---

## 一、适用对象与硬件

| 项 | 说明 |
| --- | --- |
| 硬件 | 昇腾 Atlas 800I A2（910B）、Atlas 800T A2（910B）、Atlas 300I Duo、Atlas 200I A2、310P 等 |
| 架构 | aarch64（鲲鹏 920）为主，部分 x86 服务器亦适用 |
| 操作系统 | openEuler 22.03 / 24.03、Ubuntu 22.04、Kylin V10、UOS V20 |
| 框架 | vLLM-Ascend、MindIE、PyTorch(torch_npu)、MindSpore、kTransformers |

**优化前请务必先确认**：驱动（HDK）、固件、CANN 三者的版本互相兼容，参考昇腾官方《兼容性查询助手》：
https://www.hiascend.com/hardware/compatibility

---

## 二、优化维度总览

昇腾环境优化不是单一动作，而是**从下到上**的多个层次叠加：

```
┌─────────────────────────────────────────────┐
│  应用/框架层  vLLM-Ascend / MindIE / MindSpore │
│  ─ NPU 显存管理、进程绑定、图模式、日志级别      │
├─────────────────────────────────────────────┤
│  运行时层    torch_npu / CANN 运行时           │
│  ─ 算子编译缓存、TASK_QUEUE、OMP 线程          │
├─────────────────────────────────────────────┤
│  通信层      HCCL 集合通信                     │
│  ─ 网卡绑定、缓冲区、超时、AIV 扩展模式         │
├─────────────────────────────────────────────┤
│  驱动/固件层  Driver + Firmware + CANN        │
│  ─ 驱动参数、Docker 设备映射、环境变量          │
├─────────────────────────────────────────────┤
│  系统层      OS / Kernel / NUMA / 网络         │
│  ─ CPU 调频、大页内存、NUMA、sysctl、RoCE      │
└─────────────────────────────────────────────┘
```

每一层对应本套资料中的一个脚本，脚本之间相互独立、可单独执行。

| 层级 | 脚本 | 作用 |
| --- | --- | --- |
| 环境体检 | `scripts/00_check_env.sh` | 一键检测硬件、驱动、CANN、网络、内存，生成体检报告 |
| 系统层 | `scripts/01_optimize_system.sh` | CPU 调频、NUMA、大页内存、sysctl 网络/内存参数 |
| 通信层 | `scripts/02_optimize_hccl.sh` | 生成 HCCL 集合通信优化环境变量 |
| 运行时层 | `scripts/03_setup_npu_runtime.sh` | NPU 显存管理、算子缓存、日志、线程绑定环境变量 |
| 容器层 | `scripts/04_setup_container.sh` | Docker 容器 shm/ulimit/设备映射优化与启动模板 |

---

## 三、快速开始

### 第 0 步：上传到昇腾服务器

本套资料在 Windows 上编写，需上传到昇腾服务器（aarch64）后执行。上传后先转换换行符，避免 `\r` 导致脚本报错：

```bash
# 在昇腾服务器上执行（资料目录内）
sed -i 's/\r$//' scripts/*.sh configs/*.sh configs/*.conf
chmod +x scripts/*.sh
```

### 第 1 步：环境体检

```bash
cd /path/to/昇腾AI环境优化
bash scripts/00_check_env.sh
```

根据体检报告确认：NPU 卡在位、驱动/固件版本、CANN 是否安装、内存与 NUMA 拓扑、网卡类型（RoCE/RDMA）。

### 第 2 步：系统层优化（需 root）

```bash
sudo bash scripts/01_optimize_system.sh
```

> 该脚本会修改 `/etc/sysctl.conf`、`/etc/security/limits.conf`，并尝试设置 CPU 调频策略与大页内存。修改前会自动备份原文件。

### 第 3 步：加载 HCCL 通信优化

```bash
# 先按实际网卡名修改 scripts/02_optimize_hccl.sh 顶部的 IFNAME
bash scripts/02_optimize_hccl.sh        # 输出优化后的环境变量
# 或直接 source，让当前会话生效
source configs/npu_env.sh
```

### 第 4 步：NPU 运行时优化

```bash
bash scripts/03_setup_npu_runtime.sh     # 输出环境变量，建议写入 ~/.bashrc 或启动脚本
```

### 第 5 步：容器优化（使用容器化部署时）

```bash
sudo bash scripts/04_setup_container.sh
```

---

## 四、核心优化原理详解

### 4.1 系统层优化

#### CPU 调频（performance 模式）
鲲鹏 920 默认可能是 `ondemand` 或 `schedutil` 调度，导致计算密集型算子出现频率抖动、首 token 延迟（TTFT）波动。

```bash
cpupower frequency-set -g performance
```

#### 关闭/控制透明大页（THP）
大模型推理大量使用连续内存，THP 的"透明"合并动作可能带来停顿。推荐设为 `madvise`（由应用决定），而非完全关闭或 `always`：

```bash
echo madvise > /sys/kernel/mm/transparent_hugepage/enabled
```

#### NUMA 绑定
多卡、多 socket 场景下，跨 NUMA 访问内存会显著增加延迟。应让进程与 NPU 绑定到同一 NUMA 节点：

```bash
numactl --cpunodebind=0 --membind=0 <启动命令>
```

#### 内存与 swap
推理时避免内核把权重页换出到 swap，造成周期性卡顿：

```bash
sysctl -w vm.swappiness=0
sysctl -w vm.overcommit_memory=1      # 允许大块内存申请
```

#### 网络栈（RoCE / RDMA）
多机部署时，RoCEv2 网络的拥塞与重传是通信瓶颈的主要来源。关键参数见 `configs/99-ascend.conf`。

### 4.2 HCCL 集合通信优化

HCCL 是昇腾的集合通信库（对标 NVIDIA NCCL），多卡/多机推理与训练的性能上限往往由它决定。

关键环境变量：

| 变量 | 推荐值 | 作用 |
| --- | --- | --- |
| `HCCL_SOCKET_IFNAME` | 实际网卡名（如 `enp61s0f0`） | 指定通信网卡，避免走错网段 |
| `HCCL_IF_IP` | 本机 IP | 显式指定通信 IP |
| `HCCL_BUFFSIZE` | `1024` | 增大通信缓冲区，提升大消息吞吐 |
| `HCCL_CONNECT_TIMEOUT` | `7200` | 模型加载慢时的建连超时，避免误判 |
| `HCCL_OP_EXPANSION_MODE` | `AIV` | 启用 AIV 扩展算子模式，降低通信延迟 |
| `GLOO_SOCKET_IFNAME` / `TP_SOCKET_IFNAME` | 实际网卡名 | vLLM/框架层通信网卡 |

> **重要**：`HCCL_SOCKET_IFNAME` 必须填写真实的 RoCE 网卡名，填错会导致跨机通信直接失败。用 `ip a` 或 `ibdev2netdev` 确认。

### 4.3 NPU 显存与运行时优化

#### 显存分配器（expandable segments）
PyTorch-NPU 默认分配器在长文本、大 batch 下会产生显存碎片，导致 OOM。开启可扩展段能显著减少碎片：

```bash
export PYTORCH_NPU_ALLOC_CONF=expandable_segments:True
```

#### 算子下发队列（TASK_QUEUE）
控制算子下发是否有序。图下沉（Graph 模式）与部分框架要求有序下发：

```bash
export TASK_QUEUE_ENABLE=1      # 大多数推理场景推荐
# 图下沉场景（kTransformers 等）需设为 0：
export TASK_QUEUE_ENABLE=0
```

#### 算子编译缓存
CANN 算子编译结果缓存到磁盘，避免每次启动重复编译，显著缩短冷启动时间：

```bash
export OP_PATTERN_CACHE_MODE=enabled
```

#### 日志降噪
生产环境建议降低 ASCEND 日志级别，避免日志刷屏拖慢 I/O：

```bash
export ASCEND_GLOBAL_LOG_LEVEL=1
export ASCEND_SLOG_PRINT_TO_STDOUT=0
```

### 4.4 容器化优化

使用 Docker 部署时，务必注意：

- **共享内存**：多进程通信依赖 `/dev/shm`，默认 64MB 完全不够，需 `--shm-size=10g` 以上；
- **文件描述符**：需 `--ulimit nofile=65535:65535`；
- **设备映射**：必须映射全部 NPU 设备与驱动相关目录（`/dev/davinci*`、`/dev/davinci_manager`、`/dev/devmm_svm`、`/dev/hisi_hdc`）；
- **驱动库**：挂载宿主机 `/usr/local/Ascend/driver/lib64` 与 `/usr/local/dcmi`。

详见 `scripts/04_setup_container.sh`。

---

## 五、优化效果验证

### 环境体检
```bash
npu-smi info                       # NPU 卡在位、温度、显存、功耗
npu-smi info -t board -i 0         # 单卡板卡信息
```

### 通信带宽测试
```bash
# HCCL 自带测试工具（路径以实际 CANN 版本为准）
# 单机多卡 allreduce 带宽，理论值应接近硬件上限
```

### 内存/大页确认
```bash
cat /proc/meminfo | grep -i huge
numactl --hardware
```

### 显存碎片观察
在推理框架内观察：`expandable_segments:True` 开启前后，同等并发下的 OOM 率与显存峰值。

---

## 六、常见问题（FAQ）

**Q1：`npu-smi` 找不到设备？**
检查驱动是否加载：`ls /dev/davinci0`。若无，重新安装驱动并 `reboot`，确认固件与驱动版本匹配。

**Q2：报 `libhccl.so` 或 `libascend_hal.so` 找不到？**
CANN 环境变量未加载。执行 `source /usr/local/Ascend/ascend-toolkit/set_env.sh`（以实际路径为准）。

**Q3：跨机通信超时/连接失败？**
1. 确认 `HCCL_SOCKET_IFNAME` 填写的是 RoCE 网卡；
2. 确认 `HCCL_IF_IP` 为本机通信网卡 IP；
3. 确认 `HCCL_CONNECT_TIMEOUT` 足够大（模型加载慢时）。

**Q4：推理中周期性卡顿？**
1. 关闭 swap（`vm.swappiness=0`）；
2. 检查 CPU 是否降频（`cpupower frequency-info`）；
3. 关闭 `irqbalance`，将网卡中断绑定到指定核。

**Q5：容器内 OOM 或通信卡死？**
1. 增大 `--shm-size`；
2. 提升 `--ulimit nofile`；
3. 确认设备映射完整。

---

## 七、附录

### 7.1 版本兼容参考（以昇腾社区最新为准）

| 组件 | 版本示例 |
| --- | --- |
| 驱动 (HDK) | 24.1.rc2 / 25.3.RC1 |
| 固件 | 7.5.0.1.129 |
| CANN | 8.0.T63 / 8.3.RC1 |
| MindIE | ≥ 2.0.T3 |
| torch / torch_npu | 2.5.1 |
| transformers | 4.57.1 |
| Python | 3.10 / 3.11 |

> 具体以 https://www.hiascend.com/hardware/compatibility 查询结果为准。

### 7.2 常用命令速查

```bash
npu-smi info                               # NPU 概览
npu-smi info -t usages -i 0                # 单卡利用率
npu-smi info -t memory -i 0                # 单卡显存
ascend-dmi --bw                            # 板卡带宽测试
cpupower frequency-info                    # CPU 频率策略
numactl --hardware                         # NUMA 拓扑
ip a                                       # 查看网卡名
```

### 7.3 交付文件清单

```
昇腾AI环境优化/
├── README.md                     # 本指南
├── configs/
│   ├── npu_env.sh                # 通用 NPU 环境变量（供 source）
│   ├── 99-ascend.conf            # sysctl 系统参数片段
│   └── daemon.json               # Docker daemon 优化片段
└── scripts/
    ├── 00_check_env.sh           # 一键环境体检
    ├── 01_optimize_system.sh     # 系统层优化（需 root）
    ├── 02_optimize_hccl.sh       # HCCL 通信优化
    ├── 03_setup_npu_runtime.sh   # NPU 运行时优化
    └── 04_setup_container.sh     # 容器化优化
```
