# Unique `executable` DataSource source names leak memory and freeze plasmashell

**Status:** fixed — 9234107 (caches via QtCore Settings, launcher dropped) and e059d12
(multi-account consolidation: the only remaining executable sources are one fixed `cat` per
configured credentials path, plus the fixed icon-install command)
**Found:** 2026-10-02
**Severity:** high — causes multi-second panel/shell freezes that grow with uptime, on every machine running the widget
**Affects:** `contents/ui/main.qml` — `saveCache()` (line ~246) and `saveStatusCache()` (line ~319)

## Symptoms

- The Plasma panel and start menu lag and hang for seconds at a time. It gets worse the longer plasmashell has been running, and restarting plasmashell gives temporary relief.
- plasmashell memory keeps growing: 2.3 GB RSS after 3.7 days on b-dtop-linux, and 3.0 GB after 17 days on ben-frmwk16.
- plasmashell's main thread builds up hours of CPU time: 8.8 h on the laptop after 17 days.
- Other processes time out calling plasmashell over D-Bus, e.g. kdeconnectd logs
  `Failed to notify "Did not receive a reply..."` (25 s timeout).

## Root cause

Plasma5Support keeps one shared `executable` DataEngine per process. Every
`Plasma5Support.DataSource` that uses it is connected to the engine's `sourceRemoved` signal
([datasource.cpp](https://invent.kde.org/plasma/plasma5support/-/blob/master/src/declarativeimports/datasource.cpp)):

```cpp
connect(m_dataEngine, &DataEngine::sourceRemoved, this, &DataSource::removeSource);

void DataSource::removeSource(const QString &source)
{
    m_data->clear(source);   // m_data is a QQmlPropertyMap
    ...
}
```

`QQmlPropertyMap::clear(key)` on a key the map doesn't have **creates** that key as a new
property, which rebuilds the map's whole metaobject (`QMetaObjectBuilder::toMetaObject`). Properties
are never removed. So:

- every unique command string that finishes adds a permanent property to **every** executable
  DataSource in plasmashell, not just the one that ran it;
- each new name triggers a metaobject rebuild sized by all names seen so far → O(N²) CPU and
  unbounded memory.

This widget has 9 executable DataSources per instance (27 with three instances), and two of them
generate a new, unique, payload-sized source name on every write:

```js
// saveCache(): runs on every successful usage fetch
cacheWriter.connectSource("mkdir -p " + root.cacheDir + " && echo '" + json... + "' > " + root.cacheFilePath)

// saveStatusCache(): runs every statusTtlMs (2 min); json includes a timestamp
statusCacheWriter.connectSource("echo '" + json... + "' > " + root.statusCacheFilePath)
```

That's about 1,000 new unique names per day, each a few hundred bytes to a few KB.

## Evidence

`perf record -g --call-graph dwarf -t <plasmashell main tid>` during a 5.3 s main-thread stall on
ben-frmwk16 (2026-10-02 19:44:57). The thread was using CPU the whole time (state R, 5.1 s of CPU in
5.3 s), not blocked:

```
QMetaStringTable::enter(QByteArray const&)
QMetaObjectBuilder::toMetaObject() const
QQmlOpenMetaObjectType::createProperty(QByteArray const&)
QQmlOpenMetaObject::createProperty(char const*, char const*)
QQmlOpenMetaObject::setValue(QByteArray const&, QVariant const&, bool)
QQmlPropertyMap::clear(QString const&)
Plasma5Support::DataEngine::sourceRemoved(QString const&)
Plasma5Support::DataEngine::removeSource(QString const&)
Plasma5Support::DataContainer::becameUnused(QString const&)
Plasma5Support::DataContainer::timerEvent(QTimerEvent*)
```

The stall started within 1 s of `~/.local/share/claude-status-cache.json` being rewritten
(mtime 19:44:56.33).

## Fix

Rule: **executable source names must come from a small fixed set.** Never embed data,
timestamps, or counters in a command string. A fixed name costs nothing after it's first used,
because `clear()` on an existing property doesn't rebuild the metaobject.

Options:

1. **Recommended:** do cache I/O without the executable engine. QtCore `Settings`
   (`import QtCore`) supports `location: <file URL>`, plus `setValue()` / `value()` / `sync()`, which
   lets QML read and write an INI file in `~/.claude/.plasma-usage-widget/` directly. `sync()`
   re-reads the file if another process or machine changed it. Note: this changes the cache
   format, so update both machines together.
2. Do the HTTP fetch itself in a fixed shell command (`curl ... | tee cachefile`) so the cache
   is written as a side effect and the name never changes. This is a bigger rewrite: status codes
   and `retry-after` would have to be parsed from curl's output.
3. Stopgap: drop the timestamp from the payload and use the file's mtime (`stat -c %Y`)
   instead. The status-cache name then almost never changes, but usage-cache names still do,
   so this reduces the leak rather than removing it.

Also check that the remaining sources (`cat <file>`, token watcher, launcher, icon installer) stay
fixed strings. They currently are.

## Verify

- After the fix, plasmashell RSS should stay flat over days, and its main-thread CPU (field
  14+15 of `/proc/<pid>/task/<pid>/stat`) should stay near zero when idle.
- `~/plasma-lag/probe.sh` (user unit `plasma-lag-probe`) logs main-thread stalls longer than 250 ms
  to `~/plasma-lag/probe.log` and saves perf captures in `~/plasma-lag/stalls/`.
