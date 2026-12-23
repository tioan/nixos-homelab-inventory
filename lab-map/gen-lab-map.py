#!/usr/bin/env python3
"""Fills <!-- lab-map --> in a Markdown page with the lab map: every site of
an inventory with its uplink and networks, every host as a card with its
services as chips, and the services bought from outside, grouped by
provider.

The map is plain HTML, so a PDF made from the page (no JavaScript) still
shows sites, hosts and services. On the site, lab-map.js reads the data
block the map carries and adds the rest: a click on a service or host draws
its relations (dependsOn, uses, backup target, endpoint via) and fills the
detail panel; a click on an empty spot enlarges the map in the theme's
GLightbox, where there is one. lab-map.css styles it; both are made for
Zensical and Material for MkDocs pages and follow their colour scheme.

Usage: gen-lab-map.py <lang> <inventory.json> <page.md>

lang is de or en. SSH host keys, serials, product ids and MAC addresses are
left out of the map; for a public site, run it on an example inventory
rather than the real one.
"""
import html
import json
import pathlib
import sys

lang, inventory_file, page_file = sys.argv[1:4]
page = pathlib.Path(page_file)
inv = json.loads(pathlib.Path(inventory_file).read_text(encoding="utf-8"))

# Every word the map shows - the static part here, the rest (detail panel)
# by lab-map.js from the data block, so both use one table per language.
TEXT = {
    "de": {
        "stats": ["Hosts", "vom Flake verwaltet", "Dienste selbst betrieben", "eingekauft", "Standorte", "Anbieter"],
        "kind": {"vm": "VM", "server": "Server", "laptop": "Laptop", "hypervisor": "Hypervisor", "router": "Router",
                 "kvm": "KVM", "appliance": "Gerät", "nas": "NAS", "switch": "Switch", "ups": "USV"},
        "site_kind": {"datacenter": "Rechenzentrum", "residential": "Zuhause", "hackspace": "Hack- / Makespace", "office": "Büro"},
        "medium": {"fiber": "Glasfaser", "cable": "Kabel", "dsl": "DSL", "datacenter": "RZ-Anbindung", "lte": "LTE", "5g": "5G"},
        "ipv4_static": "IPv4 statisch", "ipv4_dynamic": "IPv4 dynamisch", "dyn": "dyn.",
        "managed": "Flake", "owned_by": "gehört", "intermittent": "zeitweise",
        "external": "Extern", "external_sub": "eingekaufte und gehostete Dienste",
        "per": {"year": "Jahr", "month": "Monat"}, "renews": "verlängert",
        "legend": "Legende", "dep": "hängt ab von", "use": "nutzt (optional)", "bak": "Backup nach", "via": "erreichbar über",
        "stateful": "mit Daten", "stateless": "zustandslos", "service": "Dienst",
        "crit_legend": "Kritikalität, vom Flake verwaltet",
        "show_all": "Alle Beziehungen einblenden", "zoom": "Vergrößern",
        "hint": "Dienst oder Host anklicken, um Abhängigkeiten und Details zu sehen.",
        "d": {
            "selection": "Auswahl", "service": "Dienst", "host": "Host",
            "runs_on": "Läuft auf", "inside": "Steckt in", "criticality": "Kritikalität", "data": "Daten",
            "stateful": "mit Zustand", "stateless": "zustandslos", "reachable": "Erreichbar", "via": "über",
            "depends_on": "Hängt ab von", "uses": "Nutzt", "backup": "Backup", "none": "keins",
            "needed_by": "Gebraucht von", "backs_up": "Sichert", "forwards": "Leitet weiter",
            "kind": "Art", "site": "Standort", "guests": "Gäste / eingebaut", "owner": "Besitzer",
            "managed": "Verwaltet", "managed_yes": "ja, von diesem Flake", "managed_no": "nein",
            "unlock": "Entsperren", "fallback": "Fallback", "interfaces": "Schnittstellen",
            "contract": "Vertrag", "services": "Dienste", "wifi": "WLAN", "ethernet": "Ethernet",
            "expo": {"public": "öffentlich", "proxy": "über Proxy", "mesh": "nur Mesh", "lan": "nur LAN"},
        },
    },
    "en": {
        "stats": ["hosts", "managed by the flake", "services run here", "bought in", "sites", "providers"],
        "kind": {"vm": "VM", "server": "server", "laptop": "laptop", "hypervisor": "hypervisor", "router": "router",
                 "kvm": "KVM", "appliance": "appliance", "nas": "NAS", "switch": "switch", "ups": "UPS"},
        "site_kind": {"datacenter": "data centre", "residential": "home", "hackspace": "hack/makespace", "office": "office"},
        "medium": {"fiber": "fibre", "cable": "cable", "dsl": "DSL", "datacenter": "DC uplink", "lte": "LTE", "5g": "5G"},
        "ipv4_static": "IPv4 static", "ipv4_dynamic": "IPv4 dynamic", "dyn": "dyn.",
        "managed": "flake", "owned_by": "owned by", "intermittent": "intermittent",
        "external": "External", "external_sub": "services bought in or hosted elsewhere",
        "per": {"year": "year", "month": "month"}, "renews": "renews",
        "legend": "Legend", "dep": "depends on", "use": "uses (optional)", "bak": "backed up to", "via": "reached through",
        "stateful": "holds data", "stateless": "stateless", "service": "service",
        "crit_legend": "criticality, managed by the flake",
        "show_all": "Show every relation", "zoom": "Enlarge",
        "hint": "Click a service or a host to see its dependencies and details.",
        "d": {
            "selection": "Selection", "service": "Service", "host": "Host",
            "runs_on": "Runs on", "inside": "Built into", "criticality": "Criticality", "data": "Data",
            "stateful": "stateful", "stateless": "stateless", "reachable": "Reachable", "via": "through",
            "depends_on": "Depends on", "uses": "Uses", "backup": "Backup", "none": "none",
            "needed_by": "Needed by", "backs_up": "Backs up", "forwards": "Forwards",
            "kind": "Kind", "site": "Site", "guests": "Guests / built in", "owner": "Owner",
            "managed": "Managed", "managed_yes": "yes, by this flake", "managed_no": "no",
            "unlock": "Unlock", "fallback": "fallback", "interfaces": "Interfaces",
            "contract": "Contract", "services": "Services", "wifi": "Wi-Fi", "ethernet": "Ethernet",
            "expo": {"public": "public", "proxy": "through a proxy", "mesh": "mesh only", "lan": "LAN only"},
        },
    },
}[lang]

