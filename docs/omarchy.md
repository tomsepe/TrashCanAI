# Omarchy / Arch install

This fork keeps the Ubuntu path intact and adds an Arch counterpart. Use
`scripts/restore-omarchy.sh` instead of `scripts/restore-trashcan.sh` on Omarchy
or any Arch-based system.

## Why not just run the Ubuntu script

`restore-trashcan.sh` is `set -euo pipefail` and touches distro-specific things in
this order:

1. `apt-get install` — fatal on Arch.
2. `/etc/default/grub` + `update-grub` + `update-initramfs` — Omarchy boots via
   Limine; none of these exist.
3. The fan floor writes `/sys/devices/platform/applesmc.768/fan1_min`, which does
   not exist on current kernels (it moved under `hwmon*/`), so the `[ -f ]` guard
   makes it fail silently rather than loudly.

Because the script mutates boot config before it dies, a half-edited boot config is
the realistic failure mode. Read it, don't run it.

## What the Arch path changes

- **No driver step at all.** The upstream guide switches `radeon` → `amdgpu` via
  GRUB/modprobe. On Arch the kernel already binds Southern Islands to `amdgpu`,
  and `vulkaninfo` reports two `RADV PITCAIRN` devices at Vulkan 1.3. That step is
  deleted, not translated.
- **`pacman -S --needed`** instead of apt. Package map: `base-devel`,
  `vulkan-radeon`, `vulkan-tools`, `vulkan-icd-loader`, `glslang` (ships `glslc`
  and `glslangValidator`), `lm_sensors`, `python-rich`, `python-psutil`.
- **Vulkan headers without sudo.** `vulkan-headers` is often absent and sudo may
  want a password, so the script clones KhronosGroup/Vulkan-Headers into `$HOME`
  and passes `-DVulkan_INCLUDE_DIR=$HOME/vulkan-headers/include`.
- **Fan floor globbed** under `/sys/devices/platform/applesmc.*/hwmon/hwmon*/fan1_min`.
- **Performance service left disabled.** On a machine that is also a desktop,
  system-wide THP/governor pinning is a choice. Enable with
  `sudo systemctl enable --now trashcan-performance.service`. Note
  `power-profiles-daemon` will fight direct `scaling_governor` writes.

## The `Vulkan_INCLUDE_DIR` trap

CMake's FindVulkan cache variable is `Vulkan_INCLUDE_DIR`, capital V. Passing
`-DVULKAN_INCLUDE_DIR=...` is silently ignored and you get:

```
Could NOT find Vulkan (missing: Vulkan_INCLUDE_DIR)
```

even when the headers exist. This is worth fixing upstream in
`ggml/src/ggml-vulkan/CMakeLists.txt`.

## Hardware deltas from the reference machine

| | Reference (D500) | Omarchy target |
| --- | --- | --- |
| GPU | 2x FirePro D500, 3 GiB | 2x Pitcairn, 2 GiB |
| CPU | E5-2697 v2, 12c | E5-1680 v2, 8c |
| Vulkan features | — | no `shaderFloat16`, no coopmat, subgroup fixed at 64 |

So `trashcan-models.ini` ships at 8 threads, and the 7B preset uses a 16-layer
GPU split with a CPU tail instead of "100% in VRAM".

## Operational gotchas

- **Presets register at startup only.** `serve.sh` filters `~/.trashcan-models.ini`
  to models that exist when it launches. Adding a GGUF needs
  `~/serve.sh --stop && ~/serve.sh --daemon`.
- **Missing model files are skipped silently.** `trash-ai doctor` is the way to
  see what is actually live.
- **`-ngl 0` can SIGFPE** intermittently on this build; it matters because the MoE
  presets are pure CPU. Re-run before trusting a crash.
- **Interactive `llama-cli` hides backend logs.** Use a non-interactive run or
  `llama-server` to see device detection.

## Chat front end (optional)

open-webui as a systemd **user** service, no sudo:

```bash
uv venv --python 3.12 ~/.openwebui
uv pip install --python ~/.openwebui/bin/python open-webui
mkdir -p ~/.config/systemd/user
cat > ~/.config/systemd/user/open-webui.service <<'EOF'
[Unit]
Description=Open WebUI
After=network.target

[Service]
Environment=DATA_DIR=%h/.openwebui-data
ExecStart=%h/.openwebui/bin/open-webui serve --port 8081
Restart=on-failure

[Install]
WantedBy=default.target
EOF
systemctl --user daemon-reload
systemctl --user enable --now open-webui
```

Point it at `http://127.0.0.1:8080/v1` with a blank API key. System python is 3.14
and open-webui wants 3.11/3.12, hence the pinned venv.
