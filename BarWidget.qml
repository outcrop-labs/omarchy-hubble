import QtQuick
import QtQuick.Layouts
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Panel {
  id: root
  moduleName: "outcrop.hubble"
  ipcTarget: ""
  manageIpc: false
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // Preview fallbacks for `omarchy agent look plugin` when no live service is injected
  property bool previewEnabled: true
  property int previewCount: 100
  property int previewIntervalSec: 300
  property string previewFitMode: "crop"
  property var previewCards: [
    {
      screenName: "DP-1",
      label: "DP-1 · 3840×2160",
      title: "Hubble mosaic of the majestic Sombrero Galaxy",
      description: "One of the most famous spiral galaxies in the night sky, seen nearly edge-on with a luminous central bulge and crisp dark dust lane.",
      url: "https://esahubble.org/images/opo0328a/",
      collection: "ESA/Hubble Top 100"
    },
    {
      screenName: "DP-2",
      label: "DP-2 · 3440×1440",
      title: "Star birth in the extreme",
      description: "A 50-light-year-wide panoramic view of the tumultuous Carina Nebula sculpted by ferocious stellar winds and ultraviolet radiation.",
      url: "https://esahubble.org/images/heic0707a/",
      collection: "ESA/Hubble Top 100"
    }
  ]

  readonly property var svc: root.bar && root.bar.shell && typeof root.bar.shell.serviceFor === "function"
    ? root.bar.shell.serviceFor("outcrop.hubble") : null

  readonly property bool isEnabled: svc ? svc.enabled : previewEnabled
  readonly property int photoCount: svc ? svc.catalogCount : previewCount
  readonly property int currentIntervalSec: svc ? svc.intervalSec : previewIntervalSec
  readonly property string currentFitMode: svc ? svc.fitMode : previewFitMode
  readonly property int cooldownMinutes: svc ? Math.round(svc.cooldownMs / 60000) : 10
  readonly property var cards: svc ? svc.monitorCards : previewCards

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  onSvcChanged: {
    if (svc && root.settings) svc.applyWidgetSettings(root.settings)
  }

  onSettingsChanged: {
    if (svc && root.settings) svc.applyWidgetSettings(root.settings)
  }

  function toggleWallpapers() {
    if (svc) svc.toggleEnabled()
    else previewEnabled = !previewEnabled
  }

  function shuffleAll() {
    if (svc) svc.shuffleAll()
  }

  function nextOnMonitor(screenName) {
    if (svc) svc.advanceMonitor(screenName)
  }

  function setCadence(secs) {
    if (svc) svc.setIntervalSec(secs)
    else previewIntervalSec = secs
  }

  function setFraming(mode) {
    if (svc) svc.setFitMode(mode)
    else previewFitMode = mode
  }

  function openLearnMore(url) {
    if (svc) svc.openUrl(url)
    root.close()
  }

  function currentTooltip() {
    if (isEnabled) {
      var n = Math.max(1, cards.length)
      return strings.tn("tooltip.on", n).arg(Commons.I18n.formatNumber(n))
    }
    return strings.t("tooltip.off")
  }

  onOpenedChanged: {
    if (opened && svc) {
      svc.rebuildMonitorCards()
      svc.refreshCatalog(false)
    }
  }

  component PillButton: Rectangle {
    id: pill
    property string label: ""
    property bool selected: false
    signal clicked()

    implicitHeight: Style.space(24)
    implicitWidth: pillText.implicitWidth + Style.space(16)
    radius: Style.cornerRadius
    color: selected
      ? Commons.Color.accent
      : (pillArea.containsMouse ? Qt.alpha(Commons.Color.popups.text, 0.14) : Qt.alpha(Commons.Color.popups.text, 0.07))

    Behavior on color { ColorAnimation { duration: Style.duration(120) } }

    Text {
      id: pillText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: pill.label
      color: pill.selected ? Commons.Color.background : Commons.Color.popups.text
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.bold: pill.selected
    }

    MouseArea {
      id: pillArea
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: pill.clicked()
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "\u{F0B4E}"
    active: root.isEnabled
    dimmed: !root.isEnabled
    activeColor: Commons.Color.accent
    tooltipText: root.currentTooltip()
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.toggleWallpapers()
      } else {
        root.toggle()
      }
    }
  }

  KeyboardPanel {
    id: popup
    anchorItem: button
    bar: root.bar
    owner: root
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: popup.fittedContentWidth(Style.space(400))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }
      onActivateRequested: root.toggleWallpapers()
      onTextKey: function(t) {
        if (t === "t" || t === "T") root.toggleWallpapers()
        else if (t === "s" || t === "S" || t === "n" || t === "N") root.shuffleAll()
      }

      ColumnLayout {
        id: column
        width: parent.width
        spacing: Style.space(10)

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(10)

          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(2)

            Text {
              textFormat: Text.PlainText
              text: strings.t("title")
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.subtitle
              font.bold: true
            }

            Text {
              textFormat: Text.PlainText
              text: root.photoCount > 0
                ? strings.tn("subtitle", root.photoCount).arg(Commons.I18n.formatNumber(root.photoCount))
                : strings.t("subtitle.empty")
              color: Commons.Color.popups.text
              opacity: 0.65
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }
          }

          ToggleSwitch {
            checked: root.isEnabled
            onToggled: root.toggleWallpapers()
          }
        }

        PanelSeparator { Layout.fillWidth: true }

        Text {
          textFormat: Text.PlainText
          text: strings.t("section.controls")
          color: Commons.Color.popups.text
          opacity: 0.5
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)

          Text {
            textFormat: Text.PlainText
            text: strings.t("label.cadence")
            color: Commons.Color.popups.text
            opacity: 0.7
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }

          Item { Layout.fillWidth: true }

          Repeater {
            model: [
              { label: "1m", secs: 60 },
              { label: "3m", secs: 180 },
              { label: "5m", secs: 300 },
              { label: "10m", secs: 600 }
            ]
            delegate: PillButton {
              required property var modelData
              label: modelData.label
              selected: root.currentIntervalSec === modelData.secs
              onClicked: root.setCadence(modelData.secs)
            }
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)

          Text {
            textFormat: Text.PlainText
            text: strings.t("label.framing")
            color: Commons.Color.popups.text
            opacity: 0.7
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }

          PillButton {
            label: strings.t("framing.crop")
            selected: root.currentFitMode === "crop"
            onClicked: root.setFraming("crop")
          }

          PillButton {
            label: strings.t("framing.fit")
            selected: root.currentFitMode === "fit"
            onClicked: root.setFraming("fit")
          }

          Item { Layout.fillWidth: true }

          PillButton {
            label: "\u{F049F}  " + strings.tn("action.shuffle", Math.max(1, root.cards.length))
            selected: false
            onClicked: root.shuffleAll()
          }
        }

        PanelSeparator { Layout.fillWidth: true }

        Text {
          textFormat: Text.PlainText
          text: strings.t("section.monitors")
          color: Commons.Color.popups.text
          opacity: 0.5
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: true
        }

        Text {
          visible: !root.isEnabled
          Layout.fillWidth: true
          wrapMode: Text.WordWrap
          textFormat: Text.PlainText
          text: strings.t("status.off")
          color: Commons.Color.popups.text
          opacity: 0.7
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        // Scrollable card container so 1..3 monitors fit naturally and 4+ monitors never overflow the screen
        Flickable {
          visible: root.isEnabled && root.cards.length > 0
          Layout.fillWidth: true
          Layout.preferredHeight: Math.min(cardsCol.implicitHeight, Style.space(480))
          contentWidth: width
          contentHeight: cardsCol.implicitHeight
          clip: true
          interactive: contentHeight > height
          boundsBehavior: Flickable.StopAtBounds

          ColumnLayout {
            id: cardsCol
            width: parent.width
            spacing: Style.space(8)

            Repeater {
              model: root.isEnabled ? root.cards : []

              delegate: Rectangle {
                id: monCard
                required property var modelData
                Layout.fillWidth: true
                implicitHeight: cardCol.implicitHeight + Style.space(16)
                radius: Style.cornerRadius
                color: Qt.alpha(Commons.Color.popups.text, 0.05)
                border.width: 1
                border.color: Qt.alpha(Commons.Color.popups.text, 0.09)

                ColumnLayout {
                  id: cardCol
                  anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    margins: Style.space(8)
                  }
                  spacing: Style.space(4)

                  RowLayout {
                    Layout.fillWidth: true
                    spacing: Style.space(6)

                    Text {
                      Layout.fillWidth: true
                      elide: Text.ElideRight
                      textFormat: Text.PlainText
                      text: "\u{F0379}  " + String(monCard.modelData.label || "")
                      color: Commons.Color.accent
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      font.bold: true
                    }

                    PillButton {
                      label: strings.t("action.next") + " \u{F04AD}"
                      onClicked: root.nextOnMonitor(monCard.modelData.screenName)
                    }
                  }

                  Text {
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: monCard.modelData.title ? String(monCard.modelData.title) : strings.t("status.loading")
                    color: Commons.Color.popups.text
                    font.family: Style.font.family
                    font.pixelSize: Style.font.body
                    font.bold: true
                  }

                  Text {
                    visible: Boolean(monCard.modelData.description)
                    Layout.fillWidth: true
                    wrapMode: Text.WordWrap
                    maximumLineCount: 3
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: String(monCard.modelData.description || "")
                    color: Commons.Color.popups.text
                    opacity: 0.72
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                  }

                  Item {
                    visible: Boolean(monCard.modelData.url)
                    Layout.fillWidth: true
                    implicitHeight: linkText.implicitHeight + Style.space(4)

                    Text {
                      id: linkText
                      anchors.verticalCenter: parent.verticalCenter
                      textFormat: Text.PlainText
                      text: strings.t("action.learnMore")
                      color: Commons.Color.accent
                      font.family: Style.font.family
                      font.pixelSize: Style.font.caption
                      font.underline: linkMouse.containsMouse
                    }

                    MouseArea {
                      id: linkMouse
                      anchors.fill: parent
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.openLearnMore(monCard.modelData.url)
                    }
                  }
                }
              }
            }
          }
        }

        Text {
          Layout.fillWidth: true
          textFormat: Text.PlainText
          text: strings.t("footer.cooldown").arg(Commons.I18n.formatNumber(root.cooldownMinutes))
          color: Commons.Color.popups.text
          opacity: 0.45
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }
    }
  }
}
