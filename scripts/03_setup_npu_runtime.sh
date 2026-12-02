#!/bin/bash
# ============================================================
# 03_setup_npu_runtime.sh — NPU 运行时优化
# 用途：显存管理、算子编译缓存、日志降噪、线程绑定、图模式开关
# 权限：普通用户即可
# 用法：bash 03_setup_npu_runtime.sh          # 仅打印
#       bash 03_setup_npu_runtime.sh --apply  # 写入 ~/.bashrc
# ============================================================
set -u

# ============ 可调参数 ============
# 推理场景一般设 1；图下沉（kTransformers 等）需设 0
TASK_QUEUE_ENABLE=1
# OMP 线程数（建议设为物理核数，0 表示自动）
OMP_NUM_THREADS=0
# CANN Toolkit 安装路径
CANN_PATH="/usr/local/Ascend/ascend-toolkit"
# ================================

echo "=============================================="
echo " NPU 运行时优化环境变量"
echo "=============================================="
echo ""

read -r -d '' ENV_BLOCK <<EOF || true
# ===== NPU 运行时优化（由 03_setup_npu_runtime.sh 生成）=====
# --- 显存分配器：减少碎片，降低 OOM ---
export PYTORCH_NPU_ALLOC_CONF=expandable_segments:True
# --- 算子下发队列（图下沉请改为 0）---
export TASK_QUEUE_ENABLE=${TASK_QUEUE_ENABLE}
# --- 算子编译缓存：缩短冷启动 ---
export OP_PATTERN_CACHE_MODE=enabled
# --- 日志降噪：生产环境降低日志级别 ---
export ASCEND_GLOBAL_LOG_LEVEL=1
export ASCEND_SLOG_PRINT_TO_STDOUT=0
export ASCEND_GLOBAL_EVENT_ENABLE=0
# --- 线程与 NUMA ---
export OMP_PROC_BIND=false
EOF

if [ "$OMP_NUM_THREADS" -gt 0 ]; then
    ENV_BLOCK="${ENV_BLOCK}"$'\n'"export OMP_NUM_THREADS=${OMP_NUM_THREADS}"
fi

# 检测 CANN 路径并追加 source
if [ -f "${CANN_PATH}/set_env.sh" ]; then
    ENV_BLOCK="${ENV_BLOCK}"$'\n'"source ${CANN_PATH}/set_env.sh"
else
    echo "⚠ 未找到 ${CANN_PATH}/set_env.sh，请确认 CANN 安装路径。"
fi
ENV_BLOCK="${ENV_BLOCK}"$'\n'"# ===== NPU 运行时优化 END ====="

echo "$ENV_BLOCK"
echo ""

if [ "${1:-}" = "--apply" ]; then
    sed -i '/# ===== NPU 运行时优化（由 03_setup_npu_runtime.sh 生成）=====/,/# ===== NPU 运行时优化 END =====/d' ~/.bashrc 2>/dev/null
    echo "$ENV_BLOCK" >> ~/.bashrc
    echo "✓ 已写入 ~/.bashrc，执行 source ~/.bashrc 生效"
else
    echo "提示：如需持久化，执行 bash 03_setup_npu_runtime.sh --apply 写入 ~/.bashrc"
    echo "提示：图下沉场景请将脚本顶部 TASK_QUEUE_ENABLE 改为 0 后重跑。"
fi
