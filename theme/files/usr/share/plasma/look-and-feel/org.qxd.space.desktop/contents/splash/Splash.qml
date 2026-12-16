// Qxd Linux: the splash screen of Plasma while the desktop loads (package
// qxd-theme). ksplash sets "stage" from 1 to 6 as Plasma comes up.
import QtQuick

Rectangle {
    id: root
    color: "#05070d"

    property int stage

    onStageChanged: {
        if (stage == 2)
            intro.running = true
        progress.target = Math.min(stage / 6, 1)
    }

    Image {
        anchors.fill: parent
        source: "images/background.jpg"
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
    }

    Item {
        id: content
        anchors.centerIn: parent
        width: Math.min(root.width, root.height) * 0.5
        height: width
        opacity: 0

        Image {
            id: planet
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: parent.top
            width: parent.width * 0.55
            height: width
            source: "images/logo.png"
            sourceSize.width: 512
            sourceSize.height: 512
            smooth: true

            SequentialAnimation on scale {
                loops: Animation.Infinite
                NumberAnimation { from: 1.0; to: 1.04; duration: 1600; easing.type: Easing.InOutSine }
                NumberAnimation { from: 1.04; to: 1.0; duration: 1600; easing.type: Easing.InOutSine }
            }
        }

        Text {
            id: title
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: planet.bottom
            anchors.topMargin: parent.height * 0.04
            text: "Qxd Linux"
            color: "#e8f6ff"
            font.family: "Inter"
            font.weight: Font.Light
            font.pixelSize: parent.height * 0.09
        }

        Rectangle {
            id: track
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.top: title.bottom
            anchors.topMargin: parent.height * 0.06
            width: parent.width * 0.5
            height: 4
            radius: 2
            color: "#26324f"

            Rectangle {
                id: progress
                property real target: 0
                height: parent.height
                radius: parent.radius
                width: parent.width * target
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "#1e6fd9" }
                    GradientStop { position: 1.0; color: "#3cc8ff" }
                }
                Behavior on width { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }
            }
        }
    }

    OpacityAnimator {
        id: intro
        target: content
        from: 0
        to: 1
        duration: 600
        easing.type: Easing.OutCubic
    }
}
