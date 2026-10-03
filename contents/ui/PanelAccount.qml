import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami

// Compact (panel) representation of one account: provider icon with error /
// status badges, then the enabled metrics (session, weekly, top model).
GridLayout {
    id: panelAccount

    required property var account
    property int tick: 0
    property bool vertical: false
    // Claude service status, shown as a badge on Claude accounts only.
    property bool statusIssue: false
    property color statusColor: "transparent"

    readonly property string panelStyle: Plasmoid.configuration.panelStyle || "text"
    readonly property bool showSession: Plasmoid.configuration.showSession !== false && account.sessionAvailable
    readonly property bool showWeekly: Plasmoid.configuration.showWeekly !== false && account.weeklyAvailable
    readonly property bool showTopModel: Plasmoid.configuration.showTopModel === true && account.hasModelData
    // A hard error (not logged in, API error) replaces the figures with its message.
    readonly property bool showMetrics: account.errorMsg === "" || account.hasTokenError || account.hasRateLimitError
    // Panel items dim whenever the shown data may be out of date (any error state or stale cache)
    readonly property bool dimmed: account.hasAnyError || account.isStale
    readonly property real dataOpacity: account.hasAnyError ? 0.5 : account.isStale ? 0.6 : 1.0

    columns: vertical ? 1 : -1
    rows: vertical ? -1 : 1
    flow: vertical ? GridLayout.TopToBottom : GridLayout.LeftToRight
    columnSpacing: Kirigami.Units.smallSpacing
    rowSpacing: Kirigami.Units.smallSpacing / 2

    // Provider icon with error indicator and status badge
    Item {
        visible: Plasmoid.configuration.showIcon !== false
        Layout.preferredWidth: Kirigami.Units.iconSizes.smallMedium
        Layout.preferredHeight: Kirigami.Units.iconSizes.smallMedium
        Layout.rightMargin: panelAccount.vertical ? 0 : Kirigami.Units.smallSpacing
        Layout.alignment: Qt.AlignCenter

        Kirigami.Icon {
            anchors.fill: parent
            source: panelAccount.account.iconSource
        }

        // Error indicator dot: red for token/rate limit, orange for transient server errors
        Rectangle {
            visible: panelAccount.account.hasAnyError
            width: 8; height: 8; radius: 4
            color: panelAccount.account.hasServerError ? Kirigami.Theme.neutralTextColor : Kirigami.Theme.negativeTextColor
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.rightMargin: -2
            anchors.bottomMargin: -2
        }

        // Claude status badge (top-right) when status.claude.com reports an incident.
        Rectangle {
            visible: panelAccount.statusIssue
            width: 8; height: 8; radius: 4
            color: panelAccount.statusColor
            border.width: 1
            border.color: Kirigami.Theme.backgroundColor
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.rightMargin: -2
            anchors.topMargin: -2
        }
    }

    // Optional account label
    PlasmaComponents.Label {
        visible: Plasmoid.configuration.showAccountLabels === true && panelAccount.showMetrics
        text: panelAccount.account.displayName
        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
        opacity: panelAccount.dataOpacity
        Layout.alignment: Qt.AlignCenter
    }

    // Hard error: show the message instead of figures
    PlasmaComponents.Label {
        visible: !panelAccount.showMetrics
        text: "⚠ " + panelAccount.account.errorMsg
        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
        color: Kirigami.Theme.negativeTextColor
        Layout.alignment: Qt.AlignCenter
    }

    PanelMetric {
        visible: panelAccount.showMetrics && panelAccount.showSession
        style: panelAccount.panelStyle
        percent: panelAccount.account.sessionUsagePercent
        resetTime: panelAccount.account.sessionResetTime
        windowMs: panelAccount.account.sessionWindowMs
        tick: panelAccount.tick
        vertical: panelAccount.vertical
        opacity: panelAccount.dataOpacity
        Layout.alignment: Qt.AlignCenter
    }

    PlasmaComponents.Label {
        visible: panelAccount.showMetrics && panelAccount.panelStyle === "text" && !panelAccount.vertical
                 && panelAccount.showSession && panelAccount.showWeekly
        text: "|"
        opacity: panelAccount.dataOpacity * 0.5
        font.pixelSize: Kirigami.Theme.defaultFont.pixelSize
    }

    PanelMetric {
        visible: panelAccount.showMetrics && panelAccount.showWeekly
        style: panelAccount.panelStyle
        percent: panelAccount.account.weeklyUsagePercent
        resetTime: panelAccount.account.weeklyResetTime
        windowMs: panelAccount.account.weeklyWindowMs
        tick: panelAccount.tick
        vertical: panelAccount.vertical
        opacity: panelAccount.dataOpacity
        Layout.alignment: Qt.AlignCenter
    }

    PlasmaComponents.Label {
        visible: panelAccount.showMetrics && panelAccount.panelStyle === "text" && !panelAccount.vertical
                 && panelAccount.showTopModel && (panelAccount.showSession || panelAccount.showWeekly)
        text: "|"
        opacity: panelAccount.dataOpacity * 0.5
        font.pixelSize: Kirigami.Theme.defaultFont.pixelSize
    }

    PanelMetric {
        visible: panelAccount.showMetrics && panelAccount.showTopModel
        style: panelAccount.panelStyle
        percent: panelAccount.account.topModelPercent
        resetTime: panelAccount.account.topModelResetTime
        windowMs: panelAccount.account.weeklyWindowMs
        tick: panelAccount.tick
        vertical: panelAccount.vertical
        opacity: panelAccount.dataOpacity
        Layout.alignment: Qt.AlignCenter
    }
}
