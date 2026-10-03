import QtQuick
import QtCore
import org.kde.plasma.plasmoid
import "Utils.js" as Utils

// All state and polling logic for ONE account (a Claude or Codex subscription).
// Pure logic, no UI: the panel and popup components bind to its properties.
//
// Network: XMLHttpRequest. Credentials: the shared CredentialsReader (fixed
// `cat` commands). Cache: QtCore Settings — never the shell (issues/001).
QtObject {
    id: account

    // --- Configuration (set by the Instantiator in main.qml) ---------------
    property string provider: "claude"         // "claude" | "codex"
    property string folder: "$HOME/.claude"    // config dir holding the credentials file
    property string label: ""
    property string baseUrl: ""                // Claude custom endpoint (API-key mode)
    property string apiKey: ""
    property var i18n
    property var reader                        // CredentialsReader
    property string homeDir: ""

    readonly property bool isCodex: provider === "codex"
    readonly property bool usesApiKey: !isCodex && baseUrl !== ""
    readonly property string credentialsFile: isCodex ? "auth.json" : ".credentials.json"
    readonly property string displayName: Utils.accountDisplayName(
        { provider: provider, folder: folder, label: label, baseUrl: baseUrl }, i18n)
    readonly property string iconSource: Qt.resolvedUrl(isCodex ? "../icons/openai.svg" : "../icons/claude.svg")

    // --- Usage data ----------------------------------------------------------
    property real sessionUsagePercent: 0
    property real weeklyUsagePercent: 0
    // Whether the API actually reported each window. Claude always reports both;
    // Codex may omit a window (e.g. no active 5h window), and we hide phantom 0% rings.
    property bool sessionAvailable: true
    property bool weeklyAvailable: true
    // Window lengths in ms, used to draw the "time elapsed" ring. Prefer an
    // API-provided length (Codex sends limit_window_seconds); otherwise derive from
    // the window's group (session=5h, weekly=7d) — never hardcoded per-model.
    readonly property double defaultSessionWindowMs: 5 * 3600 * 1000
    readonly property double defaultWeeklyWindowMs: 7 * 24 * 3600 * 1000
    property double sessionWindowMs: defaultSessionWindowMs
    property double weeklyWindowMs: defaultWeeklyWindowMs
    property var sessionResetTime: null
    property var weeklyResetTime: null
    // Per-model weekly usage, derived from the API's limits[] scoped entries.
    // Each element: { name, percent, active, resetTs }. Dynamic, so new models
    // appear automatically with no code changes.
    property var modelUsages: []
    // Claude extra-usage ("spend") pool, or null. { usedMinor, limitMinor, exponent, currency, percent }
    property var spendInfo: null
    // Codex credits, or null. { balance, unlimited, hasCredits, resetCredits, localMsg, cloudMsg }
    property var codexCredits: null
    // Codex: true when the account is currently rate-limited (limit_reached / !allowed).
    property bool codexBlocked: false
    property string planName: ""

    readonly property bool hasModelData: modelUsages.length > 0
    // The single model most worth surfacing in the compact panel: highest utilization.
    readonly property var topModel: {
        if (modelUsages.length === 0) return null
        var best = modelUsages[0]
        for (var i = 1; i < modelUsages.length; i++)
            if (modelUsages[i].percent > best.percent) best = modelUsages[i]
        return best
    }
    readonly property string topModelName: topModel ? topModel.name : ""
    readonly property real topModelPercent: topModel ? topModel.percent : 0
    readonly property var topModelResetTime: (topModel && topModel.resetTs) ? new Date(topModel.resetTs) : null

    // --- Fetch / error state -------------------------------------------------
    property string accessToken: ""
    property string codexAccountId: ""
    property bool isLoading: false
    property string errorMsg: ""
    property string errorDetail: ""    // actual error message returned by the endpoint
    property int errorStatus: 0
    property bool hasTokenError: false
    property bool hasRateLimitError: false
    property bool hasServerError: false  // transient 5xx/network: keep showing cached data
    readonly property bool hasAnyError: hasTokenError || hasRateLimitError || hasServerError
    property int rateLimitRetryCount: 0
    property int rateLimitRetryMs: 0     // from retry-after header
    property double lastFetchTime: 0
    property double lastSuccessTime: 0
    property double lastUpdateTime: 0
    property bool lastUpdateFromCache: false
    property bool isStale: false
    readonly property int minFetchIntervalMs: 55000  // just under 1 minute

    // Low power mode and slow polling state
    property bool inLowPowerMode: false
    property bool inSlowPollingMode: false
    property int unchangedPollCount: 0
    property real lastSessionUsage: -1
    property real lastWeeklyUsage: -1

    // Stale threshold: if rate limited, use retry-after + buffer; otherwise 3x refresh interval
    readonly property int staleThresholdMs: hasRateLimitError && rateLimitRetryMs > 0
        ? rateLimitRetryMs + 60000
        : Math.max(Plasmoid.configuration.refreshInterval || 1, 1) * 60000 * 3

    // Effective poll interval (honors slow-polling mode), and the cooperative
    // freshness window derived from it. coopTtlMs sits a hair under the interval
    // so the owning instance still refreshes on its own tick, while a second
    // instance — or the other machine once the synced cache arrives — sees fresh
    // data and skips the network hit. Floor keeps it sane for tiny intervals.
    readonly property int effectiveRefreshMs: (inSlowPollingMode
        ? Math.max(Plasmoid.configuration.slowPollingInterval || 5, 1)
        : Math.max(Plasmoid.configuration.refreshInterval || 5, 1)) * 60000
    readonly property int coopTtlMs: Math.max(effectiveRefreshMs - 30000, 30000)

    // Use retry-after header if available; otherwise fall back to 5min steps.
    // This endpoint sends no retry-after, so the fallback governs in practice.
    // Capped at 30min: a tripped usage limit is known to persist for tens of
    // minutes, so poking it more often just adds load without recovering sooner.
    readonly property int rateLimitBackoffMs: rateLimitRetryMs > 0
        ? rateLimitRetryMs + 10000
        : Math.min((rateLimitRetryCount + 1) * 300000, 1800000)

    // Honest User-Agent identifying this widget. We deliberately do NOT spoof the
    // real "claude-code/<version>" agent: impersonating the official client risks
    // the account being flagged. An identifiable agent is the safer middle ground.
    readonly property string userAgent: "plasma-claude-usage-widget"

    // --- Cache ---------------------------------------------------------------
    // One cache file per account, keyed on the *configured* strings (base URL or
    // credentials folder), never resolved paths — the user's Claude folders may
    // symlink into each other internally (e.g. ~/.klaude/cache -> ~/.claude/cache).
    // Because the id is baked into the *filename*, two symlinked account folders
    // still land on distinct files even if they resolve to the same directory.
    readonly property string cacheSourceId: (isCodex
        ? "codex-" + folder
        : "claude-" + (baseUrl ? baseUrl : folder)).replace(/[^A-Za-z0-9._-]/g, "_")
    // The cache lives inside the provider's config folder, which the user syncs
    // between machines. That makes it a shared coordination point: same-account
    // instances on either computer read one file, so only whichever instance
    // sees a stale cache actually hits the aggressively rate-limited endpoint.
    readonly property string cacheFilePath: Utils.expandHome(folder, homeDir)
        + "/.plasma-usage-widget/usage-cache-" + cacheSourceId + ".ini"

    property Settings usageCache: Settings {
        location: "file://" + account.cacheFilePath
    }

    // Shared coordination point for cooperative polling. Reached via
    // coopRefresh() on every automatic tick: it applies any fresher cached data
    // for display, then decides whether THIS instance should hit the network
    // (cache stale) or stand down (another instance/machine refreshed recently).
    function applyUsageCache() {
        usageCache.sync()
        var raw = String(usageCache.value("json", "")).trim()
        var age = Number.POSITIVE_INFINITY
        if (raw.length > 10) {
            try {
                var cache = JSON.parse(raw)
                age = Date.now() - (cache.timestamp || 0)
                // Display cache under 24h, but only when it's newer than what
                // we already hold — never downgrade our own fresh fetch, and
                // don't flag firsthand data as "from cache".
                if (age < 86400000 && (cache.timestamp || 0) > lastSuccessTime) {
                    sessionUsagePercent = cache.session || 0
                    weeklyUsagePercent = cache.weekly || 0
                    modelUsages = cache.models || []
                    planName = cache.plan || ""
                    sessionResetTime = cache.sessionResetTs ? new Date(cache.sessionResetTs) : null
                    weeklyResetTime = cache.weeklyResetTs ? new Date(cache.weeklyResetTs) : null
                    sessionWindowMs = cache.sessionWindowMs || defaultSessionWindowMs
                    weeklyWindowMs = cache.weeklyWindowMs || defaultWeeklyWindowMs
                    sessionAvailable = cache.sessionAvailable !== false
                    weeklyAvailable = cache.weeklyAvailable !== false
                    spendInfo = cache.spendInfo || null
                    codexCredits = cache.codexCredits || null
                    codexBlocked = cache.codexBlocked === true
                    lastSuccessTime = cache.timestamp
                    lastUpdateTime = cache.timestamp
                    lastUpdateFromCache = true
                    isStale = age > staleThresholdMs
                    console.log("Claude Usage [" + displayName + "]: Adopted cache, age:", Math.round(age/60000), "min, stale:", isStale)
                }
            } catch (e) {
                console.log("Claude Usage [" + displayName + "]: Cache parse error:", e)
                age = Number.POSITIVE_INFINITY
            }
        }
        // Cooperative fetch decision: only the instance that sees a stale or
        // absent cache actually hits the aggressively-rate-limited endpoint.
        if (age > coopTtlMs) {
            loadCredentials()
        } else {
            isLoading = false
            // Fresh data exists — if we were stuck in rate-limit backoff, stand
            // down rather than keep poking the throttled endpoint.
            if (hasRateLimitError) {
                console.log("Claude Usage [" + displayName + "]: Fresh cache during rate limit — clearing backoff")
                hasRateLimitError = false
                rateLimitRetryCount = 0
                rateLimitRetryMs = 0
            }
        }
    }

    function saveCache() {
        var cache = {
            session: sessionUsagePercent,
            weekly: weeklyUsagePercent,
            models: modelUsages,
            plan: planName,
            sessionResetTs: sessionResetTime ? sessionResetTime.getTime() : null,
            weeklyResetTs: weeklyResetTime ? weeklyResetTime.getTime() : null,
            sessionWindowMs: sessionWindowMs,
            weeklyWindowMs: weeklyWindowMs,
            sessionAvailable: sessionAvailable,
            weeklyAvailable: weeklyAvailable,
            spendInfo: spendInfo,
            codexCredits: codexCredits,
            codexBlocked: codexBlocked,
            timestamp: Date.now()
        }
        usageCache.setValue("json", JSON.stringify(cache))
        usageCache.sync()
    }

    // --- Credentials ---------------------------------------------------------
    // Why we asked for the credentials file: "load" = about to fetch;
    // "watch" = polling for a token rotation while stalled on 401/429.
    property string credentialsMode: "load"

    function loadCredentials() {
        isLoading = true
        errorMsg = ""
        if (usesApiKey) {
            planName = "API Key"
            if (apiKey) {
                fetchUsageFromApi()
            } else {
                errorMsg = i18n.tr("API key not configured")
                errorDetail = ""
                isLoading = false
            }
            return
        }
        credentialsMode = "load"
        console.log("Claude Usage [" + displayName + "]: reading", credentialsFile, "from", folder)
        reader.read(account)
    }

    // Parse the credentials file into { token, accountId, plan } or null.
    function parseCredentials(stdout) {
        if (stdout.length <= 10) return null
        try {
            var creds = JSON.parse(stdout)
            if (isCodex) {
                var tokens = creds.tokens || {}
                return { token: tokens.access_token || "", accountId: tokens.account_id || "", plan: "" }
            }
            var oauth = creds.claudeAiOauth || {}
            return {
                token: oauth.accessToken || "",
                accountId: "",
                plan: Utils.claudePlanName(oauth.rateLimitTier || "default_claude_pro")
            }
        } catch (e) {
            console.log("Claude Usage [" + displayName + "]: Failed to parse credentials:", e)
            return null
        }
    }

    // Called by CredentialsReader with the file contents (possibly empty).
    function onCredentialsRead(stdout) {
        var creds = parseCredentials(stdout)
        if (credentialsMode === "watch") {
            // Token watcher: while stalled (token expired OR rate limited), a fresh
            // token fixes a 401 so we recover immediately. It does NOT fix a 429:
            // the usage endpoint's limit is per-account, not per-token, so we only
            // adopt the token for the next scheduled backoff retry — no reset.
            if (creds && creds.token && creds.token !== accessToken) {
                accessToken = creds.token
                if (creds.accountId) codexAccountId = creds.accountId
                if (hasTokenError) {
                    console.log("Claude Usage [" + displayName + "]: New token detected — recovering from token error.")
                    hasTokenError = false
                    lastFetchTime = 0
                    fetchUsageFromApi(true)
                } else {
                    console.log("Claude Usage [" + displayName + "]: New token adopted during rate limit — backoff preserved.")
                }
            }
            return
        }

        if (!creds) {
            console.log("Claude Usage [" + displayName + "]: No credentials file found")
            errorMsg = i18n.tr("Not logged in")
            errorDetail = ""
            isLoading = false
            return
        }
        accessToken = creds.token
        codexAccountId = creds.accountId
        if (creds.plan) planName = creds.plan
        console.log("Claude Usage [" + displayName + "]: Token found" + (creds.plan ? ", plan: " + creds.plan : ""))
        if (accessToken) {
            fetchUsageFromApi()
        } else {
            errorMsg = i18n.tr("Not logged in")
            errorDetail = ""
            isLoading = false
        }
    }

    property Timer tokenWatchTimer: Timer {
        interval: 30000
        running: (account.hasTokenError || account.hasRateLimitError) && !account.usesApiKey
        repeat: true
        onTriggered: {
            account.credentialsMode = "watch"
            account.reader.read(account)
        }
    }

    // --- API -------------------------------------------------------------------
    function fetchUsageFromApi(force) {
        var now = Date.now()
        if (!force && lastFetchTime > 0 && (now - lastFetchTime) < minFetchIntervalMs) {
            console.log("Claude Usage [" + displayName + "]: Skipping fetch, too soon since last request")
            isLoading = false
            return
        }
        lastFetchTime = now

        var url = isCodex
            ? "https://chatgpt.com/backend-api/wham/usage"
            : (baseUrl ? baseUrl + "/api/oauth/usage" : "https://api.anthropic.com/api/oauth/usage")

        var xhr = new XMLHttpRequest()
        xhr.open("GET", url)
        xhr.setRequestHeader("Content-Type", "application/json")
        xhr.setRequestHeader("User-Agent", userAgent)
        if (isCodex) {
            xhr.setRequestHeader("Authorization", "Bearer " + accessToken)
            xhr.setRequestHeader("ChatGPT-Account-Id", codexAccountId)
        } else {
            xhr.setRequestHeader("anthropic-beta", "oauth-2025-04-20")
            if (usesApiKey)
                xhr.setRequestHeader("x-api-key", apiKey)
            else
                xhr.setRequestHeader("Authorization", "Bearer " + accessToken)
        }

        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE) return
            isLoading = false
            if (xhr.status !== 200) {
                errorStatus = xhr.status
                errorDetail = Utils.extractErrorDetail(xhr)
            }
            if (xhr.status === 200) {
                handleSuccess(xhr.responseText)
            } else if (xhr.status === 401) {
                // Clear any stale rate-limit state so a prior 429 can't keep the retry timer firing
                hasRateLimitError = false
                hasServerError = false
                rateLimitRetryCount = 0
                if (usesApiKey) {
                    errorMsg = i18n.tr("Invalid API key")
                    console.log("Claude Usage [" + displayName + "]: 401 Unauthorized - invalid API key")
                } else {
                    console.log("Claude Usage [" + displayName + "]: 401 Unauthorized - token expired")
                    hasTokenError = true
                    errorMsg = ""
                }
            } else if (xhr.status === 403) {
                // Token lacks the required scope (e.g. user:profile). Show the re-login UI
                // and stop the retry loop instead of falling through to a generic error.
                console.log("Claude Usage [" + displayName + "]: 403 Forbidden - token missing required scope")
                hasTokenError = true
                hasRateLimitError = false
                hasServerError = false
                rateLimitRetryCount = 0
                errorMsg = ""
            } else if (xhr.status === 404) {
                hasServerError = false
                errorMsg = usesApiKey ? i18n.tr("Endpoint not found") : i18n.tr("API error") + " (404)"
                console.log("Claude Usage [" + displayName + "]: 404 Not Found:", url)
            } else if (xhr.status === 429) {
                var retryAfter = parseInt(xhr.getResponseHeader("retry-after") || "0")
                if (retryAfter > 0) rateLimitRetryMs = retryAfter * 1000
                rateLimitRetryCount++
                console.log("Claude Usage [" + displayName + "]: 429 Rate limited (retry #" + rateLimitRetryCount + ", retry-after: " + retryAfter + "s, waiting: " + rateLimitBackoffMs/1000 + "s)")
                hasRateLimitError = true
                hasServerError = false
                lastFetchTime = 0  // allow retry timer to work
                errorMsg = ""
            } else if (xhr.status >= 500 || xhr.status === 0) {
                // Transient server or network failure: keep showing the cached
                // values (dimmed); the popup surfaces the endpoint's own message.
                console.log("Claude Usage [" + displayName + "]: Server error:", xhr.status, "-", errorDetail)
                hasServerError = true
                hasTokenError = false
                hasRateLimitError = false
                errorMsg = ""
            } else {
                hasServerError = false
                errorMsg = i18n.tr("API error") + " (" + xhr.status + ")"
                console.log("Claude Usage [" + displayName + "]: API error:", xhr.status, "-", errorDetail)
            }
        }
        xhr.send()
    }

    function handleSuccess(responseText) {
        var data
        try {
            data = JSON.parse(responseText)
        } catch (e) {
            console.log("Claude Usage [" + displayName + "]: JSON parse error:", e)
            errorMsg = i18n.tr("Parse error")
            return
        }

        var newSessionUsage = 0
        var newWeeklyUsage = 0
        var sessionResetSrc = null   // ISO string (Claude) or ms number (Codex)
        var weeklyResetSrc = null
        var models = []
        var newSessionWindowMs = defaultSessionWindowMs
        var newWeeklyWindowMs = defaultWeeklyWindowMs
        var newSessionAvail = true
        var newWeeklyAvail = true

        if (isCodex) {
            // Codex reports rate_limit.{primary,secondary}_window, each self-
            // describing with limit_window_seconds. Names aren't reliable
            // (primary can be the weekly window), so classify by length.
            var rl = data.rate_limit || {}
            var wins = []
            if (rl.primary_window) wins.push(rl.primary_window)
            if (rl.secondary_window) wins.push(rl.secondary_window)
            if (data.additional_rate_limits)
                for (var ai = 0; ai < data.additional_rate_limits.length; ai++)
                    if (data.additional_rate_limits[ai]) wins.push(data.additional_rate_limits[ai])

            newSessionAvail = false
            newWeeklyAvail = false
            for (var wi = 0; wi < wins.length; wi++) {
                var w = wins[wi]
                var lenSec = w.limit_window_seconds || 0
                var resetMs = w.reset_at
                    ? w.reset_at * 1000
                    : (w.reset_after_seconds ? Date.now() + w.reset_after_seconds * 1000 : null)
                var pct = w.used_percent || 0
                if (lenSec > 0 && lenSec <= 6 * 3600) {
                    newSessionUsage = pct
                    newSessionAvail = true
                    newSessionWindowMs = lenSec * 1000
                    if (resetMs) sessionResetSrc = resetMs
                } else if (lenSec > 0) {
                    newWeeklyUsage = pct
                    newWeeklyAvail = true
                    newWeeklyWindowMs = lenSec * 1000
                    if (resetMs) weeklyResetSrc = resetMs
                }
            }
            planName = Utils.codexPlanName(data.plan_type)

            // Credits + banked rate-limit resets.
            var cr = data.credits || {}
            var resetCredits = (data.rate_limit_reset_credits || {}).available_count || 0
            var balanceNum = cr.balance !== undefined && cr.balance !== null ? parseFloat(cr.balance) : null
            codexCredits = {
                balance: (balanceNum !== null && !isNaN(balanceNum)) ? balanceNum : null,
                unlimited: cr.unlimited === true,
                hasCredits: cr.has_credits === true,
                resetCredits: resetCredits,
                localMsg: Array.isArray(cr.approx_local_messages) ? cr.approx_local_messages : null,
                cloudMsg: Array.isArray(cr.approx_cloud_messages) ? cr.approx_cloud_messages : null
            }
            codexBlocked = !!(rl.limit_reached === true || rl.allowed === false)
            spendInfo = null
        } else {
            var fiveHour = data.five_hour || {}
            var sevenDay = data.seven_day || {}
            newSessionUsage = fiveHour.utilization || 0
            newWeeklyUsage = sevenDay.utilization || 0
            sessionResetSrc = fiveHour.resets_at
            weeklyResetSrc = sevenDay.resets_at
            var legacyModelReset = sevenDay.resets_at ? new Date(sevenDay.resets_at).getTime() : null

            // The limits[] array (new API) is the structured, self-describing source:
            // it enumerates the session limit, the weekly total, and one scoped entry
            // per model, so we don't hardcode model names. Claude gives no window
            // length, so lengths stay at the group defaults (session=5h, weekly=7d).
            // Fall back to the legacy top-level keys for older installs.
            if (data.limits && data.limits.length > 0) {
                for (var li = 0; li < data.limits.length; li++) {
                    var lim = data.limits[li]
                    if (lim.kind === "session") {
                        newSessionUsage = lim.percent || 0
                        if (lim.resets_at) sessionResetSrc = lim.resets_at
                    } else if (lim.kind === "weekly_all") {
                        newWeeklyUsage = lim.percent || 0
                        if (lim.resets_at) weeklyResetSrc = lim.resets_at
                    } else if (lim.kind === "weekly_scoped" && lim.scope && lim.scope.model && lim.scope.model.display_name) {
                        models.push({
                            name: lim.scope.model.display_name,
                            percent: lim.percent || 0,
                            active: lim.is_active === true,
                            resetTs: lim.resets_at ? new Date(lim.resets_at).getTime() : legacyModelReset
                        })
                    }
                }
            } else {
                if (data.seven_day_sonnet)
                    models.push({ name: i18n.tr("Sonnet"), percent: data.seven_day_sonnet.utilization || 0, active: false, resetTs: legacyModelReset })
                if (data.seven_day_opus)
                    models.push({ name: i18n.tr("Opus"), percent: data.seven_day_opus.utilization || 0, active: false, resetTs: legacyModelReset })
            }

            // Extra-usage ("spend") pool: dollars that cover you past plan limits.
            var sp = data.spend || {}
            if (sp.enabled === true && sp.limit && sp.limit.amount_minor !== undefined) {
                spendInfo = {
                    usedMinor: (sp.used && sp.used.amount_minor) || 0,
                    limitMinor: sp.limit.amount_minor || 0,
                    exponent: sp.limit.exponent !== undefined ? sp.limit.exponent : 2,
                    currency: sp.limit.currency || "USD",
                    percent: sp.percent || 0
                }
            } else {
                spendInfo = null
            }
            codexCredits = null
            codexBlocked = false
        }

        // Slow polling: count consecutive unchanged polls
        if (Plasmoid.configuration.slowPollingEnabled) {
            if (lastSessionUsage === newSessionUsage && lastWeeklyUsage === newWeeklyUsage) {
                unchangedPollCount++
                if (unchangedPollCount >= Plasmoid.configuration.slowPollingThreshold && !inSlowPollingMode) {
                    inSlowPollingMode = true
                    console.log("Claude Usage [" + displayName + "]: Entering slow polling mode after", unchangedPollCount, "unchanged polls")
                }
            } else {
                unchangedPollCount = 0
                if (inSlowPollingMode) {
                    inSlowPollingMode = false
                    console.log("Claude Usage [" + displayName + "]: Exiting slow polling mode - values changed")
                }
            }
        }
        lastSessionUsage = newSessionUsage
        lastWeeklyUsage = newWeeklyUsage

        sessionUsagePercent = newSessionUsage
        weeklyUsagePercent = newWeeklyUsage
        modelUsages = models
        sessionWindowMs = newSessionWindowMs
        weeklyWindowMs = newWeeklyWindowMs
        sessionAvailable = newSessionAvail
        weeklyAvailable = newWeeklyAvail
        if (sessionResetSrc) sessionResetTime = new Date(sessionResetSrc)
        else if (!newSessionAvail) sessionResetTime = null
        if (weeklyResetSrc) weeklyResetTime = new Date(weeklyResetSrc)
        else if (!newWeeklyAvail) weeklyResetTime = null

        lastUpdateTime = Date.now()
        lastUpdateFromCache = false
        lastSuccessTime = Date.now()
        isStale = false
        errorMsg = ""
        errorDetail = ""
        errorStatus = 0
        hasTokenError = false
        hasRateLimitError = false
        hasServerError = false
        rateLimitRetryCount = 0
        rateLimitRetryMs = 0

        // Low power mode: pause polling once session hits 100%
        if (Plasmoid.configuration.lowPowerModeEnabled && newSessionUsage >= 100) {
            if (!inLowPowerMode) {
                inLowPowerMode = true
                console.log("Claude Usage [" + displayName + "]: Entering low power mode - session at 100%")
            }
        } else if (inLowPowerMode) {
            inLowPowerMode = false
            console.log("Claude Usage [" + displayName + "]: Exiting low power mode")
        }

        saveCache()
        console.log("Claude Usage [" + displayName + "]: API success - session:", sessionUsagePercent, "weekly:", weeklyUsagePercent, "lowPower:", inLowPowerMode, "slowPoll:", inSlowPollingMode)
    }

    // --- Polling -----------------------------------------------------------------
    // Manual refresh: exits low power / slow polling, clears error state, and
    // deliberately bypasses the cooperative cache to force a live fetch.
    function refresh() {
        inLowPowerMode = false
        inSlowPollingMode = false
        unchangedPollCount = 0
        hasTokenError = false
        hasRateLimitError = false
        hasServerError = false
        errorDetail = ""
        errorStatus = 0
        rateLimitRetryCount = 0
        rateLimitRetryMs = 0
        loadCredentials()
    }

    // Cooperative refresh — the entry point for every automatic poll (timers,
    // backoff retries, startup). Reads the shared/synced cache first and only
    // hits the network when it's stale, collapsing N instances/machines on one
    // account to ~one request per interval.
    function coopRefresh() {
        applyUsageCache()
    }

    // Called once a minute by main.qml's tick.
    function updateStale() {
        if (lastSuccessTime > 0)
            isStale = (Date.now() - lastSuccessTime) > staleThresholdMs
    }

    property Timer refreshTimer: Timer {
        interval: account.effectiveRefreshMs
        running: !account.hasRateLimitError && !account.inLowPowerMode
        repeat: true
        onTriggered: account.coopRefresh()
    }

    property Timer rateLimitRetryTimer: Timer {
        interval: account.rateLimitBackoffMs
        running: account.hasRateLimitError
        repeat: true
        onTriggered: {
            console.log("Claude Usage [" + account.displayName + "]: Backoff retry, interval:", interval/1000, "s")
            account.coopRefresh()
        }
    }

    // Resume polling once the session reset time passes (low power mode)
    property Timer lowPowerResetTimer: Timer {
        interval: 60000
        running: account.inLowPowerMode && account.sessionResetTime !== null
        repeat: true
        onTriggered: {
            if (account.sessionResetTime && new Date() >= account.sessionResetTime) {
                console.log("Claude Usage [" + account.displayName + "]: Session reset time reached, resuming polling")
                account.inLowPowerMode = false
                account.coopRefresh()
            }
        }
    }

    // Cooperative startup: show any fresh cache and only fetch if it's stale,
    // so a plasmashell restart doesn't fire every account at the endpoint at once.
    Component.onCompleted: coopRefresh()
    Component.onDestruction: if (reader) reader.forget(account)
}
