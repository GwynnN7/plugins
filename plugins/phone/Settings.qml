import QtQuick
import QtQuick.Layouts
import Caelestia.Config
import Caelestia.I18n
import qs.components.controls
import qs.modules.nexus.common

ColumnLayout {
    id: root

    readonly property list<MenuItem> sides: [
        MenuItem {
            readonly property string value: "right"

            text: Tr.tr("Right")
            icon: "arrow_forward"
        },
        MenuItem {
            readonly property string value: "left"

            text: Tr.tr("Left")
            icon: "arrow_back"
        },
        MenuItem {
            readonly property string value: "above"

            text: Tr.tr("Above")
            icon: "arrow_upward"
        },
        MenuItem {
            readonly property string value: "below"

            text: Tr.tr("Below")
            icon: "arrow_downward"
        }
    ]

    spacing: Tokens.spacing.extraSmall / 2

    SectionHeader {
        text: Tr.tr("Phone share")
    }

    ToggleRow {
        first: true
        text: Tr.tr("Hide when no phone is connected")
        subtext: Tr.tr("Only show the phone card while a phone is in reach, including one waiting to be paired")
        checked: PhoneSettings.values.autoHide
        onToggled: PhoneSettings.values.autoHide = checked
    }

    ToggleRow {
        last: true
        text: Tr.tr("Commands on the phone")
        subtext: Tr.tr("Lock, do not disturb, game mode, wallpaper and screenshot, under Run command in the KDE Connect app")
        checked: PhoneSettings.values.quickCommands
        onToggled: PhoneSettings.values.quickCommands = checked
    }

    SectionHeader {
        text: Tr.tr("Second display")
    }

    ToggleRow {
        first: true
        last: !PhoneSettings.values.secondScreen
        enabled: SecondScreen.supported
        text: Tr.tr("Use a phone as a display")
        subtext: {
            if (!SecondScreen.supported)
                return Tr.tr("Only works on Hyprland");
            if (PhoneSettings.values.secondScreen && !SecondScreen.installed)
                return Tr.tr("Install wayvnc to use this");
            if (PhoneSettings.values.secondScreen && !Scrcpy.available)
                return Tr.tr("Install adb and scrcpy to use this");
            return Tr.tr("Adds it to the phone card's menu. Needs wayvnc here, USB or wireless debugging and a VNC app such as AVNC on the phone");
        }
        checked: PhoneSettings.values.secondScreen
        onToggled: PhoneSettings.values.secondScreen = checked
    }

    SelectRow {
        last: true
        visible: PhoneSettings.values.secondScreen
        label: Tr.tr("Position")
        subtext: Tr.tr("Which side of the other displays it goes on")
        menuItems: root.sides
        active: root.sides.find(s => s.value === PhoneSettings.values.secondScreenSide) ?? root.sides[0]
        onSelected: item => PhoneSettings.values.secondScreenSide = item.value
    }
}
