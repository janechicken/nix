// Tray item menus are Qt platform menus (`SystemTrayItem.display()`), which
// only exist when quickshell runs as a QApplication.
//@ pragma UseQApplication
import QtQuick
import Quickshell
import "./effects"

// Entry point of the liquid-glass Quickshell overlays: just the pop-out system
// tray. Waybar's `custom/tray` runs `liquid-glass-tray-toggle`, which
// IPC-calls the `tray` target on effects/TrayPopup.qml; the tray's layer
// surface only exists while the card is open.
ShellRoot {
  TrayPopup {}
}