esc = html.escape
H = inv.get("hosts", {})
S = inv.get("services", {})
providers = inv.get("providers", {})
prov = lambda p: providers.get(p, {}).get("name", p)

svc_of, guests = {}, {}
for sid, s in S.items():
    for h in s.get("hosts", []):
        svc_of.setdefault(h, []).append(sid)
# VMs and built-in cards (runsOn, inside) are drawn in their parent's card.
parent = lambda h: h.get("runsOn") or h.get("inside")
for hid, h in H.items():
    if parent(h) in H:
        guests.setdefault(parent(h), []).append(hid)

CRIT = {"core": 0, "service": 1, "lab": 2}


def host_order(hid):
    h = H[hid]
    return (CRIT.get(h.get("criticality"), 3), not h.get("managed"), -len(svc_of.get(hid, [])), hid)


# The short form of an exposure on a chip; one not listed shows as it is.
ABBR = {"public": "pub", "proxy": "prox", "mesh": "mesh", "lan": "lan"}


def endpoint_title(e):
    where = e["fqdn"] + (f':{e["port"]}' if e.get("port") else "")
    return f'{where} · {TEXT["d"]["expo"].get(e["exposure"], e["exposure"])}'


def chip(sid, host=None):
    """A service as a chip: its name on the left selects the service, one tag
    per endpoint stacked on the right selects that endpoint (lab-map.js)."""
    s = S[sid]
    cls = ["svc"]
    if s.get("data") == "stateful":
        cls.append("stateful")
    if s.get("criticality") == "core":
        cls.append("c-core")
    tags = "".join(f'<button type="button" class="tg" data-ep="{i}" title="{esc(endpoint_title(e))}">'
                   f'{esc(ABBR.get(e["exposure"], e["exposure"]))}</button>'
                   for i, e in enumerate(s.get("endpoints") or []))
    x = f'<span class="x">{tags}</span>' if tags else ""
    h = f' data-host="{esc(host)}"' if host else ""
    return (f'<span class="{" ".join(cls)}" data-svc="{esc(sid)}"{h}>'
            f'<button type="button" class="nm" title="{esc(s.get("software") or s.get("name", sid))}">'
            f'{esc(s.get("name", sid))}</button>{x}</span>')


