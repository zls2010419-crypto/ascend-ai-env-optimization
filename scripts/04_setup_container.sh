#!/bin/bash
# ============================================================
# 04_setup_container.sh — 容器化部署优化
# 用途：配置 Docker daemon（shm/ulimit）、生成 NPU 容器启动模板
# 权限：配置 daemon 需要 root
# ============================================================
set -u

echo "=============================================="
echo " 昇腾 NPU 容器化部署优化"
echo "=============================================="
echo ""

# ---------- 1. Docker daemon 优化 ----------
echo "【1. Docker daemon 配置（默认 shm 与 ulimit）】"
DAEMON_CONF=/etc/docker/daemon.json
if [ "$(id -u)" -eq 0 ]; then
    if [ -f "$DAEMON_CONF" ]; then
        cp -n "$DAEMON_CONF" "${DAEMON_CONF}.bak_$(date +%Y%m%d_%H%M%S)" && echo "    已备份原 daemon.json"
    fi
    # 用 python 合并避免破坏已有配置
    if command -v python3 >/dev/null 2>&1; then
        python3 - "$DAEMON_CONF" <<'PYEOF'
import json, sys, os
path = sys.argv[1]
cfg = {}
if os.path.exists(path):
    with open(path) as f:
        try:
            cfg = json.load(f)
        except Exception:
            cfg = {}
cfg.setdefault("default-ulimits", {})
cfg["default-ulimits"]["nofile"] = {"Name": "nofile", "Soft": 65535, "Hard": 65535}
cfg.setdefault("default-shm-size", "16g")
with open(path, "w") as f:
    json.dump(cfg, f, indent=4, ensure_ascii=False)
print("    ✓ 已写入 default-shm-size=16g 与 nofile=65535")
PYEOF
    else
        echo "    ⚠ 未找到 python3，请手动参考 configs/daemon.json 配置"
    fi
    echo "    重启 Docker 生效：systemctl restart docker"
else
    echo "    ⚠ 非 root，跳过 daemon 配置。请手动参考 configs/daemon.json"
fi
echo ""

# ---------- 2. NPU 设备清单 ----------
echo "【2. NPU 设备映射清单（容器启动必须）】"
NPU_DEVS=$(ls /dev/davinci* 2>/dev/null)
echo "$NPU_DEVS" | sed 's/^/    --device /'
for d in davinci_manager devmm_svm hisi_hdc; do
    echo "    --device /dev/$d"
done
echo ""

# ---------- 3. 生成容器启动模板 ----------
echo "【3. 生成容器启动模板】"
TEMPLATE="docker_run_ascend_$(date +%Y%m%d_%H%M%S).sh"

# 动态拼接 --device 参数
DEV_ARGS=""
for d in $NPU_DEVS; do
    DEV_ARGS="${DEV_ARGS} --device $d"
done
for d in davinci_manager devmm_svm hisi_hdc; do
    DEV_ARGS="${DEV_ARGS} --device /dev/$d"
done

cat > "$TEMPLATE" <<EOF
#!/bin/bash
# 昇腾 NPU 容器启动模板（由 04_setup_container.sh 生成）
# 请替换 <镜像名> 与 <模型/数据路径>
docker run -d \\
  --name ascend-ai \\
  --net=host \\
  --shm-size=16g \\
  --ulimit nofile=65535:65535 \\
  --privileged \\
  --ipc=host \\
${DEV_ARGS} \\
  -v /usr/local/dcmi:/usr/local/dcmi \\
  -v /usr/local/bin/npu-smi:/usr/local/bin/npu-smi \\
  -v /usr/local/Ascend/driver/lib64/:/usr/local/Ascend/driver/lib64/ \\
  -v /usr/local/Ascend/driver/version.info:/usr/local/Ascend/driver/version.info \\
  -v /etc/ascend_install.info:/etc/ascend_install.info \\
  -v <你的模型路径>:/models \\
  <镜像名>
EOF

chmod +x "$TEMPLATE"
echo "    ✓ 已生成模板: $TEMPLATE"
echo "    使用前请替换 <镜像名> 和 <你的模型路径>"
echo ""

echo "=============================================="
echo " 容器化优化完成"
echo "=============================================="
