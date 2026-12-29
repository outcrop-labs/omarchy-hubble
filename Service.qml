import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons

Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string homeDir: Quickshell.env("HOME")
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (homeDir + "/.local/state")) + "/omarchy"
  readonly property string statePath: stateDir + "/hubble-wallpapers.json"
  readonly property string indexerBin: localPath(Qt.resolvedUrl("bin/hubble-wallpaper-index"))
  readonly property string stateIoBin: localPath(Qt.resolvedUrl("bin/hubble-state-io"))

  // Hard bounds to protect omarchy-shell memory and responsiveness
  readonly property int maxStateBytes: 262144       // 256 KiB
  readonly property int maxIndexBytes: 1048576      // 1 MiB
  readonly property int maxCatalogItems: 2000
  readonly property int maxHistoryEntries: 512
  readonly property int scanTimeoutMs: 8000         // 8s watchdog against stalled mounts
  readonly property int stateIoTimeoutMs: 5000      // 5s watchdog for state read/write

  // User-configurable settings (synced from BarWidget shell.json settings & persisted state)
  property string configuredWallpaperDir: ""
  property string configuredCreditsDir: ""
  property bool enabled: true
  property int intervalSec: 300         // per-monitor rotation interval (default 5 min)
  property int crossfadeMs: 3200        // slow 3.2s cinematic crossfade
  property int cooldownMs: 600000       // strict 10-minute cross-monitor cooldown
  property string fitMode: "crop"       // "crop" (PreserveAspectCrop edge-to-edge) | "fit" (PreserveAspectFit on #000)

  // Live catalog & per-monitor state
  property var catalog: []
  readonly property int catalogCount: catalog ? catalog.length : 0
  property var activeByMonitor: ({})    // screenName -> { path, title, description, url, collection, shownAt }
  property var lastShownAt: ({})        // path -> epoch ms last visible on ANY monitor
  property var monitorCards: []         // reactive array for BarWidget popup
  property int nextRotateCursor: 0
  property bool stateLoaded: false
  property bool initialAssignDone: false
  property int tickCounter: 0

  function localPath(url) {
    var value = String(url || "")
    if (value.indexOf("file://") === 0) value = value.slice(7)
    try {
      return decodeURIComponent(value)
    } catch (error) {
      return value
    }
  }

  function applyWidgetSettings(cfg) {
    if (!cfg || typeof cfg !== "object") return
    var changed = false
    if (typeof cfg.wallpaperDir === "string" && cfg.wallpaperDir !== configuredWallpaperDir) {
      configuredWallpaperDir = cfg.wallpaperDir
      changed = true
    }
    if (typeof cfg.creditsDir === "string" && cfg.creditsDir !== configuredCreditsDir) {
      configuredCreditsDir = cfg.creditsDir
      changed = true
    }
    if (typeof cfg.crossfadeMs === "number" && cfg.crossfadeMs >= 200 && cfg.crossfadeMs <= 10000) {
      crossfadeMs = Math.round(cfg.crossfadeMs)
    }
    if (typeof cfg.cooldownMinutes === "number" && cfg.cooldownMinutes >= 0 && cfg.cooldownMinutes <= 120) {
      cooldownMs = Math.round(cfg.cooldownMinutes * 60000)
    }
    if (changed && stateLoaded) refreshCatalog(false)
  }

  function screenFriendlyName(scr) {
    if (!scr) return "Display"
    var name = String(scr.name || "Display")
    var dpr = Number(scr.devicePixelRatio || 1)
    var w = Math.round(Number(scr.width || 0) * dpr)
    var h = Math.round(Number(scr.height || 0) * dpr)
    if (w > 0 && h > 0) {
      var orient = h > w ? " · Portrait" : ""
      return name + " · " + w + "×" + h + orient
    }
    return name
  }

  function orderedScreens() {
    var list = []
    var screens = Quickshell.screens
    for (var i = 0; i < screens.length; i++) list.push(screens[i])
    list.sort(function(a, b) {
      var ax = (a && a.x !== undefined) ? a.x : 0
      var bx = (b && b.x !== undefined) ? b.x : 0
      if (ax !== bx) return ax - bx
      var ay = (a && a.y !== undefined) ? a.y : 0
      var by = (b && b.y !== undefined) ? b.y : 0
      if (ay !== by) return ay - by
      return String((a && a.name) || "").localeCompare(String((b && b.name) || ""))
    })
    return list
  }

  function pruneDisconnectedMonitors() {
    var screens = orderedScreens()
    var connected = ({})
    for (var i = 0; i < screens.length; i++) {
      var sname = String(screens[i].name || ("display-" + i))
      connected[sname] = true
    }
    var changed = false
    var nextMap = ({})
    var now = Date.now()
    for (var key in activeByMonitor) {
      if (connected[key]) {
        nextMap[key] = activeByMonitor[key]
      } else {
        var prev = activeByMonitor[key]
        if (prev && prev.path) lastShownAt[prev.path] = now
        changed = true
      }
    }
    if (changed) {
      activeByMonitor = nextMap
      if (screens.length > 0) nextRotateCursor = nextRotateCursor % screens.length
      else nextRotateCursor = 0
      scheduleSaveState()
    }
  }

  function rebuildMonitorCards() {
    var screens = orderedScreens()
    var cards = []
    for (var i = 0; i < screens.length; i++) {
      var scr = screens[i]
      var sname = String(scr.name || ("display-" + i))
      var item = activeByMonitor[sname] || null
      cards.push({
        screenName: sname,
        label: screenFriendlyName(scr),
        title: item ? String(item.title || "") : "",
        description: item ? String(item.description || "") : "",
        url: item ? String(item.url || "") : "",
        collection: item ? String(item.collection || "") : "",
        path: item ? String(item.path || "") : ""
      })
    }
    monitorCards = cards
  }

  function isSafeHubbleUrl(url) {
    return /^https:\/\/(esahubble\.org|esawebb\.org|science\.nasa\.gov)\/[A-Za-z0-9_\/.%-]+$/.test(String(url || ""))
  }

  function openUrl(url) {
    var clean = String(url || "").trim()
    if (!isSafeHubbleUrl(clean)) return
    if (openUrlProc.running) return
    openUrlProc.command = ["xdg-open", clean]
    openUrlProc.running = true
  }

  function pruneOldHistory(now) {
    var cutoff = now - Math.max(cooldownMs * 2, 1200000)
    var kept = []
    for (var p in lastShownAt) {
      var ts = Number(lastShownAt[p] || 0)
      if (ts >= cutoff) kept.push({ path: p, ts: ts })
    }
    if (kept.length > maxHistoryEntries) {
      kept.sort(function(a, b) { return b.ts - a.ts })
      kept = kept.slice(0, maxHistoryEntries)
    }
    var keep = ({})
    for (var i = 0; i < kept.length; i++) keep[kept[i].path] = kept[i].ts
    lastShownAt = keep
  }

  // Pick a wallpaper for screenName honoring:
  // 1) Never show the same image on two monitors simultaneously.
  // 2) Never repeat any image that was active on ANY monitor within cooldownMs (default 10 minutes).
  // 3) If pool is temporarily smaller than needed for cooldown, pick the least-recently-shown
  //    image that isn't currently displayed on another monitor.
  function pickNextFor(screenName) {
    if (!catalog || catalog.length === 0) return null
    pruneDisconnectedMonitors()
    var now = Date.now()
    pruneOldHistory(now)

    var visiblePaths = ({})
    for (var m in activeByMonitor) {
      var cur = activeByMonitor[m]
      if (cur && cur.path) {
        visiblePaths[cur.path] = true
        lastShownAt[cur.path] = now
      }
    }

    var tier1 = []
    var tier2 = []
    for (var i = 0; i < catalog.length; i++) {
      var item = catalog[i]
      if (!item || !item.path) continue
      if (visiblePaths[item.path]) continue
      var seen = Number(lastShownAt[item.path] || 0)
      if ((now - seen) >= cooldownMs) {
        tier1.push(item)
      } else {
        tier2.push({ item: item, seen: seen })
      }
    }

    if (tier1.length > 0) {
      return tier1[Math.floor(Math.random() * tier1.length)]
    }
    if (tier2.length > 0) {
      tier2.sort(function(a, b) { return a.seen - b.seen })
      return tier2[0].item
    }
    return catalog[0]
  }

  function assignMonitor(screenName, item) {
    if (!screenName || !item || !item.path) return
    var now = Date.now()
    var prev = activeByMonitor[screenName]
    if (prev && prev.path) {
      lastShownAt[prev.path] = now
    }
    lastShownAt[item.path] = now

    var nextMap = Object.assign({}, activeByMonitor)
    nextMap[screenName] = Object.assign({}, item, { shownAt: now })
    activeByMonitor = nextMap
    rebuildMonitorCards()
    scheduleSaveState()
  }

  function advanceMonitor(screenName) {
    if (!enabled) {
      setEnabled(true)
      return
    }
    var picked = pickNextFor(screenName)
    if (picked) assignMonitor(screenName, picked)
  }

  function ensureAllMonitorsAssigned(forceShuffle) {
    if (!catalog || catalog.length === 0) return
    var screens = orderedScreens()
    for (var i = 0; i < screens.length; i++) {
      var sname = String(screens[i].name || ("display-" + i))
      if (forceShuffle || !activeByMonitor[sname] || !activeByMonitor[sname].path) {
        var picked = pickNextFor(sname)
        if (picked) assignMonitor(sname, picked)
      }
    }
    initialAssignDone = true
    rebuildMonitorCards()
  }

  function shuffleAll() {
    if (!enabled) setEnabled(true)
    refreshCatalog(true)
  }

  function setEnabled(val) {
    var next = Boolean(val)
    if (enabled === next) return
    enabled = next
    if (enabled) {
      if (catalogCount === 0) refreshCatalog(false)
      else ensureAllMonitorsAssigned(false)
    }
    scheduleSaveState()
  }

  function toggleEnabled() {
    setEnabled(!enabled)
  }

  function setIntervalSec(secs) {
    var clamped = Math.max(30, Math.min(3600, Math.round(Number(secs) || 300)))
    if (intervalSec === clamped) return
    intervalSec = clamped
    scheduleSaveState()
  }

  function setFitMode(mode) {
    var clean = (mode === "fit") ? "fit" : "crop"
    if (fitMode === clean) return
    fitMode = clean
    scheduleSaveState()
  }

  function toggleFitMode() {
    setFitMode(fitMode === "crop" ? "fit" : "crop")
  }

  property bool pendingShuffleAfterScan: false

  function refreshCatalog(shuffleAfter) {
    if (shuffleAfter) pendingShuffleAfterScan = true
    if (scanProc.running) return
    var cmd = ["python3", indexerBin]
    if (configuredWallpaperDir) {
      cmd.push("--wallpaper-dir")
      cmd.push(configuredWallpaperDir)
    }
    if (configuredCreditsDir) {
      cmd.push("--credits-dir")
      cmd.push(configuredCreditsDir)
    }
    scanProc.command = cmd
    scanProc.running = true
    scanTimeout.restart()
  }

  function scheduleSaveState() {
    saveDebounce.restart()
  }

  function persistStateNow() {
    if (saveProc.running) {
      saveDebounce.restart()
      return
    }
    pruneOldHistory(Date.now())
    var payload = JSON.stringify({
      enabled: enabled,
      intervalSec: intervalSec,
      fitMode: fitMode,
      lastShownAt: lastShownAt
    })
    if (payload.length > maxStateBytes) return
    saveProc.payload = payload
    saveProc.stdinEnabled = true
    saveProc.command = ["python3", stateIoBin, "write", statePath]
    saveProc.running = true
    saveTimeout.restart()
  }

  Component.onCompleted: {
    loadStateProc.command = ["python3", stateIoBin, "read", statePath]
    loadStateProc.running = true
    loadStateTimeout.restart()
  }

  Connections {
    target: Quickshell
    function onScreensChanged() {
      root.pruneDisconnectedMonitors()
      root.rebuildMonitorCards()
      if (root.enabled && root.catalogCount > 0) root.ensureAllMonitorsAssigned(false)
    }
  }

  // Staggered per-monitor rotation timer (scales cleanly from 1 to N monitors)
  Timer {
    id: rotateTimer
    readonly property int screenCount: Math.max(1, Quickshell.screens.length)
    readonly property int minStepMs: Math.max(5000, root.crossfadeMs + 1500)
    interval: Math.max(minStepMs, Math.round((root.intervalSec * 1000) / screenCount))
    repeat: true
    running: root.enabled && root.catalogCount > 0 && Quickshell.screens.length > 0
    onTriggered: {
      root.tickCounter += 1
      if (root.tickCounter % Math.max(3, screenCount * 2) === 0) {
        root.refreshCatalog(false)
      }
      root.pruneDisconnectedMonitors()
      var screens = root.orderedScreens()
      if (screens.length === 0) return
      var idx = root.nextRotateCursor % screens.length
      root.nextRotateCursor = (idx + 1) % screens.length
      var sname = String(screens[idx].name || ("display-" + idx))
      root.advanceMonitor(sname)
    }
  }

  Timer {
    id: saveDebounce
    interval: 400
    repeat: false
    onTriggered: root.persistStateNow()
  }

  Timer {
    id: scanTimeout
    interval: root.scanTimeoutMs
    repeat: false
    onTriggered: {
      if (scanProc.running) {
        console.warn("outcrop.hubble: wallpaper index timed out; terminating scan")
        scanProc.running = false
        root.pendingShuffleAfterScan = false
      }
    }
  }

  Timer {
    id: loadStateTimeout
    interval: root.stateIoTimeoutMs
    repeat: false
    onTriggered: {
      if (loadStateProc.running) {
        console.warn("outcrop.hubble: state read timed out; using defaults")
        loadStateProc.running = false
        if (!root.stateLoaded) {
          root.stateLoaded = true
          root.refreshCatalog(false)
        }
      }
    }
  }

  Timer {
    id: saveTimeout
    interval: root.stateIoTimeoutMs
    repeat: false
    onTriggered: {
      if (saveProc.running) {
        console.warn("outcrop.hubble: state write timed out; terminating helper")
        saveProc.running = false
      }
    }
  }

  Process {
    id: loadStateProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (!root) return
        if (loadStateTimeout) loadStateTimeout.stop()
        var raw = String(text || "").trim()
        if (raw.length > 0 && raw.length <= root.maxStateBytes && raw.charAt(0) === "{") {
          try {
            var st = JSON.parse(raw)
            if (typeof st.enabled === "boolean") root.enabled = st.enabled
            if (typeof st.intervalSec === "number" && st.intervalSec >= 30 && st.intervalSec <= 3600)
              root.intervalSec = Math.round(st.intervalSec)
            if (st.fitMode === "fit" || st.fitMode === "crop") root.fitMode = st.fitMode
            if (st.lastShownAt && typeof st.lastShownAt === "object") {
              var cleanHist = ({})
              var count = 0
              for (var k in st.lastShownAt) {
                if (count >= root.maxHistoryEntries) break
                var ts = Number(st.lastShownAt[k])
                if (isFinite(ts) && ts > 0) {
                  cleanHist[String(k)] = ts
                  count += 1
                }
              }
              root.lastShownAt = cleanHist
            }
          } catch (e) {}
        }
        root.stateLoaded = true
        root.refreshCatalog(false)
      }
    }
    onExited: function(code) {
      if (!root) return
      if (loadStateTimeout) loadStateTimeout.stop()
      if (!root.stateLoaded) {
        root.stateLoaded = true
        root.refreshCatalog(false)
      }
    }
  }

  Process {
    id: scanProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (!root) return
        if (scanTimeout) scanTimeout.stop()
        var raw = String(text || "").trim()
        var doShuffle = root.pendingShuffleAfterScan
        root.pendingShuffleAfterScan = false
        if (raw.length > 0 && raw.length <= root.maxIndexBytes && raw.charAt(0) === "{") {
          try {
            var parsed = JSON.parse(raw)
            if (Array.isArray(parsed.items)) {
              root.catalog = parsed.items.slice(0, root.maxCatalogItems)
            }
          } catch (e) {}
        }
        if (root.enabled && root.catalogCount > 0) {
          root.ensureAllMonitorsAssigned(doShuffle)
        } else {
          root.rebuildMonitorCards()
        }
      }
    }
    onExited: function(code) {
      if (scanTimeout) scanTimeout.stop()
    }
  }

  Process {
    id: saveProc
    property string payload: ""
    onStarted: {
      if (stdinEnabled) {
        write(payload)
        payload = ""
        stdinEnabled = false
      }
    }
    onExited: function(code) {
      payload = ""
      if (saveTimeout) saveTimeout.stop()
    }
  }
  Process { id: openUrlProc }

  // Per-monitor double-buffered slow-crossfade wallpaper surfaces
  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: wpWindow
      required property var modelData

      readonly property string screenName: String(modelData && modelData.name ? modelData.name : "")
      readonly property var activeItem: root.activeByMonitor[screenName] || null
      readonly property string targetPath: (root.enabled && activeItem && activeItem.path) ? String(activeItem.path) : ""
      readonly property int decodeW: Math.max(640, Math.round((modelData ? modelData.width : 1920) * (modelData ? modelData.devicePixelRatio : 1)))
      readonly property int decodeH: Math.max(360, Math.round((modelData ? modelData.height : 1080) * (modelData ? modelData.devicePixelRatio : 1)))
      // Cap at 4096px so 5K/6K+ HiDPI displays stay crisp without excessive GPU texture RAM
      readonly property int decodeEdge: Math.min(4096, Math.max(decodeW, decodeH))

      screen: modelData
      visible: root.enabled || bgRoot.opacity > 0.001
      color: "transparent"
      anchors { top: true; bottom: true; left: true; right: true }
      exclusionMode: ExclusionMode.Ignore
      WlrLayershell.namespace: "outcrop-hubble-wallpaper"
      WlrLayershell.layer: WlrLayer.Bottom
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
      mask: Region {}

      Item {
        id: bgRoot
        anchors.fill: parent
        opacity: root.enabled ? 1.0 : 0.0

        Behavior on opacity {
          NumberAnimation {
            duration: Style.duration(650)
            easing.type: Easing.OutCubic
          }
        }

        Rectangle {
          anchors.fill: parent
          color: "#000000"
        }

        property int activeSlot: 0
        property string displayedPath: ""
        property string pendingPath: ""

        function fileUrlFor(path) {
          if (!path) return ""
          return Util.fileUrl(path)
        }

        function queuePath(path) {
          if (!path) return
          if (path === displayedPath && pendingPath === "") return
          if (path === pendingPath) return

          if (!displayedPath) {
            pendingPath = ""
            displayedPath = path
            activeSlot = 0
            fadeInA.stop()
            fadeInB.stop()
            imgB.source = ""
            imgB.opacity = 0
            imgA.opacity = 1
            imgA.source = fileUrlFor(path)
            return
          }

          pendingPath = path
          if (activeSlot === 0) {
            fadeInB.stop()
            imgB.opacity = 0
            imgB.source = fileUrlFor(path)
            if (imgB.status === Image.Ready) startFadeToB()
          } else {
            fadeInA.stop()
            imgA.opacity = 0
            imgA.source = fileUrlFor(path)
            if (imgA.status === Image.Ready) startFadeToA()
          }
        }

        function startFadeToB() {
          if (pendingPath === "" || activeSlot !== 0) return
          fadeInB.restart()
        }

        function startFadeToA() {
          if (pendingPath === "" || activeSlot !== 1) return
          fadeInA.restart()
        }

        onOpacityChanged: {
          if (opacity <= 0.001 && !root.enabled) {
            fadeInA.stop()
            fadeInB.stop()
            imgA.source = ""
            imgB.source = ""
            displayedPath = ""
            pendingPath = ""
          }
        }

        Connections {
          target: wpWindow
          function onTargetPathChanged() {
            if (wpWindow.targetPath) bgRoot.queuePath(wpWindow.targetPath)
          }
        }

        Component.onCompleted: {
          if (wpWindow.targetPath) bgRoot.queuePath(wpWindow.targetPath)
        }

        Image {
          id: imgA
          anchors.fill: parent
          z: bgRoot.activeSlot === 0 ? 1 : 2
          opacity: 1
          clip: true
          asynchronous: true
          cache: false
          smooth: true
          mipmap: true
          fillMode: root.fitMode === "crop" ? Image.PreserveAspectCrop : Image.PreserveAspectFit
          sourceSize.width: wpWindow.decodeEdge
          sourceSize.height: wpWindow.decodeEdge
          onStatusChanged: {
            if (status === Image.Ready && bgRoot.activeSlot === 1 && bgRoot.pendingPath !== "") {
              bgRoot.startFadeToA()
            }
          }
        }

        Image {
          id: imgB
          anchors.fill: parent
          z: bgRoot.activeSlot === 1 ? 1 : 2
          opacity: 0
          clip: true
          asynchronous: true
          cache: false
          smooth: true
          mipmap: true
          fillMode: root.fitMode === "crop" ? Image.PreserveAspectCrop : Image.PreserveAspectFit
          sourceSize.width: wpWindow.decodeEdge
          sourceSize.height: wpWindow.decodeEdge
          onStatusChanged: {
            if (status === Image.Ready && bgRoot.activeSlot === 0 && bgRoot.pendingPath !== "") {
              bgRoot.startFadeToB()
            }
          }
        }

        NumberAnimation {
          id: fadeInB
          target: imgB
          property: "opacity"
          from: 0
          to: 1
          duration: Style.duration(root.crossfadeMs)
          easing.type: Easing.InOutSine
          onFinished: {
            bgRoot.activeSlot = 1
            bgRoot.displayedPath = bgRoot.pendingPath
            bgRoot.pendingPath = ""
            imgA.opacity = 0
            imgA.source = ""
          }
        }

        NumberAnimation {
          id: fadeInA
          target: imgA
          property: "opacity"
          from: 0
          to: 1
          duration: Style.duration(root.crossfadeMs)
          easing.type: Easing.InOutSine
          onFinished: {
            bgRoot.activeSlot = 0
            bgRoot.displayedPath = bgRoot.pendingPath
            bgRoot.pendingPath = ""
            imgB.opacity = 0
            imgB.source = ""
          }
        }
      }
    }
  }
}
