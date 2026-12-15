# TrashAI on Omarchy: the 2013 Mac Pro ("Trash Can") as a Local AI Node

Turning an inexpensive 2013 Apple Mac Pro (`MacPro6,1`) into an optimized,
OpenAI-compatible local AI server, monitoring dashboard (`trash-top`), CLI
workflow (`trash-ai`), and IDE coding assistant — on **Arch / Omarchy** rather
than Ubuntu Server.

This branch keeps the upstream Ubuntu path untouched; everything Arch-specific
lives here. See [`docs/omarchy.md`](docs/omarchy.md) for the full delta.

---

## Hardware Architecture

* **System**: Apple Mac Pro Late 2013 (`MacPro6,1`)
* **CPU**: 8-Core / 16-Thread Intel Xeon E5-1680 v2 @ 3.0 GHz (Ivy Bridge-EP, AVX + F16C, **no AVX2/FMA3**)
* **System RAM**: 64 GB Quad-Channel DDR3-1866 ECC (~45–55 GB/s sustained)
* **GPUs**: Dual AMD Pitcairn / Curacao XT (GCN 1.0 / Southern Islands, **2 GB GDDR5 each = 4 GB total VRAM**)
* **Host OS**: Omarchy (Arch), Limine boot, `amdgpu` + Mesa RADV Vulkan 1.3

The reference machine upstream is dual FirePro D500 (3 GB each) with a 12-core
E5-2697 v2. This branch is tuned for the 2 GB / 8-core variant, so preset splits
and thread counts differ.

---

## Why Stock Tools Fail (And How This Setup Fixes It)

1. **No ROCm on GCN 1.0**: ROCm dropped Southern Islands years ago. Mesa's
   open-source **RADV Vulkan** driver provides the compute path instead. On Arch
   this works out of the box — `amdgpu` is already bound and `vulkaninfo` reports
   two `RADV PITCAIRN` devices at Vulkan 1.3, so the upstream `radeon`→`amdgpu`
   GRUB step is **deleted, not translated**.
2. **No `shaderFloat16`, no coopmat**: Southern Islands lacks both, so llama.cpp
   runs fp32 compute and the scalar flash-attention path. It works; it is just
   slower than the D500 numbers imply.
3. **Ivy Bridge `AVX2` trap (`SIGILL`)**: the E5-1680 v2 has `AVX` + `F16C` but
   not `AVX2`/`FMA3`. Prebuilt x86-64-v3 binaries crash with `Illegal
   instruction`. Build with explicit ISA flags.
4. **Vulkan headers may be missing**: `vulkan-headers` is not installed by
   default and sudo may want a password, so the installer clones
   KhronosGroup/Vulkan-Headers into `$HOME`. CMake's variable is
   `Vulkan_INCLUDE_DIR` — the lowercase form is silently ignored.
5. **System performance**: `performance` governor, AMD DPM `high`, Transparent
   Huge Pages `always`, and a `1500 RPM` fan floor keep sustained performance
   deterministic. The fan path is globbed under `hwmon*/` because the upstream
   `applesmc.768/fan1_min` path is stale on current kernels.

---

## Quick Start (Fresh Omarchy / Arch)

```bash
git clone -b omarchy https://github.com/tomsepe/TrashCanAI.git ~/TrashCanAI
cd ~/TrashCanAI
./scripts/restore-omarchy.sh --core-models
```

Run as your regular `sudo`-capable user, not as `root`.

Options: `--all-models`, `--core-models`, `--moe-models`, `--part2-models`,
`--skip-models`, `--fan-rpm <rpm>`, `--pin-llama <commit>`,
`--enable-server-service`, `-y`.

The performance service is installed but **left disabled** — on a machine that is
also a desktop, system-wide THP/governor pinning is a choice. Enable with
`sudo systemctl enable --now trashcan-performance.service`.

Verify with:

```bash
trash-ai doctor
```

---

## Included Tools & Workflows

### 1. Model Router Server ([`scripts/serve.sh`](scripts/serve.sh) & [`scripts/trashcan-models.ini`](scripts/trashcan-models.ini))

Runs `llama-server --models-preset ~/.trashcan-models.active.ini --models-max 1`
on port `8080`, filtering to only the GGUFs you have downloaded.

```bash
~/serve.sh --daemon   # start in background & wait until ready
~/serve.sh --status   # PID & active /v1/models
~/serve.sh --stop     # stop
```

**Presets register at startup only.** Downloading a model afterwards does not
make it available — restart the router.

### 2. Live Telemetry HUD (`trash-top` / [`scripts/dashboard.py`](scripts/dashboard.py))

Cores, RAM, both GPUs, router slot, and live wattage via Intel RAPL and Apple
SMC. Needs a real TTY; `sudo` for the power rails.

```bash
sudo trash-top
sudo trash-top --probe-power
```

### 3. CLI Task Helper (`trash-ai` / [`scripts/trash-ai`](scripts/trash-ai))

```bash
trash-ai config --host <mac-pro-ip>
trash-ai doctor
trash-ai ask "Explain Transparent Huge Pages in 3 bullet points"
trash-ai spellcheck "their are too many cable on teh desk"
trash-ai hashtag --caption "Reviving a 2013 Mac Pro for local AI"
trash-ai code --file src/Main.kt --lines 10-65 "Review this"
trash-ai alt-text --html screenshot.jpg
```

*(If a default preset isn't downloaded, `trash-ai` falls back to the best
available model on your router.)*

### 4. Benchmark ([`scripts/bench.py`](scripts/bench.py))

Warmup plus measured prose and code runs against the router, printing prompt and
generation tok/s:

```bash
~/bench.py trash-fast
```

---

## Measured on this hardware

Qwen2.5-Coder-1.5B q8_0, 96 tokens:

| Config | Prompt | Generation |
| --- | --- | --- |
| Dual, tensor split 1,1 | 132.0 t/s | 31.7 t/s |
| Dual, layer split | 119.9 t/s | 32.9 t/s |
| Single idle card | 99.0 t/s | 36.4 t/s |
| CPU only, -t 16 | 75.4 t/s | 23.8 t/s |

Qwen2.5-3B q4_k_m, dual tensor split: 92.8 pp / 21.2 tg prose, 96.1 pp / 21.0 tg
code.

The upstream README quotes 392.5 pp / 36.6 tg for the 1.5B on dual D500 — about
three times this, explained by 2 GB cards instead of 3 GB, no fp16, no coopmat,
and one card sharing VRAM with the compositor.

---

## Credits & transparency

Upstream project and original design: [devwithzachary/TrashCanAI](https://github.com/devwithzachary/TrashCanAI). The Ubuntu path, the model router, `trash-ai`, `trash-top`, and the benchmark methodology are all his; this branch only adds the Arch/Omarchy install path and retunes the presets.

This fork was developed, written, and tested using **Hermes Agent** with a local **Qwen4-35B-A3B** model running on llama.cpp across **dual Tesla P40** GPUs.

---

## Documentation

* [`docs/omarchy.md`](docs/omarchy.md): the Arch delta, the `Vulkan_INCLUDE_DIR` trap, hardware deltas, operational gotchas, optional open-webui service.
* [`docs/hardware-and-driver-setup.md`](docs/hardware-and-driver-setup.md): upstream Ubuntu driver guide (not applicable here).
* [`docs/model-strategy.md`](docs/model-strategy.md): tier strategy across VRAM and RAM.
* [`docs/benchmarks.md`](docs/benchmarks.md): upstream measurement methodology.
