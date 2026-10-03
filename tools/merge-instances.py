#!/usr/bin/env python3
"""Collapse several single-account Claude Usage widget instances into one.

Run with plasmashell STOPPED. For every containment that holds more than one
network.gecko.claudeusage applet, the first one (in AppletOrder) keeps its
display settings and receives the union of all instances' `accounts` lists, in
panel order; the others are removed from the config and from AppletOrder.

    merge-instances.py [~/.config/plasma-org.kde.plasma.desktop-appletsrc] [--dry-run]

A backup is written next to the file as <name>.bak-<timestamp>.
"""
import json, re, sys, time, os

PLUGIN = "network.gecko.claudeusage"


def legacy_accounts(cfg):
    provider = "codex" if cfg.get("provider") == "codex" else "claude"
    folder = cfg.get("codexBaseFolder" if provider == "codex" else "claudeBaseFolder") \
        or ("$HOME/.codex" if provider == "codex" else "$HOME/.claude")
    return [{"provider": provider, "folder": folder, "label": "",
             "baseUrl": cfg.get("baseUrl", "") if provider == "claude" else "",
             "apiKey": cfg.get("apiKey", "") if provider == "claude" else ""}]


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    dry = "--dry-run" in sys.argv
    path = os.path.expanduser(args[0] if args else "~/.config/plasma-org.kde.plasma.desktop-appletsrc")
    text = open(path).read()

    # Parse into ordered (header, lines) sections.
    sections = []
    cur = None
    for line in text.split("\n"):
        if line.startswith("["):
            cur = [line, []]
            sections.append(cur)
        elif cur is None:
            sections.append([None, [line]])
            cur = sections[-1]
        else:
            cur[1].append(line)

    def kv(lines):
        d = {}
        for l in lines:
            if "=" in l and not l.startswith("#"):
                k, v = l.split("=", 1)
                d[k] = v
        return d

    # Find widget applets: header like [Containments][61][Applets][287]
    applet_re = re.compile(r"^(\[Containments\]\[\d+\])\[Applets\]\[(\d+)\]$")
    by_cont = {}
    for hdr, lines in sections:
        if not hdr:
            continue
        m = applet_re.match(hdr)
        if m and kv(lines).get("plugin") == PLUGIN:
            by_cont.setdefault(m.group(1), []).append(m.group(2))

    changed = False
    for cont, ids in by_cont.items():
        if len(ids) < 2:
            continue
        order_hdr = cont + "[General]"
        order_sec = next((s for s in sections if s[0] == order_hdr), None)
        order = kv(order_sec[1]).get("AppletOrder", "").split(";") if order_sec else []
        ids_sorted = sorted(ids, key=lambda i: order.index(i) if i in order else 10**6)
        keep, drop = ids_sorted[0], ids_sorted[1:]

        merged = []
        for i in ids_sorted:
            gen_hdr = f"{cont}[Applets][{i}][Configuration][General]"
            gen = next((s for s in sections if s[0] == gen_hdr), None)
            cfg = kv(gen[1]) if gen else {}
            try:
                accts = json.loads(cfg.get("accounts", "")) or legacy_accounts(cfg)
            except ValueError:
                accts = legacy_accounts(cfg)
            for a in accts:
                if not any(b["provider"] == a["provider"] and b["folder"] == a["folder"]
                           and b.get("baseUrl", "") == a.get("baseUrl", "") for b in merged):
                    merged.append(a)

        print(f"{cont}: keep applet {keep}, remove {drop}; accounts -> "
              + ", ".join(f"{a['provider']}:{a['folder']}" for a in merged))

        # Write merged accounts into the kept applet's General section (create if missing).
        gen_hdr = f"{cont}[Applets][{keep}][Configuration][General]"
        gen = next((s for s in sections if s[0] == gen_hdr), None)
        if gen is None:
            gen = [gen_hdr, []]
            idx = max(n for n, s in enumerate(sections) if s[0] and s[0].startswith(f"{cont}[Applets][{keep}]"))
            sections.insert(idx + 1, gen)
        new_lines = [l for l in gen[1] if not l.startswith("accounts=")
                     and not l.split("=")[0] in ("provider", "claudeBaseFolder", "codexBaseFolder", "baseUrl", "apiKey")]
        new_lines.insert(0, "accounts=" + json.dumps(merged, separators=(",", ":")))
        gen[1] = new_lines

        # Drop the other applets' sections and order entries.
        sections = [s for s in sections if not (s[0] and any(
            s[0].startswith(f"{cont}[Applets][{d}]") for d in drop))]
        if order_sec:
            order_sec[1] = [("AppletOrder=" + ";".join(o for o in order if o not in drop))
                            if l.startswith("AppletOrder=") else l for l in order_sec[1]]
        changed = True

    if not changed:
        print("nothing to merge")
        return
    out = "\n".join(("\n".join([hdr] + lines) if hdr else "\n".join(lines)) for hdr, lines in sections)
    if dry:
        print("(dry run, not written)")
        return
    bak = f"{path}.bak-{time.strftime('%Y%m%d-%H%M%S')}"
    os.rename(path, bak)
    open(path, "w").write(out)
    print(f"written; backup at {bak}")


if __name__ == "__main__":
    main()
