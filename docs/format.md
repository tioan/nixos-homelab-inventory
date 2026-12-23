# The inventory format

An inventory lists every machine of a lab, whether a flake configures it or not: what kind of device it is (vendor, model, serial), where it stands, how that place reaches the internet, what it runs on or is built into, where its power comes from, how its disk gets unlocked after a reboot, its networks, interfaces and addresses, and its SSH host keys. On top of the machines: the services they run and the ones bought from outside, what each service needs, where its data is backed up to, and the providers and contracts behind hosts, lines and services. These are the facts a NixOS config does not hold.

The data is a JSON file, so Nix (`builtins.fromJSON`) and other tools (OpenTofu's `jsondecode`, `jq`) can read it without help. `lib.mkInventory` validates it and derives what is deliberately not stored.

Rule of thumb for what goes in: **only what cannot be derived from a config.** OS version, architecture, CPU/RAM and mesh addresses stay out; read them from `nixosConfigurations`. A service's version, license and language are read from its package (`lib.mkSoftware`), not written down. What a service *needs* and where its data *should* go is intent, not config – that is in here (`dependsOn`, `backup`). Every relation is stored in **one direction only**; the reverse is derived, so the two cannot disagree.

Every field with its type, default and meaning is in the JSON Schema (`jsonSchema`): write it next to the inventory and point the file's `"$schema"` key at it, and the editor shows completion, hover help and inline errors. `diagramDot` draws the same as a Graphviz diagram. This page explains how the parts fit together.

## Structure

Nine sections, each an object of entries keyed by id. Ids are lower-case letters, digits and dashes (usable unchanged as Graphviz node or label values).

```
owners    ◄──────── hosts.owner
providers ◄──────── uplinks.provider, sites.provider, services.provider, contracts.provider
contracts ◄──────── hosts.contracts[], uplinks.contracts[], services.contracts[]
uplinks   ◄──────── sites.uplinks[]
sites     ◄──────── hosts.site, networks.site
networks  ◄──────── hosts.interfaces.<name>.network
overlays
hosts     ◄──────── hosts.runsOn / inside / power / manages[] / unlock.tang[], networks.dhcpServer, services.hosts[]
services  ◄──────── services.dependsOn[] / uses[] / endpoints[].via / backup[].to
```

A `"$schema"` key at the top is allowed and ignored; it tells the editor where the schema is.

### owners

Who administers a device: it decides whom to call and what may be changed.

### uplinks

An internet line. Several sites may share one (rarely), one site may have several (primary and backup). All fields are optional, so a line can be entered before its details are known.

### sites

A place where devices stand: a home, a data centre, a hack/makespace or a club's premises.

### hosts

Every device with an address that matters: servers, VMs, routers, APs, KVMs, PDUs, appliances.

#### Kinds

| Kind | For |
| --- | --- |
| `server` | Physical machine running services |
| `hypervisor` | Physical machine running VMs/containers for others |
| `vm`, `container` | Virtual; the only kinds that may have `runsOn` |
| `router`, `switch`, `ap` | Network (`ap` = WLAN access point) |
| `pdu`, `ups` | Power |
| `kvm` | IP-KVM, external or as a card inside its host; the only kind that may have `manages` |
| `nas`, `workstation`, `laptop` | As named |
| `phone`, `tablet`, `watch` | Mobile devices; usually with `availability: intermittent` |
| `appliance` | Anything else with an address: a TV box, a printer, … |

Whether a host is virtual follows from `kind` (`vm`, `container`) – not from `runsOn`. A rented VM is a `vm` without `runsOn`: the provider's hypervisor is not in the inventory.

#### Operating system

`osFamily` says what a host runs, without the version: a family stays true after the next upgrade, a version in the inventory goes stale unnoticed. The field narrows down which hosts a vulnerability or an update can affect; what exactly is installed (OpenSSH or Dropbear, which libc) it does not say.

| Value | For |
| --- | --- |
| `nixos`, `macos` | For flake configurations read from `configHosts`, not to be entered there; by hand only outside the flake (a NixOS container, a Mac managed by someone else) |
| `ios`, `ipados`, `watchos`, `tvos`, `android` | Mobile devices and TV boxes |
| `openwrt` | OpenWrt |
| `glinet` | GL.iNet's firmware: based on OpenWrt, but it comes from the vendor. To find "everything based on OpenWrt", query both values |
| `haos`, `proxmox` | Home Assistant OS, Proxmox VE |
| `esphome`, `wled`, `awtrix`, `openepaperlink` | Open firmware on small devices |
| `vendor` | The manufacturer's firmware, nothing more to say; which one follows from `vendor` and `model` |

Outside the flake the field stays out until it is known: the host is then listed in `pending`. Two places check values kept by hand, so that a reflashed device shows up:

- **In the repository**, offline: `osFamilyHosts` of `mkInventory` names the hosts the repository configures for a family outside the flake (say, one OpenWrt config per device); each must have that `osFamily`.
- **On the device**: `inventory-collect` logs in to devices with `openwrt`, `glinet`, `haos`, `proxmox`, `nixos` or no value yet and reads `/etc/os-release`; `/etc/glversion` means `glinet`, `/etc/pve` means `proxmox`. A missing value is filled in, a differing one printed (taken with `--force`). Without a login or with an unknown `ID` the value stays unchecked. Home Assistant's SSH access lands in a container, so `haos` can mostly not be confirmed this way.

### networks

A layer-2 network with its IPv4 prefix: the home LAN, a VLAN in the hack/makespace. A network without any interface is allowed – it can be entered before its devices are.

### overlays

A network that is not at any site: the mesh every peer joins wherever it is (NetBird, Tailscale, WireGuard). Kept apart from `networks`, which are layer-2 networks at a site.

### providers

A company or club the lab depends on: an ISP, a hoster, a service bought from outside, the hack/makespace.

### contracts

What is paid to a provider. One provider may have several – two VMs and an extra IPv4 at one hoster are three contracts. Hosts, lines and services name their contracts (`contracts: [...]`); what a contract covers is derived. The cost is in whole cents per month, per year – with the month it is charged in – or once, in its own currency; totals are kept per currency and never converted.

Customer and contract numbers do not belong in the inventory: keep them in an encrypted file of their own (sops, age), keyed by contract id.

### services

What the hosts run, and what is bought from outside. Per-host plumbing (sshd, exporters, log shippers, the mesh client) is not a service here – it is the same on every host and lives in the modules.

**Dependencies.** `dependsOn` and every `via` are the hard ones: together they must be free of cycles, and a service may not hard-depend on a less critical one (a `core` service on a `lab` one) – raise the other or move it to `uses`. `uses` is not part of the chain: when the login service is gone, a mesh keeps its tunnels and only refuses new logins.

**Backups.** A copy counts as *off-host* when its target runs on none of the service's own hosts, or is a service from outside. A `stateful` service on hosts without an off-host copy is not an error but is listed in `gaps` – local snapshots on the same disk are no backup.

## Interfaces

`hosts.<id>.interfaces` maps interface names to their data. The name is what the OS calls it (`eno1`, `wlp2s0f0`, `en0`); for an appliance any label (`lan`, `wan`). A VLAN interface on a trunk (`eno1.20`) is an entry of its own; its VLAN id comes from its network.

```json
"interfaces": {
  "eno1":    { "mac": "52:54:00:12:34:56", "medium": "ethernet", "speed": 10000,
               "connector": "sfp-plus", "module": { "kind": "mm", "standard": "10gbase-sr" },
               "peer": { "host": "router", "interface": "lan" }, "linkLocal": "eui64",
               "network": "lan", "ipv4": { "mode": "reserved", "address": "192.0.2.10" } },
  "eno1.20": { "network": "iot", "linkLocal": "fe80::1234", "ipv4": { "mode": "dhcp" } }
}
```

**Link-local.** Only with EUI-64 does the address follow from the MAC (`fe80::` + MAC with the U/L bit flipped and `ff:fe` in the middle); the derived `ipv6LinkLocal` is computed then. Many systems use `stable-privacy` instead (RFC 7217: stable, but not computable), macOS and tvOS do not derive it from the MAC either. When the address is stable and known, enter it directly (`"fe80::…"`); `inventory-collect` does exactly that when it does not match EUI-64. `eui64` needs a `mac`; with a *locally administered* Wi-Fi MAC (private Wi-Fi address) it is an error, because that MAC – and with it the address – is usually random. A locally administered Ethernet MAC is fine (QEMU's `52:54:00:…` is one).

**Link.** What an interface can do at most, not what it negotiates – that belongs to the metrics. Ethernet: `speed` in Mbit/s (`1000`, `2500`, `10000` …, only the usual steps), `connector` (`rj45`, `sfp`, `sfp-plus`, `sfp28`, `qsfp-plus`, `qsfp28`), and for a cage `module`: `kind` (`dac`/`aoc` a fixed cable, `sm`/`mm` a transceiver for singlemode/multimode fibre, `copper` an RJ45 transceiver) and optionally the `standard` printed on it (`10gbase-sr`, `1000base-lx` …). `speed` is what works with what is plugged in: at most what the connector and the standard carry. The standard fixes the kind (SR/SX/LRM multimode, LR/ER/BX singlemode, `-t` copper; 1000BASE-LX both, with a mode-conditioning cord over multimode); a DAC/AOC has none. Wi-Fi: `wifiStandard` (`wifi4` … `wifi7`, `wifi6e` on its own). All optional.
**Cable.** `peer` (ethernet only) names what the cable connects to: `{ "host": "router", "interface": "lan" }`. Both ends have to name each other, and the other interface has to exist; an interface is not its own peer. A link negotiates the slower of its two ends, so the derived view carries `expectedSpeed` on every interface with a `peer`: the smaller of the two `speed` values, `null` when either end has none. A monitoring that compares the negotiated speed with `speed` alone reads a 1G port on a 2.5G card as a fault; `expectedSpeed` is what it should compare with.

**IPv4 – `ipv4.mode`:**

| Mode | Meaning | Rules |
| --- | --- | --- |
| `reserved` | Fixed DHCP lease by MAC (reservation on `dhcpServer`) | `address` and `mac` required; the network needs a `dhcpServer`. MAC not looked up yet: the placeholder `aa:bb:cc:dd:ee:ff` – never passed on (`mac` null in the derived view, not in `reservations`), listed under `pending` |
| `static` | Configured on the device itself | `address` required; outside `dhcpPool` |
| `dhcp` | Dynamic | no `address` |

Every `address` lies inside the network's `ipv4` prefix, is neither network nor broadcast address (except /31, /32) and occurs once per network. A network without `ipv4` cannot take addresses.

**IPv6** is in here only as link-local and as a fixed prefix per network: DHCPv6 reservations hang on the DUID, not the MAC, and an ISP prefix (SLAAC) changes. Where the lab runs the network, a site's `ipv6Ula` and a network's `ipv6SubnetId` give every host a stable interface id in the ULA and in the delegated prefix alike (see the derived view).

## SSH host keys

`sshHostKeys` holds a device's public host keys – for managed and unmanaged devices alike – as `"<type> <base64>"` without the comment: `ssh-ed25519`, `ecdsa-sha2-nistp256/384/521` or `ssh-rsa`. One ed25519 key is enough; others only when the device has no ed25519 (Dropbear, KVMs). Checked: the format, that the key data matches its type (the base64 starts with the encoded type name), and that no key occurs twice – a cloned VM that kept its host key would show up that way.

`knownHosts` is the value for `programs.ssh.knownHosts` on NixOS and nix-darwin, so deploys need no trust-on-first-use; `knownHostsFile` is the same as known_hosts text, for a machine outside the flake. Names per key: the host's id, for managed hosts `<host>.<meshDomain>` (with `meshDomain` set), and every fixed IPv4 address of its interfaces (`static`/`reserved`). One entry per key, named `<host>` or `<host>-<n>` with several keys.

## Collecting from the devices

`inventory-collect` (the package of this flake) fetches what is tedious to type:

- **Managed hosts**, over the mesh as `<host>.<mesh domain>`:
    - host keys via `ssh-keyscan` (only the ed25519 one when there is one);
    - per interface name, MAC, `ethernet`/`wifi` and link-local – `eui64` when the address matches the MAC, otherwise the address itself. On Linux every interface with a device behind it (hardware or virtio; no `lo`, mesh, tunnels, bridges, veths), on macOS the hardware ports without Thunderbolt;
    - for hardware that is not virtual: `vendor`, `model`, `productId`, `serial`. On Linux from `/sys/class/dmi/id` (Lenovo: model from `product_version`, machine type from `product_name`; everybody else: model from `product_name`), on macOS from `system_profiler` (model as "Mac mini (M4, 16 GB)", the model identifier as `productId`). Placeholders like "To be filled by O.E.M." are dropped.
- **Unmanaged devices**: host keys, at their first fixed IPv4 address – enter `network`/`ipv4` first; for devices with a Linux shell also `osFamily` (see [Operating system](#operating-system)), logging in through their entry in `~/.ssh/config` when there is one.

```
inventory-collect --mesh-domain mesh.example [--inventory inventory.json] \
  [--darwin-hosts "laptop mini"] [--mac-user me] [--linux-user root] [--force] [host ...]
```

| Call | Effect |
| --- | --- |
| without hosts | All devices; **adds** only what is missing, a differing value is printed and kept |
| with hosts | Only these devices |
| `--force` | Takes the device's value where it differs, and prints each value it overwrote |

A changed host key should be a decision, hence `--force` – best with the host named. Even `--force` never touches what the device does not report: `network`, `ipv4`, notes, and interfaces it no longer has (remove those by hand). ssh and ssh-keyscan come from `PATH`, so your own ssh config and agent do the logins.

## Relations

| Field | Meaning | May point at | Derived reverse |
| --- | --- | --- | --- |
| `runsOn` | Virtualisation | `vm` → `hypervisor`; `container` → `hypervisor`, `server`, `nas`, `vm` | `guests` |
| `inside` | Physical installation (PCIe card, module) | any host | `contains` |
| `power` | Power supply | any host | `powers` |
| `manages` | Out-of-band access (on the KVM) | any host but itself | `managedBy` |
| `unlock.tang` | Tang server for NBDE | any host but itself | `tangClients` |
| `interfaces.*.network` | Network membership | a network at the host's site | `networks.<id>.interfaces` |
| `networks.dhcpServer` | DHCP for a network | a host with an interface in it | – |

`runsOn`, `inside` and `power` together form the dependency graph: what a host cannot work without. It must be free of cycles; the derived `upstream` of a host is its transitive closure. `runsOn` and `inside` exclude each other.

`inside` says nothing about power: whether a PCIe KVM card lives off its host's slot (standby power) or off PoE/USB is what `power` says. A card that only draws from the slot gets `"power"` set to its host. Then "host and KVM both gone" points at power or network, "host gone, KVM still there" at the OS – and the KVM is the way in.

## Disk unlock

```json
"unlock": { "methods": ["tpm", "nbde"], "threshold": 1, "tang": ["nas"], "fallback": "remote-ssh" }
```

| Case | `unlock` |
| --- | --- |
| Unencrypted | leave out |
| TPM, passphrase at the console as fallback | `{"methods": ["tpm"], "fallback": "console"}` |
| Only a human, over SSH (e.g. FileVault) | `{"methods": [], "fallback": "remote-ssh"}` |
| TPM **or** Tang | `{"methods": ["tpm", "nbde"], "tang": ["a"]}` |
| TPM **and** Tang (disk only unlocks in its own network) | `{"methods": ["tpm", "nbde"], "threshold": 2, "tang": ["a"]}` |
| Only Tang, two servers | `{"methods": ["nbde"], "tang": ["a", "b"], "fallback": "console"}` |

NBDE is a dependency of its own: a host that **needs** Tang (`nbde` without `tpm`, or `threshold` 2) only comes back once one of its Tang servers is up unattended itself. The validator follows these chains. Is there a host that would never come up without a human – two hosts that are each other's only Tang server, or a Tang server that itself waits at a passphrase prompt – that is an error. The derived `unattendedBoot` says per host whether it comes back after a reboot or power cut on its own.

Not checked: whether a Tang server actually runs Tang. That lives in its config, not here.

## Validation

Evaluating `inventory` validates in three stages. Each stage only runs when the one before found nothing, so a typo does not turn into twenty follow-up errors. Every error names the path:

**1. Structure** – top level first, on its own, then every entry:

- only `$schema` and the sections at the top, all of them present
- valid ids and interface names, no unknown fields (catches typos), required fields present
- types, enums, minimums/maximums, formats (MAC, IPv4 address and prefix, IPv6 prefix, ULA /48, link-local, SSH key), no duplicates in lists
- references point at an existing entry of the right section

```
hosts.vps.critcality: unknown field (known: availability, contracts, criticality, description, inside, interfaces, kind, managed, manages, model, note, osFamily, owner, power, productId, runsOn, serial, site, sshHostKeys, unlock, vendor)
hosts.nas.interfaces.eno1.mac: "52-54-00-12-34-56" is not a lower-case MAC address like aa:bb:cc:dd:ee:ff
hosts.app.runsOn: "pve2" is not in hosts
uplinks.fiber-home.asn: expected a whole number, got "AS64496"
```

**2. Rules between entries**, with the consumer's own (`extraRules`) after the built-in ones:

- `runsOn` only for `vm`/`container` and only on an allowed kind; not together with `inside`
- `manages` only for `kvm`; nothing points at itself
- `runsOn`/`inside`/`power` without cycles
- `site` present or inheritable; an explicit `site` matches the inherited one
- every site has an uplink; no uplink, site or owner without use; IPv6 details of an uplink only with `ipv6`
- `unlock`: at least a method or a fallback; `threshold` ≤ number of methods; `tang` exactly when `nbde`
- `managed` agrees with `configHosts`: every configuration is in here as managed, and every managed entry has a configuration
- `osFamily` is not set by hand on a flake configuration; every host of `osFamilyHosts` has that family
- hardware: `vendor`/`productId`/`serial` not on `vm`/`container`; no serial twice
- SSH keys: key data matches the type, no key on two devices
- interfaces: network at the host's site; `ipv4` needs a network, `address` according to the mode, inside the prefix, not network/broadcast, static outside the pool, unique per network; `reserved` needs `mac` and a `dhcpServer`; MAC unique and not multicast; a locally administered MAC only with `macLocal` (a provider's VM, a device with a fixed local MAC), `macLocal` only on such a MAC, private Wi-Fi addresses do not belong in the inventory; `eui64` needs a MAC and no private Wi-Fi MAC; `speed`/`connector`/`module`/`peer` only on ethernet, `peer` naming an existing interface that names this one back, `wifiStandard` only on wifi; `speed` within connector and standard; `module` only in a cage, `kind` matching the standard, no standard on a DAC/AOC
- networks: prefix without host bits; pool inside the prefix, start ≤ end, only with `ipv4` and `dhcpServer`; `dhcpServer` at the site and with an interface in the network; VLAN id unique per site; `ipv6SubnetId` unique per site and inside the primary uplink's delegated prefix
- services: exactly one of `hosts`/`provider`; `package` only on managed hosts and not with `version`; no `core`/`service` service on an `intermittent` host; no reference to itself, nothing in both `dependsOn` and `uses`, no hard dependency on a less critical service; `dependsOn`/`via` without cycles; `via` with `proxy`, not with `loopback`; every `fqdn` once per port; `backup` only for `stateful`, `to` required with `restic`/`arq`, optional with `ha-backup`, not with the others, and at a `stateful` target; `contracts` only with `provider`
- contracts: `dueMonth` exactly with `year`; `renews` not before `since`; a contract named by a host, line or service is with that one's provider (a host: the provider of its site); no provider nothing refers to

```
hosts.app.runsOn: a vm cannot run on nas (kind nas; allowed: hypervisor)
hosts: runsOn/inside/power form a cycle through pve, ups1
hosts.laptop.managed: true, but flake.nix has no configuration of that name
hosts.router.interfaces.lan.ipv4.address: 192.0.2.150 is static but inside the DHCP pool of network lan
networks.lan.vlan: 20 is also used by networks.iot at site home
hosts.router.sshHostKeys[0]: same key as hosts.nas.sshHostKeys[0] - a cloned machine that kept its host key?
services.auth.dependsOn: docs is lab, less critical than this core service - raise it or move it to uses
services.proxy: a core service cannot run on laptop (availability intermittent) - make it lab or move it
services: dependsOn/via form a cycle through notes, proxy
hosts.vps.contracts: isp-fiber is with isp, the site dc with hoster
contracts.vps-plan.cost.dueMonth: required with period year - the month it is charged in
```

**3. Unlock chains** – see [Disk unlock](#disk-unlock):

```
hosts.nas.unlock: never unlocks unattended - none of its Tang servers (vps) comes up without a human
```

The JSON Schema only covers stage 1 (without references) and is there for the editor; the validation is what counts.

## Derived view

`inventory` is the validated inventory with everything derived. Every entry gets its `id`; additionally:

| Section | Derived |
| --- | --- |
| `owners.<id>` | `hosts` – the hosts it administers |
| `uplinks.<id>` | `sites` – the sites on this line |
| `sites.<id>` | `hosts` – everything there, inherited sites included |
| `hosts.<id>` | `site` (effective, inherited along `runsOn`/`inside`), `osFamily` (from `configHosts` for the flake's configurations), `virtual`, `uplinks` (of its site, primary first), `guests`, `contains`, `powers`, `managedBy`, `tangClients`, `upstream` (transitive, nearest first), `unattendedBoot`, `services` (running on it) |
| `hosts.<id>.interfaces.<name>` | `name`, `vlan` (from its network), `ipv6LinkLocal` (computed for `eui64`, as given for a fixed address, otherwise `null`); in a network with `ipv6SubnetId` at a site with `ipv6Ula`: `ipv6Assign`, `ipv6Iid`, `ipv6UlaAddress` – the interface id the host keeps in the ULA and the delegated prefix alike: `eui64` (from the MAC) with `linkLocal = "eui64"`, `dhcpv6` (`::<last IPv4 octet>`) for a reserved lease with any other `linkLocal`, otherwise `null` |
| `pending` | every placeholder MAC still to replace, every contract without `cost`, every host outside the flake without `osFamily` |
| `gaps` | allowed, but worth a look: `stateful` services without an off-host backup, contracts nothing refers to |
| `services.<id>` | `external` (has a `provider`), `sites` (of its hosts), `requires` (`dependsOn` + `via`), `upstream` (transitive over `requires`, nearest first), `upstreamHosts` (its hosts, those of its upstream, and what all of them run on / sit in / draw power from – the input for alert dependencies), `neededBy`, `usedBy`, `backup[].offsite`, `offsiteBackup` |
| `providers.<id>` | `services`, `contracts`, `sites`, `uplinks`, `affects` (what stops with it: services on hosts at a site it runs or behind lines that are all its, and everything that hard-depends on those or on its own services), `degrades` (services that only `use` them or what needs them), `monthly` (per currency) |
| `contracts.<id>` | `monthly` (a yearly amount divided by 12, rounded down to the cent; `null` for `once` or without cost), `covers` (`hosts`, `uplinks`, `services` naming it) |
| `costs` | `monthly` – the lab per month, per currency; `byMonth` – twelve entries, what is charged in each calendar month (monthly amounts every month, yearly ones in their `dueMonth`). One-off payments are left out |
| `networks.<id>` | `interfaces` – every interface in it (`host`, `interface`, `mac`, `address`, `mode`); `reservations` – what `dhcpServer` has to hand out by MAC (`host`, `interface`, `mac`, `address`), sorted by address; `ipv6SubnetHex` – `ipv6SubnetId` in hex (OpenWrt `ip6hint`); `ipv6Ula` – the network's `/64` in the site's `ipv6Ula` |

Optional fields are always present in the derived view: defaults filled in (`criticality`, `availability`, `unlock.threshold`), otherwise `null` or `[]`. A consumer never has to write `or`. Fields from `extraSpec` are passed through as written, with their defaults filled in for `hosts` and `services`; sections from `extraSpec` as written.

If the inventory is invalid, `inventory`, `knownHosts` and `knownHostsFile` throw with **all** errors at once; `errors` is the list itself (empty when valid).

## Software view

`(lib.mkSoftware { inventory, configurations }).services` follows every service's `package` path (an option path such as `services.paperless.package`) into the configurations of its hosts and reports what is there – nothing is written down, nothing is built:

| Field | Meaning |
| --- | --- |
| `name`, `version` | Of the package (the first host's; `perHost` has each host's) |
| `license` | SPDX ids from `meta.license` |
| `language` | Guessed from how it was built: `goModules` → Go, `cargoDeps` → Rust, the JS builders' caches → JavaScript, a `dist` output → Python, a C compiler in its stdenv → C/C++ (`languageGuessed` true), otherwise `null` (a static site) |
| `dependencies` | Direct dependencies as the package declares them (`name`, `version`): Python packages of a Python application, libraries of a C/C++ program. Go and Rust modules are fetched in one piece and do not show up – an SBOM of the host has the full closure |
| `perHost` | The same per host, without dependencies – hosts on different pins differ here |

`errors` lists every `package` path that leads to no package on one of the service's hosts (a renamed option, a host that lost the service) – a check worth having, but one that evaluates the hosts.

## Lab map

`lab-map` (the package of this flake) turns an inventory into an HTML figure: every site with its uplink and networks, every host as a card with its services as chips, and the services bought from outside, grouped by provider. It replaces `<!-- lab-map -->` in a Markdown page:

```
lab-map en inventory.json docs/lab-map.md
```

`share/lab-map/lab-map.js` and `lab-map.css` of the package add the interactive part on the site: a click on a service or host draws its relations (`dependsOn`, `uses`, backup target, endpoint `via`) and fills a detail panel. They are made for Zensical and Material for MkDocs pages (`extra_javascript`, `extra_css`), follow their colour scheme and use the theme's GLightbox for the enlarged view where there is one. The labels come in German (`de`) and English (`en`). SSH host keys, serials, product ids and MAC addresses are left out of the map; for a public site, run it on an example inventory rather than the real one.

## Extending the format

A lab with fields or rules of its own passes them to `mkInventory` instead of forking the format:

```nix
homelab-inventory.lib.mkInventory {
  data = builtins.fromJSON (builtins.readFile ./inventory.json);
  extraSpec = with homelab-inventory.lib.types; {
    hosts.rack = field (t.intRange 1 42) "Height unit in the rack.";
  };
  extraRules =
    { inventory, ... }:
    map (id: "hosts.${id}.rack: required for kind server") (
      builtins.filter (id: inventory.hosts.${id}.kind == "server" && inventory.hosts.${id}.rack or null == null) (
        builtins.attrNames inventory.hosts
      )
    );
}
```

- `extraSpec` adds fields per section, built with `lib.types` (`t.str`, `t.bool`, `t.int`, `t.intRange`, `t.enum`, `t.fmt`, `t.ref`, `t.list`, `t.object`, `t.attrsOf`; `field`, `required`, `withDefault`; the formats in `re`). They are validated like the built-in ones, are in the JSON Schema and the diagram, and are passed through to the derived view. A field of the same name replaces the built-in one. A new section is required at the top level like the others and is passed through as written; `t.ref` can point into it.
- `extraRules` gets the raw `data` and the derived `inventory` (not validated yet – it is lazy, so a rule reads only what it needs) and returns error strings. It runs in stage 2, once the structure is valid, and its errors come after the built-in ones.
- `jsonSchema // { title = ...; description = ...; }` names the schema after the lab; `docsUrl` makes the diagram's boxes and rows link to a page with an anchor per section and field (`hosts`, `hosts-unlock-methods`, …).

The tests of this flake can run a consumer's cases on their base inventory:

```nix
(import "${homelab-inventory}/tests/inventory.nix" { inherit lib; }).runCases
  { inherit extraSpec extraRules; }
  ({ base, set, del, pipe }: [
    { name = "a server without a rack"; data = set [ "hosts" "nas" "kind" ] "server" base;
      expect = [ "hosts.nas.rack: required for kind server" ]; }
  ])
```

returns `{ count, failures }`.

## Tests

`tests/inventory.nix` holds a complete, fictional inventory (`base`) and one case per rule. Each case changes exactly one thing and states the expected errors – exact wording and order – or, for valid variants, values of the derived view. A case also fails if a broken inventory does not make `.inventory` throw. `examples/inventory.json` is one of the cases, so it stays valid. `tests/inventory-collect.nix` runs `inventory-collect` against stand-in `ssh` and `ssh-keyscan`, `tests/lab-map.nix` draws the example's map in both languages.

**A new rule** gets a case in the same commit: change one thing in `base` with `set`/`del`, paste the exact message. **Changed wording** of an error fails the tests – adjust case and this page together.
