#!/usr/bin/env bash
# ==============================================================================
# TrashCanAI on Arch / Omarchy — setup for the 2013 Mac Pro (MacPro6,1)
#
# Arch counterpart to restore-trashcan.sh. Same end state, different mechanics:
#   - pacman instead of apt
#   - NO bootloader or initramfs editing: Omarchy boots via Limine, and the
#     kernel already binds Southern Islands to amdgpu, so the upstream
#     radeon->amdgpu GRUB step is deleted rather than translated.
#   - Vulkan headers come from $HOME when vulkan-headers is not installed,
#     because sudo on this machine wants a password.
#   - Fan floor is globbed under hwmon*/ (the upstream path is stale on
#     current kernels and would fail silently).
#
# Run as your regular sudo-capable user, not root.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LLAMA_REPO_URL="${LLAMA_REPO_URL:-https://github.com/ggml-org/llama.cpp.git}"
PINNED_LLAMA_COMMIT="${PINNED_LLAMA_COMMIT:-}"

MODEL_MODE="prompt"     # prompt | all | core | moe | part2 | skip
PIN_LLAMA=0
ENABLE_SERVER_SERVICE=0
ASSUME_YES=0
FAN_MIN_RPM="${FAN_MIN_RPM:-1500}"

usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Sets up Arch / Omarchy on a 2013 Mac Pro (MacPro6,1) with amdgpu Vulkan,
Ivy Bridge llama.cpp, performance tuning, trash-top, trash-ai, and GGUF models.

Options:
  --all-models              Download all Part 1 GGUF models
  --core-models             Download core daily + vision models
  --moe-models              Download Part 2 MoE models
  --part2-models            Download all Part 2 models
  --skip-models             Skip model downloads
  --fan-rpm <rpm>           Set applesmc fan1_min floor (default: ${FAN_MIN_RPM})
  --pin-llama <commit>      Check out a specific llama.cpp commit
  --enable-server-service   Install systemd unit to start the :8080 router on boot
  -y, --yes                 Non-interactive
  -h, --help                Show this help
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --all-models) MODEL_MODE="all" ;;
        --core-models) MODEL_MODE="core" ;;
        --moe-models) MODEL_MODE="moe" ;;
        --part2-models) MODEL_MODE="part2" ;;
        --skip-models) MODEL_MODE="skip" ;;
        --fan-rpm) shift; FAN_MIN_RPM="${1:?Missing RPM value}" ;;
        --pin-llama) shift; PIN_LLAMA=1; PINNED_LLAMA_COMMIT="$1" ;;
        --enable-server-service) ENABLE_SERVER_SERVICE=1 ;;
        -y|--yes) ASSUME_YES=1 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "[-] Unknown option: $1" >&2; usage; exit 1 ;;
    esac
    shift
done

for f in dashboard.py serve.sh trash-ai trashcan-models.ini download-models.sh; do
    [ -f "${SCRIPT_DIR}/${f}" ] || { echo "[-] Missing repo file: ${f}" >&2; exit 1; }
done
[ "$(id -u)" -eq 0 ] && { echo "[-] Do not run as root." >&2; exit 1; }

# --- hardware probe -----------------------------------------------------------

CPU_MODEL=$(grep -m1 'model name' /proc/cpuinfo | cut -d: -f2 | xargs || echo unknown)
HAS_AVX2=0
grep -q avx2 /proc/cpuinfo && HAS_AVX2=1
echo "[+] CPU: ${CPU_MODEL} (AVX2: $([ $HAS_AVX2 -eq 1 ] && echo yes || echo 'no — Ivy Bridge flags'))"

DRIVER=$(lspci -nnk | grep -A3 'VGA' | awk -F': ' '/Kernel driver in use/{print $2; exit}' || echo unknown)
echo "[+] GPU driver: ${DRIVER}"

# --- packages -----------------------------------------------------------------

install_packages() {
    echo "[+] Installing Arch packages..."
    sudo pacman -S --needed --noconfirm \
        base-devel cmake git pkgconf curl wget openssh htop nvtop radeontop lm_sensors \
        vulkan-tools vulkan-icd-loader vulkan-radeon glslang \
        python python-rich python-psutil
    sudo systemctl enable --now sshd >/dev/null 2>&1 || true
}

# --- Vulkan headers (sudo-less) ------------------------------------------------

ensure_vulkan_headers() {
    if [ -d /usr/include/vulkan ]; then
        echo "[+] System Vulkan headers present."
        return 0
    fi
    echo "[+] vulkan-headers not installed; cloning into \$HOME (sudo needs a password here)."
    if [ ! -d "${HOME}/vulkan-headers/.git" ]; then
        git clone --depth 1 https://github.com/KhronosGroup/Vulkan-Headers.git "${HOME}/vulkan-headers"
    fi
    VULKAN_INCLUDE_DIR="${HOME}/vulkan-headers/include"
    export VULKAN_INCLUDE_DIR
}

# --- performance tuning --------------------------------------------------------

