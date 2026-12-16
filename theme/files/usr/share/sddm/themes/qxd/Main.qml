// Qxd Linux: the login screen (SDDM theme "qxd", package qxd-theme): deep
// space, a card of tinted glass in the middle, the session list for Plasma
// and the window managers, the keyboard layout and the power buttons.
//
// SDDM gives the theme: sddm (login, power, hostName), userModel,
// sessionModel, keyboard and config (theme.conf). Texts are Russian when
// the system language is.
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: root
    width: 1920
    height: 1080
    color: "#05070d"

    readonly property bool ru: Qt.locale().name.substring(0, 2) === "ru"
    function tr(en, ruText) { return ru ? ruText : en }

    // One unit: a pixel of a 1080p screen, smaller and bigger screens scale.
    readonly property real u: Math.max(0.6, Math.min(width / 1920, height / 1080))
    readonly property color accent: "#3cc8ff"
    readonly property color accent2: "#1e6fd9"
    readonly property color ice: "#e8f6ff"
    readonly property color fg: "#d7e3f4"
    readonly property color fgDim: "#8a9bb8"
    readonly property color danger: "#ff5c7a"
    readonly property string fontFamily: "Inter"

    // The clock and the card stand in the left third on a wide screen: the
    // planet of the wallpaper is on the right.
    readonly property real centerX: width > height * 1.2 ? width * 0.34 : width / 2

    property int userIndex: userModel.lastIndex >= 0 ? userModel.lastIndex : 0
    // Another user: their password, not the last one's; no old message.
    onUserIndexChanged: {
        password.text = ""
        message = ""
    }
    property int sessionIndex: sessionModel.lastIndex >= 0 ? sessionModel.lastIndex : 0
    property string message: ""
    property bool busy: false

    readonly property var user: users.count > 0 ? users.itemAt(Math.min(userIndex, users.count - 1)) : null

    function login() {
        if (!user || busy)
            return
        message = ""
        busy = true
        sddm.login(user.userName, password.text, sessionIndex)
    }

    // The models as items, to read their rows by index.
    Repeater {
        id: users
        model: userModel
        delegate: Item {
            visible: false
            property string userName: model.name
            property string realName: model.realName ? model.realName : ""
            property string icon: model.icon ? model.icon : ""
        }
    }

    Connections {
        target: sddm
        function onLoginFailed() {
            root.busy = false
            root.message = root.tr("Wrong password, try again", "Неверный пароль, попробуйте ещё раз")
            password.selectAll()
            password.forceActiveFocus()
            shake.restart()
        }
        function onLoginSucceeded() {
            root.busy = false
        }
        function onInformationMessage(text) {
            root.message = text
        }
    }

    Image {
        id: background
        anchors.fill: parent
        source: config.background ? config.background : "background.jpg"
        fillMode: Image.PreserveAspectCrop
        asynchronous: false
    }

    // The clock above the card.
    Column {
        id: clock
        x: root.centerX - width / 2
        anchors.top: parent.top
        anchors.topMargin: 90 * root.u
        spacing: 4 * root.u

        property date now: new Date()
        Timer {
            interval: 1000
            running: true
            repeat: true
            onTriggered: clock.now = new Date()
        }

        Text {
            objectName: "time"
            anchors.horizontalCenter: parent.horizontalCenter
            text: Qt.formatTime(clock.now, "hh:mm")
            color: root.ice
            font.family: root.fontFamily
            font.weight: Font.Light
            font.pixelSize: 96 * root.u
        }
        Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: clock.now.toLocaleDateString(Qt.locale(), "dddd, d MMMM")
            color: root.fg
            opacity: 0.85
            font.family: root.fontFamily
            font.pixelSize: 22 * root.u
        }
    }

    // The card of glass.
    Item {
        id: card
        objectName: "card"
        width: 460 * root.u
        height: content.implicitHeight + 2 * 36 * root.u
        x: root.centerX - width / 2
        y: Math.max(clock.y + clock.height + 50 * root.u, (root.height - height) / 2 + 40 * root.u)

        // Blur of the wallpaper behind the card where the Qt of SDDM can
        // (QtQuick.Effects); without it the tint alone.
        Loader {
            anchors.fill: parent
            source: "Glass.qml"
            onLoaded: {
                item.source = background
                item.area = Qt.binding(function () { return Qt.rect(card.x, card.y, card.width, card.height) })
                item.radius = 24 * root.u
            }
        }
        Rectangle {
            anchors.fill: parent
            radius: 24 * root.u
            color: "#9e111829"
            border.width: 1
            border.color: "#553cc8ff"
        }

        ColumnLayout {
            id: content
            anchors.fill: parent
            anchors.margins: 36 * root.u
            spacing: 14 * root.u

            Image {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: 96 * root.u
                Layout.preferredHeight: 96 * root.u
                source: "logo.png"
                sourceSize.width: 256
                sourceSize.height: 256
                smooth: true
            }
            Text {
                objectName: "host"
                Layout.alignment: Qt.AlignHCenter
                text: sddm.hostName ? sddm.hostName : "Qxd Linux"
                color: root.fgDim
                font.family: root.fontFamily
                font.pixelSize: 15 * root.u
                font.letterSpacing: 2 * root.u
            }

            // The user: initial or picture, name, arrows when there are more.
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                Layout.topMargin: 6 * root.u
                spacing: 14 * root.u

                RoundButton {
                    id: prevUser
                    objectName: "prevUser"
                    visible: users.count > 1
                    text: "‹"
                    flat: true
                    font.pixelSize: 26 * root.u
                    palette.buttonText: root.fg
                    onClicked: root.userIndex = (root.userIndex + users.count - 1) % users.count
                }
                Item {
                    implicitWidth: 64 * root.u
                    implicitHeight: 64 * root.u
                    Rectangle {
                        anchors.fill: parent
                        radius: width / 2
                        gradient: Gradient {
                            GradientStop { position: 0.0; color: root.accent }
                            GradientStop { position: 1.0; color: root.accent2 }
                        }
                        Text {
                            anchors.centerIn: parent
                            text: root.user ? (root.user.realName || root.user.userName).charAt(0).toUpperCase() : ""
                            color: "#0a0f1c"
                            font.family: root.fontFamily
                            font.weight: Font.DemiBold
                            font.pixelSize: 30 * root.u
                        }
                    }
                    Loader {
                        anchors.fill: parent
                        // SDDM's own stand-in picture (faces/.face.icon) is not
                        // the user's: the initial looks better.
                        active: root.user !== null && root.user.icon !== "" && root.user.icon.indexOf("/sddm/faces/") < 0
                        source: "Avatar.qml"
                        onLoaded: item.source = Qt.binding(function () { return root.user ? root.user.icon : "" })
                    }
                }
                Text {
                    objectName: "userName"
                    text: root.user ? (root.user.realName || root.user.userName) : ""
                    color: root.ice
                    font.family: root.fontFamily
                    font.weight: Font.DemiBold
                    font.pixelSize: 24 * root.u
                }
                RoundButton {
                    objectName: "nextUser"
                    visible: users.count > 1
                    text: "›"
                    flat: true
                    font.pixelSize: 26 * root.u
                    palette.buttonText: root.fg
                    onClicked: root.userIndex = (root.userIndex + 1) % users.count
                }
            }

            // The password and the arrow that logs in.
            RowLayout {
                id: passwordRow
                Layout.fillWidth: true
                Layout.topMargin: 6 * root.u
                spacing: 10 * root.u

                TextField {
                    id: password
                    objectName: "password"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 50 * root.u
                    echoMode: TextInput.Password
                    passwordCharacter: "●"
                    placeholderText: root.tr("Password", "Пароль")
                    placeholderTextColor: root.fgDim
                    color: root.ice
                    selectionColor: "#1f4f96"
                    selectedTextColor: "#eef6ff"
                    font.family: root.fontFamily
                    font.pixelSize: 17 * root.u
                    leftPadding: 18 * root.u
                    enabled: !root.busy
                    focus: true
                    background: Rectangle {
                        radius: 14 * root.u
                        color: "#b30a0f1c"
                        border.width: password.activeFocus ? 2 : 1
                        border.color: password.activeFocus ? root.accent : "#26324f"
                    }
                    onAccepted: root.login()
                    Keys.onEscapePressed: text = ""
                }
                Button {
                    id: go
                    objectName: "login"
                    Layout.preferredWidth: 50 * root.u
                    Layout.preferredHeight: 50 * root.u
                    enabled: !root.busy
                    onClicked: root.login()
                    contentItem: Text {
                        text: "→"
                        color: "#0a0f1c"
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        font.family: root.fontFamily
                        font.weight: Font.Bold
                        font.pixelSize: 24 * root.u
                    }
                    background: Rectangle {
                        radius: 14 * root.u
                        opacity: go.down ? 0.8 : 1
                        gradient: Gradient {
                            orientation: Gradient.Horizontal
                            GradientStop { position: 0.0; color: root.accent }
                            GradientStop { position: 1.0; color: root.accent2 }
                        }
                    }
                }

                SequentialAnimation {
                    id: shake
                    NumberAnimation { target: passwordRow; property: "Layout.leftMargin"; to: 14 * root.u; duration: 50 }
                    NumberAnimation { target: passwordRow; property: "Layout.leftMargin"; to: -14 * root.u; duration: 70 }
                    NumberAnimation { target: passwordRow; property: "Layout.leftMargin"; to: 8 * root.u; duration: 60 }
                    NumberAnimation { target: passwordRow; property: "Layout.leftMargin"; to: 0; duration: 50 }
                }
            }

            // What starts after the login: Plasma or a window manager.
            ComboBox {
                id: session
                objectName: "session"
                Layout.fillWidth: true
                Layout.preferredHeight: 44 * root.u
                model: sessionModel
                textRole: "name"
                currentIndex: root.sessionIndex
                onActivated: function (index) { root.sessionIndex = index }
                font.family: root.fontFamily
                font.pixelSize: 15 * root.u
                contentItem: Text {
                    leftPadding: 18 * root.u
                    text: root.tr("Session: ", "Сеанс: ") + session.displayText
                    color: root.fg
                    verticalAlignment: Text.AlignVCenter
                    elide: Text.ElideRight
                    font: session.font
                }
                indicator: Text {
                    x: session.width - width - 16 * root.u
                    anchors.verticalCenter: parent.verticalCenter
                    text: "▾"
                    color: root.accent
                    font.pixelSize: 16 * root.u
                }
                background: Rectangle {
                    radius: 12 * root.u
                    color: session.hovered ? "#1f3cc8ff" : "#800a0f1c"
                    border.width: 1
                    border.color: session.activeFocus ? root.accent : "#26324f"
                }
                delegate: ItemDelegate {
                    required property int index
                    required property string name
                    width: session.width
                    highlighted: session.highlightedIndex === index
                    contentItem: Text {
                        text: name
                        color: highlighted ? "#eef6ff" : root.fg
                        font: session.font
                        verticalAlignment: Text.AlignVCenter
                    }
                    background: Rectangle {
                        radius: 8 * root.u
                        color: highlighted ? "#1f4f96" : "transparent"
                    }
                }
                popup: Popup {
                    y: session.height + 6 * root.u
                    width: session.width
                    padding: 6 * root.u
                    implicitHeight: contentItem.implicitHeight + 2 * padding
                    contentItem: ListView {
                        clip: true
                        implicitHeight: contentHeight
                        model: session.popup.visible ? session.delegateModel : null
                        currentIndex: session.highlightedIndex
                    }
                    background: Rectangle {
                        radius: 12 * root.u
                        color: "#111829"
                        border.width: 1
                        border.color: "#553cc8ff"
                    }
                }
            }

            Text {
                objectName: "message"
                Layout.fillWidth: true
                Layout.preferredHeight: 22 * root.u
                horizontalAlignment: Text.AlignHCenter
                text: root.message !== "" ? root.message
                      : (keyboard.capsLock ? root.tr("Caps Lock is on", "Включён Caps Lock") : "")
                color: root.message !== "" ? root.danger : "#ffc66d"
                font.family: root.fontFamily
                font.pixelSize: 15 * root.u
            }
        }
    }

    // The keyboard layout: click switches it (Alt+Shift does too).
    Button {
        id: layoutButton
        objectName: "layout"
        visible: keyboard.layouts.length > 1
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.margins: 32 * root.u
        height: 42 * root.u
        width: 64 * root.u
        onClicked: keyboard.currentLayout = (keyboard.currentLayout + 1) % keyboard.layouts.length
        contentItem: Text {
            objectName: "layoutText"
            text: keyboard.layouts.length > keyboard.currentLayout && keyboard.currentLayout >= 0
                  ? keyboard.layouts[keyboard.currentLayout].shortName.toUpperCase() : ""
            color: root.accent
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.family: root.fontFamily
            font.weight: Font.DemiBold
            font.pixelSize: 15 * root.u
        }
        background: Rectangle {
            radius: 12 * root.u
            color: layoutButton.hovered ? "#263cc8ff" : "#9e111829"
            border.width: 1
            border.color: "#403cc8ff"
        }
    }

    component PowerButton: Button {
        id: pb
        property string label
        height: 42 * root.u
        contentItem: Text {
            text: pb.label
            color: root.fg
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            font.family: root.fontFamily
            font.pixelSize: 15 * root.u
            leftPadding: 16 * root.u
            rightPadding: 16 * root.u
        }
        background: Rectangle {
            radius: 12 * root.u
            color: pb.hovered ? "#263cc8ff" : "#9e111829"
            border.width: 1
            border.color: "#403cc8ff"
        }
    }

    Row {
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.margins: 32 * root.u
        spacing: 10 * root.u

        PowerButton {
            objectName: "suspend"
            visible: sddm.canSuspend
            label: root.tr("Sleep", "Сон")
            onClicked: sddm.suspend()
        }
        PowerButton {
            objectName: "reboot"
            visible: sddm.canReboot
            label: root.tr("Restart", "Перезагрузка")
            onClicked: sddm.reboot()
        }
        PowerButton {
            objectName: "powerOff"
            visible: sddm.canPowerOff
            label: root.tr("Shut down", "Выключение")
            onClicked: sddm.powerOff()
        }
    }

    Component.onCompleted: password.forceActiveFocus()
}