def wide(hid):
    return len(svc_of.get(hid, [])) > 6


def vendor_model(h):
    """Vendor and model, the vendor only once ("Apple TV", not "Apple Apple TV")."""
    v, m = h.get("vendor"), h.get("model")
    return m if v and m and m.startswith(v) else " ".join(x for x in [v, m] if x)


def host_card(hid):
    h = H[hid]
    svcs = svc_of.get(hid, [])
    model = " · ".join(x for x in [TEXT["kind"].get(h.get("kind"), h.get("kind")),
                                    vendor_model(h)] if x)
    pills = []
    if h.get("criticality"):
        pills.append(f'<span class="pill {esc(h["criticality"])}">{esc(h["criticality"])}</span>')
    if h.get("managed"):
        pills.append(f'<span class="pill managed">{TEXT["managed"]}</span>')
    owners = inv.get("owners", {})
    if owners and h.get("owner") != next(iter(owners)):
        name = owners.get(h.get("owner"), {}).get("name", h.get("owner", ""))
        pills.append(f'<span class="pill ext">{TEXT["owned_by"]} {esc(name.split(" (")[0])}</span>')
    if h.get("availability") == "intermittent":
        pills.append(f'<span class="pill ext">{TEXT["intermittent"]}</span>')
    ips = " · ".join(i["ipv4"]["address"] for i in h.get("interfaces", {}).values()
                     if isinstance(i.get("ipv4"), dict) and i["ipv4"].get("address"))
    parts = [f'<div class="host{" wide" if wide(hid) else ""}" data-hostcard="{esc(hid)}" tabindex="0" role="button" aria-label="Host {esc(hid)}">',
             f'<div class="host-top"><span class="host-name">{esc(hid)}</span>{f"<span class=ip>{esc(ips)}</span>" if ips else ""}</div>',
             f'<div class="host-kind">{esc(model)}</div>']
    if pills:
        parts.append(f'<div class="pills">{"".join(pills)}</div>')
    if svcs:
        parts.append(f'<div class="chips">{"".join(chip(s, hid) for s in svcs)}</div>')
    if guests.get(hid):
        parts.append(f'<div class="guest">{"".join(host_card(g) for g in sorted(guests[hid], key=host_order))}</div>')
    parts.append("</div>")
    return "".join(parts)


def uplink_line(u):
    bits = [prov(u.get("provider"))]
    if u.get("asn"):
        bits.append(f'AS{u["asn"]}')
    if u.get("medium"):
        bits.append(TEXT["medium"].get(u["medium"], u["medium"]))
    if u.get("bandwidth"):
        bits.append(f'↓{u["bandwidth"]["down"]} ↑{u["bandwidth"]["up"]} Mbit/s')
    if u.get("ipv4"):
        bits.append(TEXT["ipv4_static"] if u.get("ipv4Static") else TEXT["ipv4_dynamic"])
    if u.get("ipv6"):
        v6 = "IPv6" + (f' /{u["ipv6PrefixLength"]}' if u.get("ipv6PrefixLength") else "")
        bits.append(v6 + (f' {TEXT["dyn"]}' if u.get("ipv6Static") is False else ""))
    return esc(" · ".join(str(b) for b in bits))


