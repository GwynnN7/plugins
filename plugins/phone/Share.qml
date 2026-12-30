import QtQuick
import Caelestia
import Caelestia.I18n

// Puts each phone among the places the shell can send a screenshot or a shelved file to
QtObject {
    id: root

    readonly property var targets: KdeConnect.devices.map(d => ({
                id: d.id,
                name: d.name,
                icon: "send_to_mobile",
                send: urls => {
                    root.waiting = Object.assign({}, root.waiting, {
                        [d.id]: true
                    });
                    KdeConnect.share(d.id, urls);
                }
            }))

    // The phones something was sent to from here. The card shows how its own went by itself
    property var waiting: ({})

    readonly property Connections results: Connections {
        function onShared(device: string): void {
            root.finish(device, true, "");
        }

        function onShareFailed(device: string, error: string): void {
            root.finish(device, false, error);
        }

        target: KdeConnect
    }

    function finish(device: string, ok: bool, error: string): void {
        if (!waiting[device])
            return;
        const next = Object.assign({}, waiting);
        delete next[device];
        waiting = next;

        const name = KdeConnect.devices.find(d => d.id === device)?.name ?? "";
        if (ok)
            Toaster.toast(Tr.tr("Sent to phone"), name, "send_to_mobile", Toast.Success);
        else
            Toaster.toast(Tr.tr("Couldn't send to the phone"), error, "error", Toast.Error);
    }
}
