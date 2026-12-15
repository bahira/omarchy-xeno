import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Detail popup panel for local XENO BF16, XPv4 MCP, XENO-OS VFS, and
// local OpenAI / llama.cpp endpoints configured in ~/.config/omarchy/agents/local.json.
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

  // Parsed local.json & agent-local/status.json state
  property var localConfigProviders: []
  property var localConfigEndpoints: []
  property var omarchyLocalModel: null
  property bool localJsonPresent: false

  // Live probe state from probeProcess
  property bool probeRunning: false
  property string lastProbeAt: ""
  property bool mcpAvailable: false
  property string mcpVersion: ""
  property string mcpSimdLabel: "not installed"
  property bool mcpAvx2: false
  property bool mcpBmi2: false
  property bool mcpFma: false
  property bool mcpOpenMp: false
  property int mcpSuperpageVecs: 0
  property int mcpChunkVecs: 0
  property int mcpMmapPageBytes: 0
  property bool xenocodecAvailable: false
  property string xenocodecDetail: "not found"
  property bool xenofsAvailable: false
  property string xenofsDetail: "not found"
  property var probedEndpoints: []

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

  readonly property bool anyHealthy: mcpAvailable || xenocodecAvailable || xenofsAvailable || onlineEndpointCount > 0

  readonly property string tooltipSummary: {
    var parts = ["XENO"]
    if (mcpAvailable) parts.push("XPv4 " + (mcpVersion || "ready"))
    if (xenocodecAvailable) parts.push("BF16 codec")
    if (xenofsAvailable) parts.push("XENO-OS VFS")
    if (onlineEndpointCount > 0) parts.push(onlineEndpointCount + " local endpoint" + (onlineEndpointCount === 1 ? "" : "s"))
    if (parts.length === 1) parts.push("offline")
    return parts.join(" · ")
  }

  function barPillLabel(showEndpointCount) {
    if (showEndpointCount && onlineEndpointCount > 0) {
      if (mcpAvailable) return "XENO · XPv4 · " + onlineEndpointCount
      return "XENO · " + onlineEndpointCount + " local"
    }
    if (mcpAvailable) return "XENO · XPv4"
    if (xenocodecAvailable || xenofsAvailable) return "XENO · BF16"
    return "XENO · off"
  }

  function barVerticalLines() {
    if (onlineEndpointCount > 0) return ["XN", String(onlineEndpointCount)]
    if (mcpAvailable) return ["XN", "XP"]
    if (xenocodecAvailable || xenofsAvailable) return ["XN", "BF"]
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
    if (probeRunning) return
    probeRunning = true

    var customUrls = []
    for (var i = 0; i < localConfigEndpoints.length; i++) {
      customUrls.push(localConfigEndpoints[i].name + "|" + localConfigEndpoints[i].url)
    }
    var joinedUrls = customUrls.join("\n")

    var script = [
      'set -u',
      'mcp_json=""',
      'if command -v xeno-xpv4-mcp >/dev/null 2>&1; then',
      '  mcp_json=$(xeno-xpv4-mcp --health 2>/dev/null || true)',
      'fi',
      'codec_status="none"',
      'if command -v xeno >/dev/null 2>&1; then',
      '  codec_status="cli:$(command -v xeno)"',
      'elif command -v python3 >/dev/null 2>&1 && python3 -c "import xenocodec" >/dev/null 2>&1; then',
      '  codec_status="py:xenocodec"',
      'fi',
      'vfs_libs=""',
      'for p in /usr/lib/libxenofs.so /usr/local/lib/libxenofs.so "$HOME/.local/lib/libxenofs.so"; do',
      '  [ -f "$p" ] && vfs_libs="libxenofs.so" && break',
      'done',
      'command -v xenofs-pack >/dev/null 2>&1 && vfs_libs="${vfs_libs:+$vfs_libs+}xenofs-pack"',
      'if command -v xenofs_pack >/dev/null 2>&1 && [[ "$vfs_libs" != *pack* ]]; then vfs_libs="${vfs_libs:+$vfs_libs+}xenofs_pack"; fi',
      'for p in /usr/lib/libxeno_uffd.so /usr/local/lib/libxeno_uffd.so; do',
      '  [ -f "$p" ] && vfs_libs="${vfs_libs:+$vfs_libs+}uffd" && break',
      'done',
      '[ -z "$vfs_libs" ] && vfs_libs="none"',
      'printf "MCP=%s\\n" "$mcp_json"',
      'printf "CODEC=%s\\n" "$codec_status"',
      'printf "VFS=%s\\n" "$vfs_libs"',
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
      'while IFS="|" read -r cname curl_url; do',
      '  [ -n "$curl_url" ] && probe_url "$cname" "$curl_url" "local.json"',
      'done <<\'__XENO_URLS__\'',
      joinedUrls,
      '__XENO_URLS__',
      'probe_url "llama.cpp" "http://127.0.0.1:8080" "probe"',
      'probe_url "XENO-HTTP" "http://127.0.0.1:8000" "probe"',
      'probe_url "Ollama" "http://127.0.0.1:11434" "probe"',
      'probe_url "LM Studio" "http://127.0.0.1:1234" "probe"'
    ].join("\n")

    probeProcess.command = ["bash", "-c", script]
    probeProcess.running = true
  }

  function applyProbeOutput(raw) {
    probeRunning = false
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
            mcpAvx2 = simd.avx2 === true
            mcpBmi2 = simd.bmi2 === true
            mcpFma = simd.fma === true
            mcpOpenMp = simd.openmp === true
            var flags = []
            if (mcpAvx2) flags.push("AVX2")
            if (mcpBmi2) flags.push("BMI2")
            if (mcpFma) flags.push("FMA")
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
  }

  function testMcpHealth() {
    if (mcpTestProcess.running) return
    actionStatusIsError = false
    actionStatusText = "Testing xeno-xpv4-mcp..."
    var cmd = [
      'if ! command -v xeno-xpv4-mcp >/dev/null 2>&1; then echo "ERR:xeno-xpv4-mcp not on PATH"; exit 1; fi',
      'h=$(xeno-xpv4-mcp --health 2>&1) || exit 1',
      'rpc=$(printf \'{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"omarchy-xeno","version":"0.1.0"}}}\\n{"jsonrpc":"2.0","id":2,"method":"tools/list"}\\n\' | xeno-xpv4-mcp --mcp 2>/dev/null | tail -n 1)',
      'echo "OK|$h|$rpc"'
    ].join("\n")
    mcpTestProcess.command = ["bash", "-c", cmd]
    mcpTestProcess.running = true
  }

  function inspectXpv4Index() {
    if (inspectProcess.running) return
    actionStatusIsError = false
    actionStatusText = "Scanning for .xpv4 index..."
    var target = root.configuredXpv4Path
    var script = [
      'target="$1"',
      'if [ -z "$target" ]; then',
      '  target=$(find "$HOME/.local/share/xeno" "$HOME/Documents" "$HOME" -maxdepth 3 -name "*.xpv4" -type f 2>/dev/null | head -n 1 || true)',
      'fi',
      'if [ -z "$target" ] || [ ! -f "$target" ]; then',
      '  echo "NONE"',
      '  exit 0',
      'fi',
      'if command -v python3 >/dev/null 2>&1; then',
      '  python3 - "$target" <<\'PY\'',
      'import os, struct, sys',
      'p = sys.argv[1]',
      'with open(p, "rb") as f:',
      '    hdr = f.read(48)',
      'if len(hdr) < 40 or hdr[:8] != b"XPV4MMAP":',
      '    print(f"INVALID|{p}")',
      '    sys.exit(0)',
      'ver, flags, n, d, d_pad, n_chunks, n_pages = struct.unpack("<IIIIIII", hdr[8:36])',
      'sz = os.path.getsize(p)',
      'print(f"OK|{os.path.basename(p)}|n={n}|d={d}|d_pad={d_pad}|pages={n_pages}|chunks={n_chunks}|bytes={sz}")',
      'PY',
      'else',
      '  sz=$(wc -c < "$target")',
      '  echo "OK|$(basename "$target")|bytes=$sz"',
      'fi'
    ].join("\n")
    inspectProcess.command = ["bash", "-c", script, "inspect", target]
    inspectProcess.running = true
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
    Quickshell.execDetached(["bash", "-c", "printf %s " + Util.shellQuote(snippet) + " | wl-copy"])
    actionStatusIsError = false
    actionStatusText = "Copied xeno-xpv4 MCP config JSON to clipboard."
    Util.notify("XENO", "Copied xeno-xpv4 MCP config to clipboard")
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
      if (code !== 0) root.probeRunning = false
    }
  }

  Process {
    id: mcpTestProcess
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var out = String(text || "").trim()
        if (out.indexOf("OK|") === 0) {
          root.actionStatusIsError = false
          var parts = out.split("|")
          var toolCount = 0
          try {
            var rpc = JSON.parse(parts[2] || "{}")
            if (rpc.result && Array.isArray(rpc.result.tools))
              toolCount = rpc.result.tools.length
          } catch (e) {}
          root.actionStatusText = "MCP OK (" + toolCount + " tools: xpv4_build_mmap, xpv4_search_mmap, xeno_compress_check)"
          Util.notify("XENO MCP", root.actionStatusText)
          root.runProbe()
        } else {
          root.actionStatusIsError = true
          root.actionStatusText = out.replace(/^ERR:/, "") || "xeno-xpv4-mcp not installed (build via arch/PKGBUILD)"
        }
      }
    }
    onExited: function(code) {
      if (code !== 0 && !root.actionStatusText) {
        root.actionStatusIsError = true
        root.actionStatusText = "xeno-xpv4-mcp health check failed"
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
          root.actionStatusText = "No .xpv4 index found (set xpv4IndexPath in widget settings or place *.xpv4 in ~/.local/share/xeno)."
        } else if (out.indexOf("INVALID|") === 0) {
          root.actionStatusIsError = true
          root.actionStatusText = "Invalid XPV4MMAP header: " + out.slice(8)
        } else if (out.indexOf("OK|") === 0) {
          root.actionStatusIsError = false
          root.actionStatusText = "Index: " + out.slice(3).split("|").join(" · ")
        } else {
          root.actionStatusIsError = true
          root.actionStatusText = out || "Failed to inspect .xpv4 index"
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
    contentWidth: panel.fittedContentWidth(Style.space(450))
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
              text: "BF16 Lossless · XPv4 Exact Pruning · XENO-OS VFS"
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
            text: "XENO-OS & CODEC TELEMETRY"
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
              text: "xenocodec"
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
              text: "XENO-OS VFS"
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
              text: "Inspect .xpv4"
              iconText: "󰆼"
              bordered: true
              focusable: true
              foreground: root.contentForeground
              accent: root.accentColor
              fontFamily: root.contentFontFamily
              tooltipText: "Inspect XPV4MMAP header on disk"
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