def site_section(sid, site):
    hosts = sorted((h for h in H if H[h].get("site") == sid), key=host_order)
    # Width by what the hosts need: a site of many hosts gets the whole row,
    # small ones share it in proportion to their cards (a wide card counts 2).
    cols = sum(2 if wide(h) else 1 for h in hosts) or 1
    style = "flex: 1 1 100%" if cols > 3 else f"flex: {cols} 1 {cols * 200}px"
    sub = " · ".join(esc(x) for x in [site.get("city"), TEXT["site_kind"].get(site.get("kind"), site.get("kind")),
                                       prov(site["provider"]) if site.get("provider") else None] if x)
    ups = "<br>".join(uplink_line(inv["uplinks"][u]) for u in site.get("uplinks", []) if u in inv.get("uplinks", {}))
    nets = "".join(
        f'<span class="net" title="{esc(n.get("name", nid))}">{esc(" · ".join(x for x in [n.get("ipv4"), "VLAN " + str(n["vlan"]) if n.get("vlan") else None, "DHCP " + n["dhcpServer"] if n.get("dhcpServer") else None] if x))}</span>'
        for nid, n in inv.get("networks", {}).items() if n.get("site") == sid)
    head = [f'<div class="site-head"><div class="row"><span class="site-code">{esc(sid)}</span><span class="site-city">{sub}</span></div>']
    if ups:
        head.append(f'<div class="uplink">{ups}</div>')
    if nets:
        head.append(f'<div class="nets">{nets}</div>')
    head.append("</div>")
    cls = "hosts one" if cols == 1 else "hosts"
    return (f'<section class="site" style="{style}">{"".join(head)}'
            f'<div class="{cls}">{"".join(host_card(h) for h in hosts)}</div></section>')


def contract_line(c):
    cost = c["cost"]
    cur = "€" if cost["currency"] == "EUR" else cost["currency"]
    amount = f'{cost["amount"] / 100:.2f}'.removesuffix(".00")
    if lang == "de":
        amount = amount.replace(".", ",")
    line = f'{amount} {cur}/{TEXT["per"].get(cost["period"], cost["period"])}'
    if c.get("renews"):
        r = c["renews"]
        line += f', {TEXT["renews"]} ' + (".".join(reversed(r.split("-"))) if lang == "de" else r)
    return line


def external_section():
    by_prov = {}
    for sid, s in S.items():
        if not s.get("hosts") and s.get("provider"):
            by_prov.setdefault(s["provider"], []).append(sid)
    if not by_prov:
        return ""
    groups = []
    for p, ids in by_prov.items():
        cs = {c for i in ids for c in S[i].get("contracts", [])}
        lines = "".join(f'<div class="contract">{esc(contract_line(inv["contracts"][c]))}</div>'
                        for c in sorted(cs) if inv.get("contracts", {}).get(c, {}).get("cost"))
        groups.append(f'<div class="prov"><div class="prov-name">{esc(prov(p))}</div>'
                      f'<div class="chips">{"".join(chip(i) for i in ids)}</div>{lines}</div>')
    return (f'<section class="site" style="flex: 1 1 100%"><div class="site-head"><div class="row">'
            f'<span class="site-code">{TEXT["external"]}</span><span class="site-city">{TEXT["external_sub"]}</span></div></div>'
            f'<div class="ext-groups">{"".join(groups)}</div></section>')


