#!/bin/bash
# ============================================================
# npu_env.sh — 昇腾 NPU 通用环境变量（供 source 使用）
# 用法：source /path/to/configs/npu_env.sh
# 说明：这是"合并版"环境变量，涵盖 HCCL + 运行时 + 显存管理。
#       使用前请按实际环境修改 IFNAME 与 CANN 路径。
# ============================================================

# ---- 按实际环境修改 ----
export HCCL_SOCKET_IFNAME="enp61s0f0"        # RoCE 网卡名（ip a 查看）
export HCCL_IF_IP="10.226.72.51"             # 本机通信 IP
CANN_PATH="/usr/local/Ascend/ascend-toolkit" # CANN 安装路径
# ------------------------

# ---- HCCL 集合通信优化 ----
export TP_SOCKET_IFNAME="${HCCL_SOCKET_IFNAME}"
export GLOO_SOCKET_IFNAME="${HCCL_SOCKET_IFNAME}"
export HCCL_BUFFSIZE=1024
export HCCL_CONNECT_TIMEOUT=7200
export HCCL_OP_EXPANSION_MODE=AIV
export HCCL_WHITELIST_DISABLE=1
export HCCL_EXEC_TIMEOUT=3600

# ---- NPU 显存与运行时 ----
export PYTORCH_NPU_ALLOC_CONF=expandable_segments:True
export TASK_QUEUE_ENABLE=1                   # 图下沉场景改为 0
export OP_PATTERN_CACHE_MODE=enabled
export ASCEND_GLOBAL_LOG_LEVEL=1
export ASCEND_SLOG_PRINT_TO_STDOUT=0
export ASCEND_GLOBAL_EVENT_ENABLE=0

# ---- 线程与 NUMA ----
export OMP_PROC_BIND=false
# export OMP_NUM_THREADS=96                  # 按物理核数设置

# ---- 加载 CANN 工具链 ----
if [ -f "${CANN_PATH}/set_env.sh" ]; then
    source "${CANN_PATH}/set_env.sh"
else
    echo "[npu_env] 警告：未找到 ${CANN_PATH}/set_env.sh" >&2
fi
