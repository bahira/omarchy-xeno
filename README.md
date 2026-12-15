# omarchy-xeno

[![CI](https://github.com/bahira/omarchy-xeno/actions/workflows/ci.yml/badge.svg)](https://github.com/bahira/omarchy-xeno/actions/workflows/ci.yml)
[![Omarchy Plugin](https://img.shields.io/badge/Omarchy-Plugin%20v1-22d3ee?style=flat-square)](https://plugins.omarchy.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-3fb950?style=flat-square)](LICENSE)
[![Arch PKGBUILD](https://img.shields.io/badge/Arch-x86__64%20%7C%20aarch64-58a6ff?style=flat-square)](arch/PKGBUILD)

Native [Omarchy](https://omarchy.org) Quickshell plugin (`dev.bahira.xeno`) and Arch Linux `PKGBUILD` for [XENO](https://github.com/bahira/xeno) — lossless BF16 weight compression, exact 0-miss XPv4 vector retrieval (`xeno-xpv4-mcp`), XENO-OS transparent VFS (`libxenofs.so` / `xenofs`), and live local LLM endpoint telemetry.

![omarchy-xeno telemetry dashboard](docs/dashboard.svg)

## Features

- **Bar Pill (`BarWidget.qml`)**: Compact status pill (`XENO · XPv4 · N`) sized with `Style.bar` and `qs.Commons` theme tokens. Left-click toggles the panel, right-click refreshes telemetry, middle-click probes `xeno-xpv4-mcp`.
- **Detail Panel (`Panel.qml`)**: Keyboard-navigable `KeyboardPanel` (`Esc` to close, `r` to refresh, `t` to test MCP health, `c` to copy MCP config) displaying:
  - **Local Endpoints**: Watches `~/.config/omarchy/agents/local.json` and `~/.local/state/omarchy/agent-local/status.json`, and probes local OpenAI / `llama.cpp` / Ollama / XENO endpoints.
  - **XENO-OS & Codec Telemetry**: Live `xeno-xpv4-mcp --health` SIMD capabilities (`AVX2`, `BMI2`, `FMA`, `OMP`), XPv4 4 KiB super-page geometry, `xenocodec`, and `libxenofs.so` / `xenofs-pack` / `libxeno_uffd.so` availability.
  - **Quick Actions**: Test MCP JSON-RPC `initialize` + `tools/list` health, inspect `.xpv4` (`XPV4MMAP`) index headers on disk, or copy the `mcpServers` JSON snippet to clipboard (`wl-copy`).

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

## Arch Linux / AUR Package (`xeno-xpv4-mcp` + `xenofs`)

Build and install `xeno-xpv4-mcp`, `xenofs`, `xenofs-pack`, `libxenofs.so`, `libxeno_uffd.so`, and `xeno` from [`arch/PKGBUILD`](arch/PKGBUILD):

```bash
cd arch
makepkg -si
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
