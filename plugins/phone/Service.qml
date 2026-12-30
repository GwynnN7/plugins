import QtQuick
import Quickshell

// Runs the KDE Connect daemon while the plugin is installed, and has the strip that sits over a
// mirrored phone's window. Naming the commands is what has them made
Scope {
    function stop(): void {
        KdeConnect.runDaemon = false;
    }

    // Before it is removed: the commands it gave the phones would have nothing to run
    function teardown(done: var): void {
        PhoneCommands.clear();
        done(true);
    }

    readonly property bool commandsOn: PhoneCommands.enabled

    Component.onCompleted: KdeConnect.runDaemon = true

    MirrorBar {}
}
