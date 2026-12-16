// Qxd Linux, SDDM theme "qxd": the user's picture in a circle. Where it does
// not load, the initial under it stays visible.
import QtQuick
import QtQuick.Effects

Item {
    id: avatar
    property string source

    Image {
        id: picture
        anchors.fill: parent
        source: avatar.source === "" ? "" : (avatar.source.charAt(0) === "/" ? "file://" + avatar.source : avatar.source)
        sourceSize.width: 256
        sourceSize.height: 256
        fillMode: Image.PreserveAspectCrop
        visible: false
    }

    MultiEffect {
        anchors.fill: parent
        source: picture
        visible: picture.status === Image.Ready
        maskEnabled: true
        maskSource: circle
        maskThresholdMin: 0.5
        maskSpreadAtMin: 1.0
    }

    Item {
        id: circle
        anchors.fill: parent
        visible: false
        layer.enabled: true
        Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: "black"
        }
    }
}
