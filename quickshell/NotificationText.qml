import QtQuick

// Text of a popup (NotificationPopups.qml, Osd.qml): the summary in bold with
// the body right under it, four lines at most between them
Text {
    property string summary: ""
    // Markup, see Notifications.rich
    property string body: ""

    text: [summary ? `<b>${Notifications.escaped(summary)}</b>` : "", body].filter(part => part).join("<br>")
    textFormat: Text.StyledText
    color: Theme.text
    font.family: Theme.font
    font.pointSize: 10
    lineHeightMode: Text.FixedHeight
    lineHeight: 18
    wrapMode: Text.Wrap
    maximumLineCount: 4
    elide: Text.ElideRight
}
