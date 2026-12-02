#!/bin/bash
# ============================================================
# 02_optimize_hccl.sh — HCCL 集合通信优化
# 用途：生成并输出 HCCL 优化环境变量，可选写入 ~/.bashrc
# 权限：普通用户即可
# 用法：bash 02_optimize_hccl.sh          # 仅打印
#       bash 02_optimize_hccl.sh --apply  # 写入 ~/.bashrc
# ============================================================
set -u

# ============ 请按实际环境修改以下三项 ============
# RoCE 通信网卡名（用 ip a 或 ibdev2netdev 查看）
IFNAME="enp61s0f0"
# 本机通信 IP（该网卡上的 IP）
HCCL_IF_IP=""
# 是否多机部署（1=多机，0=单机多卡）
MULTI_NODE=1
# ==================================================

# 未显式设置 IP 时自动探测
if [ -z "$HCCL_IF_IP" ]; then
    HCCL_IF_IP=$(ip -4 addr show "$IFNAME" 2>/dev/null | grep -oP '(?<=inet\s)\d+(\.\d+){3}' | head -n 1)
fi

echo "=============================================="
echo " HCCL 集合通信优化环境变量"
echo " 网卡: ${IFNAME}   IP: ${HCCL_IF_IP:-未探测到}"
echo "=============================================="
echo ""

if [ -z "$HCCL_IF_IP" ]; then
    echo "⚠ 未探测到 IP，请先修改脚本顶部的 IFNAME 为真实 RoCE 网卡名。"
    echo "  查看网卡：ip a"
    exit 1
fi

# 生成环境变量
read -r -d '' ENV_BLOCK <<EOF || true
# ===== HCCL 通信优化（由 02_optimize_hccl.sh 生成）=====
export HCCL_SOCKET_IFNAME=${IFNAME}
export HCCL_IF_IP=${HCCL_IF_IP}
export TP_SOCKET_IFNAME=${IFNAME}
export GLOO_SOCKET_IFNAME=${IFNAME}
export HCCL_BUFFSIZE=1024
export HCCL_CONNECT_TIMEOUT=7200
export HCCL_OP_EXPANSION_MODE=AIV
export HCCL_WHITELIST_DISABLE=1
export HCCL_EXEC_TIMEOUT=3600
export PYTORCH_NPU_ALLOC_CONF=expandable_segments:True
EOF

if [ "$MULTI_NODE" = "1" ]; then
    read -r -d '' ENV_BLOCK_MULTI <<EOF || true

# 多机部署额外参数（跨机走 RoCE）
export HCCL_ALGO=HCCL_ALGO_LEVEL0
export HCCL_BUFFSIZE=2048
EOF
    ENV_BLOCK="${ENV_BLOCK}${ENV_BLOCK_MULTI}"
fi

echo "$ENV_BLOCK"
echo ""

if [ "${1:-}" = "--apply" ]; then
    # 先清除旧的同段配置
    sed -i '/# ===== HCCL 通信优化（由 02_optimize_hccl.sh 生成）=====/,/# ===== HCCL 通信优化 END =====/d' ~/.bashrc 2>/dev/null
    {
        echo "$ENV_BLOCK"
        echo "# ===== HCCL 通信优化 END ====="
    } >> ~/.bashrc
    echo "✓ 已写入 ~/.bashrc，执行 source ~/.bashrc 生效"
else
    echo "提示：如需持久化，执行 bash 02_optimize_hccl.sh --apply 写入 ~/.bashrc"
    echo "或直接 source 本脚本输出的变量。"
fi
