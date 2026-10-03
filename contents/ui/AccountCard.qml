pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami
import "Utils.js" as Utils

// Popup section for one account: header (icon, name, plan), error banners,
// session/weekly bars, per-model breakdown, extra usage / credits, footer.
ColumnLayout {
    id: card

    required property var account
    required property var i18n
    property int tick: 0
    // Draw a header row (icon + name). Off when the widget shows a single account.
    property bool showHeader: true

    readonly property bool use12Hour: Plasmoid.configuration.use12HourFormat === true
    readonly property real sessionTime: { tick; return Utils.timeElapsedPercent(account.sessionResetTime, account.sessionWindowMs) }
    readonly property real weeklyTime: { tick; return Utils.timeElapsedPercent(account.weeklyResetTime, account.weeklyWindowMs) }
    readonly property string sessionReset: account.sessionResetTime ? Utils.formatClockTime(account.sessionResetTime, use12Hour, false) : ""
    readonly property string weeklyReset: account.weeklyResetTime ? Utils.formatResetDateTime(account.weeklyResetTime, use12Hour) : ""
    readonly property string lastUpdate: account.lastUpdateTime > 0
        ? Utils.formatClockTime(new Date(account.lastUpdateTime), use12Hour, true) + (account.lastUpdateFromCache ? " *" : "")
        : ""

    function usageColor(p) {
        if (p < 50) return Kirigami.Theme.positiveTextColor
        if (p < 80) return Kirigami.Theme.neutralTextColor
        return Kirigami.Theme.negativeTextColor
    }

    Layout.fillWidth: true
    spacing: Kirigami.Units.mediumSpacing

    // Header: icon, account name, plan badge
    RowLayout {
        visible: card.showHeader
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing
        Kirigami.Icon {
            Layout.preferredWidth: Kirigami.Units.iconSizes.small
            Layout.preferredHeight: Kirigami.Units.iconSizes.small
            source: card.account.iconSource
        }
        PlasmaComponents.Label {
            text: card.account.displayName
            font.bold: true
            elide: Text.ElideRight
            Layout.fillWidth: true
        }
        Rectangle {
            visible: card.account.planName !== ""
            Layout.preferredWidth: planLabel.implicitWidth + Kirigami.Units.smallSpacing * 2
            Layout.preferredHeight: planLabel.implicitHeight + Kirigami.Units.smallSpacing
            radius: 3
            color: Kirigami.Theme.highlightColor
            PlasmaComponents.Label {
                id: planLabel
                anchors.centerIn: parent
                text: card.account.planName
                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                color: Kirigami.Theme.highlightedTextColor
            }
        }
    }

    // Regular errors (not logged in, API error, ...)
    Rectangle {
        visible: card.account.errorMsg !== "" && !card.account.hasTokenError && !card.account.hasRateLimitError
        Layout.fillWidth: true
        Layout.preferredHeight: errorColumn.implicitHeight + Kirigami.Units.largeSpacing
        radius: 5
        color: Kirigami.Theme.negativeBackgroundColor
        ColumnLayout {
            id: errorColumn
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            PlasmaComponents.Label {
                text: "⚠ " + card.account.errorMsg
                color: Kirigami.Theme.negativeTextColor
                font.bold: true
            }
            // Prefer the endpoint's own error message over a generic hint:
            // "upstream connect error... overflow" tells the user far more
            // than a canned suggestion to re-login would
            PlasmaComponents.Label {
                text: card.account.errorDetail !== ""
                    ? card.account.errorDetail
                    : (card.account.isCodex
                        ? card.i18n.tr("Run 'codex login' to log in")
                        : (card.account.usesApiKey
                            ? card.i18n.tr("Check base URL and API key in widget settings")
                            : card.i18n.tr("Run 'claude' to log in")))
                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                color: Kirigami.Theme.negativeTextColor
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }
        }
    }

    // Token expired / missing scope
    Rectangle {
        visible: card.account.hasTokenError
        Layout.fillWidth: true
        Layout.preferredHeight: tokenErrorColumn.implicitHeight + Kirigami.Units.largeSpacing
        radius: 5
        color: Kirigami.Theme.negativeBackgroundColor
        ColumnLayout {
            id: tokenErrorColumn
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing
            PlasmaComponents.Label {
                text: "⚠ " + card.i18n.tr("Re-login required")
                color: Kirigami.Theme.negativeTextColor
                font.bold: true
            }
            PlasmaComponents.Label {
                text: card.account.isCodex ? card.i18n.tr("Run 'codex login' to log in") : card.i18n.tr("Run 'claude' to log in")
                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                color: Kirigami.Theme.negativeTextColor
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }
        }
    }

    // Rate limited (429 on the usage endpoint)
    Rectangle {
        visible: card.account.hasRateLimitError
        Layout.fillWidth: true
        Layout.preferredHeight: rateLimitColumn.implicitHeight + Kirigami.Units.largeSpacing
        radius: 5
        color: Kirigami.Theme.negativeBackgroundColor
        ColumnLayout {
            id: rateLimitColumn
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing
            PlasmaComponents.Label {
                text: "⚠ " + card.i18n.tr("Rate limited")
                color: Kirigami.Theme.negativeTextColor
                font.bold: true
            }
            PlasmaComponents.Label {
                text: card.i18n.tr("Auto-retry in") + " " + Math.round(card.account.rateLimitBackoffMs / 60000) + " min"
                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                color: Kirigami.Theme.negativeTextColor
            }
        }
    }

    // Transient server/network error - cached data is still shown
    Rectangle {
        visible: card.account.hasServerError
        Layout.fillWidth: true
        Layout.preferredHeight: serverErrorColumn.implicitHeight + Kirigami.Units.largeSpacing
        radius: 5
        color: Kirigami.Theme.neutralBackgroundColor
        ColumnLayout {
            id: serverErrorColumn
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing
            PlasmaComponents.Label {
                text: "⚠ " + card.i18n.tr("Service unavailable") + (card.account.errorStatus > 0 ? " (" + card.account.errorStatus + ")" : "")
                color: Kirigami.Theme.neutralTextColor
                font.bold: true
            }
            PlasmaComponents.Label {
                visible: card.account.errorDetail !== ""
                text: card.account.errorDetail
                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                color: Kirigami.Theme.neutralTextColor
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }
            PlasmaComponents.Label {
                text: card.i18n.tr("Showing last known data")
                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                color: Kirigami.Theme.disabledTextColor
                font.italic: true
            }
        }
    }

    // Codex rate-limit reached banner (fetch succeeded, but usage is blocked)
    Rectangle {
        visible: card.account.isCodex && card.account.codexBlocked
        Layout.fillWidth: true
        Layout.preferredHeight: blockedColumn.implicitHeight + Kirigami.Units.largeSpacing
        radius: 5
        color: Kirigami.Theme.negativeBackgroundColor
        ColumnLayout {
            id: blockedColumn
            anchors.fill: parent
            anchors.margins: Kirigami.Units.smallSpacing
            spacing: Kirigami.Units.smallSpacing
            PlasmaComponents.Label {
                text: "⚠ " + card.i18n.tr("Rate limit reached")
                color: Kirigami.Theme.negativeTextColor
                font.bold: true
            }
            PlasmaComponents.Label {
                text: card.i18n.tr("Usage is paused until the window resets")
                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                color: Kirigami.Theme.negativeTextColor
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }
        }
    }

    // Session usage
    ColumnLayout {
        Layout.fillWidth: true
        visible: card.account.sessionAvailable
        spacing: Kirigami.Units.smallSpacing
        RowLayout {
            Layout.fillWidth: true
            PlasmaComponents.Label { text: card.i18n.tr("Session (5hr)"); font.bold: true }
            Item { Layout.fillWidth: true }
            PlasmaComponents.Label {
                text: Math.round(card.account.sessionUsagePercent) + "%"
                color: card.usageColor(card.account.sessionUsagePercent)
                font.bold: true
            }
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 10
            radius: 5
            color: Kirigami.Theme.backgroundColor
            border.color: Kirigami.Theme.disabledTextColor
            border.width: 1
            Rectangle {
                width: parent.width * Math.min(card.account.sessionUsagePercent / 100, 1)
                height: parent.height
                radius: 5
                color: card.usageColor(card.account.sessionUsagePercent)
            }
            Rectangle {  // time-elapsed marker
                width: 2
                height: parent.height
                color: Kirigami.Theme.highlightColor
                visible: card.sessionTime >= 0
                x: card.sessionTime < 0 ? 0 : Math.min(parent.width - 2, parent.width * Math.min(card.sessionTime, 100) / 100)
            }
        }
        PlasmaComponents.Label {
            visible: card.sessionReset !== ""
            text: card.i18n.tr("Resets at:") + " " + card.sessionReset
                  + (card.account.sessionResetTime ? " (" + Utils.formatTimeRemaining(card.account.sessionResetTime, card.i18n) + ")" : "")
            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
            color: Kirigami.Theme.disabledTextColor
        }
    }

    // Weekly usage
    ColumnLayout {
        Layout.fillWidth: true
        visible: card.account.weeklyAvailable
        spacing: Kirigami.Units.smallSpacing
        RowLayout {
            Layout.fillWidth: true
            PlasmaComponents.Label { text: card.i18n.tr("Weekly (7day)"); font.bold: true }
            Item { Layout.fillWidth: true }
            PlasmaComponents.Label {
                text: Math.round(card.account.weeklyUsagePercent) + "%"
                color: card.usageColor(card.account.weeklyUsagePercent)
                font.bold: true
            }
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 10
            radius: 5
            color: Kirigami.Theme.backgroundColor
            border.color: Kirigami.Theme.disabledTextColor
            border.width: 1
            Rectangle {
                width: parent.width * Math.min(card.account.weeklyUsagePercent / 100, 1)
                height: parent.height
                radius: 5
                color: card.usageColor(card.account.weeklyUsagePercent)
            }
            Rectangle {  // time-elapsed marker
                width: 2
                height: parent.height
                color: Kirigami.Theme.highlightColor
                visible: card.weeklyTime >= 0
                x: card.weeklyTime < 0 ? 0 : Math.min(parent.width - 2, parent.width * Math.min(card.weeklyTime, 100) / 100)
            }
        }
        PlasmaComponents.Label {
            visible: card.weeklyReset !== ""
            text: card.i18n.tr("Resets:") + " " + card.weeklyReset
                  + (card.account.weeklyResetTime ? " (" + Utils.formatTimeRemaining(card.account.weeklyResetTime, card.i18n) + ")" : "")
            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
            color: Kirigami.Theme.disabledTextColor
        }
    }

    // Model breakdown (Claude only — Codex has no per-model split)
    ColumnLayout {
        visible: !card.account.isCodex
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing

        PlasmaComponents.Label {
            text: card.i18n.tr("By Model (Weekly)")
            font.bold: true
            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
        }

        // One row per scoped model the API reports
        Repeater {
            model: card.account.modelUsages
            RowLayout {
                id: modelRow
                required property var modelData
                Layout.fillWidth: true
                // Active-model dot: marks the model currently constraining the weekly limit
                Rectangle {
                    visible: modelRow.modelData.active === true
                    Layout.preferredWidth: 6
                    Layout.preferredHeight: 6
                    radius: 3
                    color: Kirigami.Theme.highlightColor
                }
                PlasmaComponents.Label {
                    text: modelRow.modelData.name
                    font.bold: modelRow.modelData.active === true
                }
                Item { Layout.fillWidth: true }
                Rectangle {
                    Layout.preferredWidth: 60
                    Layout.preferredHeight: 8
                    radius: 3
                    color: Kirigami.Theme.backgroundColor
                    border.color: Kirigami.Theme.disabledTextColor
                    border.width: 1
                    Rectangle {
                        width: parent.width * Math.min(modelRow.modelData.percent / 100, 1)
                        height: parent.height
                        radius: 3
                        color: card.usageColor(modelRow.modelData.percent)
                    }
                }
                PlasmaComponents.Label {
                    text: Math.round(modelRow.modelData.percent) + "%"
                    Layout.preferredWidth: 40
                    horizontalAlignment: Text.AlignRight
                }
            }
        }

        PlasmaComponents.Label {
            visible: !card.account.hasModelData
            text: card.i18n.tr("No model breakdown available")
            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
            color: Kirigami.Theme.disabledTextColor
            font.italic: true
        }
    }

    // Extra usage — Claude's "spend" pool (dollars that cover you past plan limits)
    ColumnLayout {
        visible: !card.account.isCodex && card.account.spendInfo !== null
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing
        RowLayout {
            Layout.fillWidth: true
            PlasmaComponents.Label {
                text: card.i18n.tr("Extra Usage")
                font.bold: true
                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
            }
            Item { Layout.fillWidth: true }
            PlasmaComponents.Label {
                text: card.account.spendInfo
                    ? Utils.formatMoney(card.account.spendInfo.usedMinor, card.account.spendInfo.exponent, card.account.spendInfo.currency)
                      + " / " + Utils.formatMoney(card.account.spendInfo.limitMinor, card.account.spendInfo.exponent, card.account.spendInfo.currency)
                    : ""
                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                color: Kirigami.Theme.disabledTextColor
            }
        }
        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 8
            radius: 3
            color: Kirigami.Theme.backgroundColor
            border.color: Kirigami.Theme.disabledTextColor
            border.width: 1
            Rectangle {
                width: parent.width * Math.min((card.account.spendInfo ? card.account.spendInfo.percent : 0) / 100, 1)
                height: parent.height
                radius: 3
                color: card.usageColor(card.account.spendInfo ? card.account.spendInfo.percent : 0)
            }
        }
    }

    // Credits — Codex balance, banked rate-limit resets, approx messages remaining
    ColumnLayout {
        id: creditsBlock
        visible: card.account.isCodex && card.account.codexCredits !== null
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing
        readonly property var credits: card.account.codexCredits

        PlasmaComponents.Label {
            text: card.i18n.tr("Credits")
            font.bold: true
            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
        }
        RowLayout {
            visible: creditsBlock.credits && (creditsBlock.credits.unlimited || creditsBlock.credits.balance !== null)
            Layout.fillWidth: true
            PlasmaComponents.Label { text: card.i18n.tr("Balance") }
            Item { Layout.fillWidth: true }
            PlasmaComponents.Label {
                text: !creditsBlock.credits ? ""
                    : (creditsBlock.credits.unlimited
                        ? card.i18n.tr("Unlimited")
                        : Utils.formatMoney(Math.round(creditsBlock.credits.balance * 100), 2, "USD"))
                font.bold: true
            }
        }
        RowLayout {
            visible: creditsBlock.credits && creditsBlock.credits.resetCredits > 0
            Layout.fillWidth: true
            PlasmaComponents.Label { text: card.i18n.tr("Reset credits") }
            Item { Layout.fillWidth: true }
            PlasmaComponents.Label {
                text: creditsBlock.credits ? "" + creditsBlock.credits.resetCredits : "0"
                font.bold: true
            }
        }
        RowLayout {
            visible: creditsBlock.credits && creditsBlock.credits.localMsg
            Layout.fillWidth: true
            PlasmaComponents.Label { text: card.i18n.tr("Local messages") }
            Item { Layout.fillWidth: true }
            PlasmaComponents.Label {
                text: creditsBlock.credits ? Utils.formatMsgRange(creditsBlock.credits.localMsg) : ""
                color: Kirigami.Theme.disabledTextColor
            }
        }
        RowLayout {
            visible: creditsBlock.credits && creditsBlock.credits.cloudMsg
            Layout.fillWidth: true
            PlasmaComponents.Label { text: card.i18n.tr("Cloud messages") }
            Item { Layout.fillWidth: true }
            PlasmaComponents.Label {
                text: creditsBlock.credits ? Utils.formatMsgRange(creditsBlock.credits.cloudMsg) : ""
                color: Kirigami.Theme.disabledTextColor
            }
        }
    }

    // Footer: polling mode + last update
    RowLayout {
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing
        Kirigami.Icon {
            visible: card.account.inLowPowerMode || card.account.inSlowPollingMode
            Layout.preferredWidth: Kirigami.Units.iconSizes.small
            Layout.preferredHeight: Kirigami.Units.iconSizes.small
            source: card.account.inLowPowerMode ? "battery-low" : "speedometer"
        }
        PlasmaComponents.Label {
            visible: card.account.inLowPowerMode || card.account.inSlowPollingMode
            text: card.account.inLowPowerMode ? card.i18n.tr("Low power mode - paused until session resets") : card.i18n.tr("Slow polling mode")
            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
            color: Kirigami.Theme.disabledTextColor
            font.italic: true
            elide: Text.ElideRight
            Layout.fillWidth: true
        }
        Item { visible: !(card.account.inLowPowerMode || card.account.inSlowPollingMode); Layout.fillWidth: true }
        PlasmaComponents.Label {
            text: card.lastUpdate !== "" ? card.i18n.tr("Updated:") + " " + card.lastUpdate : card.i18n.tr("Loading...")
            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
            color: Kirigami.Theme.disabledTextColor
        }
    }
}