install_performance_service() {
    echo "[+] Installing performance service (governor, DPM high, THP always, fan ${FAN_MIN_RPM} RPM)..."
    sudo tee /usr/local/bin/trashcan-set-perf >/dev/null <<EOF
#!/usr/bin/env bash
for g in /sys/devices/system/cpu/cpu*/cpufreq/scaling_governor; do
    [ -e "\$g" ] && echo performance > "\$g" 2>/dev/null || true
done
for card in /sys/class/drm/card[0-9]; do
    [ "\$(cat "\$card/device/vendor" 2>/dev/null)" = "0x1002" ] && \
    [ -f "\$card/device/power_dpm_force_performance_level" ] && \
    echo high > "\$card/device/power_dpm_force_performance_level" 2>/dev/null || true
done
echo always > /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null || true
echo always > /sys/kernel/mm/transparent_hugepage/defrag 2>/dev/null || true
for f in /sys/devices/platform/applesmc.*/hwmon/hwmon*/fan1_min; do
    [ -f "\$f" ] && echo "${FAN_MIN_RPM}" > "\$f" 2>/dev/null || true
done
EOF
    sudo chmod 755 /usr/local/bin/trashcan-set-perf

    sudo tee /etc/systemd/system/trashcan-performance.service >/dev/null <<'EOF'
[Unit]
Description=TrashCan AI Performance Governor and DPM High Tuning
After=multi-user.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/trashcan-set-perf
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
    sudo systemctl daemon-reload
    # Left disabled by default: on a machine that is also a desktop, system-wide
    # THP/governor pinning is a choice, not a default. Enable with:
    #   sudo systemctl enable --now trashcan-performance.service
}

# --- llama.cpp -----------------------------------------------------------------

build_llama_cpp() {
    local llama_dir="${HOME}/llama.cpp"
    if [ ! -d "${llama_dir}/.git" ]; then
        git clone "${LLAMA_REPO_URL}" "${llama_dir}"
    fi
    if [ "$PIN_LLAMA" -eq 1 ] && [ -n "$PINNED_LLAMA_COMMIT" ]; then
        git -C "$llama_dir" checkout "$PINNED_LLAMA_COMMIT"
    fi

    local cmake_args=(
        -DGGML_VULKAN=ON
        -DCMAKE_BUILD_TYPE=Release
    )
    if [ "$HAS_AVX2" -eq 0 ]; then
        cmake_args+=( -DGGML_AVX=ON -DGGML_AVX2=OFF -DGGML_FMA=OFF -DGGML_F16C=ON )
    fi
    # CMake's variable is Vulkan_INCLUDE_DIR (capital V); VULKAN_INCLUDE_DIR is
    # silently ignored and yields "Could NOT find Vulkan".
    if [ -n "${VULKAN_INCLUDE_DIR:-}" ]; then
        cmake_args+=( "-DVulkan_INCLUDE_DIR=${VULKAN_INCLUDE_DIR}" )
    fi

    cmake -S "$llama_dir" -B "$llama_dir/build" "${cmake_args[@]}"
    cmake --build "$llama_dir/build" -j"$(nproc)"
}

# --- user tools ----------------------------------------------------------------

install_user_tools() {
    install -m 755 "${SCRIPT_DIR}/dashboard.py" "${HOME}/dashboard.py"
    install -m 755 "${SCRIPT_DIR}/trash-ai" "${HOME}/trash-ai"
    install -m 755 "${SCRIPT_DIR}/serve.sh" "${HOME}/serve.sh"
    sed -E "s|^((model|mmproj)[[:space:]]*=[[:space:]]*).*(/models/)|\1${HOME}\3|" \
        "${SCRIPT_DIR}/trashcan-models.ini" > "${HOME}/.trashcan-models.ini"
    mkdir -p "${HOME}/models"
    sudo ln -sf "${HOME}/dashboard.py" /usr/local/bin/trash-top
    sudo ln -sf "${HOME}/trash-ai" /usr/local/bin/trash-ai
}

install_optional_server_service() {
    [ "$ENABLE_SERVER_SERVICE" -ne 1 ] && return 0
    sudo tee /etc/systemd/system/trashcan-llama.service >/dev/null <<EOF
[Unit]
Description=TrashCanAI OpenAI Model Router Server (port 8080)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${USER}
WorkingDirectory=${HOME}
ExecStart=${HOME}/serve.sh ${HOME}/.trashcan-models.ini
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
    sudo systemctl daemon-reload
    sudo systemctl enable trashcan-llama.service
}

download_models() {
    case "$MODEL_MODE" in
        all)   "${SCRIPT_DIR}/download-models.sh" --all ;;
        core)  "${SCRIPT_DIR}/download-models.sh" --core ;;
        moe)   "${SCRIPT_DIR}/download-models.sh" --moe ;;
        part2) "${SCRIPT_DIR}/download-models.sh" --part2 ;;
        skip)  echo "[+] Skipping model downloads." ;;
        prompt)
            if [ "$ASSUME_YES" -eq 1 ]; then
                echo "[+] Non-interactive: skipping model downloads."
            else
                "${SCRIPT_DIR}/download-models.sh"
            fi ;;
    esac
}

main() {
    install_packages
    ensure_vulkan_headers
    install_performance_service
    build_llama_cpp
    install_user_tools
    install_optional_server_service
    download_models
    echo ""
    echo "[+] Done. Start the router with: ~/serve.sh --daemon"
    echo "    Health check:                trash-ai doctor"
}

main "$@"
