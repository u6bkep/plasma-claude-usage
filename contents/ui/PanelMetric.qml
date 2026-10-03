import QtQuick
import QtQuick.Layouts
import org.kde.plasma.components as PlasmaComponents
import org.kde.kirigami as Kirigami
import "Utils.js" as Utils

// One usage figure in the compact (panel) representation, drawn in the
// configured style: "text" (dot + percent), "circular" (ring), or "bar".
// The inner ring / marker shows how far through the window we are.
Item {
    id: metric

    property string style: "text"
    property real percent: 0
    property var resetTime: null
    property double windowMs: 0
    property int tick: 0            // bumped each minute so the time marker moves
    property bool vertical: false   // panel is a vertical column (no row separators)
    property bool dimmed: false     // data may be out of date

    readonly property real timePercent: {
        tick  // re-evaluate each minute
        return Utils.timeElapsedPercent(resetTime, windowMs)
    }

    function usageColor(p) {
        if (p < 50) return Kirigami.Theme.positiveTextColor
        if (p < 80) return Kirigami.Theme.neutralTextColor
        return Kirigami.Theme.negativeTextColor
    }

    opacity: dimmed ? 0.6 : 1.0
    implicitWidth: style === "text" ? textRow.implicitWidth : style === "bar" ? 32 : 28
    implicitHeight: style === "text" ? textRow.implicitHeight : style === "bar" ? 16 : 28
    Layout.preferredWidth: implicitWidth
    Layout.preferredHeight: implicitHeight
    Layout.fillHeight: style === "bar"

    // === TEXT ===
    RowLayout {
        id: textRow
        visible: metric.style === "text"
        anchors.centerIn: parent
        spacing: Kirigami.Units.smallSpacing
        Rectangle {
            Layout.preferredWidth: 10
            Layout.preferredHeight: 10
            radius: 5
            color: metric.usageColor(metric.percent)
        }
        PlasmaComponents.Label {
            text: Math.round(metric.percent) + "%"
            font.pixelSize: Kirigami.Theme.defaultFont.pixelSize
            font.bold: true
        }
    }

    // === CIRCULAR ===
    Canvas {
        id: ring
        visible: metric.style === "circular"
        anchors.fill: parent
        property real _percent: metric.percent
        property real _time: metric.timePercent
        on_PercentChanged: requestPaint()
        on_TimeChanged: requestPaint()
        onVisibleChanged: if (visible) requestPaint()
        Component.onCompleted: requestPaint()

        onPaint: {
            var ctx = getContext("2d")
            var w = width, h = height
            var centerX = w / 2, centerY = h / 2
            var radius = Math.min(w, h) / 2 - 2
            var lineWidth = 3
            var startAngle = -Math.PI / 2
            var endAngle = startAngle + (2 * Math.PI * Math.min(metric.percent, 100) / 100)

            ctx.reset()

            // Background circle
            ctx.beginPath()
            ctx.arc(centerX, centerY, radius, 0, 2 * Math.PI)
            ctx.strokeStyle = Kirigami.Theme.disabledTextColor
            ctx.globalAlpha = 0.3
            ctx.lineWidth = lineWidth
            ctx.stroke()

            // Usage arc
            if (metric.percent > 0) {
                ctx.beginPath()
                ctx.arc(centerX, centerY, radius, startAngle, endAngle)
                ctx.strokeStyle = metric.usageColor(metric.percent)
                ctx.globalAlpha = 1.0
                ctx.lineWidth = lineWidth
                ctx.lineCap = "round"
                ctx.stroke()
            }

            // Inner "time elapsed" ring
            var timePercent = metric.timePercent
            if (timePercent >= 0) {
                var innerLineWidth = 2
                var innerRadius = radius - lineWidth - 1.5
                if (innerRadius > 1) {
                    ctx.beginPath()
                    ctx.arc(centerX, centerY, innerRadius, 0, 2 * Math.PI)
                    ctx.strokeStyle = Kirigami.Theme.highlightColor
                    ctx.globalAlpha = 0.2
                    ctx.lineWidth = innerLineWidth
                    ctx.stroke()
                    if (timePercent > 0) {
                        var innerEnd = startAngle + (2 * Math.PI * Math.min(timePercent, 100) / 100)
                        ctx.beginPath()
                        ctx.arc(centerX, centerY, innerRadius, startAngle, innerEnd)
                        ctx.strokeStyle = Kirigami.Theme.highlightColor
                        ctx.globalAlpha = 0.9
                        ctx.lineWidth = innerLineWidth
                        ctx.lineCap = "round"
                        ctx.stroke()
                    }
                }
            }
        }
    }

    // === BAR ===
    Rectangle {
        visible: metric.style === "bar"
        anchors.fill: parent
        radius: 3
        color: Kirigami.Theme.backgroundColor
        border.color: Kirigami.Theme.disabledTextColor
        border.width: 1

        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 1
            height: Math.max((parent.height - 2) * Math.min(metric.percent / 100, 1), 1)
            radius: 2
            color: metric.usageColor(metric.percent)
        }

        // Time-elapsed marker (how far through the window)
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 1
            anchors.rightMargin: 1
            height: 2
            color: Kirigami.Theme.highlightColor
            visible: metric.timePercent >= 0
            y: metric.timePercent < 0 ? 0
               : 1 + (parent.height - 2) * (1 - Math.min(metric.timePercent, 100) / 100)
        }
    }

    // Centered number for ring and bar styles
    PlasmaComponents.Label {
        visible: metric.style !== "text"
        anchors.centerIn: parent
        text: Math.round(metric.percent)
        font.pixelSize: 9
        font.bold: true
    }
}
