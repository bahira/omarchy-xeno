# omarchy-xeno

[![CI](https://github.com/bahira/omarchy-xeno/actions/workflows/ci.yml/badge.svg)](https://github.com/bahira/omarchy-xeno/actions/workflows/ci.yml)
[![Shift-Left](https://github.com/bahira/omarchy-xeno/actions/workflows/shift-left.yml/badge.svg)](https://github.com/bahira/omarchy-xeno/actions/workflows/shift-left.yml)
[![Omarchy Plugin](https://img.shields.io/badge/Omarchy-Plugin%20v1-22d3ee?style=flat-square)](https://plugins.omarchy.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-3fb950?style=flat-square)](LICENSE)
[![Arch PKGBUILD](https://img.shields.io/badge/Arch-x86__64%20%7C%20aarch64-58a6ff?style=flat-square)](arch/PKGBUILD)

Native [Omarchy](https://omarchy.org) Quickshell plugin (`dev.bahira.xeno` **v0.2.0**) and Arch Linux `PKGBUILD` (`pkgver 1.0.1`) for the [XENO](https://github.com/bahira/xeno) ecosystem — lossless BF16/FP8 codecs, exact 0-miss XPv4 vector retrieval (`xeno-xpv4-mcp`), [XENO-OS](https://github.com/bahira/xeno-osfs) transparent VFS (`XNT1` `.safetensors.xnt` + `XENO-LAZARUS` CRC32C), `XVM v4/v5`, [XL (`xeno-lang`)](https://github.com/bahira/xeno-lang), [`xeno-audit-cli`](https://github.com/bahira/xeno-audit-cli), and live local LLM endpoint telemetry.

![omarchy-xeno telemetry dashboard](docs/dashboard.svg)

## Features (`v0.2.0`)

- **Bar Pill (`BarWidget.qml`)**: Compact status pill (`XENO · XPv4 · N`, `XENO · NEON`, `XENO · XVM`, `XENO · XL`) sized with `Style.bar` and `qs.Commons` theme tokens. Left-click toggles the panel, right-click refreshes telemetry, middle-click probes `xeno-xpv4-mcp`.
- **Detail Panel (`Panel.qml`)**: Keyboard-navigable `KeyboardPanel` (`Esc` close, `r` refresh, `t` test MCP health, `i` inspect container, `c` copy MCP config, `v` copy XENO-OS command) displaying:
  - **Local Endpoints**: Watches `~/.config/omarchy/agents/local.json` and `~/.local/state/omarchy/agent-local/status.json`, passing endpoints safely as JSON arguments (no heredoc delimiter fragility) with queued refresh (`probePending`) so reloads are never dropped.
  - **XENO-OS & Ecosystem Telemetry**:
    - `xeno-xpv4-mcp --health` with `AVX512`, `AVX2`, `BMI2`, `FMA`, `NEON`, and `OMP` SIMD reporting + XPv4 4 KiB super-page geometry.
    - `Codec / Runtime`: `xeno` CLI, `xeno_py` (zero-PyTorch `SimpleLoop` / `LoopKV` / `DS41-Fast` / `XNF8`), and `xenocodec`.
    - `XENO-OS / XVM`: `libxenofs.so` (with live `XNT1` capability detection), `xenofs-pack`, `xvm-cli` (`XVM v4`), and `libxeno_uffd.so`.
    - `XL & Ecosystem`: `xlc` (`xl-lang`, Persistent Mode v2.0 `XVM v5`), `xeno-audit` (`xeno-audit-cli`), `spur_math` (`SpearVM`), and `xeno-browser`.
  - **Quick Actions**:
    - **Test MCP Health (`t`)**: Line-tagged `HEALTH=` / `RPC=` probe dynamically enumerating all 4 tools (`xpv4_build_mmap`, `xpv4_search_mmap`, `xpv4_plato_search_mmap`, `xeno_compress_check`).
    - **Inspect Container (`i`)**: Read-only header inspector for `.xpv4` (`XPV4MMAP` + FNV-1a-64 `header_crc` verification + `INT8` flag), `.plato` (`PLTO`), `.xeno` (`XNF2`, `XN2G`, `XNFS`, `XN27` + compression ratio), `.safetensors.xnt` (`XNT1`), `XNF8` (`DSV41EN1`), `.xpte` (`XPTE`), and `.xv`/`.xsv1` (`XV01` / `XVL1`).
    - **Copy MCP Config (`c`)** & **Copy XENO-OS Cmd (`v`)**: Verified clipboard copy (`wl-copy` with `xclip`/`xsel` fallback and exit-code status reporting). Configurable via widget settings `xenofsLazyWindowMb` and `xenofsLazarusHeal`.

## Install Plugin in Omarchy

```bash
omarchy plugin add https://github.com/bahira/omarchy-xeno --enable
```

Optional placement into a specific bar section:

```bash
omarchy plugin add https://github.com/bahira/omarchy-xeno --section right --yes
```

Summon the panel via IPC:

```bash
omarchy-shell shell summon dev.bahira.xeno '{}'
```

## Arch Linux / AUR Package (`xeno-xpv4-mcp` `1.0.1` + `xenofs` + `xvm-cli`)

Builds pinned commits of `bahira/xeno` (`435705a`) and `bahira/xeno-osfs` (`ce44942`) from [`arch/PKGBUILD`](arch/PKGBUILD):

- **`x86_64` (AVX2/BMI2/FMA)** & **`aarch64` (portable NEON)**: `xeno-xpv4-mcp`, `libxenofs.so` (`XNT1` + `fileno()` + `XENO-LAZARUS`), `xenofs-pack`, `xvm-cli`, and `xenofs`.
- **`x86_64` only**: `xeno` CLI (`unified4k_selfspec.c` uses `<immintrin.h>`) and `libxeno_uffd.so`.

```bash
cd arch
makepkg -si
```

The `xenofs` wrapper accepts optional leading runtime flags:

```bash
xenofs --lazy 64 --hotset 2 --lazarus sha256sum model.bf16
xenofs python3 infer.py
```

Verify installation:

```bash
xeno-xpv4-mcp --health
```

## MCP & Local Endpoint Setup

Add `xeno-xpv4-mcp` to your MCP client configuration (or click **Copy MCP Config** inside the panel):

```json
{
  "mcpServers": {
    "xeno-xpv4": {
      "command": "xeno-xpv4-mcp",
      "args": ["--mcp"]
    }
  }
}
```

Register local endpoints in `~/.config/omarchy/agents/local.json`:

```json
{
  "providers": ["llama-cpp", "xeno"],
  "endpoints": [
    { "name": "llama.cpp", "url": "http://127.0.0.1:8080" },
    { "name": "XENO-HTTP", "url": "http://127.0.0.1:8000" }
  ]
}
```

## Local Validation

Validate `manifest.json`, entry points, and symlink safety using the local mirror of `omarchy plugin validate`:

```bash
./scripts/validate_plugin.sh .
```

Enable the local Shift-Left v2.0 pre-commit hook:

```bash
git config core.hooksPath .githooks
```

## Honest Limits

- `xeno` CLI and `libxeno_uffd.so` are built on `x86_64` only in `arch/PKGBUILD` (`unified4k_selfspec.c` currently includes `<immintrin.h>` directly); `aarch64` builds `xeno-xpv4-mcp`, `libxenofs.so`, `xenofs-pack`, `xvm-cli`, and `xenofs` with native NEON.
- CI (`smoke-build-binaries`) verifies compilation and runtime smoke checks on `ubuntu-latest` (`x86_64`); `aarch64` cross-build and live `qmllint` resolution against Omarchy's private `qs.Commons`/`qs.Ui` modules are not executed on `ubuntu-latest`.
- `Inspect Container` validates the 96-byte `XPV4MMAP` FNV-1a-64 header checksum on `.xpv4` files; for other formats (`XNF2`, `XN2G`, `XNFS`, `XN27`, `XNT1`, `DSV41EN1`, `XPTE`, `PLTO`, `XV01`, `XVL1`) it reads header metadata only and does not verify full payload checksums.
- Clipboard actions require `wl-clipboard`, `xclip`, or `xsel` on `PATH`; otherwise the panel reports a non-zero exit error.
