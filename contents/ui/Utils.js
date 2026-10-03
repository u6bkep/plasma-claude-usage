// Pure helpers shared by main.qml and the account/panel components.
// No QML module access here: callers pass in the i18n object and the
// 12-hour flag, and anything needing theme colors stays in QML.
.pragma library

// Resolve "$HOME/..." or "~/..." (config strings were originally shell-expanded)
// to an absolute path for QtCore Settings and for display.
function expandHome(p, homeDir) {
    return String(p || "")
        .replace(/^\$HOME(?=\/|$)/, homeDir)
        .replace(/^~(?=\/|$)/, homeDir)
}

// Fraction (0..100) of the current window that has elapsed, given its reset time
// and length. Returns -1 when it can't be computed (no reset time / no length),
// which callers use to skip drawing the inner ring/marker.
function timeElapsedPercent(resetTime, windowMs) {
    if (!resetTime || !windowMs || windowMs <= 0) return -1
    var remaining = resetTime.getTime() - Date.now()
    if (remaining <= 0) return 100
    var elapsed = windowMs - remaining
    if (elapsed < 0) elapsed = 0  // window longer than assumed / clock skew
    return Math.min(100, elapsed / windowMs * 100)
}

// Format a clock time honoring the 12h/24h setting. withSeconds adds ss.
function formatClockTime(date, use12Hour, withSeconds) {
    if (use12Hour)
        return Qt.formatTime(date, withSeconds ? "h:mm:ss AP" : "h:mm AP")
    return Qt.formatTime(date, withSeconds ? "hh:mm:ss" : "hh:mm")
}

// Format a date + clock time (used for the weekly reset) honoring the setting.
function formatResetDateTime(date, use12Hour) {
    return Qt.formatDateTime(date, use12Hour ? "MMM d, h:mm AP" : "MMM d, hh:mm")
}

function formatTimeRemaining(resetTime, i18n) {
    if (!resetTime) return ""
    var diff = resetTime.getTime() - Date.now()
    if (diff <= 0) return ""

    var hours = Math.floor(diff / (1000 * 60 * 60))
    var minutes = Math.floor((diff % (1000 * 60 * 60)) / (1000 * 60))

    if (hours > 24) {
        var days = Math.floor(hours / 24)
        hours = hours % 24
        return days + i18n.tr("d") + " " + hours + i18n.tr("h")
    } else if (hours > 0) {
        return hours + i18n.tr("h") + " " + minutes + i18n.tr("m")
    }
    return minutes + i18n.tr("m")
}

// Format a minor-unit money amount (e.g. cents) with a currency symbol.
function formatMoney(minor, exponent, currency) {
    var div = Math.pow(10, exponent || 0)
    var value = (minor || 0) / div
    var symbols = { "USD": "$", "EUR": "€", "GBP": "£", "JPY": "¥" }
    var sym = symbols[currency] || ""
    var text = value.toFixed(exponent > 0 ? exponent : 0)
    return sym ? sym + text : text + " " + (currency || "")
}

// Format a Codex [low, high] approx-messages range as "~N" or "~lo–hi".
function formatMsgRange(arr) {
    if (!arr || arr.length < 1) return ""
    var lo = arr[0]
    var hi = arr.length > 1 ? arr[1] : arr[0]
    return lo === hi ? "~" + lo : "~" + lo + "–" + hi
}

// Codex plan_type -> display label.
function codexPlanName(planType) {
    if (!planType) return "Codex"
    var map = {
        "free": "Free",
        "plus": "Plus",
        "pro": "Pro",
        "business": "Business",
        "team": "Team",
        "enterprise": "Enterprise",
        "edu": "Edu"
    }
    return map[planType] || (planType.charAt(0).toUpperCase() + planType.slice(1))
}

// Claude rateLimitTier -> display label.
function claudePlanName(tier) {
    var planMap = {
        "default_claude_pro": "Pro",
        "default_claude_max_5x": "Max 5x",
        "default_claude_max_20x": "Max 20x"
    }
    return planMap[tier] || tier
}

// Pull a human-readable message out of an error response. Anthropic API errors
// are JSON ({"error":{"message":...}}), but proxy-level failures arrive as plain
// text (e.g. 503 "upstream connect error ... reset reason: overflow").
function extractErrorDetail(xhr) {
    var text = (xhr.responseText || "").trim()
    if (!text) return ""
    try {
        var parsed = JSON.parse(text)
        if (parsed.error && parsed.error.message) return parsed.error.message
        if (parsed.message) return parsed.message
    } catch (e) {}
    text = text.replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim()
    return text.length > 200 ? text.substring(0, 200) + "…" : text
}

// --- Account configuration -------------------------------------------------
//
// The widget tracks a list of accounts (Plasmoid.configuration.accounts, a JSON
// array). Each entry: { provider: "claude"|"codex", folder, label, baseUrl, apiKey }.
// folder is the provider's config dir holding the credentials file; baseUrl/apiKey
// are the optional custom-endpoint mode for Claude.

function defaultFolder(provider) {
    return provider === "codex" ? "$HOME/.codex" : "$HOME/.claude"
}

function normalizeAccount(a) {
    var provider = a && a.provider === "codex" ? "codex" : "claude"
    return {
        provider: provider,
        folder: String((a && a.folder) || defaultFolder(provider)).trim() || defaultFolder(provider),
        label: String((a && a.label) || "").trim(),
        baseUrl: provider === "claude" ? String((a && a.baseUrl) || "").trim().replace(/\/$/, "") : "",
        apiKey: provider === "claude" ? String((a && a.apiKey) || "").trim() : ""
    }
}

// Parse the stored JSON list. Returns null when there is nothing usable, so the
// caller can fall back to the legacy single-account keys.
function parseAccounts(json) {
    if (!json) return null
    try {
        var list = JSON.parse(json)
        if (!Array.isArray(list) || list.length === 0) return null
        var out = []
        for (var i = 0; i < list.length; i++) out.push(normalizeAccount(list[i]))
        return out
    } catch (e) {
        return null
    }
}

// Build the one-account list that the pre-multi-account config described.
function accountFromLegacy(cfg) {
    var provider = cfg.provider === "codex" ? "codex" : "claude"
    return [normalizeAccount({
        provider: provider,
        folder: provider === "codex" ? cfg.codexBaseFolder : cfg.claudeBaseFolder,
        baseUrl: cfg.baseUrl,
        apiKey: cfg.apiKey
    })]
}

// Human name for an account when no label is configured: the provider, plus the
// folder when it isn't the provider's default (so two Claude accounts differ).
function accountDisplayName(a, i18n) {
    if (a.label) return a.label
    var base = a.provider === "codex" ? i18n.tr("Codex") : i18n.tr("Claude")
    if (a.baseUrl) return base + " (" + a.baseUrl.replace(/^https?:\/\//, "") + ")"
    if (a.folder !== defaultFolder(a.provider)) {
        var leaf = a.folder.replace(/\/+$/, "").split("/").pop()
        return base + " (" + leaf + ")"
    }
    return base
}
