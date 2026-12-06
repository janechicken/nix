import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.SystemTray

// Pop-out system tray for the 32px Waybar: the bar carries no tray and no
// inline drawer (see modules/hyprland-home.nix, `custom/tray`), it just runs
// `liquid-glass-tray-toggle`, which IPC-calls toggle() on this Scope.
//
// The popup is a compact, icon-only pill of 30x30 buttons wrapped into at most
// five columns, anchored under the top-left of the bar. It lives in a
// full-screen, transparent Overlay-layer surface on the focused monitor, so a
// click anywhere outside the pill dismisses it. `visible: root.open` unmaps
// that layer surface entirely while closed, so it never swallows input when
// idle, and no `mask` is set: the whole surface stays clickable while open.
// Hyprland blurs the pill through the `quickshell-tray` namespace (layer rule
// `liquid-glass-layers`).
//
// Item menus go through SystemTrayItem.display(), which builds a Qt platform
// menu: that needs the shell to run in QApplication mode, i.e. the
// `//@ pragma UseQApplication` at the top of shell.qml.
Scope {
  id: root

  property bool open: false

  // `quickshell ipc -p <shell.qml> call tray toggle|showTray|hideTray`
  // The setters are not called `show`/`hide` alone: `show` is a subcommand of
  // `quickshell ipc` itself, so the CLI swallows `call tray show` and just
  // lists the target's functions instead of calling it.
  IpcHandler {
    target: "tray"

    function toggle(): void {
      root.open = !root.open;
    }
    function showTray(): void {
      root.open = true;
    }
    function hideTray(): void {
      root.open = false;
    }
  }

  // The tray follows the focused monitor, so it pops out under the bar the
  // user just clicked (Waybar runs one bar instance per monitor).
  readonly property ShellScreen focusedScreen: {
    const fm = Hyprland.focusedMonitor;
    const screens = Quickshell.screens;
    if (fm) {
      for (const s of screens)
        if (s.name === fm.name)
          return s;
    }
    return screens.length > 0 ? screens[0] : null;
  }

  PanelWindow {
    id: popupWin

    visible: root.open
    screen: root.focusedScreen

    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.namespace: "quickshell-tray"
    // OnDemand: no keyboard grab while closed, and the surface may take focus
    // once clicked, so Escape closes the pill instead of leaking to the
    // window below.
    WlrLayershell.keyboardFocus: root.open ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None

    // Clicking the backdrop (anywhere outside the pill) dismisses the popup.
    MouseArea {
      anchors.fill: parent
      onClicked: root.open = false
    }

    Item {
      anchors.fill: parent
      focus: root.open
      Keys.onEscapePressed: root.open = false

      // Directly under the top-left corner of the 32px bar; the pill sizes
      // itself to its icons.
      Rectangle {
        id: card
        x: 6
        y: 36
        width: Math.max(contentCol.implicitWidth, 1) + 12
        height: Math.max(contentCol.implicitHeight, 1) + 12
        radius: 6
        color: "#f0141414"
        border.width: 1
        border.color: "#2a2a2a"

        // Swallows clicks on the pill's own padding, so they do not fall
        // through to the dismissing backdrop below.
        MouseArea {
          anchors.fill: parent
        }

        ColumnLayout {
          id: contentCol
          anchors.centerIn: parent
          spacing: 4

          GridLayout {
            id: contentGrid
            Layout.alignment: Qt.AlignHCenter
            visible: trayRepeater.count > 0
            columnSpacing: 4
            rowSpacing: 4
            // Icon-only pill: one row, wrapping into up to five columns.
            columns: Math.min(Math.max(trayRepeater.count, 1), 5)

            Repeater {
              id: trayRepeater
              model: SystemTray.items

              delegate: Rectangle {
                id: cell
                required property SystemTrayItem modelData
                required property int index

                implicitWidth: 30
                implicitHeight: 30
                radius: 5
                color: hover.containsMouse ? "#262626" : "transparent"

                Image {
                  anchors.centerIn: parent
                  source: cell.modelData.icon
                  sourceSize: Qt.size(18, 18)
                  width: 18
                  height: 18
                  fillMode: Image.PreserveAspectFit
                  smooth: true
                }

                MouseArea {
                  id: hover
                  anchors.fill: parent
                  hoverEnabled: true
                  acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton

                  // Anchor point for the item's menu, in window coordinates.
                  function menuAt(mouse) {
                    const pos = hover.mapToItem(null, mouse.x, mouse.y);
                    return [Math.round(pos.x), Math.round(pos.y)];
                  }

                  onClicked: mouse => {
                    const item = cell.modelData;
                    if (mouse.button === Qt.LeftButton) {
                      // `onlyMenu` items have nothing to activate, so their
                      // menu is the only sensible action for a left click.
                      if (item.onlyMenu) {
                        const p = menuAt(mouse);
                        item.display(popupWin, p[0], p[1]);
                      } else {
                        item.activate();
                        root.open = false;
                      }
                    } else if (mouse.button === Qt.RightButton) {
                      if (item.hasMenu) {
                        const p = menuAt(mouse);
                        item.display(popupWin, p[0], p[1]);
                      } else {
                        item.secondaryActivate();
                      }
                    } else if (mouse.button === Qt.MiddleButton) {
                      item.secondaryActivate();
                    }
                  }
                }
              }
            }
          }

          Text {
            id: emptyLabel
            visible: trayRepeater.count === 0
            Layout.alignment: Qt.AlignHCenter
            text: "empty"
            font.family: "JetBrainsMono Nerd Font"
            font.pixelSize: 11
            color: "#777777"
          }
        }
      }
    }
  }
}
