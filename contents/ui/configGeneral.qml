/*
    SPDX-FileCopyrightText: 2025 izll
    SPDX-License-Identifier: GPL-3.0-or-later
*/

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import "Utils.js" as Utils

KCM.SimpleKCM {
    id: configPage

    property string cfg_language
    property string cfg_accounts
    // Legacy single-account keys: only read, to seed the list on first open.
    property string cfg_provider
    property string cfg_claudeBaseFolder
    property string cfg_codexBaseFolder
    property string cfg_baseUrl
    property string cfg_apiKey
    property int cfg_refreshInterval
    property bool cfg_use12HourFormat
    property bool cfg_lowPowerModeEnabled
    property bool cfg_slowPollingEnabled
    property int cfg_slowPollingInterval
    property int cfg_slowPollingThreshold
    property string cfg_panelLayout
    property bool cfg_showIcon
    property bool cfg_showAccountLabels
    property string cfg_panelStyle
    property bool cfg_showSession
    property bool cfg_showWeekly
    property bool cfg_showTopModel
    property bool cfg_showStatus
    property double cfg_backgroundOpacity

    // Translation helper
    Translations {
        id: trans
        currentLanguage: cfg_language || "system"
    }

    function tr(text) { return trans.tr(text); }

    readonly property var languageValues: [
        "system", "en_US", "hu_HU", "de_DE", "fr_FR", "es_ES",
        "it_IT", "pt_BR", "ru_RU", "pl_PL", "nl_NL", "tr_TR",
        "ja_JP", "ko_KR", "zh_CN", "zh_TW"
    ]

    readonly property var languageNames: [
        tr("System default"), "English", "Magyar", "Deutsch",
        "Français", "Español", "Italiano", "Português (Brasil)",
        "Русский", "Polski", "Nederlands", "Türkçe",
        "日本語", "한국어", "简体中文", "繁體中文"
    ]

    // --- Accounts model -------------------------------------------------------
    // The dialog edits a ListModel; every change serializes back to cfg_accounts.
    // Plasma's config dialog assigns the cfg_* values AFTER the page is created,
    // so the model is (re)loaded from onCfg_accountsChanged, not onCompleted.
    // lastSerialized stops our own saveAccounts() write from reloading the model.
    ListModel { id: accountsModel }
    property string lastSerialized: ""

    onCfg_accountsChanged: loadAccounts()
    Component.onCompleted: loadAccounts()

    function loadAccounts() {
        if (cfg_accounts === lastSerialized && accountsModel.count > 0) return
        lastSerialized = cfg_accounts
        var list = Utils.parseAccounts(cfg_accounts)
            || Utils.accountFromLegacy({
                provider: cfg_provider, claudeBaseFolder: cfg_claudeBaseFolder,
                codexBaseFolder: cfg_codexBaseFolder, baseUrl: cfg_baseUrl, apiKey: cfg_apiKey
            })
        accountsModel.clear()
        for (var i = 0; i < list.length; i++) accountsModel.append(list[i])
    }

    function saveAccounts() {
        var list = []
        for (var i = 0; i < accountsModel.count; i++) {
            var a = accountsModel.get(i)
            list.push(Utils.normalizeAccount({
                provider: a.provider, folder: a.folder, label: a.label, baseUrl: a.baseUrl, apiKey: a.apiKey
            }))
        }
        lastSerialized = JSON.stringify(list)
        cfg_accounts = lastSerialized
    }

    function setAccountField(index, role, value) {
        if (accountsModel.get(index)[role] === value) return
        accountsModel.setProperty(index, role, value)
        saveAccounts()
    }

    function addAccount(provider) {
        accountsModel.append(Utils.normalizeAccount({ provider: provider }))
        saveAccounts()
    }

    ColumnLayout {
        spacing: Kirigami.Units.largeSpacing

        Kirigami.FormLayout {
            id: topForm
            Layout.fillWidth: true
            twinFormLayouts: [bottomForm]

            QQC2.ComboBox {
                id: languageCombo
                Kirigami.FormData.label: tr("Language:")
                model: languageNames
                currentIndex: languageValues.indexOf(cfg_language)
                onActivated: index => { cfg_language = languageValues[index] }
            }

            RowLayout {
                Kirigami.FormData.label: tr("Refresh interval:")
                QQC2.SpinBox {
                    from: 1
                    to: 999
                    stepSize: 1
                    value: cfg_refreshInterval
                    onValueChanged: cfg_refreshInterval = value
                }
                QQC2.Label { text: tr("minutes") }
            }

            QQC2.Label {
                visible: cfg_refreshInterval < 5
                text: "⚠ " + tr("Values under 5 min may cause rate limiting")
                color: Kirigami.Theme.negativeTextColor
                font.italic: true
                Layout.fillWidth: true
            }

            QQC2.ComboBox {
                Kirigami.FormData.label: tr("Time format:")
                model: [tr("24-hour"), tr("12-hour (AM/PM)")]
                currentIndex: cfg_use12HourFormat ? 1 : 0
                onActivated: index => { cfg_use12HourFormat = index === 1 }
            }
        }

        // --- Accounts ---------------------------------------------------------
        Kirigami.Heading {
            level: 3
            text: tr("Accounts")
        }

        QQC2.Label {
            Layout.fillWidth: true
            text: tr("Each account is polled independently. Add one per subscription you want to watch; two Claude accounts need separate config folders.")
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            wrapMode: Text.WordWrap
        }

        Repeater {
            model: accountsModel

            QQC2.Frame {
                id: accountRow
                required property int index
                required property string provider
                required property string folder
                required property string label
                required property string baseUrl
                required property string apiKey
                readonly property bool isCodex: provider === "codex"
                Layout.fillWidth: true

                GridLayout {
                    anchors.fill: parent
                    columns: 2
                    columnSpacing: Kirigami.Units.largeSpacing
                    rowSpacing: Kirigami.Units.smallSpacing

                    QQC2.Label { text: tr("Provider:") }
                    RowLayout {
                        Layout.fillWidth: true
                        QQC2.ComboBox {
                            model: ["Claude", "OpenAI Codex"]
                            currentIndex: accountRow.isCodex ? 1 : 0
                            onActivated: index => {
                                var p = index === 1 ? "codex" : "claude"
                                if (p === accountRow.provider) return
                                // Switching provider: reset the folder to that provider's default
                                // unless the user had customised it away from the old default.
                                if (accountRow.folder === Utils.defaultFolder(accountRow.provider))
                                    configPage.setAccountField(accountRow.index, "folder", Utils.defaultFolder(p))
                                configPage.setAccountField(accountRow.index, "provider", p)
                            }
                        }
                        Item { Layout.fillWidth: true }
                        QQC2.ToolButton {
                            icon.name: "edit-delete"
                            text: tr("Remove")
                            display: QQC2.AbstractButton.IconOnly
                            QQC2.ToolTip.text: tr("Remove")
                            QQC2.ToolTip.visible: hovered
                            onClicked: {
                                accountsModel.remove(accountRow.index)
                                configPage.saveAccounts()
                            }
                        }
                    }

                    QQC2.Label { text: tr("Label:") }
                    QQC2.TextField {
                        Layout.fillWidth: true
                        text: accountRow.label
                        placeholderText: tr("Optional name, e.g. Work")
                        onTextEdited: configPage.setAccountField(accountRow.index, "label", text)
                    }

                    QQC2.Label { text: accountRow.isCodex ? tr("Codex base folder:") : tr("Claude base folder:") }
                    QQC2.TextField {
                        Layout.fillWidth: true
                        text: accountRow.folder
                        placeholderText: Utils.defaultFolder(accountRow.provider)
                        onTextEdited: configPage.setAccountField(accountRow.index, "folder", text)
                    }

                    Item { Layout.preferredHeight: 1 }
                    QQC2.Label {
                        Layout.fillWidth: true
                        text: accountRow.isCodex
                            ? tr("Folder containing auth.json created by 'codex login'")
                            : tr("Folder containing .credentials.json (e.g. $HOME/.claude-work for a second account)")
                        font: Kirigami.Theme.smallFont
                        opacity: 0.7
                        wrapMode: Text.WordWrap
                    }

                    QQC2.Label { visible: !accountRow.isCodex; text: tr("Base URL:") }
                    QQC2.TextField {
                        visible: !accountRow.isCodex
                        Layout.fillWidth: true
                        text: accountRow.baseUrl
                        placeholderText: tr("Optional custom API endpoint")
                        onTextEdited: configPage.setAccountField(accountRow.index, "baseUrl", text)
                    }

                    QQC2.Label { visible: !accountRow.isCodex && accountRow.baseUrl !== ""; text: tr("API key:") }
                    QQC2.TextField {
                        visible: !accountRow.isCodex && accountRow.baseUrl !== ""
                        Layout.fillWidth: true
                        text: accountRow.apiKey
                        placeholderText: "sk-ant-..."
                        echoMode: TextInput.Password
                        onTextEdited: configPage.setAccountField(accountRow.index, "apiKey", text)
                    }
                }
            }
        }

        RowLayout {
            QQC2.Button {
                icon.name: "list-add"
                text: tr("Add Claude account")
                onClicked: configPage.addAccount("claude")
            }
            QQC2.Button {
                icon.name: "list-add"
                text: tr("Add Codex account")
                onClicked: configPage.addAccount("codex")
            }
        }

        Kirigami.FormLayout {
            id: bottomForm
            Layout.fillWidth: true
            twinFormLayouts: [topForm]

            Kirigami.Separator {
                Kirigami.FormData.isSection: true
                Kirigami.FormData.label: tr("Power Saving")
            }

            QQC2.CheckBox {
                Kirigami.FormData.label: tr("Low power mode:")
                text: tr("Pause polling when session hits 100%")
                checked: cfg_lowPowerModeEnabled
                onCheckedChanged: cfg_lowPowerModeEnabled = checked
            }

            QQC2.CheckBox {
                Kirigami.FormData.label: tr("Slow polling:")
                text: tr("Reduce poll frequency when usage unchanged")
                checked: cfg_slowPollingEnabled
                onCheckedChanged: cfg_slowPollingEnabled = checked
            }

            RowLayout {
                Kirigami.FormData.label: tr("Slow poll interval:")
                enabled: cfg_slowPollingEnabled
                QQC2.SpinBox {
                    from: 1
                    to: 999
                    stepSize: 1
                    value: cfg_slowPollingInterval
                    onValueChanged: cfg_slowPollingInterval = value
                }
                QQC2.Label { text: tr("minutes") }
            }

            RowLayout {
                Kirigami.FormData.label: tr("Unchanged polls threshold:")
                enabled: cfg_slowPollingEnabled
                QQC2.SpinBox {
                    from: 1
                    to: 99
                    stepSize: 1
                    value: cfg_slowPollingThreshold
                    onValueChanged: cfg_slowPollingThreshold = value
                }
                QQC2.Label { text: tr("consecutive polls") }
            }

            Kirigami.Separator {
                Kirigami.FormData.isSection: true
                Kirigami.FormData.label: tr("Panel display")
            }

            QQC2.ComboBox {
                Kirigami.FormData.label: tr("Layout:")
                model: [tr("Horizontal"), tr("Vertical")]
                currentIndex: cfg_panelLayout === "vertical" ? 1 : 0
                onActivated: index => { cfg_panelLayout = index === 1 ? "vertical" : "horizontal" }
            }

            QQC2.CheckBox {
                Kirigami.FormData.label: tr("Icon:")
                text: tr("Show provider icon")
                checked: cfg_showIcon
                onCheckedChanged: cfg_showIcon = checked
            }

            QQC2.CheckBox {
                text: tr("Show account names")
                checked: cfg_showAccountLabels
                onCheckedChanged: cfg_showAccountLabels = checked
            }

            QQC2.ComboBox {
                Kirigami.FormData.label: tr("Style:")
                model: [tr("Text"), tr("Circular"), tr("Bar")]
                currentIndex: cfg_panelStyle === "circular" ? 1 : cfg_panelStyle === "bar" ? 2 : 0
                onActivated: index => { cfg_panelStyle = ["text", "circular", "bar"][index] }
            }

            QQC2.CheckBox {
                Kirigami.FormData.label: tr("Show in panel:")
                text: tr("Session (5hr)")
                checked: cfg_showSession
                onCheckedChanged: cfg_showSession = checked
            }

            QQC2.CheckBox {
                text: tr("Weekly (7day)")
                checked: cfg_showWeekly
                onCheckedChanged: cfg_showWeekly = checked
            }

            QQC2.CheckBox {
                text: tr("Top model")
                checked: cfg_showTopModel
                onCheckedChanged: cfg_showTopModel = checked
            }

            QQC2.CheckBox {
                Kirigami.FormData.label: tr("Service status:")
                text: tr("Show status.claude.com issues")
                checked: cfg_showStatus
                onCheckedChanged: cfg_showStatus = checked
            }

            RowLayout {
                Kirigami.FormData.label: tr("Background opacity (desktop):")
                QQC2.Slider {
                    id: opacitySlider
                    from: 0.0
                    to: 1.0
                    stepSize: 0.05
                    value: cfg_backgroundOpacity
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 10
                    onMoved: cfg_backgroundOpacity = value
                }
                QQC2.Label {
                    text: Math.round(opacitySlider.value * 100) + "%"
                    Layout.preferredWidth: Kirigami.Units.gridUnit * 2
                }
            }
        }
    }
}
