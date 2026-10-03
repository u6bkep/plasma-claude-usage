# Claude Usage Widget - Development Guide

## Project Overview

This is a KDE Plasma 6 widget that displays Claude Code usage statistics (session and weekly limits) in the taskbar.

## Architecture

The widget is **pure QML** with no external dependencies. One widget instance
tracks any number of accounts (Claude and/or Codex).

1. **Accounts**: `Plasmoid.configuration.accounts` is a JSON list of
   `{provider, folder, label, baseUrl, apiKey}`. Each entry becomes an
   `Account.qml` object (via an `Instantiator` in `main.qml`) that owns its
   usage state, polling, backoff and cache. The old single-account keys
   (`provider`, `claudeBaseFolder`, ...) are read once and migrated.
2. **Credentials reading**: the widget's ONLY shell access. One
   `CredentialsReader.qml` (`Plasma5Support.DataSource`, executable engine) runs
   `cat <folder>/.credentials.json` (or `auth.json`) per account. Source names
   must stay a small fixed set — see the rule below.
3. **API calls**: QML `XMLHttpRequest` to the Anthropic/OpenAI usage endpoints
   and status.claude.com.
4. **Caches**: QtCore `Settings` (INI files), never the shell. Per-account
   usage cache in `<folder>/.plasma-usage-widget/usage-cache-<id>.ini` (synced
   between machines, used for cooperative polling); shared status cache in
   `~/.local/share/claude-status-cache.ini`.
5. **UI**: `PanelMetric.qml` (one figure, text/ring/bar), `PanelAccount.qml`
   (one account in the panel), `AccountCard.qml` (one account in the popup);
   `main.qml` composes them and holds the global service status.
   `Utils.js` has the pure helpers.

### Rule: executable DataSource names must be fixed strings

The Plasma5Support executable engine keys sources by command string, and every
DataSource on the shared engine permanently grows a `QQmlPropertyMap` property
per unique name it ever sees (keys can't be removed). A command that embeds data
or a timestamp is a new name every call → unbounded memory and O(N²) metaobject
rebuilds that freeze plasmashell (`issues/001`). Never pass data through a
command string; use `Settings` for persistence.

## Key Files

- `contents/ui/main.qml` - composition, account factory, Claude service status
- `contents/ui/Account.qml` - per-account state, fetch, backoff, cache
- `contents/ui/CredentialsReader.qml` - the single shell reader
- `contents/ui/PanelMetric.qml`, `PanelAccount.qml`, `AccountCard.qml` - UI pieces
- `contents/ui/Utils.js` - formatting + account-config helpers
- `contents/ui/configGeneral.qml` - settings page (account list editor)
- `contents/config/main.xml` - config schema
- `contents/icons/claude.svg` - Claude logo (orange #D97757)
- `metadata.json` - Plasma widget metadata
- `install.sh` - Installation script

## API Endpoint

```
GET https://api.anthropic.com/api/oauth/usage
Headers:
  Authorization: Bearer <oauth-token>
  Content-Type: application/json
  anthropic-beta: oauth-2025-04-20
```

The `anthropic-beta: oauth-2025-04-20` header is **required** - without it the API returns 401.

## Response Structure

```json
{
  "five_hour": {
    "utilization": 14.0,
    "resets_at": "2025-11-29T19:00:00+00:00"
  },
  "seven_day": {
    "utilization": 89.0,
    "resets_at": "2025-12-01T19:00:00+00:00"
  },
  "seven_day_sonnet": {
    "utilization": 31.0,
    "resets_at": "..."
  },
  "seven_day_opus": null
}
```

## Credentials Location

Claude Code stores OAuth credentials in `~/.claude/.credentials.json`:

```json
{
  "claudeAiOauth": {
    "accessToken": "sk-ant-oat01-...",
    "refreshToken": "sk-ant-ort01-...",
    "expiresAt": 1764462495036,
    "subscriptionType": "max",
    "rateLimitTier": "default_claude_max_20x"
  }
}
```

## Plan Tiers

- `default_claude_pro` → "Pro"
- `default_claude_max_5x` → "Max 5x"
- `default_claude_max_20x` → "Max 20x"

## Testing

1. Install: `./install.sh`
2. Restart Plasma: `kquitapp6 plasmashell && kstart plasmashell`
3. Check logs: `journalctl --user -f | grep -i claude`

## Common Issues

- **StandardPaths**: `QtCore.StandardPaths.writableLocation(HomeLocation)` works in Qt 6 and is how `homeDir` is resolved; config strings still use `$HOME/...` and go through `Utils.expandHome()`
- **API returns 401**: Make sure `anthropic-beta` header is included
- **Widget not updating**: Check if credentials file exists and is readable
- **plasmashell slowly leaking / freezing**: look for an executable DataSource whose source name varies (see the rule under Architecture)

## Publishing

To publish to KDE Store:
1. Create a `.plasmoid` package: `zip -r claude-usage-widget.plasmoid metadata.json contents/`
2. Upload to https://store.kde.org/