def legend():
    line = lambda t: f'<svg width="34" height="8" aria-hidden="true"><path d="M1 4H33" class="e-{t}"/></svg>'
    rows = [f'<div>{line(t)}{TEXT[t]}</div>' for t in ["dep", "use", "bak", "via"]]
    rows.append(f'<div><span class="svc stateful demo"><span class="nm">{TEXT["service"]}</span></span> {TEXT["stateful"]} '
                f'<span class="svc demo"><span class="nm">{TEXT["service"]}</span></span> {TEXT["stateless"]}</div>')
    rows.append('<div class="abbr">' + " · ".join(f'<span class="tg">{a}</span> {TEXT["d"]["expo"][k]}'
                                                  for k, a in ABBR.items()) + "</div>")
    rows.append(f'<div><span class="pill core">core</span><span class="pill service">service</span>'
                f'<span class="pill">lab</span><span class="pill managed">{TEXT["managed"]}</span> {TEXT["crit_legend"]}</div>')
    return (f'<div class="box legend-box"><div class="box-title">{TEXT["legend"]}</div><div class="legend">{"".join(rows)}</div>'
            f'<label class="toggle"><input type="checkbox" class="nx-lm-all"> {TEXT["show_all"]}</label>'
            f'<button type="button" class="nx-lm-zoom">{TEXT["zoom"]}</button></div>')


def data_block():
    """What lab-map.js needs, without host keys, serials and MACs."""
    hosts = {}
    for hid, h in H.items():
        h = {k: v for k, v in h.items() if k not in ("sshHostKeys", "serial", "productId")}
        h["interfaces"] = {n: {k: v for k, v in i.items() if k not in ("mac", "linkLocal")}
                           for n, i in h.get("interfaces", {}).items()}
        hosts[hid] = h
    data = {
        "text": TEXT["d"] | {"hint": TEXT["hint"], "kinds": TEXT["kind"]},
        "owners": {k: {"name": v.get("name", k)} for k, v in inv.get("owners", {}).items()},
        "providers": {k: {"name": v.get("name", k)} for k, v in providers.items()},
        "contracts": {k: {"provider": v.get("provider")} for k, v in inv.get("contracts", {}).items()},
        "sites": inv.get("sites", {}),
        "hosts": hosts,
        "services": S,
    }
    # </ would end the script element early.
    return json.dumps(data, ensure_ascii=False, separators=(",", ":")).replace("</", "<\\/")


def stats():
    own = sum(1 for s in S.values() if s.get("hosts"))
    nums = [len(H), sum(1 for h in H.values() if h.get("managed")), own, len(S) - own,
            len(inv.get("sites", {})), len(providers)]
    return '<div class="stats">' + "".join(f"<div><b>{n}</b><span>{l}</span></div>" for n, l in zip(nums, TEXT["stats"])) + "</div>"


SITE_ORDER = {"datacenter": 0, "hackspace": 1, "office": 2, "residential": 3}
sites = sorted(inv.get("sites", {}).items(), key=lambda kv: (SITE_ORDER.get(kv[1].get("kind"), 2), kv[0]))
# Selected at first: the service the most others depend on.
incoming = {}
for s in S.values():
    for t in s.get("dependsOn", []) + s.get("uses", []):
        incoming[t] = incoming.get(t, 0) + 1
default = max(incoming, key=lambda k: (incoming[k], k)) if incoming else ""

# One line per element and no blank line anywhere: a blank line would end
# the HTML block for Markdown (Zensical and pandoc alike).
figure = "\n".join([
    f'<figure class="nx-labmap" data-default="{esc(default)}">',
    stats(),
    '<div class="nx-lm-layout">',
    '<div class="nx-lm-map"><svg class="nx-lm-edges" aria-hidden="true"></svg>',
    '<div class="nx-lm-sites">',
    *(site_section(sid, site) for sid, site in sites),
    external_section(),
    "</div></div>",
    f'<div class="nx-lm-aside"><div class="box nx-lm-detail"><div class="box-title">{TEXT["d"]["selection"]}</div><p class="hint">{TEXT["hint"]}</p></div>{legend()}</div>',
    "</div>",
    f'<script type="application/json" class="nx-lm-data">{data_block()}</script>',
    "</figure>",
])

text = page.read_text(encoding="utf-8")
if "<!-- lab-map -->" not in text:
    sys.exit(f"{page}: no <!-- lab-map --> marker")
page.write_text(text.replace("<!-- lab-map -->", figure), encoding="utf-8")
