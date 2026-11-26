// Controller hand-back for Plasma Bigscreen (see ../../../../bluetooth.md, "Controller stops
// navigating while Jellyfin/Steam is open").
//
// plasma-bigscreen-inputhandler stops turning the controller into navigation whenever ANY other
// process has the controller open (auto-suppression), regardless of focus. So with Steam or
// Jellyfin merely running in the background, the home screen can't be navigated.
// Its D-Bus API has begin/endIgnoreSuppression (what the Home overlay uses while it is open).
// This script uses the same switch, driven by which window is active:
//   - home screen (desktop / Bigscreen shell window) active -> ignore suppression: controller
//     navigates Bigscreen. Re-asserted every 1.5 s, because the Home overlay calls
//     endIgnoreSuppression whenever it closes, and the flag is a single on/off.
//   - an app window active -> stop ignoring: the app gets the controller back.
// The KDE logout/power screen (ksmserver-logout-greeter) counts as home: it is Bigscreen's own UI and
// has no gamepad support of its own, so without this its buttons showed but could not be selected.
import QtQuick
import org.kde.kwin

Item {
    id: root

    readonly property string svc: "org.kde.plasma.bigscreen.inputhandler"

    function isHome(w) {
        return !w || w.desktopWindow || w.resourceClass === "plasmashell" || w.resourceClass === "org.kde.plasmashell" || w.resourceClass === "ksplashqml" || w.resourceClass === "ksmserver-logout-greeter" || w.resourceClass === "org.kde.ksmserver-logout-greeter";
    }

    function evaluate(w) {
        if (isHome(w)) {
            homeTimer.restart();
        } else {
            homeTimer.stop();
            keepTimer.stop();
            console.info("tv-controller-handback: app active (" + w.resourceClass + "), app owns the controller");
            endCall.call();
        }
    }

    DBusCall {
        id: beginCall
        service: root.svc
        path: "/InputHandler"
        dbusInterface: root.svc
        method: "beginIgnoreSuppression"
    }

    DBusCall {
        id: endCall
        service: root.svc
        path: "/InputHandler"
        dbusInterface: root.svc
        method: "endIgnoreSuppression"
    }

    // Small delay so the Home overlay's own endIgnoreSuppression (sent as it closes) lands first.
    Timer {
        id: homeTimer
        interval: 500
        onTriggered: {
            if (root.isHome(Workspace.activeWindow)) {
                console.info("tv-controller-handback: home screen active, controller navigates Bigscreen");
                beginCall.call();
                keepTimer.start();
            }
        }
    }

    Timer {
        id: keepTimer
        interval: 1500
        repeat: true
        onTriggered: {
            if (root.isHome(Workspace.activeWindow)) {
                beginCall.call();
            } else {
                stop();
            }
        }
    }

    Connections {
        target: Workspace
        function onWindowActivated(w) {
            root.evaluate(w);
        }
    }

    Component.onCompleted: evaluate(Workspace.activeWindow)
}
