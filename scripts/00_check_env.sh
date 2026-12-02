#!/bin/bash
# ============================================================
# 00_check_env.sh — 昇腾 AI 环境一键体检脚本
# 用途：检测硬件、驱动、固件、CANN、内存、NUMA、网络，生成体检报告
# 权限：普通用户即可（部分信息需 sudo，缺失时自动跳过）
# ============================================================
set -u

REPORT="ascend_env_report_$(date +%Y%m%d_%H%M%S).txt"
exec > >(tee "$REPORT") 2>&1

echo "=============================================="
echo " 昇腾 AI 环境体检报告"
echo " 生成时间: $(date '+%Y-%m-%d %H:%M:%S')"
echo "=============================================="
echo ""

# ---------- 1. 操作系统 ----------
echo "【1. 操作系统】"
echo "  发行版: $(cat /etc/os-release 2>/dev/null | grep -E '^(NAME|VERSION)=' | tr '\n' ' ')"
echo "  内核:   $(uname -r)"
echo "  架构:   $(uname -m)"
echo "  主机名: $(hostname)"
echo ""

# ---------- 2. CPU 与 NUMA ----------
echo "【2. CPU 与 NUMA 拓扑】"
echo "  CPU 型号: $(lscpu 2>/dev/null | grep 'Model name' | sed 's/.*: *//')"
echo "  CPU 核心: $(nproc) 核"
echo "  NUMA 节点数: $(numactl --hardware 2>/dev/null | grep 'available:' | awk '{print $2}')"
echo "  当前调频策略: $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || echo '未知(无权限或无cpufreq)')"
numactl --hardware 2>/dev/null | head -n 15 || echo "  (numactl 未安装，跳过 NUMA 详情)"
echo ""

# ---------- 3. 内存 ----------
echo "【3. 内存】"
free -h 2>/dev/null | head -n 3
echo "  Swap 使用: $(free -m 2>/dev/null | awk '/Swap/{print $3"/"$2" MB"}')"
echo "  swappiness: $(cat /proc/sys/vm/swappiness 2>/dev/null)"
echo "  透明大页: $(cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null)"
echo "  大页内存:"
grep -i huge /proc/meminfo 2>/dev/null | sed 's/^/    /'
echo ""

# ---------- 4. NPU 设备 ----------
echo "【4. NPU 设备】"
if command -v npu-smi >/dev/null 2>&1; then
    npu-smi info 2>/dev/null || echo "  (npu-smi 执行失败，可能驱动未正确加载)"
else
    echo "  ⚠ npu-smi 未找到，检查驱动是否安装"
fi
echo "  /dev/davinci 设备: $(ls /dev/davinci* 2>/dev/null | tr '\n' ' ')"
echo "  /dev/davinci_manager: $(ls -l /dev/davinci_manager 2>/dev/null || echo '缺失')"
echo ""

# ---------- 5. 驱动与固件 ----------
echo "【5. 驱动与固件版本】"
if [ -f /usr/local/Ascend/driver/version.info ]; then
    cat /usr/local/Ascend/driver/version.info | sed 's/^/    /'
else
    echo "  未找到 /usr/local/Ascend/driver/version.info"
fi
echo ""

# ---------- 6. CANN ----------
echo "【6. CANN Toolkit】"
CANN_DIR=$(ls -d /usr/local/Ascend/ascend-toolkit 2>/dev/null || echo "")
if [ -n "$CANN_DIR" ]; then
    echo "  安装路径: $CANN_DIR"
    cat "$CANN_DIR"/version.cfg 2>/dev/null | sed 's/^/    /' || echo "  (无 version.cfg)"
else
    echo "  ⚠ 未找到 CANN Toolkit（/usr/local/Ascend/ascend-toolkit）"
fi
echo ""

# ---------- 7. 运行时库 ----------
echo "【7. 关键运行库】"
for lib in libascend_hal.so libhccl.so libge_runner.so libacl.so; do
    found=$(find /usr/local/Ascend -name "$lib" 2>/dev/null | head -n 1)
    [ -n "$found" ] && echo "  ✓ $lib -> $found" || echo "  ✗ $lib 未找到"
done
echo ""

# ---------- 8. Python 环境 ----------
echo "【8. Python 环境】"
if command -v python3 >/dev/null 2>&1; then
    echo "  Python: $(python3 --version 2>&1)"
else
    echo "  ⚠ python3 未安装"
fi
pip3 list 2>/dev/null | grep -iE 'torch|torch-npu|transformers|vllm|mindspore' | sed 's/^/    /' || echo "  (未检测到 torch/torch_npu/vllm/mindspore)"
echo ""

# ---------- 9. 网络与网卡 ----------
echo "【9. 网络与网卡】"
echo "  网卡列表:"
ip -o link show 2>/dev/null | awk -F': ' '{print "    "$2}' || echo "  (ip 命令不可用)"
echo "  IP 地址:"
ip -4 -o addr show 2>/dev/null | awk '{print "    "$2": "$4}' || echo "  (无 IPv4 信息)"
echo "  RoCE/RDMA 设备:"
ls /sys/class/infiniband 2>/dev/null | sed 's/^/    /' || echo "    (无 InfiniBand 设备，RoCE 网卡请用 ibdev2netdev 确认)"
echo ""

# ---------- 10. Docker ----------
echo "【10. Docker】"
if command -v docker >/dev/null 2>&1; then
    echo "  Docker: $(docker --version 2>/dev/null)"
    echo "  daemon 配置:"
    cat /etc/docker/daemon.json 2>/dev/null | sed 's/^/    /' || echo "    (无 daemon.json)"
else
    echo "  Docker 未安装（如不用容器化部署可忽略）"
fi
echo ""

# ---------- 11. 已加载的昇腾环境变量 ----------
echo "【11. 当前昇腾相关环境变量】"
env | grep -iE 'ASCEND|HCCL|NPU|TASK_QUEUE|GLOO|OMP' | sed 's/^/    /' || echo "  (无)"
echo ""

# ---------- 汇总建议 ----------
echo "=============================================="
echo " 体检完成，报告已保存: $REPORT"
echo " 请根据上方 ⚠ / ✗ 标记项逐一核对后再进行优化"
echo "=============================================="
