pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtCore
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as Plasma5Support
import org.kde.plasma.core as PlasmaCore
import "Utils.js" as Utils

// Claude / Codex usage widget. One widget instance tracks any number of
// accounts (Plasmoid.configuration.accounts); each is an Account object that
// owns its own polling, backoff and cache. This file composes them into the
// panel and popup, and holds the one piece of global state: the Claude
// service status (status.claude.com), shared across every Claude account.
//
// Shell access is limited to reading credentials files through a single
// CredentialsReader with fixed command strings. Everything else is
// XMLHttpRequest and QtCore Settings. See issues/001 for why that matters.
PlasmoidItem {
    id: root

    Translations {
        id: i18n
        currentLanguage: Plasmoid.configuration.language || "system"
    }

    // Absolute home directory. Config strings use "$HOME/..." or "~/..." (they
    // were originally shell-expanded); Utils.expandHome() resolves them for
    // QtCore Settings, which needs a real path.
    readonly property string homeDir: StandardPaths.writableLocation(StandardPaths.HomeLocation).toString().replace(/^file:\/\//, "")

    // Bumped every minute so time-progress rings/markers repaint as windows elapse.
    property int minuteTick: 0

    // --- Accounts ----------------------------------------------------------------
    // Parsed account list. Falls back to the pre-multi-account single-account keys
    // (provider / claudeBaseFolder / codexBaseFolder / baseUrl / apiKey) so an
    // existing install keeps working; Component.onCompleted then writes the
    // migrated list back so the settings dialog shows it.
    readonly property var accountConfigs: Utils.parseAccounts(Plasmoid.configuration.accounts)
        || Utils.accountFromLegacy(Plasmoid.configuration)

    // Live Account objects, in config order. Rebuilt whenever the Instantiator changes.
    property var accounts: []
    readonly property bool hasClaudeAccount: {
        for (var i = 0; i < accounts.length; i++)
            if (!accounts[i].isCodex) return true
        return false
    }

    CredentialsReader { id: credentialsReader }

    Instantiator {
        id: accountFactory
        model: root.accountConfigs
        delegate: Account {
            required property var modelData
            provider: modelData.provider
            folder: modelData.folder
            label: modelData.label
            baseUrl: modelData.baseUrl
            apiKey: modelData.apiKey
            i18n: i18n
            reader: credentialsReader
            homeDir: root.homeDir
        }
        onObjectAdded: Qt.callLater(root.rebuildAccounts)
        onObjectRemoved: Qt.callLater(root.rebuildAccounts)
    }

    function rebuildAccounts() {
        var list = []
        for (var i = 0; i < accountFactory.count; i++) {
            var obj = accountFactory.objectAt(i)
            if (obj) list.push(obj)
        }
        root.accounts = list
    }

    function refreshAll() {
        for (var i = 0; i < root.accounts.length; i++)
            root.accounts[i].refresh()
    }

    Timer {
        id: minuteTimer
        interval: 60000
        running: true
        repeat: true
        onTriggered: {
            root.minuteTick++
            for (var i = 0; i < root.accounts.length; i++)
                root.accounts[i].updateStale()
        }
    }

    // --- Claude status page (status.claude.com) -------------------------------------
    // Global/public data — the same for every account — so it lives in ONE shared
    // cache file that all widget instances read, and only whichever instance finds
    // the cache stale actually hits the network.
    property string statusIndicator: "none"   // none | minor | major | critical | maintenance
    property string statusDescription: ""
    property var statusIncidents: []           // [{name, impact, status, shortlink}]
    property double statusLastFetch: 0
    readonly property bool statusHasIssue: root.statusIndicator !== "none" && root.statusIndicator !== ""
    // Irrelevant unless at least one Claude account is configured.
    readonly property bool statusEnabled: Plasmoid.configuration.showStatus !== false && root.hasClaudeAccount
    readonly property string statusCacheFilePath: root.homeDir + "/.local/share/claude-status-cache.ini"
    readonly property int statusTtlMs: 120000  // one network poll per machine per 2 min, shared
    readonly property string userAgent: "plasma-claude-usage-widget"

    // Severity → theme color for the panel badge and popup banner.
    function statusColor(indicator) {
        if (indicator === "critical" || indicator === "major")
            return Kirigami.Theme.negativeTextColor
        if (indicator === "maintenance")
            return Kirigami.Theme.highlightColor
        return Kirigami.Theme.neutralTextColor  // minor / anything else
    }

    Settings {
        id: statusCache
        location: "file://" + root.statusCacheFilePath
    }

    function applyStatusCache() {
        statusCache.sync()
        var raw = String(statusCache.value("json", "")).trim()
        var age = Number.POSITIVE_INFINITY
        if (raw.length > 5) {
            try {
                var cache = JSON.parse(raw)
                age = Date.now() - (cache.timestamp || 0)
                // Apply whatever the cache holds so the UI reflects the latest
                // known state even when it's this instance's turn to refresh.
                root.statusIndicator = cache.indicator || "none"
                root.statusDescription = cache.description || ""
                root.statusIncidents = cache.incidents || []
                root.statusLastFetch = cache.timestamp || 0
            } catch (e) {
                console.log("Claude Usage: Status cache parse error:", e)
                age = Number.POSITIVE_INFINITY
            }
        }
        // Cooperative TTL: only the instance that sees stale/absent cache polls.
        if (age > root.statusTtlMs)
            fetchStatus()
    }

    function saveStatusCache() {
        var cache = {
            indicator: root.statusIndicator,
            description: root.statusDescription,
            incidents: root.statusIncidents,
            timestamp: root.statusLastFetch
        }
        statusCache.setValue("json", JSON.stringify(cache))
        statusCache.sync()
    }

    // Step 1: tiny status.json (~200 bytes) for the overall indicator.
    function fetchStatus() {
        var xhr = new XMLHttpRequest()
        xhr.open("GET", "https://status.claude.com/api/v2/status.json")
        xhr.setRequestHeader("User-Agent", root.userAgent)
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            if (xhr.status !== 200) {
                console.log("Claude Usage: Status fetch failed:", xhr.status)
                return  // keep last known status; try again next tick
            }
            try {
                var data = JSON.parse(xhr.responseText)
                var indicator = (data.status && data.status.indicator) || "none"
                root.statusIndicator = indicator
                root.statusDescription = (data.status && data.status.description) || ""
                if (indicator !== "none") {
                    // Step 2: pull incident details only when something is wrong.
                    fetchStatusIncidents()
                } else {
                    root.statusIncidents = []
                    root.statusLastFetch = Date.now()
                    saveStatusCache()
                }
            } catch (e) {
                console.log("Claude Usage: Status parse error:", e)
            }
        }
        xhr.send()
    }

    // Step 2: unresolved incidents (only fetched when the indicator isn't "none").
    function fetchStatusIncidents() {
        var xhr = new XMLHttpRequest()
        xhr.open("GET", "https://status.claude.com/api/v2/incidents/unresolved.json")
        xhr.setRequestHeader("User-Agent", root.userAgent)
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            var incidents = []
            if (xhr.status === 200) {
                try {
                    var list = (JSON.parse(xhr.responseText).incidents) || []
                    for (var i = 0; i < list.length; i++) {
                        incidents.push({
                            name: list[i].name || "",
                            impact: list[i].impact || "none",
                            status: list[i].status || "",
                            shortlink: list[i].shortlink || ""
                        })
                    }
                } catch (e) {
                    console.log("Claude Usage: Incidents parse error:", e)
                }
            }
            root.statusIncidents = incidents
            root.statusLastFetch = Date.now()
            saveStatusCache()
        }
        xhr.send()
    }

    // Read the shared cache each minute; applyStatusCache decides whether to poll.
    Timer {
        id: statusTimer
        interval: 60000
        running: root.statusEnabled
        repeat: true
        onTriggered: applyStatusCache()
    }
    onStatusEnabledChanged: if (statusEnabled) applyStatusCache()

    // --- Compact representation (panel) ---------------------------------------------
    readonly property bool isVerticalLayout: Plasmoid.configuration.panelLayout === "vertical"

    compactRepresentation: Item {
        Layout.minimumWidth: panelGrid.implicitWidth + Kirigami.Units.largeSpacing * 2
        Layout.minimumHeight: root.isVerticalLayout ? panelGrid.implicitHeight + Kirigami.Units.largeSpacing * 2 : Kirigami.Units.iconSizes.medium
        Layout.preferredWidth: panelGrid.implicitWidth + Kirigami.Units.largeSpacing * 2
        Layout.preferredHeight: root.isVerticalLayout ? panelGrid.implicitHeight + Kirigami.Units.largeSpacing * 2 : -1

        MouseArea {
            anchors.fill: parent
            onClicked: root.expanded = !root.expanded
        }

        GridLayout {
            id: panelGrid
            anchors.centerIn: parent
            width: implicitWidth
            // Fill the panel height horizontally so bar-style metrics can stretch.
            height: root.isVerticalLayout ? implicitHeight : parent.height
            columns: root.isVerticalLayout ? 1 : -1
            rows: root.isVerticalLayout ? -1 : 1
            flow: root.isVerticalLayout ? GridLayout.TopToBottom : GridLayout.LeftToRight
            columnSpacing: Kirigami.Units.largeSpacing
            rowSpacing: Kirigami.Units.smallSpacing

            Repeater {
                model: root.accounts
                PanelAccount {
                    required property var modelData
                    account: modelData
                    tick: root.minuteTick
                    vertical: root.isVerticalLayout
                    statusIssue: root.statusEnabled && root.statusHasIssue && !modelData.isCodex
                    statusColor: root.statusColor(root.statusIndicator)
                    Layout.fillHeight: !root.isVerticalLayout
                    Layout.alignment: Qt.AlignCenter
                }
            }
        }
    }

    // --- Full representation (popup) -------------------------------------------------
    fullRepresentation: Item {
        Layout.minimumWidth: Kirigami.Units.gridUnit * 14
        Layout.preferredWidth: Kirigami.Units.gridUnit * 16
        // Size the pane to its content. contentColumn is anchored to the Item,
        // but its implicitHeight still reflects the natural content height.
        // Width is fixed, so wrapping labels can't create a binding loop
        // through height.
        //
        // The minimum tracks the content too (capped to the screen): Plasma
        // saves the popup size in the applet config (popupHeight) and from
        // then on ignores the preferred size, so a size saved when the widget
        // showed less would clip the cards. The minimum is always enforced.
        readonly property real contentHeight: Math.max(Kirigami.Units.gridUnit * 18,
            contentColumn.implicitHeight + Kirigami.Units.largeSpacing * 2)
        Layout.preferredHeight: contentHeight
        Layout.minimumHeight: Math.min(contentHeight, Math.max(Kirigami.Units.gridUnit * 16,
            Screen.desktopAvailableHeight * 0.75))

        ColumnLayout {
            id: contentColumn
            anchors.fill: parent
            anchors.margins: Kirigami.Units.largeSpacing
            spacing: Kirigami.Units.mediumSpacing

            // Header. With a single account, its name and plan live here and the
            // card skips its own header row.
            RowLayout {
                Layout.fillWidth: true
                PlasmaComponents.Label {
                    text: root.accounts.length === 1
                        ? (root.accounts[0].isCodex ? i18n.tr("Codex Usage") : i18n.tr("Claude Usage"))
                        : i18n.tr("Usage")
                    font.bold: true
                    font.pixelSize: Kirigami.Theme.defaultFont.pixelSize * 1.3
                }
                Item { Layout.fillWidth: true }
                Rectangle {
                    visible: root.accounts.length === 1 && root.accounts[0].planName !== ""
                    Layout.preferredWidth: planLabel.implicitWidth + Kirigami.Units.smallSpacing * 2
                    Layout.preferredHeight: planLabel.implicitHeight + Kirigami.Units.smallSpacing
                    radius: 3
                    color: Kirigami.Theme.highlightColor
                    PlasmaComponents.Label {
                        id: planLabel
                        anchors.centerIn: parent
                        text: root.accounts.length === 1 ? root.accounts[0].planName : ""
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        color: Kirigami.Theme.highlightedTextColor
                    }
                }
            }

            // Claude status page banner — shown when status.claude.com reports an
            // active incident. Lists each unresolved incident by name + state.
            Rectangle {
                visible: root.statusEnabled && root.statusHasIssue
                Layout.fillWidth: true
                Layout.preferredHeight: statusColumn.implicitHeight + Kirigami.Units.largeSpacing
                radius: 5
                color: Kirigami.Theme.neutralBackgroundColor

                ColumnLayout {
                    id: statusColumn
                    anchors.fill: parent
                    anchors.margins: Kirigami.Units.smallSpacing
                    spacing: Kirigami.Units.smallSpacing / 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Kirigami.Units.smallSpacing
                        Rectangle {
                            Layout.preferredWidth: 8
                            Layout.preferredHeight: 8
                            radius: 4
                            Layout.alignment: Qt.AlignVCenter
                            color: root.statusColor(root.statusIndicator)
                        }
                        PlasmaComponents.Label {
                            text: root.statusDescription !== "" ? root.statusDescription : i18n.tr("Service issue")
                            color: root.statusColor(root.statusIndicator)
                            font.bold: true
                            Layout.fillWidth: true
                            wrapMode: Text.WordWrap
                        }
                    }

                    Repeater {
                        model: root.statusIncidents
                        PlasmaComponents.Label {
                            required property var modelData
                            Layout.fillWidth: true
                            text: "• " + modelData.name
                                + (modelData.status ? " (" + modelData.status + ")" : "")
                            font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                            wrapMode: Text.WordWrap
                        }
                    }

                    PlasmaComponents.Label {
                        visible: root.statusIncidents.length === 0
                        text: i18n.tr("See status.claude.com for details")
                        font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                        opacity: 0.8
                        Layout.fillWidth: true
                        wrapMode: Text.WordWrap
                    }
                }
            }

            // Cards scroll when the popup is shorter than the content (many
            // accounts, small screen, or a popup size Plasma saved earlier).
            PlasmaComponents.ScrollView {
                id: cardScroll
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.preferredHeight: cardColumn.implicitHeight
                contentWidth: availableWidth

                ColumnLayout {
                    id: cardColumn
                    width: cardScroll.availableWidth
                    spacing: Kirigami.Units.mediumSpacing

                    // One card per account, separated by rules
                    Repeater {
                        model: root.accounts
                        ColumnLayout {
                            id: cardWrap
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: Kirigami.Units.mediumSpacing

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 1
                                color: Kirigami.Theme.disabledTextColor
                                opacity: 0.3
                            }

                            AccountCard {
                                account: cardWrap.modelData
                                i18n: i18n
                                tick: root.minuteTick
                                showHeader: root.accounts.length > 1
                            }
                        }
                    }

                    PlasmaComponents.Label {
                        visible: root.accounts.length === 0
                        text: i18n.tr("No accounts configured")
                        font.italic: true
                        color: Kirigami.Theme.disabledTextColor
                    }
                }
            }

            // Rate limit warning
            PlasmaComponents.Label {
                visible: (Plasmoid.configuration.refreshInterval || 5) < 5
                text: "⚠ " + i18n.tr("Values under 5 min may cause rate limiting")
                font.pixelSize: Kirigami.Theme.smallFont.pixelSize
                color: Kirigami.Theme.neutralTextColor
                font.italic: true
                Layout.fillWidth: true
                wrapMode: Text.WordWrap
            }

            // Footer
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                color: Kirigami.Theme.disabledTextColor
                opacity: 0.3
            }

            RowLayout {
                Layout.fillWidth: true
                Item { Layout.fillWidth: true }
                PlasmaComponents.Button {
                    icon.name: "view-refresh"
                    text: i18n.tr("Refresh")
                    onClicked: root.refreshAll()
                }
            }
        }
    }

    // Install icon to system theme for about page
    Plasma5Support.DataSource {
        id: iconInstaller
        engine: "executable"
        connectedSources: []
        onNewData: function(sourceName, data) { disconnectSource(sourceName) }
    }

    Component.onCompleted: {
        console.log("Claude Usage: Widget loaded,", root.accountConfigs.length, "account(s)")
        var iconSource = Qt.resolvedUrl("../icons/claude-usage-widget.svg").toString().replace("file://", "")
        iconInstaller.connectSource("bash -c 'ICON_DIR=${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/scalable/apps && mkdir -p $ICON_DIR && cp \"" + iconSource + "\" $ICON_DIR/claude-usage-widget.svg && chmod 644 $ICON_DIR/claude-usage-widget.svg 2>/dev/null'")
        // One-time migration: persist the account list synthesized from the legacy
        // single-account keys so the settings dialog shows and edits it.
        if (!Utils.parseAccounts(Plasmoid.configuration.accounts)) {
            Plasmoid.configuration.accounts = JSON.stringify(root.accountConfigs)
            console.log("Claude Usage: Migrated legacy single-account config to accounts list")
        }
        if (root.statusEnabled)
            applyStatusCache()
    }

    // Only use custom background on desktop, panel keeps default Plasma background
    readonly property bool isOnPanel: Plasmoid.location === PlasmaCore.Types.TopEdge
        || Plasmoid.location === PlasmaCore.Types.BottomEdge
        || Plasmoid.location === PlasmaCore.Types.LeftEdge
        || Plasmoid.location === PlasmaCore.Types.RightEdge

    Plasmoid.backgroundHints: isOnPanel ? PlasmaCore.Types.DefaultBackground : PlasmaCore.Types.NoBackground

    // Custom background with configurable opacity (desktop only)
    Rectangle {
        visible: !root.isOnPanel
        anchors.fill: parent
        color: Kirigami.Theme.backgroundColor
        opacity: Plasmoid.configuration.backgroundOpacity
        radius: Kirigami.Units.cornerRadius
    }

    Plasmoid.icon: "claude-usage-widget"
    toolTipMainText: root.accounts.length === 1
        ? (root.accounts[0].isCodex ? i18n.tr("Codex Usage") : i18n.tr("Claude Usage"))
        : i18n.tr("Usage")
    toolTipSubText: {
        var lines = []
        for (var a = 0; a < root.accounts.length; a++) {
            var acct = root.accounts[a]
            var parts = []
            if (Plasmoid.configuration.showSession !== false && acct.sessionAvailable)
                parts.push(i18n.tr("Session (5hr)") + ": " + Math.round(acct.sessionUsagePercent) + "%")
            if (Plasmoid.configuration.showWeekly !== false && acct.weeklyAvailable)
                parts.push(i18n.tr("Weekly (7day)") + ": " + Math.round(acct.weeklyUsagePercent) + "%")
            for (var i = 0; i < acct.modelUsages.length; i++)
                parts.push(acct.modelUsages[i].name + ": " + Math.round(acct.modelUsages[i].percent) + "%")
            lines.push((root.accounts.length > 1 ? acct.displayName + " — " : "") + parts.join(" | "))
        }
        return lines.join("\n")
    }
}
