import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Detail popup panel for local XENO BF16, XPv4 MCP, XENO-OS VFS (XNT1/Lazarus),
// XVM v4/v5, XL, xeno_py, xeno-audit, and local OpenAI / llama.cpp endpoints
// configured in ~/.config/omarchy/agents/local.json.
Panel {
  id: root
  moduleName: "dev.bahira.xeno"
  ipcTarget: "dev.bahira.xeno"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  property var shell: null
  readonly property var barIdentity: hostWidget || root

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string configHome: Quickshell.env("XDG_CONFIG_HOME") || (home + "/.config")
  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (home + "/.local/state")
  readonly property string localJsonPath: configHome + "/omarchy/agents/local.json"
  readonly property string agentLocalStatusPath: stateHome + "/omarchy/agent-local/status.json"

  readonly property color contentForeground: bar ? bar.foreground : Commons.Color.foreground
  readonly property color dimForeground: Qt.darker(contentForeground, 1.5)
  readonly property color accentColor: Commons.Color.accent
  readonly property color urgentColor: bar ? bar.urgent : Commons.Color.urgent
  readonly property color warningColor: Commons.Color.warning
  readonly property string contentFontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property int refreshIntervalSec: Math.max(5, Number(setting("refreshIntervalSec", 15)))
  readonly property string configuredXpv4Path: String(setting("xpv4IndexPath", "") || "")
  readonly property int xenofsLazyWindowMb: Math.max(1, Number(setting("xenofsLazyWindowMb", 64)))
  readonly property bool xenofsLazarusHeal: setting("xenofsLazarusHeal", true) === true

  // Parsed local.json & agent-local/status.json state
  property var localConfigProviders: []
  property var localConfigEndpoints: []
  property var omarchyLocalModel: null
  property bool localJsonPresent: false

  // Live probe state from probeProcess
  property bool probeRunning: false
  property bool probePending: false
  property string lastProbeAt: ""
  property bool mcpAvailable: false
  property string mcpVersion: ""
  property string mcpSimdLabel: "not installed"
  property bool mcpAvx2: false
  property bool mcpAvx512: false
  property bool mcpBmi2: false
  property bool mcpFma: false
  property bool mcpNeon: false
  property bool mcpOpenMp: false
  property int mcpSuperpageVecs: 0
  property int mcpChunkVecs: 0
  property int mcpMmapPageBytes: 0
  property bool xenocodecAvailable: false
  property string xenocodecDetail: "not found"
  property bool xenofsAvailable: false
  property string xenofsDetail: "not found"
  property bool xvmAvailable: false
  property bool ecoAvailable: false
  property string ecoDetail: "not found"
  property var probedEndpoints: []

  // Async action tracking
  property bool mcpTestHandled: false
  property string pendingClipOkMsg: ""

  // Action output banner
  property string actionStatusText: ""
  property bool actionStatusIsError: false

  readonly property int onlineEndpointCount: {
    var count = 0
    for (var i = 0; i < probedEndpoints.length; i++) {
      if (probedEndpoints[i] && probedEndpoints[i].online) count++
    }
    return count
  }

  readonly property bool anyHealthy: mcpAvailable || xenocodecAvailable || xenofsAvailable || ecoAvailable || onlineEndpointCount > 0

  readonly property string tooltipSummary: {
    var parts = ["XENO"]
    if (mcpAvailable) parts.push("XPv4 " + (mcpVersion || "ready") + " (" + mcpSimdLabel + ")")
    if (xenocodecAvailable) parts.push(xenocodecDetail)
    if (xenofsAvailable) parts.push(xenofsDetail)
    if (ecoAvailable) parts.push(ecoDetail)
    if (onlineEndpointCount > 0) parts.push(onlineEndpointCount + " local endpoint" + (onlineEndpointCount === 1 ? "" : "s"))
    if (parts.length === 1) parts.push("offline")
    return parts.join(" · ")
  }

  function barPillLabel(showEndpointCount) {
    if (showEndpointCount && onlineEndpointCount > 0) {
      if (mcpAvailable) return "XENO · XPv4 · " + onlineEndpointCount
      return "XENO · " + onlineEndpointCount + " local"
    }
    if (mcpAvailable) return mcpNeon ? "XENO · NEON" : "XENO · XPv4"
    if (xvmAvailable) return "XENO · XVM"
    if (xenocodecAvailable || xenofsAvailable) return "XENO · BF16"
    if (ecoAvailable) return "XENO · XL"
    return "XENO · off"
  }

  function barVerticalLines() {
    if (onlineEndpointCount > 0) return ["XN", String(onlineEndpointCount)]
    if (mcpAvailable) return ["XN", mcpNeon ? "NE" : "XP"]
    if (xvmAvailable) return ["XN", "VM"]
    if (xenocodecAvailable || xenofsAvailable) return ["XN", "BF"]
    if (ecoAvailable) return ["XN", "XL"]
    return ["XN", "--"]
  }

  function open(payloadJson) {
    refresh()
    root.controller.show()
  }

  function openFromHotkey() {
    open("{}")
  }

  function close() {
    root.controller.hide()
    if (!root.anchorItem && root.shell && typeof root.shell.hide === "function")
      root.shell.hide(root.moduleName)
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open("{}")
  }

  function refresh() {
    localConfigFile.reload()
    agentLocalStatusFile.reload()
    runProbe()
  }

  function parseLocalConfig(rawText) {
    var text = String(rawText || "").trim()
    if (!text) {
      localJsonPresent = false
      localConfigProviders = []
      localConfigEndpoints = []
      return
    }
    try {
      var parsed = JSON.parse(text)
      localJsonPresent = true
      var providers = []
      if (Array.isArray(parsed.providers)) {
        for (var i = 0; i < parsed.providers.length; i++) {
          var p = String(parsed.providers[i] || "").trim()
          if (p) providers.push(p)
        }
      }
      localConfigProviders = providers

      var endpoints = []
      var seenUrls = ({})
      function pushEndpoint(name, url, model) {
        var cleanUrl = String(url || "").trim().replace(/\/+$/, "")
        if (!cleanUrl || seenUrls[cleanUrl]) return
        seenUrls[cleanUrl] = true
        endpoints.push({
          name: String(name || "local"),
          url: cleanUrl,
          model: String(model || ""),
          source: "local.json"
        })
      }

      if (typeof parsed.baseUrl === "string" || typeof parsed.url === "string") {
        pushEndpoint(parsed.name || "local", parsed.baseUrl || parsed.url, parsed.model || "")
      }
      if (Array.isArray(parsed.endpoints)) {
        for (var j = 0; j < parsed.endpoints.length; j++) {
          var ep = parsed.endpoints[j]
          if (typeof ep === "string") pushEndpoint("endpoint-" + (j + 1), ep, "")
          else if (ep && typeof ep === "object")
            pushEndpoint(ep.name || ep.id || ("endpoint-" + (j + 1)), ep.baseUrl || ep.base_url || ep.url || (ep.port ? ("http://127.0.0.1:" + ep.port) : ""), ep.model || "")
        }
      }
      if (parsed.servers && typeof parsed.servers === "object" && !Array.isArray(parsed.servers)) {
        for (var key in parsed.servers) {
          var srv = parsed.servers[key]
          if (typeof srv === "string") pushEndpoint(key, srv, "")
          else if (srv && typeof srv === "object")
            pushEndpoint(key, srv.baseUrl || srv.base_url || srv.url || (srv.port ? ("http://127.0.0.1:" + srv.port) : ""), srv.model || "")
        }
      }
      localConfigEndpoints = endpoints
    } catch (e) {
      localJsonPresent = false
      localConfigProviders = []
      localConfigEndpoints = []
    }
  }

  function parseAgentLocalStatus(rawText) {
    var text = String(rawText || "").trim()
    if (!text) {
      omarchyLocalModel = null
      return
    }
    try {
      var parsed = JSON.parse(text)
      omarchyLocalModel = (parsed && typeof parsed === "object") ? parsed : null
    } catch (e) {
      omarchyLocalModel = null
    }
  }

  function runProbe() {
    if (probeRunning) {
      probePending = true
      return
    }
    probeRunning = true
    probePending = false

    var customJson = JSON.stringify(localConfigEndpoints || [])
    var script = [
      'set -u',
      'custom_json="${1:-[]}"',
      'mcp_json=""',
      'if command -v xeno-xpv4-mcp >/dev/null 2>&1; then',
      '  mcp_json=$(xeno-xpv4-mcp --health 2>/dev/null || true)',
      'fi',
      'codec_parts=""',
      'add_part() {',
      '  local cur="$1" item="$2"',
      '  if [ -z "$cur" ]; then printf "%s" "$item"; else printf "%s+%s" "$cur" "$item"; fi',
      '}',
      'if command -v xeno >/dev/null 2>&1; then',
      '  codec_parts=$(add_part "$codec_parts" "cli")',
      'fi',
      'if command -v python3 >/dev/null 2>&1; then',
      '  py_info=$(python3 -c \'import importlib.util as u; f=[]; [f.append(n) for m,n in (("xeno_py","xeno_py"),("xenocodec","xenocodec"),("spur_math","SpearVM")) if u.find_spec(m) is not None]; print("+".join(f))\' 2>/dev/null || true)',
      '  case "+$py_info+" in *"+xeno_py+"*) codec_parts=$(add_part "$codec_parts" "xeno_py");; esac',
      '  case "+$py_info+" in *"+xenocodec+"*) codec_parts=$(add_part "$codec_parts" "xenocodec");; esac',
      'else',
      '  py_info=""',
      'fi',
      '[ -z "$codec_parts" ] && codec_parts="none"',
      'vfs_libs=""',
      'for p in /usr/lib/libxenofs.so /usr/local/lib/libxenofs.so "$HOME/.local/lib/libxenofs.so"; do',
      '  if [ -f "$p" ]; then',
      '    if grep -aq "XNT1" "$p" 2>/dev/null; then',
      '      vfs_libs="libxenofs.so(XNT1)"',
      '    else',
      '      vfs_libs="libxenofs.so"',
      '    fi',
      '    break',
      '  fi',
      'done',
      'if command -v xenofs-pack >/dev/null 2>&1; then vfs_libs=$(add_part "$vfs_libs" "xenofs-pack");',
      'elif command -v xenofs_pack >/dev/null 2>&1; then vfs_libs=$(add_part "$vfs_libs" "xenofs_pack"); fi',
      'if command -v xvm-cli >/dev/null 2>&1; then vfs_libs=$(add_part "$vfs_libs" "xvm-cli");',
      'elif command -v xvm >/dev/null 2>&1; then vfs_libs=$(add_part "$vfs_libs" "xvm"); fi',
      'for p in /usr/lib/libxeno_uffd.so /usr/local/lib/libxeno_uffd.so; do',
      '  if [ -f "$p" ]; then vfs_libs=$(add_part "$vfs_libs" "uffd"); break; fi',
      'done',
      '[ -z "$vfs_libs" ] && vfs_libs="none"',
      'eco_parts=""',
      'if command -v xlc >/dev/null 2>&1; then eco_parts=$(add_part "$eco_parts" "XL"); fi',
      'if command -v xeno-audit >/dev/null 2>&1; then eco_parts=$(add_part "$eco_parts" "audit"); fi',
      'case "+$py_info+" in *"+SpearVM+"*) eco_parts=$(add_part "$eco_parts" "SpearVM");; esac',
      'if command -v xeno-browser >/dev/null 2>&1; then eco_parts=$(add_part "$eco_parts" "browser"); fi',
      '[ -z "$eco_parts" ] && eco_parts="none"',
      'printf "MCP=%s\\n" "$mcp_json"',
      'printf "CODEC=%s\\n" "$codec_parts"',
      'printf "VFS=%s\\n" "$vfs_libs"',
      'printf "ECO=%s\\n" "$eco_parts"',
      'probe_url() {',
      '  local label="$1" url="$2" src="$3"',
      '  local clean="${url%/}"',
      '  local target="$clean/v1/models"',
      '  local code="" body=""',
      '  if command -v curl >/dev/null 2>&1; then',
      '    body=$(curl -fsS --max-time 1 "$target" 2>/dev/null || true)',
      '    if [ -n "$body" ]; then code="200"; else',
      '      body=$(curl -fsS --max-time 1 "$clean/health" 2>/dev/null || true)',
      '      [ -n "$body" ] && code="200"',
      '    fi',
      '  fi',
      '  local model=""',
      '  if [ -n "$body" ] && command -v jq >/dev/null 2>&1; then',
      '    model=$(printf "%s" "$body" | jq -r "(.data[0].id // .models[0].name // .status // empty)" 2>/dev/null || true)',
      '  fi',
      '  printf "EP=%s\\t%s\\t%s\\t%s\\t%s\\n" "$label" "$clean" "$src" "${code:-down}" "$model"',
      '}',
      'if [ -n "$custom_json" ] && [ "$custom_json" != "[]" ]; then',
      '  if command -v jq >/dev/null 2>&1; then',
      "    while IFS=$'\\t' read -r cname curl_url; do",
      '      [ -n "$curl_url" ] && probe_url "$cname" "$curl_url" "local.json"',
      '    done < <(printf "%s" "$custom_json" | jq -r \'.[] | [(.name // "local" | tostring | gsub("[\\t\\r\\n]"; " ")), (.url // "" | tostring | gsub("[\\t\\r\\n]"; ""))] | @tsv\' 2>/dev/null || true)',
      '  elif command -v python3 >/dev/null 2>&1; then',
      "    while IFS=$'\\t' read -r cname curl_url; do",
      '      [ -n "$curl_url" ] && probe_url "$cname" "$curl_url" "local.json"',
      '    done < <(python3 -c \'import json,sys; [print(str(e.get("name","local")).replace("\\t"," ").replace("\\r"," ").replace("\\n"," "), str(e.get("url","")).replace("\\t","").replace("\\r","").replace("\\n",""), sep="\\t") for e in json.loads(sys.argv[1]) if isinstance(e,dict) and e.get("url")]\' "$custom_json" 2>/dev/null || true)',
      '  fi',
      'fi',
      'probe_url "llama.cpp" "http://127.0.0.1:8080" "probe"',
      'probe_url "XENO-HTTP" "http://127.0.0.1:8000" "probe"',
      'probe_url "Ollama" "http://127.0.0.1:11434" "probe"',
      'probe_url "LM Studio" "http://127.0.0.1:1234" "probe"'
    ].join("\n")

    probeProcess.command = ["bash", "-c", script, "probe", customJson]
    probeProcess.running = true
  }

  function finishProbeCycle() {
    probeRunning = false
    if (probePending) {
      probePending = false
      Qt.callLater(root.runProbe)
    }
  }

  function applyProbeOutput(raw) {
    lastProbeAt = Qt.formatTime(new Date(), "HH:mm:ss")

    var lines = String(raw || "").split("\n")
    var endpoints = []
    var seen = ({})

    for (var i = 0; i < lines.length; i++) {
      var line = lines[i]
      if (line.indexOf("MCP=") === 0) {
        var jsonStr = line.slice(4).trim()
        if (jsonStr) {
          try {
            var health = JSON.parse(jsonStr)
            mcpAvailable = health.status === "ok"
            mcpVersion = String(health.version || "")
            var simd = health.simd || {}
            mcpAvx512 = simd.avx512 === true
            mcpAvx2 = simd.avx2 === true
            mcpBmi2 = simd.bmi2 === true
            mcpFma = simd.fma === true
            mcpNeon = (simd.neon === true) || (Number(simd.xeno_have_neon || 0) === 1)
            mcpOpenMp = simd.openmp === true
            var flags = []
            if (mcpAvx512) flags.push("AVX512")
            if (mcpAvx2) flags.push("AVX2")
            if (mcpBmi2) flags.push("BMI2")
            if (mcpFma) flags.push("FMA")
            if (mcpNeon) flags.push("NEON")
            if (mcpOpenMp) flags.push("OMP")
            mcpSimdLabel = flags.length > 0 ? flags.join("/") : "SCALAR"
            var lim = health.limits || {}
            mcpSuperpageVecs = Number(lim.superpage_vecs || 0)
            mcpChunkVecs = Number(lim.chunk_vecs || 0)
            mcpMmapPageBytes = Number(lim.mmap_page_bytes || 0)
          } catch (e) {
            mcpAvailable = false
            mcpSimdLabel = "invalid health JSON"
          }
        } else {
          mcpAvailable = false
          mcpVersion = ""
          mcpAvx512 = false
          mcpAvx2 = false
          mcpBmi2 = false
          mcpFma = false
          mcpNeon = false
          mcpOpenMp = false
          mcpSimdLabel = "not installed"
        }
      } else if (line.indexOf("CODEC=") === 0) {
        var cval = line.slice(6).trim()
        xenocodecAvailable = cval !== "" && cval !== "none"
        xenocodecDetail = xenocodecAvailable ? cval : "not found"
      } else if (line.indexOf("VFS=") === 0) {
        var vval = line.slice(4).trim()
        xenofsAvailable = vval !== "" && vval !== "none"
        xenofsDetail = xenofsAvailable ? vval : "not found"
        xvmAvailable = xenofsAvailable && vval.indexOf("xvm") !== -1
      } else if (line.indexOf("ECO=") === 0) {
        var evalStr = line.slice(4).trim()
        ecoAvailable = evalStr !== "" && evalStr !== "none"
        ecoDetail = ecoAvailable ? evalStr : "not found"
      } else if (line.indexOf("EP=") === 0) {
        var cols = line.slice(3).split("\t")
        if (cols.length >= 4) {
          var name = cols[0]
          var url = cols[1]
          var src = cols[2]
          var status = cols[3]
          var model = cols.length >= 5 ? cols[4] : ""
          var online = status === "200"
          if (!seen[url] && (online || src === "local.json")) {
            seen[url] = true
            endpoints.push({
              name: name,
              url: url,
              source: src,
              online: online,
              model: model
            })
          }
        }
      }
    }

    // Also include omarchy-models local status if present and running
    if (omarchyLocalModel && omarchyLocalModel.recipe && !seen["omarchy-models"]) {
      var unitActive = omarchyLocalModel.unit === "active" || omarchyLocalModel.active === true
      endpoints.unshift({
        name: "omarchy-models",
        url: String(omarchyLocalModel.endpoint || "127.0.0.1"),
        source: "status.json",
        online: unitActive,
        model: String(omarchyLocalModel.recipe || "")
      })
    }

    probedEndpoints = endpoints
    finishProbeCycle()
  }

  function testMcpHealth() {
    if (mcpTestProcess.running) return
    mcpTestHandled = false
    actionStatusIsError = false
    actionStatusText = "Testing xeno-xpv4-mcp..."
    var cmd = [
      'if ! command -v xeno-xpv4-mcp >/dev/null 2>&1; then echo "ERR:xeno-xpv4-mcp not on PATH"; exit 1; fi',
      'h=$(xeno-xpv4-mcp --health 2>&1) || { printf "ERR:%s\\n" "$h"; exit 1; }',
      'rpc=$(printf \'{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"omarchy-xeno","version":"0.2.0"}}}\\n{"jsonrpc":"2.0","id":2,"method":"tools/list"}\\n\' | xeno-xpv4-mcp --mcp 2>/dev/null | tail -n 1)',
      'printf "HEALTH=%s\\n" "$h"',
      'printf "RPC=%s\\n" "$rpc"'
    ].join("\n")
    mcpTestProcess.command = ["bash", "-c", cmd]
    mcpTestProcess.running = true
  }

  function inspectXpv4Index() {
    if (inspectProcess.running) return
    actionStatusIsError = false
    actionStatusText = "Scanning for XENO containers..."
    var target = root.configuredXpv4Path
    var script = [
      'target="$1"',
      'if [ -z "$target" ]; then',
      '  target=$(find "$HOME/.local/share/xeno" "$HOME/Documents" "$HOME" -maxdepth 3 -type f \\( -name "*.xpv4" -o -name "*.xeno" -o -name "*.safetensors.xnt" -o -name "*.xnt" -o -name "*.xpte" -o -name "*.plato" -o -name "*.xv" -o -name "*.xsv1" \\) 2>/dev/null | head -n 1 || true)',
      'fi',
      'if [ -z "$target" ] || [ ! -f "$target" ]; then',
      '  echo "NONE"',
      '  exit 0',
      'fi',
      'if command -v python3 >/dev/null 2>&1; then',
      '  python3 - "$target" <<\'PY\'',
      'import os, struct, sys',
      'p = sys.argv[1]',
      'name = os.path.basename(p)',
      'sz = os.path.getsize(p)',
      'with open(p, "rb") as f:',
      '    hdr = f.read(96)',
      'def fnv1a64(data):',
      '    h = 14695981039346656037',
      '    for b in data:',
      '        h = ((h ^ b) * 1099511628211) & 0xFFFFFFFFFFFFFFFF',
      '    return h',
      'if len(hdr) >= 96 and hdr[:8] == b"XPV4MMAP":',
      '    magic, ver, flags, n, d, d_pad, n_chunks, n_pages, _pad0, stride, off_p, off_c, off_kn, off_k, fsz, hcrc = struct.unpack("<QIIIIIIIIQQQQQQQ", hdr[:96])',
      '    crc_ok = (fnv1a64(hdr[:88]) == hcrc)',
      '    i8 = "yes" if (flags & 1) else "no"',
      '    tag = "OK" if crc_ok else "BADCRC"',
      '    print(f"{tag}|{name}|XPV4MMAP v{ver}|n={n}|d={d}|d_pad={d_pad}|pages={n_pages}|chunks={n_chunks}|i8={i8}|crc={\'OK\' if crc_ok else \'BAD\'}|bytes={sz}")',
      'elif len(hdr) >= 16 and hdr[:4] == b"PLTO":',
      '    d_a, d_b, s_fit = struct.unpack("<IIf", hdr[4:16])',
      '    print(f"OK|{name}|PLTO|d_A={d_a}|d_B={d_b}|scale={s_fit:.4g}|bytes={sz}")',
      'elif len(hdr) >= 24 and hdr[:4] == b"XNF2":',
      '    orig = struct.unpack("<Q", hdr[8:16])[0]',
      '    ratio = f"{(sz / orig * 100):.2f}%" if orig else "?"',
      '    print(f"OK|{name}|XNF2|orig={orig}|ratio={ratio}|bytes={sz}")',
      'elif len(hdr) >= 20 and hdr[:4] in (b"XN2G", b"XNFS"):',
      '    fmt = hdr[:4].decode("ascii")',
      '    orig = struct.unpack("<Q", hdr[4:12])[0]',
      '    ratio = f"{(sz / orig * 100):.2f}%" if orig else "?"',
      '    print(f"OK|{name}|{fmt}|orig={orig}|ratio={ratio}|bytes={sz}")',
      'elif len(hdr) >= 13 and hdr[:4] == b"XN27":',
      '    orig = struct.unpack("<Q", hdr[5:13])[0] if (hdr[4] & 0x80) else struct.unpack("<I", hdr[5:9])[0]',
      '    ratio = f"{(sz / orig * 100):.2f}%" if orig else "?"',
      '    print(f"OK|{name}|XN27|orig={orig}|ratio={ratio}|bytes={sz}")',
      'elif len(hdr) >= 8 and hdr[:4] == b"XNT1":',
      '    print(f"OK|{name}|XNT1 safetensors|bytes={sz}")',
      'elif len(hdr) >= 8 and hdr[:8] == b"DSV41EN1":',
      '    print(f"OK|{name}|XNF8 (DSV41EN1)|bytes={sz}")',
      'elif len(hdr) >= 24 and hdr[:4] == b"XPTE":',
      '    ver, page_sz, n_pages, n_swaps, crc32c = struct.unpack("<IIIII", hdr[4:24])',
      '    print(f"OK|{name}|XPTE v{ver}|page={page_sz}|pages={n_pages}|swaps={n_swaps}|crc32c=0x{crc32c:08x}|bytes={sz}")',
      'elif len(hdr) >= 24 and hdr[:4] == b"XV01":',
      '    _, w, h, fps, keyint, nf = struct.unpack("<4sIIIII", hdr[:24])',
      '    print(f"OK|{name}|XV01|{w}x{h}@{fps}fps|keyint={keyint}|frames={nf}|bytes={sz}")',
      'elif len(hdr) >= 4 and hdr[:4] == b"XVL1":',
      '    print(f"OK|{name}|XVL1 Lazarus tile|bytes={sz}")',
      'else:',
      '    print(f"INVALID|{p}")',
      'PY',
      'else',
      '  sz=$(wc -c < "$target")',
      '  echo "OK|$(basename "$target")|bytes=$sz"',
      'fi'
    ].join("\n")
    inspectProcess.command = ["bash", "-c", script, "inspect", target]
    inspectProcess.running = true
  }

  function copyToClipboard(payload, okMessage) {
    if (clipProcess.running) {
      actionStatusIsError = true
      actionStatusText = "Clipboard operation already in progress."
      return
    }
    pendingClipOkMsg = okMessage
    var script = [
      'if command -v wl-copy >/dev/null 2>&1; then',
      '  printf "%s" "$1" | wl-copy',
      'elif command -v xclip >/dev/null 2>&1; then',
      '  printf "%s" "$1" | xclip -selection clipboard',
      'elif command -v xsel >/dev/null 2>&1; then',
      '  printf "%s" "$1" | xsel --clipboard --input',
      'else',
      '  echo "No clipboard tool found (install wl-clipboard, xclip, or xsel)" >&2',
      '  exit 127',
      'fi'
    ].join("\n")
    clipProcess.command = ["bash", "-c", script, "clip", String(payload || "")]
    clipProcess.running = true
  }

  function copyMcpConfig() {
    var snippet = JSON.stringify({
      mcpServers: {
        "xeno-xpv4": {
          command: "xeno-xpv4-mcp",
          args: ["--mcp"]
        }
      }
    }, null, 2)
    copyToClipboard(snippet, "Copied xeno-xpv4 MCP config JSON to clipboard.")
  }

  function copyXenofsCommand() {
    var parts = [
      "XENO_OS_LAZY_WINDOW_MB=" + root.xenofsLazyWindowMb,
      "XENO_OS_HOTSET=2"
    ]
    if (root.xenofsLazarusHeal) parts.push("XENO_OS_HEAL=1")
    parts.push("xenofs <command>")
    copyToClipboard(parts.join(" "), "Copied XENO-OS command: " + parts.join(" "))
  }

  FileView {
    id: localConfigFile
    path: root.localJsonPath
    watchChanges: true
    preload: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      root.parseLocalConfig(text())
      root.runProbe()
    }
    onLoadFailed: root.parseLocalConfig("")
  }

  FileView {
    id: agentLocalStatusFile
    path: root.agentLocalStatusPath
    watchChanges: true
    preload: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.parseAgentLocalStatus(text())
    onLoadFailed: root.parseAgentLocalStatus("")
  }

  Timer {
    interval: root.refreshIntervalSec * 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: root.runProbe()
  }

  Process {
    id: probeProcess
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyProbeOutput(text)
    }
    onExited: function(code) {
      if (code !== 0) root.finishProbeCycle()
    }
  }

  Process {
    id: clipProcess
    onExited: function(code) {
      if (code === 0) {
        root.actionStatusIsError = false
        root.actionStatusText = root.pendingClipOkMsg || "Copied to clipboard."
        Util.notify("XENO", root.actionStatusText)
      } else {
        root.actionStatusIsError = true
        root.actionStatusText = "Clipboard copy failed (exit " + code + "): install wl-clipboard, xclip, or xsel."
      }
    }
  }

  Process {
    id: mcpTestProcess
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.mcpTestHandled = true
        var lines = String(text || "").split("\n")
        var healthLine = ""
        var rpcLine = ""
        var errLine = ""
        for (var i = 0; i < lines.length; i++) {
          var l = lines[i]
          if (l.indexOf("HEALTH=") === 0) healthLine = l.slice(7).trim()
          else if (l.indexOf("RPC=") === 0) rpcLine = l.slice(4).trim()
          else if (l.indexOf("ERR=") === 0) errLine = l.slice(4).trim()
        }
        if (healthLine) {
          root.actionStatusIsError = false
          var toolNames = []
          try {
            var rpc = JSON.parse(rpcLine || "{}")
            if (rpc.result && Array.isArray(rpc.result.tools)) {
              for (var j = 0; j < rpc.result.tools.length; j++) {
                var tname = String((rpc.result.tools[j] && rpc.result.tools[j].name) || "")
                if (tname) toolNames.push(tname)
              }
            }
          } catch (e) {}
          var summary = toolNames.length > 0 ? toolNames.join(", ") : "none parsed"
          root.actionStatusText = "MCP OK (" + toolNames.length + " tools: " + summary + ")"
          Util.notify("XENO MCP", root.actionStatusText)
          root.runProbe()
        } else {
          root.actionStatusIsError = true
          root.actionStatusText = errLine || "xeno-xpv4-mcp not installed (build via arch/PKGBUILD)"
        }
      }
    }
    onExited: function(code) {
      if (code !== 0 && !root.mcpTestHandled) {
        root.actionStatusIsError = true
        root.actionStatusText = "xeno-xpv4-mcp health check failed (exit " + code + ")"
      }
    }
  }

  Process {
    id: inspectProcess
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var out = String(text || "").trim()
        if (out === "NONE") {
          root.actionStatusIsError = false
          root.actionStatusText = "No XENO container found (set xpv4IndexPath or place .xpv4/.xeno/.xnt/.xpte/.plato/.xv in ~/.local/share/xeno)."
        } else if (out.indexOf("INVALID|") === 0) {
          root.actionStatusIsError = true
          root.actionStatusText = "Unknown container header: " + out.slice(8)
        } else if (out.indexOf("BADCRC|") === 0) {
          root.actionStatusIsError = true
          root.actionStatusText = "Corrupt CRC: " + out.slice(7).split("|").join(" · ")
        } else if (out.indexOf("OK|") === 0) {
          root.actionStatusIsError = false
          root.actionStatusText = "Container: " + out.slice(3).split("|").join(" · ")
        } else {
          root.actionStatusIsError = true
          root.actionStatusText = out || "Failed to inspect container"
        }
      }
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    centerOnBar: !root.anchorItem
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(470))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight)

    content: PanelKeyCatcher {
      id: keyCatcher
      implicitHeight: mainColumn.implicitHeight
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onTextKey: function(t) {
        if (t === "r" || t === "R") root.refresh()
        else if (t === "c" || t === "C") root.copyMcpConfig()
        else if (t === "t" || t === "T") root.testMcpHealth()
        else if (t === "i" || t === "I") root.inspectXpv4Index()
        else if (t === "v" || t === "V") root.copyXenofsCommand()
      }

      Column {
        id: mainColumn
        width: parent.width
        spacing: Style.spacing.panelGap

        // ---- Header
        Item {
          width: parent.width
          height: Math.max(headerLeft.implicitHeight, headerActions.implicitHeight)

          Column {
            id: headerLeft
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            Row {
              spacing: Style.space(8)

              Text {
                textFormat: Text.PlainText
                text: "XENO"
                color: root.contentForeground
                font.family: root.contentFontFamily
                font.pixelSize: Style.font.heading
                font.bold: true
                anchors.verticalCenter: parent.verticalCenter
              }

              Rectangle {
                radius: Style.cornerRadius
                color: root.anyHealthy
                  ? Style.selectedFillFor(root.contentForeground, root.accentColor)
                  : Style.normalFillFor(root.contentForeground, root.accentColor)
                border.width: 1
                border.color: root.anyHealthy ? root.accentColor : root.dimForeground
                implicitWidth: simdBadge.implicitWidth + Style.space(12)
                implicitHeight: simdBadge.implicitHeight + Style.space(4)
                anchors.verticalCenter: parent.verticalCenter

                Text {
                  id: simdBadge
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: root.mcpAvailable ? root.mcpSimdLabel : (root.anyHealthy ? "ACTIVE" : "OFFLINE")
                  color: root.anyHealthy ? root.accentColor : root.dimForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }
            }

            Text {
              textFormat: Text.PlainText
              text: "BF16 · XPv4 · XENO-OS (XNT1/Lazarus) · XVM · XL"
              color: root.dimForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.caption
            }
          }

          Row {
            id: headerActions
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)

            PanelActionButton {
              iconText: "󰑐"
              tooltipText: root.lastProbeAt ? ("Refresh (r) · last " + root.lastProbeAt) : "Refresh (r)"
              foreground: root.contentForeground
              fontFamily: root.contentFontFamily
              onClicked: root.refresh()
            }

            PanelActionButton {
              iconText: "✕"
              fontSize: Style.font.bodySmall
              tooltipText: "Close (Esc)"
              foreground: root.contentForeground
              fontFamily: root.contentFontFamily
              onClicked: root.close()
            }
          }
        }

        PanelSeparator {
          foreground: root.contentForeground
        }

        // ---- Local Endpoints (~/.config/omarchy/agents/local.json)
        Column {
          width: parent.width
          spacing: Style.space(6)

          PanelSectionHeader {
            text: "LOCAL ENDPOINTS (agents/local.json)"
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
          }

          Text {
            visible: root.probedEndpoints.length === 0 && root.localConfigProviders.length === 0
            textFormat: Text.PlainText
            width: parent.width
            wrapMode: Text.WordWrap
            text: root.localJsonPresent
              ? "No active local OpenAI / llama.cpp endpoints responding."
              : "~/.config/omarchy/agents/local.json not found; probing default localhost ports found none active."
            color: root.dimForeground
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.bodySmall
          }

          Row {
            visible: root.localConfigProviders.length > 0
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: "Providers:"
              color: root.dimForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.caption
            }
            Text {
              textFormat: Text.PlainText
              text: root.localConfigProviders.join(", ")
              color: root.contentForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.caption
            }
          }

          Repeater {
            model: root.probedEndpoints

            BorderSurface {
              required property var modelData
              width: parent.width
              implicitHeight: epRow.implicitHeight + Style.space(12)
              radius: Style.cornerRadius
              color: modelData.online
                ? Style.hoverFillFor(root.contentForeground, root.accentColor)
                : Style.normalFillFor(root.contentForeground, root.accentColor)
              borderSpec: Border.controlSpec(
                modelData.online ? "hover-cursor" : "normal",
                root.contentForeground,
                root.accentColor
              )

              Item {
                id: epRow
                anchors.fill: parent
                anchors.margins: Style.space(8)
                implicitHeight: Math.max(epLeft.implicitHeight, epRight.implicitHeight)

                Row {
                  id: epLeft
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(8)

                  Rectangle {
                    width: Style.space(8)
                    height: width
                    radius: width / 2
                    color: modelData.online ? root.accentColor : root.urgentColor
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  Column {
                    spacing: Style.space(1)

                    Text {
                      textFormat: Text.PlainText
                      text: modelData.name + (modelData.model ? (" · " + modelData.model) : "")
                      color: root.contentForeground
                      font.family: root.contentFontFamily
                      font.pixelSize: Style.font.body
                      font.bold: true
                    }

                    Text {
                      textFormat: Text.PlainText
                      text: modelData.url + " (" + modelData.source + ")"
                      color: root.dimForeground
                      font.family: root.contentFontFamily
                      font.pixelSize: Style.font.caption
                    }
                  }
                }

                Text {
                  id: epRight
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: modelData.online ? "ONLINE" : "DOWN"
                  color: modelData.online ? root.accentColor : root.dimForeground
                  font.family: root.contentFontFamily
                  font.pixelSize: Style.font.caption
                  font.bold: true
                }
              }
            }
          }
        }

        PanelSeparator {
          foreground: root.contentForeground
        }

        // ---- XENO-OS & Codec Telemetry
        Column {
          width: parent.width
          spacing: Style.space(6)

          PanelSectionHeader {
            text: "XENO-OS & ECOSYSTEM TELEMETRY"
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
          }

          Grid {
            width: parent.width
            columns: 2
            columnSpacing: Style.space(12)
            rowSpacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: "xeno-xpv4-mcp"
              color: root.dimForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Text {
              textFormat: Text.PlainText
              text: root.mcpAvailable
                ? ("v" + (root.mcpVersion || "1.0.0") + " · " + root.mcpSimdLabel)
                : "not installed"
              color: root.mcpAvailable ? root.contentForeground : root.dimForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Text {
              textFormat: Text.PlainText
              text: "XPv4 Geometry"
              color: root.dimForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Text {
              textFormat: Text.PlainText
              text: root.mcpAvailable && root.mcpSuperpageVecs > 0
                ? (root.mcpSuperpageVecs + " vec/page · " + root.mcpChunkVecs + " vec/chunk · " + root.mcpMmapPageBytes + " B")
                : "256 vec/page · 16 vec/chunk · 4096 B"
              color: root.contentForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Text {
              textFormat: Text.PlainText
              text: "Codec / Runtime"
              color: root.dimForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Text {
              textFormat: Text.PlainText
              text: root.xenocodecAvailable ? root.xenocodecDetail : "not found"
              color: root.xenocodecAvailable ? root.contentForeground : root.dimForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Text {
              textFormat: Text.PlainText
              text: "XENO-OS / XVM"
              color: root.dimForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Text {
              textFormat: Text.PlainText
              text: root.xenofsAvailable ? root.xenofsDetail : "not found"
              color: root.xenofsAvailable ? root.contentForeground : root.dimForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }

            Text {
              textFormat: Text.PlainText
              text: "XL & Ecosystem"
              color: root.dimForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
            Text {
              textFormat: Text.PlainText
              text: root.ecoAvailable ? root.ecoDetail : "not found"
              color: root.ecoAvailable ? root.contentForeground : root.dimForeground
              font.family: root.contentFontFamily
              font.pixelSize: Style.font.bodySmall
            }
          }
        }

        PanelSeparator {
          foreground: root.contentForeground
        }

        // ---- Quick Actions
        Column {
          width: parent.width
          spacing: Style.space(8)

          PanelSectionHeader {
            text: "QUICK ACTIONS"
            foreground: root.contentForeground
            fontFamily: root.contentFontFamily
          }

          Flow {
            width: parent.width
            spacing: Style.spacing.controlGap

            Button {
              text: "Test MCP Health"
              iconText: "󰚩"
              bordered: true
              focusable: true
              foreground: root.contentForeground
              accent: root.accentColor
              fontFamily: root.contentFontFamily
              tooltipText: "Run xeno-xpv4-mcp --health & tools/list (t)"
              onClicked: root.testMcpHealth()
            }

            Button {
              text: "Inspect Container"
              iconText: "󰆼"
              bordered: true
              focusable: true
              foreground: root.contentForeground
              accent: root.accentColor
              fontFamily: root.contentFontFamily
              tooltipText: "Inspect .xpv4 (CRC+i8), .xeno, .xnt, .xpte, .plato, .xv (i)"
              onClicked: root.inspectXpv4Index()
            }

            Button {
              text: "Copy MCP Config"
              iconText: "󰆏"
              bordered: true
              focusable: true
              foreground: root.contentForeground
              accent: root.accentColor
              fontFamily: root.contentFontFamily
              tooltipText: "Copy mcpServers JSON snippet to clipboard (c)"
              onClicked: root.copyMcpConfig()
            }

            Button {
              text: "Copy XENO-OS Cmd"
              iconText: "󰆍"
              bordered: true
              focusable: true
              foreground: root.contentForeground
              accent: root.accentColor
              fontFamily: root.contentFontFamily
              tooltipText: "Copy xenofs lazy/Lazarus launch snippet (v)"
              onClicked: root.copyXenofsCommand()
            }
          }

          Text {
            visible: root.actionStatusText !== ""
            width: parent.width
            wrapMode: Text.WordWrap
            textFormat: Text.PlainText
            text: root.actionStatusText
            color: root.actionStatusIsError ? root.urgentColor : root.accentColor
            font.family: root.contentFontFamily
            font.pixelSize: Style.font.caption
          }
        }
      }
    }
  }
}
