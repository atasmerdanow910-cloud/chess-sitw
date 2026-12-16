// Qxd Linux, SDDM theme "qxd": the wallpaper behind the card, blurred and
// cut to its rounded corners (QtQuick.Effects of Qt 6.5 and later; Main.qml
// keeps the tint alone where this does not load).
import QtQuick
import QtQuick.Effects

Item {
    id: glass
    property Item source
    property rect area
    property real radius: 24

    ShaderEffectSource {
        id: under
        anchors.fill: parent
        sourceItem: glass.source
        sourceRect: glass.area
        visible: false
    }

    MultiEffect {
        anchors.fill: parent
        source: under
        blurEnabled: true
        blur: 1.0
        blurMax: 48
        saturation: -0.1
        maskEnabled: true
        maskSource: mask
        maskThresholdMin: 0.5
        maskSpreadAtMin: 1.0
    }

    Item {
        id: mask
        anchors.fill: parent
        visible: false
        layer.enabled: true
        Rectangle {
            anchors.fill: parent
            radius: glass.radius
            color: "black"
        }
    }
}
