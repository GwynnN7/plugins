pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Caelestia
import Caelestia.I18n
import qs.services

// Uses a phone as another monitor. Hyprland is given an output with nothing plugged into it, wayvnc
// shows that one, and the phone opens it in a VNC app through the adb link, so nothing is offered on
// the network. Off until it is turned on in the plugin's settings, and Hyprland only.
Singleton {
    id: root

    readonly property string output: "novae-phone"
    readonly property int port: 5917
    readonly property string runtime: Quickshell.env("XDG_RUNTIME_DIR") || ""
    readonly property string socket: `${runtime}/novae-phone.sock`

    readonly property bool enabled: PhoneSettings.values.secondScreen
    // Whether this is a session it can work in, and whether wayvnc is there. Adb is Scrcpy's to look for
    readonly property bool supported: runtime !== "" && !!Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE")
    property bool installed
    readonly property bool available: enabled && supported && installed && Scrcpy.available

    // The phone that is the monitor, or about to be, and whether it has got as far as showing it
    property string deviceId
    property bool ready
    // The adb serial it was started over
    property string serial
    property int modeWidth
    property int modeHeight

    function isRunning(id: string): bool {
        return deviceId !== "" && deviceId === id;
    }

    function toggle(id: string): void {
        if (isRunning(id))
            stop();
        else
            start(id);
    }

    function start(id: string): void {
        if (!available || deviceId !== "" || server.running || Scrcpy.isBusy(id))
            return;

        if (!Scrcpy.hasLink(id)) {
            Scrcpy.connect(id, () => root.start(id));
            return;
        }

        deviceId = id;
        ready = false;
        serial = Scrcpy.links[id].serial;
        Scrcpy.refreshScreenSize(id, () => {
            if (root.deviceId === id)
                root.addOutput(id);
        });
    }

    // The rule goes first, so the output is never seen at another size
    function addOutput(id: string): void {
        const size = Scrcpy.screenSizes[id];
        const long = size ? Math.max(size.width, size.height) : 1920;
        const short = size ? Math.min(size.width, size.height) : 1080;
        // On its side, in the phone's shape. A width that divides by 12 is whole at either scale
        modeHeight = Math.floor(Math.min(1080, short) / 12) * 12;
        modeWidth = Math.round(modeHeight * long / short / 12) * 12;

        Scrcpy.run(["hyprctl", "eval", root.rule()], () => {
            if (root.deviceId !== id)
                return;
            Scrcpy.run(["hyprctl", "output", "create", "headless", root.output], result => {
                if (root.deviceId !== id) {
                    root.removeOutput();
                    return;
                }
                if (result.exitCode !== 0 || !/^ok/.test(result.output.trim())) {
                    root.fail(result.output.trim() || result.error.trim());
                    return;
                }
                server.running = true;
                root.connectPhone(id);
            });
        });
    }

    function rule(): string {
        const side = ({
                left: "auto-left",
                above: "auto-up",
                below: "auto-down"
            })[PhoneSettings.values.secondScreenSide] ?? "auto-right";
        return `hl.monitor({ output = "${output}", mode = "${modeWidth}x${modeHeight}@60", position = "${side}", scale = ${modeHeight >= 1080 ? 1.5 : 1} })`;
    }

    // Lets the phone reach wayvnc once it is listening, then opens it there
    function connectPhone(id: string): void {
        const script = 'for i in $(seq 50); do [ -S "$2" ] && break; sleep 0.1; done; [ -S "$2" ] || exit 3; adb -s "$1" reverse "tcp:$3" "localfilesystem:$2" || exit 4; adb -s "$1" shell am start -a android.intent.action.VIEW -d "vnc://127.0.0.1:$3"';
        Scrcpy.run(["sh", "-c", script, "sh", serial, socket, String(port)], result => {
            if (root.deviceId !== id)
                return;

            // am says so in words, and may well exit with 0
            const said = `${result.output}\n${result.error}`;
            if (/unable to resolve Intent|No Activity found/i.test(said)) {
                root.fail(Tr.tr("Install a VNC app such as AVNC on it"));
                return;
            }
            if (result.exitCode !== 0 || result.timedOut || /^Error/m.test(said)) {
                root.fail(result.exitCode === 3 ? Tr.tr("wayvnc did not start") : result.error.trim() || Tr.tr("The phone did not respond"));
                return;
            }
            root.ready = true;
            watcher.running = true;
        }, 20000);
    }

    function fail(message: string): void {
        console.warn(lc, `Could not use ${deviceId} as a display: ${message}`);
        Toaster.toast(Tr.tr("Display not started"), message, "error", Toast.Error);
        stop();
    }

    function stop(): void {
        if (deviceId === "")
            return;

        deviceId = "";
        ready = false;
        serial = "";
        watcher.running = false;
        // Takes everything with it, see its script
        if (server.running)
            server.running = false;
        else
            removeOutput();
    }

    function removeOutput(): void {
        Quickshell.execDetached(["hyprctl", "output", "remove", output]);
    }

    onEnabledChanged: {
        if (!enabled)
            stop();
        else
            look.running = true;
    }

    Component.onCompleted: {
        if (!supported)
            return;
        look.running = true;
        // One a shell that crashed has left behind, where windows could be out of sight
        removeOutput();
    }

    Connections {
        // A reload takes the rule away with it
        function onConfigReloaded(): void {
            if (root.deviceId !== "" && root.modeWidth > 0)
                Quickshell.execDetached(["hyprctl", "eval", root.rule()]);
        }

        target: Hypr
    }

    Connections {
        function onSecondScreenSideChanged(): void {
            if (root.deviceId !== "" && root.modeWidth > 0)
                Quickshell.execDetached(["hyprctl", "eval", root.rule()]);
        }

        target: PhoneSettings.values
    }

    Process {
        id: look

        command: ["sh", "-c", "command -v wayvnc"]
        onExited: code => root.installed = code === 0 // qmllint disable signal-handler-parameters
    }

    Process {
        id: server

        // With a control socket and settings of its own, to stay out of the way of a wayvnc the user has.
        // The socket is in a folder only the user can open.
        // The script outlives the shell for as long as it takes to put everything back: its input closes
        // when the shell goes, however it went, and a monitor nobody can see is not to be left behind
        readonly property string script: `rm -f "$1" "$1.ctl"
            exec 3<&0
            wayvnc -C /dev/null -S "$1.ctl" -o "$2" -f 60 -r -R -u "$1" & server=$!
            trap 'kill $server' TERM INT HUP
            { cat <&3 > /dev/null; kill $server; } 2> /dev/null & watch=$!
            wait $server
            { kill $watch; hyprctl output remove "$2"; adb -s "$3" reverse --remove "tcp:$4"; } > /dev/null 2>&1
            rm -f "$1" "$1.ctl"`

        stdinEnabled: true
        command: ["sh", "-c", script, "sh", root.socket, root.output, root.serial, String(root.port)]
        stderr: StdioCollector {
            id: serverError
        }
        onExited: { // qmllint disable signal-handler-parameters
            if (root.deviceId !== "")
                Qt.callLater(() => root.fail(serverError.text.trim().split("\n").pop() || Tr.tr("wayvnc stopped")));
        }
    }

    // Ends when the cable is pulled or the phone leaves the network
    Process {
        id: watcher

        command: ["adb", "-s", root.serial, "wait-for-disconnect"]
        onExited: { // qmllint disable signal-handler-parameters
            if (root.ready)
                root.stop();
        }
    }

    LoggingCategory {
        id: lc

        name: "caelestia.qml.plugins.phone.secondscreen"
        defaultLogLevel: LoggingCategory.Info
    }
}
