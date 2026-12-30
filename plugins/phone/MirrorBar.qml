pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland
import Caelestia.Config
import Caelestia.Scheme
import qs.components
import qs.components.containers
import qs.services

// The strip that rides on the mirrored phone's window. scrcpy draws that window
// itself and has nothing to draw in, so this sits over it in the overlay layer and follows it:
// which phone it is and how it is attached on the left, and the few things worth doing to a
// mirror without picking the phone back up on the right.
//
// One strip per screen, for whichever session's window is on it. The window is looked up by the
// pid of the scrcpy process the session started (see services/Scrcpy.qml), so two phones mirrored
// at once each get their own, and a window called something else still matches.
Variants {
    id: root

    property bool rulesApplied
    // The device whose window is being dragged by its strip, and where it is being taken to. That is where
    // the strips go by until Hyprland reports the window there, so the two move as one
    property string dragged
    property var target: null
    // The screen that window was last given to
    property string owner

    // A mirrored phone is not a document to tile. This has to be in place before the
    // window opens: one that is tiled first and floated afterwards keeps the tile's shape, and
    // scrcpy then has to letterbox the phone into it - exactly the empty space around the screen
    // that floating is meant to avoid. A config reload drops the shell's own rules, so they go
    // back on with one, the way the overview keeps its blur.
    function ensureRules(): void {
        if (root.rulesApplied)
            return;
        root.rulesApplied = true;

        Hypr.extras.batchMessage([`eval hl.window_rule({ match = { class = "scrcpy" }, float = true })`]);
    }

    // The scrcpy window of a session, if it is up
    function windowFor(deviceId: string): var {
        const pid = Scrcpy.sessionPid(deviceId);
        const name = KdeConnect.devices.find(d => d.id === deviceId)?.name ?? "";

        return Hypr.toplevels.values.find(t => {
            const ipc = t.lastIpcObject;
            if (!ipc?.mapped)
                return false;

            if (pid > 0 && ipc.pid === pid)
                return true;

            // A window that has only just opened may not report its pid yet
            return ipc.class === "scrcpy" && name !== "" && ipc.title === name;
        }) ?? null;
    }

    Component.onCompleted: rulesTimer.start()
    model: Screens.screens

    // Variants takes its children as the per-screen delegate, so these sit in properties
    // of their own; as plain children they were swallowed and never created
    readonly property Timer rulesTimer: Timer {
        // Not before the compositor connection has settled: a rule sent too early is dropped
        // without a word
        interval: 1500
        onTriggered: root.ensureRules()
    }

    readonly property Connections hyprConnections: Connections {
        function onConfigReloaded(): void {
            root.rulesApplied = false;
            root.ensureRules();
        }

        target: Hypr
    }

    StyledWindow {
        id: win

        required property ShellScreen modelData

        // The device mirrored on this screen, if any
        readonly property string deviceId: {
            // Held on to until it is let go of, also once it is on another screen
            if (win.holding)
                return root.dragged;
            for (const id of Object.keys(Scrcpy.sessions)) {
                const client = root.windowFor(id);
                if (client && client.monitor?.name === win.screen.name)
                    return id;
            }
            return "";
        }
        readonly property var client: win.deviceId === "" ? null : root.windowFor(win.deviceId)
        readonly property var ipc: win.client?.lastIpcObject ?? null
        readonly property var monitor: Hypr.monitorFor(win.screen)?.lastIpcObject ?? null
        readonly property var device: KdeConnect.devices.find(d => d.id === win.deviceId) ?? null
        readonly property var link: Scrcpy.links[win.deviceId] ?? null
        // A screen of its own rather than the phone's, so what is about the phone's screen is left out
        readonly property bool desktop: Scrcpy.isDesktop(win.deviceId)
        readonly property bool recording: Scrcpy.isRecording(win.deviceId)
        // Whether the second row of buttons is out
        property bool expanded
        readonly property bool touches: Scrcpy.touches[win.deviceId] === true

        // Whether it is this strip that has hold of the window
        property bool holding

        // The window's place in the layout
        readonly property var place: (root.dragged !== "" && root.dragged === win.deviceId ? root.target : null) ?? win.ipc?.at ?? []
        readonly property var extent: win.ipc?.size ?? []

        readonly property real clientX: (win.place[0] ?? 0) - (win.monitor?.x ?? 0)
        readonly property real clientY: (win.place[1] ?? 0) - (win.monitor?.y ?? 0)
        readonly property real clientW: win.extent[0] ?? 0

        // What the screen has left once the bar and anything else have taken theirs, in the layout's own
        // measure. Hyprland reports that in the order left, top, right, bottom
        readonly property var reserved: win.monitor?.reserved ?? []
        readonly property real usableW: win.width - (win.reserved[0] ?? 0) - (win.reserved[2] ?? 0)
        readonly property real usableH: win.height - (win.reserved[1] ?? 0) - (win.reserved[3] ?? 0)

        // Centred over the window, sitting on its top edge, and sliding in over it as that nears the top
        // of the screen
        readonly property real gap: contentItem.Tokens.padding.small
        readonly property real barX: Math.round(Math.max(0, Math.min(win.width - strip.width, win.clientX + (win.clientW - strip.width) / 2)))
        readonly property real barY: Math.round(Math.max(win.gap, Math.min(win.height - strip.height, win.clientY - strip.height - win.gap)))

        // Whether the window is on the workspace this screen is showing. A layer surface belongs to
        // a screen rather than to a workspace, so without this the strip would hang there after the
        // user switched to another workspace and the mirror had gone with it
        readonly property bool onActiveWorkspace: {
            const workspace = win.client?.workspace;
            if (!workspace || !win.monitor)
                return false;

            const special = win.monitor.specialWorkspace?.name ?? "";
            return workspace.id === win.monitor.activeWorkspace?.id || (special !== "" && workspace.name === special);
        }

        // Whether the window has been brought to the size it opens at, which is done once: one
        // sized by hand afterwards is left as it is
        property bool fitted
        // Turning the phone turns the video, and the window keeps the shape it was
        // given - so its sides trade places, which keeps it exactly the size it was rather than
        // making a landscape window as tall as the portrait one it replaced. A window that would
        // then run off the screen is shrunk to fit, its proportions kept.
        function resizeToPhone(): void {
            const extent = win.extent;
            const monitor = win.monitor;
            const width = extent[0] ?? 0;
            const height = extent[1] ?? 0;
            if (!win.client || width <= 0 || height <= 0 || !monitor?.width || !monitor?.height)
                return;

            const scale = Math.min(1, win.usableW / height, win.usableH / width);
            const turnedW = Math.round(height * scale);
            const turnedH = Math.round(width * scale);

            Hypr.dispatch(`hl.dsp.window.resize({ window = "address:0x${win.client.address}", x = ${turnedW}, y = ${turnedH}, relative = false })`);
            Qt.callLater(() => Hyprland.refreshToplevels());
        }

        // Scrcpy sizes its window to the phone, and on a tall display that is more
        // window than there is screen above the bar - so it is brought to the share of the screen
        // it opens at as soon as it is there, keeping the phone's proportions. Only the once.
        function fitToFrame(): void {
            const extent = win.extent;
            const size = Scrcpy.sizeFor(win.deviceId);
            const width = extent[0] ?? 0;
            const height = extent[1] ?? 0;
            // Desktop mode has a shape of its own, and the phone's screen follows the window there
            if (win.desktop)
                return;

            // The phone has to have been asked first: the window scrcpy opens on its own is not in
            // the phone's proportions, so sizing from it would keep whatever shape it landed on
            if (win.fitted || !win.client || width <= 0 || height <= 0 || !size || win.usableH <= 0)
                return;

            var targetH = Math.round(win.usableH * Scrcpy.heightFraction);
            var targetW = Math.round(targetH * size.width / size.height);
            if (targetW > win.usableW) {
                targetW = Math.round(win.usableW);
                targetH = Math.round(targetW * size.height / size.width);
            }

            win.fitted = true;
            if (Math.abs(width - targetW) <= 2 && Math.abs(height - targetH) <= 2)
                return;

            Hypr.dispatch(`hl.dsp.window.resize({ window = "address:0x${win.client.address}", x = ${targetW}, y = ${targetH}, relative = false })`);
            Qt.callLater(() => Hyprland.refreshToplevels());
        }

        // The size the window was last seen at, which says what side of it was pulled at
        property var seen: []

        // Keeps the window in the phone's shape when it is resized, since scrcpy fills what is left over
        // with bars. The compositor sees to that itself for the mouse (see onClientChanged), but its keys
        // move one side at a time, so the other one is brought along here. The phone may have been turned
        // by hand, so the shape to keep is whichever way round is nearer to what is there.
        function keepShape(): void {
            const width = win.extent[0] ?? 0;
            const height = win.extent[1] ?? 0;
            const [oldWidth, oldHeight] = win.seen;
            const size = Scrcpy.sizeFor(win.deviceId);
            if (!win.fitted || win.desktop || !win.client || !size || width <= 0 || height <= 0)
                return;
            // Only the once for each size, so one the window cannot take is not asked for over and over
            if (width === oldWidth && height === oldHeight)
                return;
            win.seen = [width, height];
            if (!oldWidth || !win.ipc.floating || win.ipc.fullscreen > 0 || win.usableH <= 0)
                return;

            const upright = size.width / size.height;
            const off = ratio => Math.abs(Math.log(oldWidth / oldHeight / ratio));
            const ratio = off(upright) <= off(1 / upright) ? upright : 1 / upright;
            // Turned since it was last seen, by scrcpy or the strip's button
            if (Math.abs(width - height / ratio) <= 2 || Math.abs(width - height * ratio) <= 2)
                return;

            const byWidth = Math.abs(width / oldWidth - 1) >= Math.abs(height / oldHeight - 1);
            const wanted = byWidth ? width : height * ratio;
            const targetW = Math.min(wanted, win.usableW, win.usableH * ratio);

            Hypr.dispatch(`hl.dsp.window.resize({ window = "address:0x${win.client.address}", x = ${Math.round(targetW)}, y = ${Math.round(targetW / ratio)}, relative = false })`);
            Qt.callLater(() => Hyprland.refreshToplevels());
        }

        // Moves the window to a place in the layout, in the layout's own coordinates. One that is mostly on
        // another screen by then is given to that one, which is not done for it: it would be out of sight
        function moveTo(x: real, y: real): void {
            if (!win.client)
                return;

            const midX = x + win.clientW / 2;
            const midY = y + (win.extent[1] ?? 0) / 2;
            const over = Quickshell.screens.find(s => midX >= s.x && midX < s.x + s.width && midY >= s.y && midY < s.y + s.height);
            if (over && over.name !== root.owner) {
                root.owner = over.name;
                Hypr.dispatch(`hl.dsp.window.move({ window = "address:0x${win.client.address}", monitor = "${over.name}" })`);
            }

            Hypr.dispatch(`hl.dsp.window.move({ window = "address:0x${win.client.address}", x = ${x}, y = ${y}, relative = false })`);
        }

        function setAnimated(on: bool): void {
            if (win.client)
                Hypr.dispatch(`hl.dsp.window.set_prop({ window = "address:0x${win.client.address}", prop = "no_anim", value = "${on ? 0 : 1}" })`);
        }

        // The strip goes back to following the window
        function release(): void {
            holdRelease.stop();
            win.setAnimated(true);
            win.holding = false;
            root.dragged = "";
            root.target = null;
        }

        // A window that the class rule did not catch (scrcpy reports its own app id on some
        // builds) is floated as soon as it is found instead, which at least keeps it out of the
        // layout from then on
        onClientChanged: {
            if (win.client && !win.client.lastIpcObject?.floating)
                Hypr.dispatch(`hl.dsp.window.float({ window = "address:0x${win.client.address}" })`);
            // Asked directly, as win.desktop may not have caught up with a window that has just come
            if (win.client && !Scrcpy.isDesktop(win.deviceId))
                Hypr.dispatch(`hl.dsp.window.set_prop({ window = "address:0x${win.client.address}", prop = "keep_aspect_ratio", value = "1" })`);
            Qt.callLater(() => win.fitToFrame());
        }
        onExtentChanged: win.keepShape()
        onIpcChanged: {
            // Arrived where a drag that is over took it
            const at = win.ipc?.at;
            if (holdRelease.running && at && root.target && Math.abs(at[0] - root.target[0]) <= 1 && Math.abs(at[1] - root.target[1]) <= 1)
                win.release();
        }
        onDeviceIdChanged: {
            win.fitted = false;
            win.seen = [];
            win.expanded = false;
        }

        screen: modelData
        name: "mirror-bar"
        // It leaves with its window when the workspace is switched, rather than fading after it
        animType: StyledWindow.NoAnim

        visible: win.deviceId !== "" && win.client !== null && Scrcpy.isRunning(win.deviceId) && (win.holding || win.onActiveWorkspace)

        // The whole screen, with the strip moving about inside it and everything else let through. A
        // surface the size of the strip would have to move itself, and the pointer, which is measured from
        // it, would seem to move along
        anchors.top: true
        anchors.bottom: true
        anchors.left: true
        anchors.right: true
        mask: Region {
            item: strip
        }

        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.exclusionMode: ExclusionMode.Ignore
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        surfaceFormat.opaque: false

        // A window being dragged or resized is not reported often enough for the strip to follow
        // it on its own, so ask where it is while there is one to follow. More often while it is the
        // window in use, which is the one the keys resize
        Timer {
            running: win.deviceId !== "" && win.client !== null
            interval: Hypr.activeToplevel === win.client ? 200 : 1000
            repeat: true
            onTriggered: {
                Hyprland.refreshToplevels();
                win.fitToFrame();
            }
        }

        // For a window that did not end up where it was taken to
        Timer {
            id: holdRelease

            interval: 600
            onTriggered: win.release()
        }

        Connections {
            function onRotated(deviceId: string): void {
                if (deviceId === win.deviceId)
                    win.resizeToPhone();
            }

            target: Scrcpy
        }

        StyledRect {
            id: strip

            // The other screen's strip has taken over, and this one only has the pointer left
            opacity: win.holding && root.owner !== win.screen.name ? 0 : 1
            x: win.barX
            y: win.barY
            implicitWidth: rows.implicitWidth + Tokens.padding.medium * 2
            implicitHeight: rows.implicitHeight + Tokens.padding.extraSmall * 2
            radius: win.expanded ? Tokens.rounding.extraLarge : Tokens.rounding.full
            color: Colours.tPalette.surfaceContainer
            border.width: GlobalConfig.border.thickness
            border.color: Qt.alpha(Colours.palette.outlineVariant, 0.5)

            // Anywhere on the strip that is not a button moves the window
            MouseArea {
                id: grip

                // Where on the screen the pointer was when it took hold, and where the window was
                property point from
                property var origin: []
                property bool dirty

                anchors.fill: parent
                cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor

                onPressed: mouse => {
                    if (!win.client)
                        return;
                    holdRelease.stop();
                    grip.origin = [win.place[0] ?? 0, win.place[1] ?? 0];
                    grip.from = grip.mapToItem(null, mouse.x, mouse.y);
                    root.owner = win.client.monitor?.name ?? win.screen.name;
                    root.target = null;
                    root.dragged = win.deviceId;
                    win.holding = true;
                    // Every step would be eased into, and the window trail behind the pointer
                    win.setAnimated(false);
                }
                onPositionChanged: mouse => {
                    if (!win.holding || holdRelease.running)
                        return;
                    const at = grip.mapToItem(null, mouse.x, mouse.y);
                    root.target = [Math.round(grip.origin[0] + at.x - grip.from.x), Math.round(grip.origin[1] + at.y - grip.from.y)];
                    grip.dirty = true;
                }
                onReleased: grip.finish()
                onCanceled: grip.finish()

                function finish(): void {
                    grip.dirty = false;
                    if (!root.target) {
                        win.release();
                        return;
                    }
                    win.moveTo(root.target[0], root.target[1]);
                    holdRelease.restart();
                    Hyprland.refreshToplevels();
                }
            }

            // Once a frame, however often the pointer reports
            FrameAnimation {
                running: grip.dirty
                onTriggered: {
                    grip.dirty = false;
                    if (root.target)
                        win.moveTo(root.target[0], root.target[1]);
                }
            }

            ColumnLayout {
                id: rows

                anchors.centerIn: parent
                spacing: Tokens.spacing.extraSmall

                RowLayout {
                    id: row

                    Layout.alignment: Qt.AlignHCenter
                    spacing: Tokens.spacing.small

                    MaterialIcon {
                        text: "drag_indicator"
                        color: Colours.palette.outline
                        fontStyle: Tokens.font.icon.small
                    }

                    StyledRect {
                        implicitWidth: Math.round(Tokens.padding.medium * 2 + phoneIcon.implicitHeight)
                        implicitHeight: implicitWidth
                        radius: Tokens.rounding.full
                        color: Colours.palette.primaryContainer

                        // The window the strip belongs to, brought up when the phone is pressed
                        StateLayer {
                            onClicked: {
                                if (win.client)
                                    Hypr.focusWindow(win.client.address);
                            }
                        }

                        MaterialIcon {
                            id: phoneIcon

                            anchors.centerIn: parent
                            text: "smartphone"
                            color: Colours.palette.onPrimaryContainer
                            fontStyle: Tokens.font.icon.small
                        }
                    }

                    ColumnLayout {
                        spacing: 0

                        StyledText {
                            Layout.maximumWidth: 190
                            text: win.device?.name ?? ""
                            font: Tokens.font.body.builders.small.weight(Font.DemiBold).build()
                            elide: Text.ElideRight
                        }

                        StyledText {
                            Layout.maximumWidth: 190
                            text: win.link ? (win.link.wireless ? "Wi-Fi" : "USB") : ""
                            color: Colours.palette.onSurfaceVariant
                            font: Tokens.font.label.small
                            elide: Text.ElideRight
                        }
                    }

                    RoundAction {
                        visible: !win.desktop
                        icon: "screenshot_monitor"
                        onClicked: Scrcpy.screenshot(win.deviceId)
                    }

                    RoundAction {
                        visible: !win.desktop
                        icon: "touch_app"
                        active: win.touches
                        onClicked: Scrcpy.setTouches(win.deviceId, !win.touches)
                    }

                    RoundAction {
                        visible: !win.desktop
                        icon: "screen_rotation"
                        fill: Colours.palette.primaryContainer
                        ink: Colours.palette.onPrimaryContainer
                        onClicked: Scrcpy.rotate(win.deviceId)
                    }

                    RoundAction {
                        icon: win.expanded ? "expand_less" : "expand_more"
                        active: win.expanded
                        onClicked: win.expanded = !win.expanded
                    }

                    RoundAction {
                        icon: "close"
                        fill: Colours.palette.error
                        ink: Colours.palette.onError
                        onClicked: Scrcpy.stop(win.deviceId)
                    }
                }

                // The phone's own buttons, by their Android key codes, and recording
                RowLayout {
                    Layout.alignment: Qt.AlignHCenter
                    visible: win.expanded
                    spacing: Tokens.spacing.small

                    RoundAction {
                        icon: "arrow_back"
                        onClicked: Scrcpy.pressKey(win.deviceId, 4)
                    }

                    RoundAction {
                        icon: "home"
                        onClicked: Scrcpy.pressKey(win.deviceId, 3)
                    }

                    RoundAction {
                        visible: !win.desktop
                        icon: "overview_key"
                        onClicked: Scrcpy.pressKey(win.deviceId, 187)
                    }

                    RoundAction {
                        icon: "volume_down"
                        onClicked: Scrcpy.pressKey(win.deviceId, 25)
                    }

                    RoundAction {
                        icon: "volume_up"
                        onClicked: Scrcpy.pressKey(win.deviceId, 24)
                    }

                    RoundAction {
                        visible: !win.desktop
                        icon: "power_settings_new"
                        onClicked: Scrcpy.pressKey(win.deviceId, 26)
                    }

                    RoundAction {
                        icon: win.recording ? "stop" : "videocam"
                        fill: win.recording ? Colours.palette.error : Colours.palette.secondaryContainer
                        ink: win.recording ? Colours.palette.onError : Colours.palette.onSecondaryContainer
                        onClicked: Scrcpy.toggleRecording(win.deviceId)
                    }
                }
            }
        }
    }

    // One of the strip's round buttons, the colour carrying what it does: the mirror keeps its own
    // surface tones, and stopping is the one thing that reads as an error
    component RoundAction: StyledRect {
        id: action

        property alias icon: glyph.text
        property bool active
        property color fill: Colours.palette.secondaryContainer
        property color ink: Colours.palette.onSecondaryContainer

        signal clicked

        implicitWidth: Math.round(Tokens.padding.medium * 2 + glyph.implicitHeight)
        implicitHeight: implicitWidth
        radius: Tokens.rounding.full
        color: action.active ? Colours.palette.primary : action.fill

        StateLayer {
            onClicked: action.clicked()
        }

        MaterialIcon {
            id: glyph

            anchors.centerIn: parent
            color: action.active ? Colours.palette.onPrimary : action.ink
            fontStyle: Tokens.font.icon.small
        }
    }
}
