#!/bin/bash
# ============================================================
# 01_optimize_system.sh — 昇腾 AI 系统层优化
# 用途：CPU 调频、NUMA 提示、大页内存、sysctl 网络/内存参数、文件描述符
# 权限：需要 root（部分操作需要）
# 说明：所有修改前自动备份原文件，备份到同目录 .bak_时间戳
# ============================================================
set -u

BACKUP_TS=$(date +%Y%m%d_%H%M%S)
LOG="optimize_system_${BACKUP_TS}.log"
exec > >(tee "$LOG") 2>&1

echo "=============================================="
echo " 昇腾 AI 系统层优化开始"
echo " 时间: $(date '+%Y-%m-%d %H:%M:%S')"
echo "=============================================="
echo ""

# 检查 root
if [ "$(id -u)" -ne 0 ]; then
    echo "⚠ 警告：当前非 root，部分操作将失败。建议用 sudo 执行本脚本。"
    echo ""
fi

# ---------- 1. CPU 调频策略 ----------
echo "【1. CPU 调频策略 -> performance】"
if command -v cpupower >/dev/null 2>&1; then
    cpupower frequency-set -g performance 2>&1 | sed 's/^/    /' || echo "    ✗ 设置失败"
else
    echo "    ⚠ 未安装 cpupower。安装：apt install linux-tools-common linux-tools-\$(uname -r) 或 yum install kernel-tools"
fi
echo ""

# ---------- 2. 透明大页 ----------
echo "【2. 透明大页 -> madvise】"
if [ -w /sys/kernel/mm/transparent_hugepage/enabled ]; then
    echo madvise > /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null && echo "    ✓ enabled=madvise" || echo "    ✗ 设置失败"
    echo madvise > /sys/kernel/mm/transparent_hugepage/defrag 2>/dev/null && echo "    ✓ defrag=madvise" || echo "    ✗ defrag 设置失败"
else
    echo "    ⚠ 无权限修改 THP（可加 echo ... > /etc/rc.local 实现开机生效）"
fi
echo ""

# ---------- 3. sysctl 内存与网络参数 ----------
echo "【3. sysctl 参数优化】"
SYSCTL_CONF=/etc/sysctl.conf
SYSCTL_BAK="${SYSCTL_CONF}.bak_${BACKUP_TS}"

# 备份
cp -n "$SYSCTL_CONF" "$SYSCTL_BAK" 2>/dev/null && echo "    已备份: $SYSCTL_BAK"

# 追加参数（幂等：已存在则跳过）
apply_sysctl() {
    local key="$1" val="$2"
    if grep -qE "^\s*${key}\s*=" "$SYSCTL_CONF" 2>/dev/null; then
        sed -i "s|^\s*${key}\s*=.*|${key} = ${val}|" "$SYSCTL_CONF"
        echo "    更新 ${key} = ${val}"
    else
        echo "${key} = ${val}" >> "$SYSCTL_CONF"
        echo "    新增 ${key} = ${val}"
    fi
}

# 内存
apply_sysctl "vm.swappiness" "0"
apply_sysctl "vm.overcommit_memory" "1"
apply_sysctl "vm.max_map_count" "1048576"
# 网络（RoCE/RDMA 多机场景）
apply_sysctl "net.core.rmem_max" "268435456"
apply_sysctl "net.core.wmem_max" "268435456"
apply_sysctl "net.core.rmem_default" "67108864"
apply_sysctl "net.core.wmem_default" "67108864"
apply_sysctl "net.ipv4.tcp_rmem" "4096 87380 268435456"
apply_sysctl "net.ipv4.tcp_wmem" "4096 65536 268435456"
apply_sysctl "net.ipv4.tcp_mtu_probing" "1"
apply_sysctl "net.core.netdev_max_backlog" "10000"
apply_sysctl "net.core.somaxconn" "65535"
# 文件描述符相关
apply_sysctl "fs.file-max" "2097152"
apply_sysctl "fs.nr_open" "2097152"

# 生效
sysctl -p >/dev/null 2>&1 && echo "    ✓ sysctl 已生效" || echo "    ⚠ sysctl -p 执行有告警，请检查"
echo ""

# ---------- 4. 大页内存（可选） ----------
echo "【4. 大页内存配置（可选）】"
# 默认给 8GB 大页（2048 * 2MB），可按需修改
HUGEPAGES_NR=2048
if [ -w /proc/sys/vm/nr_hugepages ]; then
    echo "$HUGEPAGES_NR" > /proc/sys/vm/nr_hugepages 2>/dev/null && echo "    ✓ 已设置 ${HUGEPAGES_NR} 个 2MB 大页（约 $((HUGEPAGES_NR * 2 / 1024))GB）" || echo "    ✗ 设置失败"
else
    echo "    ⚠ 无权限，可手动：echo $HUGEPAGES_NR > /proc/sys/vm/nr_hugepages"
fi
echo ""

# ---------- 5. 文件描述符 limits ----------
echo "【5. limits.conf 文件描述符】"
LIMITS_CONF=/etc/security/limits.conf
LIMITS_BAK="${LIMITS_CONF}.bak_${BACKUP_TS}"
cp -n "$LIMITS_CONF" "$LIMITS_BAK" 2>/dev/null && echo "    已备份: $LIMITS_BAK"

for line in "* soft nofile 1048576" "* hard nofile 1048576" "* soft memlock unlimited" "* hard memlock unlimited"; do
    key=$(echo "$line" | awk '{print $1" "$2" "$3}')
    if grep -qE "^\s*${key}\s" "$LIMITS_CONF" 2>/dev/null; then
        echo "    已存在: $line"
    else
        echo "$line" >> "$LIMITS_CONF"
        echo "    新增: $line"
    fi
done
echo ""

# ---------- 6. irqbalance（可选提示） ----------
echo "【6. irqbalance 提示】"
if command -v systemctl >/dev/null 2>&1; then
    if systemctl is-active --quiet irqbalance 2>/dev/null; then
        echo "    ⚠ irqbalance 正在运行。多卡推理建议关闭并手动绑定网卡中断："
        echo "      systemctl stop irqbalance && systemctl disable irqbalance"
    else
        echo "    ✓ irqbalance 未运行"
    fi
fi
echo ""

echo "=============================================="
echo " 系统层优化完成，日志: $LOG"
echo " 建议重启或重新登录使 limits 生效；"
echo " 大页/THP 如需开机生效请写入 /etc/rc.local"
echo "=============================================="
