# Homelab inventory: every machine of a lab - managed by a flake or not -
# with what cannot be read from a NixOS config: what kind of device it is,
# where it stands, how it reaches the internet, what it runs on or sits in,
# where its power comes from and how its disk gets unlocked after a reboot.
# On top of the machines: the services they run (and the ones bought from
# outside), what each service needs, where its data is backed up to, and
# the providers and contracts behind hosts, lines and services.
#
# The data lives in a JSON file (JSON so that other tools, OpenTofu for
# one, can read it too). This file
#   - describes the format once (`spec` below), which drives both the
#     validation here and the JSON Schema (`jsonSchema`) that editors use
#     for completion and hover help;
#   - validates the data: structure first, then the references and rules
#     between entries, then the relation graph (cycles, unlock chains);
#   - derives what is deliberately NOT stored, so it cannot go stale:
#     reverse relations (guests, contents, powered devices, KVMs, Tang
#     clients), the effective site of a VM or a card, and the transitive
#     upstream of every host - the input for grouping in a topology and
#     for alert dependencies.
#
# Pure evaluation, no build. The flake exposes it as lib.mkInventory; the
# tests are in tests/inventory.nix, the format is described in
# docs/format.md.
#
# Arguments:
#   data        - the parsed inventory JSON
#   configHosts - names of the flake's configurations by OS family:
#                 { nixos = nixosConfigurations; macos = darwinConfigurations; }.
#                 Every one of them must be in the inventory as managed, every
#                 managed entry must be one of them, and their osFamily is
#                 read from here. null skips all that.
#   osFamilyHosts - hosts the repository configures outside the flake, by OS
#                 family: { openwrt = [ ... ]; }. Each must be in the
#                 inventory with that osFamily - the offline half of the
#                 check that inventory-collect makes on the devices.
#                 null skips it.
#   meshDomain  - domain of the managed hosts' mesh names (<host>.<domain>),
#                 added to their known_hosts entries; null leaves it out.
#   extraSpec   - the consumer's own fields, by section, built with
#                 lib/types.nix: { hosts.rack = field (t.int 1) "..."; }.
#                 They are validated, in the JSON Schema and the diagram,
#                 and passed through to the derived view as they are. A
#                 field of the same name replaces the built-in one; a new
#                 section is passed through as written.
#   extraRules  - the consumer's own rules: a function of { data, inventory }
#                 (the raw data and the derived view, not validated yet)
#                 returning a list of error strings, reported after the
#                 built-in ones. It only runs once the structure is valid.
#   docsUrl     - where the diagram's boxes and rows link to: a page with an
#                 anchor per section and field (see fieldAnchor); null for
#                 no links.
{
  lib,
  data,
  configHosts ? null,
  osFamilyHosts ? null,
  meshDomain ? null,
  extraSpec ? { },
  extraRules ? (_: [ ]),
  docsUrl ? null,
}:
let
  inherit (lib)
    all
    any
    attrNames
    attrValues
    concatLists
    concatMap
    concatMapStringsSep
    concatStringsSep
    elem
    filter
    filterAttrs
    findFirst
    genAttrs
    isAttrs
    isBool
    isInt
    isList
    isString
    length
    mapAttrs
    mapAttrsToList
    optional
    optionals
    sort
    subtractLists
    unique
    ;

  # --- The format ------------------------------------------------------------
  #
  # One entry per field: its type, whether it is required, a default (filled
  # in by the derived view, never written back) and a description that ends
  # up as hover help in the editor via the JSON Schema.

  kinds = [
    "server" # a physical machine running services
    "hypervisor" # a physical machine running VMs/containers for others
    "vm"
    "container"
    "router"
    "switch"
    "ap" # WLAN access point
    "pdu"
    "ups"
    "kvm" # IP-KVM, external or as a card inside its host
    "nas"
    "workstation"
    "laptop"
    "phone" # smartphone: iPhone, ...
    "tablet" # iPad, ...
    "watch" # smartwatch: Apple Watch, ...
    "appliance" # anything else with an address: Apple TV, printer, ...
  ];
  # What a host runs, without the version: a family stays true across
  # upgrades, a version in here would go stale unnoticed.
  osFamilies = [
    "nixos"
    "macos"
    "ios"
    "ipados"
    "watchos"
    "tvos"
    "android"
    "openwrt"
    "glinet" # GL.iNet's firmware; based on OpenWrt, but updated by the vendor
    "haos" # Home Assistant OS
    "proxmox"
    "esphome"
    "wled"
    "awtrix"
    "openepaperlink"
    "vendor" # the manufacturer's firmware, nothing more to say (see vendor, model)
  ];
  virtualKinds = [
    "vm"
    "container"
  ];
  # What a VM or container may run on.
  runsOnKinds = {
    vm = [ "hypervisor" ];
    container = [
      "hypervisor"
      "server"
      "nas"
      "vm"
    ];
  };

  # Ethernet link speeds in Mbit/s, and the most each connector carries.
  linkSpeeds = [
    10
    100
    1000
    2500
    5000
    10000
    25000
    40000
    100000
  ];
  connectorMax = {
    rj45 = 10000;
    sfp = 1000;
    sfp-plus = 10000;
    sfp28 = 25000;
    qsfp-plus = 40000;
    qsfp28 = 100000;
  };
  # What can sit in a cage: a fixed cable (dac, aoc) or a transceiver for
  # singlemode/multimode fibre or twisted pair.
  moduleKinds = [
    "dac"
    "aoc"
    "sm"
    "mm"
    "copper"
  ];
  # Transceiver standards: their rate and the module kinds they come as.
  # 1000BASE-LX also runs over multimode, with a mode-conditioning patch cord.
  moduleStandards = {
    "1000base-t" = {
      rate = 1000;
      kinds = [ "copper" ];
    };
    "1000base-sx" = {
      rate = 1000;
      kinds = [ "mm" ];
    };
    "1000base-lx" = {
      rate = 1000;
      kinds = [
        "sm"
        "mm"
      ];
    };
    "1000base-bx" = {
      rate = 1000;
      kinds = [ "sm" ];
    };
    "2.5gbase-t" = {
      rate = 2500;
      kinds = [ "copper" ];
    };
    "10gbase-t" = {
      rate = 10000;
      kinds = [ "copper" ];
    };
    "10gbase-sr" = {
      rate = 10000;
      kinds = [ "mm" ];
    };
    "10gbase-lrm" = {
      rate = 10000;
      kinds = [ "mm" ];
    };
    "10gbase-lr" = {
      rate = 10000;
      kinds = [ "sm" ];
    };
    "10gbase-er" = {
      rate = 10000;
      kinds = [ "sm" ];
    };
    "10gbase-bx" = {
      rate = 10000;
      kinds = [ "sm" ];
    };
    "25gbase-sr" = {
      rate = 25000;
      kinds = [ "mm" ];
    };
    "25gbase-lr" = {
      rate = 25000;
      kinds = [ "sm" ];
    };
  };

  inherit (import ./types.nix)
    idPattern
    re
    t
    field
    required
    withDefault
    ;

  # The key blob of an OpenSSH public key starts with its own type name
  # (length-prefixed, base64) - catches a key pasted under the wrong type or
  # cut off at the front.
  sshBlobPrefix = {
    "ssh-ed25519" = "AAAAC3NzaC1lZDI1NTE5";
    "ssh-rsa" = "AAAAB3NzaC1yc2E";
    "ecdsa-sha2-nistp256" = "AAAAE2VjZHNhLXNoYTItbmlzdHAyNTY";
    "ecdsa-sha2-nistp384" = "AAAAE2VjZHNhLXNoYTItbmlzdHAzODQ";
    "ecdsa-sha2-nistp521" = "AAAAE2VjZHNhLXNoYTItbmlzdHA1MjE";
  };

  note = field t.str "Free text: anything worth knowing that has no field of its own.";

  criticality = withDefault "service" (
    field (t.enum [
      "core"
      "service"
      "lab"
    ]) "core: the lab stops working without it; service: a service is down; lab: nothing depends on it."
  );
  contracts = field (t.list (t.ref "contracts")) "The contracts this is paid for by (a rented VM, its extra IPv4, a line, a plan).";

  baseSpec = {
    owners = {
      name = required (field t.str "Display name.");
      contact = field t.str "Who to talk to when this owner's devices are affected.";
      inherit note;
    };

    providers = {
      name = required (field t.str "Display name of the company or club.");
      url = field t.str "Website or customer portal.";
      contact = field t.str "How to reach them (support address, phone, ticket system).";
      inherit note;
    };

    contracts = {
      provider = required (field (t.ref "providers") "Who the contract is with.");
      product = field t.str "Product or plan name as the provider calls it.";
      cost = field (t.object {
        amount = required (field (t.int 0) "Amount per period in cents (899 = 8.99) - whole numbers only.");
        currency = required (
          field (t.enum [
            "EUR"
            "USD"
            "CHF"
            "GBP"
          ]) "Currency of amount. Totals are kept per currency, never converted."
        );
        period = required (
          field (t.enum [
            "month"
            "year"
            "once"
          ]) "How often amount is charged."
        );
        dueMonth = field (t.intRange 1 12) "Only with period year, and required there: the month (1-12) the yearly amount is charged in.";
      }) "What it costs. Leave it out until known - the contract is then listed in pending.";
      since = field (t.fmt re.date "a date like 2026-10-22") "Start of the contract.";
      renews = field (t.fmt re.date "a date like 2026-10-22") "Next date the contract renews or ends unless cancelled.";
      notice = field t.str "Notice period, as the contract words it.";
      inherit note;
    };

    uplinks = {
      provider = field (t.ref "providers") "Internet provider (for a data centre: the hoster).";
      asn = field (t.int 1) "Autonomous system number of the provider's network, without the AS prefix.";
      medium = field (t.enum [
        "fiber"
        "dsl"
        "cable"
        "lte"
        "satellite"
        "datacenter"
      ]) "Kind of line.";
      bandwidth = field (t.object {
        down = required (field (t.int 1) "Downstream in Mbit/s.");
        up = required (field (t.int 1) "Upstream in Mbit/s.");
      }) "Booked bandwidth in Mbit/s.";
      ipv4 = field (t.enum [
        "public"
        "cgnat"
        "none"
      ]) "What the line gives for IPv4.";
      ipv4Static = field t.bool "Whether the public IPv4 address is fixed. Only meaningful with ipv4 = public.";
      ipv6 = field t.bool "Whether the line has native IPv6.";
      ipv6PrefixLength = field (t.intRange 1 128) "Size of the IPv6 prefix the provider delegates (e.g. 56 for a /56). Only with ipv6.";
      ipv6Static = field t.bool "Whether the delegated IPv6 prefix is fixed. Only with ipv6.";
      dyndnsName = field (t.fmt re.fqdn "a lower-case domain name like home-ip.example.org") "DNS name kept on the line's current public addresses: A the IPv4, AAAA one address from the delegated prefix. Its parent is a zone of its own at the DNS provider (low minimum TTL), the name its first label. Only for a dynamic line.";
      inherit contracts note;
    };

    sites = {
      city = required (field t.str "City the site is in.");
      kind = required (
        field (t.enum [
          "residential"
          "hackerspace"
          "club"
          "datacenter"
        ]) "Kind of place. club: a club's premises the lab connects to."
      );
      provider = field (t.ref "providers") "Who runs the place (hoster, club); empty for a home.";
      uplinks = required (
        field (t.list (t.ref "uplinks")) "Internet lines of the site, the primary one first, backups after it."
      );
      ipv6Ula = field (t.fmt re.ula48 "a ULA /48 like fd12:3456:789a::/48") "Unique local IPv6 prefix of the site (RFC 4193, random 40 bits). Only where the lab runs the network; its networks take their /64 by ipv6SubnetId.";
      inherit note;
    };

    hosts = {
      kind = required (field (t.enum kinds) "What the device is.");
      description = field t.str "One short line (about 45 characters at most): what the device is for. Shown next to the host name in shell completion; anything longer goes in note.";
      osFamily = field (t.enum osFamilies) "What it runs, without the version. vendor: the manufacturer's firmware. Read from the flake for its configurations - leave it out there. Elsewhere leave it out until known - the host is then listed in pending.";
      vendor = field t.str "Hardware manufacturer (Lenovo, Apple, GL.iNet). Not for vm/container.";
      model = field t.str "Hardware model without the vendor (ThinkCentre M720q), or for a VM the provider's product or plan name.";
      productId = field t.str "The vendor's product id for drivers and firmware: Lenovo machine type (10T7...), Apple model identifier (Mac16,10). Not for vm/container.";
      serial = field t.str "Serial number. Unique lab-wide. Not for vm/container.";
      site = field (t.ref "sites") "Where the device is. Optional for entries with runsOn or inside - they inherit it.";
      owner = required (field (t.ref "owners") "Who administers the device.");
      managed = required (
        field t.bool "Configured by this flake (nixosConfigurations/darwinConfigurations). Must match the flake."
      );
      inherit criticality;
      availability = withDefault "always-on" (
        field (t.enum [
          "always-on"
          "intermittent"
        ]) "intermittent: being offline is normal (a laptop) and is not an incident."
      );
      unlock = field (t.object {
        methods = required (
          field (t.list (
            t.enum [
              "tpm"
              "nbde"
            ]
          )) "Automatic unlock methods. Empty when only a human can unlock."
        );
        threshold = withDefault 1 (
          field (t.int 1) "How many of the methods must succeed (Clevis sss threshold). Defaults to 1."
        );
        tang = field (t.list (t.ref "hosts")) "Tang servers for nbde; any one of them is enough.";
        fallback = field (t.enum [
          "remote-ssh"
          "console"
        ]) "How a human unlocks when the methods fail: over SSH (initrd, FileVault) or at the console/KVM.";
      }) "Disk unlock after a reboot. Leave it out for an unencrypted disk.";
      runsOn = field (t.ref "hosts") "Only vm/container: the machine it runs on. Optional - a rented VM's host is not in the inventory.";
      inside = field (t.ref "hosts") "Physically built into another device, e.g. a PCIe KVM card in its host.";
      power = field (t.ref "hosts") "Where the power comes from: a PDU/UPS, a PoE switch, or the host a card sits in.";
      manages = field (t.list (t.ref "hosts")) "Only kvm: the machines this KVM gives out-of-band access to.";
      sshHostKeys = field (t.list (t.fmt re.sshKey "an OpenSSH public key \"<type> <base64>\" without comment")) "The device's SSH host public keys (/etc/ssh/ssh_host_*_key.pub without the comment). Feeds known_hosts.";
      interfaces =
        field
          (t.attrsOf re.ifName (
            t.object {
              mac = field (t.fmt re.mac "a lower-case MAC address like aa:bb:cc:dd:ee:ff") "Hardware address, lower case.";
              macLocal = field t.bool "The mac is locally administered on purpose and expected to stay: a provider's VM NIC, or a device that ships with one. Required for such a mac, wrong for any other. Not for a private (random) Wi-Fi address, which does not belong in here at all.";
              medium = field (t.enum [
                "ethernet"
                "wifi"
              ]) "Physical medium.";
              speed = field (t.enum linkSpeeds) "Only ethernet: the most this interface can do, in Mbit/s (2500 = 2.5G) - with what sits in its cage, not what the link partner negotiates.";
              connector = field (t.enum (attrNames connectorMax)) "Only ethernet: the port - rj45 or an SFP/QSFP cage.";
              peer =
                field
                  (t.object {
                    host = required (field (t.ref "hosts") "The host at the other end of the cable.");
                    interface = required (
                      field (t.fmt re.ifName "an interface name") "That host's interface at the other end of the cable."
                    );
                  })
                  "Only ethernet: what the cable connects to. Both ends name each other. The slower of the two speeds is what the link is expected to negotiate (derived: expectedSpeed).";
              module = field (t.object {
                kind = required (
                  field (t.enum moduleKinds) "dac/aoc: a fixed cable; sm/mm: a transceiver for singlemode/multimode fibre; copper: an RJ45 transceiver."
                );
                standard = field (t.enum (attrNames moduleStandards)) "Only a transceiver (not dac/aoc): the standard printed on it, e.g. 10gbase-sr.";
              }) "Only a cage (not rj45): what is plugged into it.";
              wifiStandard = field (t.enum [
                "wifi4"
                "wifi5"
                "wifi6"
                "wifi6e"
                "wifi7"
              ]) "Only wifi: the newest Wi-Fi generation the interface supports.";
              linkLocal = field (t.fmt re.linkLocal "eui64, stable-privacy, random or an fe80:: address") "How the IPv6 link-local address is formed: eui64 (computed from mac), stable-privacy (RFC 7217), random - or the fixed fe80:: address itself.";
              dhcpv6Duid = field (t.fmt re.duid "the DUID in lower-case hex, no separators") "Only where the DHCPv6 client's DUID carries no MAC (type 4, DUID-UUID, as Home Assistant OS sends it): the DUID itself, so the router's reservation finds the host by it. Changes with a reinstall.";
              network = field (t.ref "networks") "The network this interface is in.";
              ipv4 = field (t.object {
                mode = required (
                  field (t.enum [
                    "reserved"
                    "static"
                    "dhcp"
                  ]) "reserved: fixed DHCP lease by MAC; static: configured on the device; dhcp: dynamic."
                );
                address = field (t.fmt re.ipv4 "an IPv4 address") "The address - required for reserved and static.";
              }) "IPv4 addressing of this interface in its network.";
              inherit note;
            }
          ))
          "Network interfaces by name (as the OS calls them; for an appliance any label like lan/wan). A VLAN interface (eno1.10) is an entry of its own.";
      inherit contracts note;
    };

    networks = {
      name = required (field t.str "Display name.");
      site = required (field (t.ref "sites") "Where the network is.");
      vlan = field (t.intRange 1 4094) "802.1Q VLAN id. Leave out for an untagged network.";
      ipv4 = field (t.fmt re.ipv4Prefix "an IPv4 prefix like 192.0.2.0/24") "IPv4 prefix.";
      ipv6 = field (t.fmt re.ipv6Prefix "an IPv6 prefix like 2001:db8::/64") "IPv6 prefix, when it is fixed (static GUA). A ULA from the site's ipv6Ula is derived, not entered.";
      ipv6SubnetId = field (t.intRange 0 65535) "Subnet id of the network, decimal (192, often the VLAN id): its /64 inside the site's ipv6Ula and inside the prefix the primary uplink delegates. The hex form is derived.";
      dhcpServer = field (t.ref "hosts") "The host serving DHCP for IPv4 here; it needs an interface in this network.";
      dhcpPool = field (t.object {
        start = required (field (t.fmt re.ipv4 "an IPv4 address") "First address of the pool.");
        end = required (field (t.fmt re.ipv4 "an IPv4 address") "Last address of the pool.");
      }) "Range the DHCP server hands out dynamically; static addresses must lie outside it.";
      inherit note;
    };

    # Networks that are not at any site: the mesh overlay every peer joins,
    # wherever it is. Kept apart from networks, which are layer-2 networks
    # at a site.
    overlays = {
      name = required (field t.str "Display name.");
      software = field t.str "What builds the overlay (NetBird, Tailscale).";
      ipv4 = required (
        field (t.fmt re.ipv4Prefix "an IPv4 prefix like 100.64.0.0/10") "IPv4 range the peers get their addresses from."
      );
      ipv6 = field (t.fmt re.ipv6Prefix "an IPv6 prefix like fd12:3456:789a:1::/64") "IPv6 range of the overlay, when it has one.";
      inherit note;
    };

    services = {
      name = required (field t.str "Display name.");
      software = field t.str "The software it is (Paperless-ngx, Garage) - the version comes from package or version.";
      hosts = field (t.list (t.ref "hosts")) "The machines it runs on. Exactly one of hosts and provider.";
      provider = field (t.ref "providers") "For a service bought from outside: who runs it. Exactly one of hosts and provider.";
      package = field t.str "Only on managed hosts: option path of the package in the host's configuration (services.paperless.package) - version, license and language are read from there.";
      version = field t.str "Version, by hand - only where there is no package to read it from.";
      inherit criticality;
      endpoints = field (t.list (
        t.object {
          fqdn = required (
            field (t.fmt re.fqdn "a lower-case domain name like cloud.example.org") "Name it is reached by."
          );
          exposure = required (
            field
              (t.enum [
                "public"
                "proxy"
                "mesh"
                "lan"
                "loopback"
              ])
              "public: open on the internet from its own host; proxy: through a reverse proxy (name it in via); mesh: only inside the overlay network; lan: only in a local network; loopback: only on the host itself."
          );
          via = field (t.ref "services") "The service it is reached through - the reverse proxy for exposure proxy (required there). Counts as a dependency.";
          port = field (t.intRange 1 65535) "Port, when it is not the protocol's default.";
          inherit note;
        }
      )) "How the service is reached.";
      dependsOn = field (t.list (t.ref "services")) "Services it cannot work without.";
      uses = field (t.list (t.ref "services")) "Services it works without, but degraded (new logins fail, one feature is missing).";
      data = required (
        field (t.enum [
          "stateful"
          "stateless"
        ]) "stateful: it keeps data that is lost with it; stateless: it can be rebuilt from the repository."
      );
      backup = field (t.list (
        t.object {
          method = required (
            field
              (t.enum [
                "restic"
                "arq"
                "btrbk"
                "pgdump"
                "provider-snapshot"
                "ha-backup"
              ])
              "restic/arq copy to another service (to); btrbk, pgdump and provider-snapshot stay on the same machine or provider; ha-backup (Home Assistant's own backup) stays on the machine without to, or goes to an upload target with to."
          );
          to = field (t.ref "services") "The service the copy goes to - required with restic/arq, optional with ha-backup.";
          interval = field (t.enum [
            "hourly"
            "daily"
            "weekly"
            "monthly"
          ]) "How often it runs.";
          keep = field (t.object {
            last = field (t.int 1) "The newest n versions.";
            daily = field (t.int 1) "One per day for the last n days.";
            weekly = field (t.int 1) "One per week for the last n weeks.";
            monthly = field (t.int 1) "One per month for the last n months.";
            all = field t.bool "Only true, and only alone: every version is kept, nothing is ever pruned.";
          }) "Which versions are kept - at the target, or on the machine without to. Left out: unknown.";
          inherit note;
        }
      )) "How its data is backed up. Only for stateful.";
      inherit contracts note;
    };
  };

  # The format with the consumer's fields: per section, a field of the
  # same name replaces the built-in one; new sections are added.
  spec = baseSpec // mapAttrs (s: fields: (baseSpec.${s} or { }) // fields) extraSpec;
  # Sections the consumer added: validated, then passed through as written.
  extraSections = filter (s: !(baseSpec ? ${s})) (attrNames extraSpec);

  sections = attrNames spec;

  # --- Structure -----------------------------------------------------------

  sectionData = s: data.${s} or { };
  ids = s: attrNames (sectionData s);
  exists = s: id: isAttrs (sectionData s) && (sectionData s) ? ${id};

  showValue = v: if isString v then "\"${v}\"" else builtins.toJSON v;

  checkValue =
    path: ty: v:
    if ty.type == "str" then
      if !isString v then
        [ "${path}: expected a string, got ${showValue v}" ]
      else
        optional (
          ty ? pattern && builtins.match ty.pattern v == null
        ) "${path}: ${showValue v} is not ${ty.what}"
    else if ty.type == "bool" then
      optional (!isBool v) "${path}: expected true or false, got ${showValue v}"
    else if ty.type == "int" then
      if !isInt v then
        [ "${path}: expected a whole number, got ${showValue v}" ]
      else
        optional (v < ty.min) "${path}: must be at least ${toString ty.min}, got ${toString v}"
        ++ optional (
          ty ? max && v > ty.max
        ) "${path}: must be at most ${toString ty.max}, got ${toString v}"
    else if ty.type == "attrs" then
      if !isAttrs v then
        [ "${path}: expected an object, got ${showValue v}" ]
      else
        concatLists (
          mapAttrsToList (
            k: x:
            optional (builtins.match ty.keyPattern k == null) "${path}.${k}: invalid name"
            ++ checkValue "${path}.${k}" ty.item x
          ) v
        )
    else if ty.type == "enum" then
      optional (
        !((isString v || isInt v) && elem v ty.values)
      ) "${path}: ${showValue v} is not one of ${concatStringsSep ", " (map toString ty.values)}"
    else if ty.type == "ref" then
      if !isString v then
        [ "${path}: expected the id of an entry in ${ty.section}, got ${showValue v}" ]
      else
        optional (!exists ty.section v) "${path}: ${showValue v} is not in ${ty.section}"
    else if ty.type == "list" then
      if !isList v then
        [ "${path}: expected a list, got ${showValue v}" ]
      else
        concatLists (lib.imap0 (i: x: checkValue "${path}[${toString i}]" ty.item x) v)
        ++ optional (unique v != v) "${path}: contains duplicates"
    else if ty.type == "object" then
      checkObject path ty.fields v
    else
      throw "inventory.nix: unknown type ${ty.type}";

  checkObject =
    path: fields: v:
    if !isAttrs v then
      [ "${path}: expected an object, got ${showValue v}" ]
    else
      map (k: "${path}.${k}: unknown field (known: ${concatStringsSep ", " (attrNames fields)})") (
        subtractLists (attrNames fields) (attrNames v)
      )
      ++ concatLists (
        mapAttrsToList (
          k: f:
          if v ? ${k} then
            checkValue "${path}.${k}" f.type v.${k}
          else
            optional f.required "${path}.${k}: required field missing"
        ) fields
      );

  structuralErrors =
    let
      top = [ "$schema" ] ++ sections;
      # Top level first and alone: with a section missing, every reference
      # into it would be reported as well.
      topErrors =
        map (k: "${k}: unknown top-level key (known: ${concatStringsSep ", " top})") (
          subtractLists top (attrNames data)
        )
        ++ concatMap (
          s:
          if !(data ? ${s}) then
            [ "${s}: required top-level key missing" ]
          else
            optional (!isAttrs data.${s}) "${s}: expected an object of entries, got ${showValue data.${s}}"
        ) sections;
    in
    if !isAttrs data then
      [ "inventory: expected an object at the top level" ]
    else if topErrors != [ ] then
      topErrors
    else
      concatMap (
        s:
        concatLists (
          mapAttrsToList (
            id: v:
            optional (
              builtins.match idPattern id == null
            ) "${s}.${id}: invalid id - lower-case letters, digits and dashes, starting with a letter or digit"
            ++ checkObject "${s}.${id}" spec.${s} v
          ) data.${s}
        )
      ) sections;

  # --- Rules between entries ----------------------------------------------
  # Only run on structurally valid data, so they can rely on types and
  # references, and errors do not cascade.

  hosts = data.hosts;
  hostIds = attrNames hosts;
  get = id: hosts.${id};
  opt = h: k: h.${k} or null;
  hostsWhere = pred: filter (id: pred (get id)) hostIds;

  # Edges of the dependency graph: what a host cannot work without.
  depEdges =
    h:
    filter (x: x != null) [
      (opt h "runsOn")
      (opt h "inside")
      (opt h "power")
    ];

  ruleErrors =
    concatLists (
      mapAttrsToList (
        id: h:
        let
          p = "hosts.${id}";
          isVirtual = elem h.kind virtualKinds;
          self = k: optional (opt h k == id) "${p}.${k}: cannot point at itself";
        in
        concatMap
          (
            k:
            optional (
              isVirtual && h ? ${k}
            ) "${p}.${k}: a ${h.kind} has no hardware of its own - only model (the plan) applies"
          )
          [
            "vendor"
            "productId"
            "serial"
          ]
        ++ self "runsOn"
        ++ self "inside"
        ++ self "power"
        ++ optional (
          h ? runsOn && !isVirtual
        ) "${p}.runsOn: only kind vm or container runs on another host (kind is ${h.kind})"
        ++
          optional
            (h ? runsOn && isVirtual && h.runsOn != id && !(elem (get h.runsOn).kind runsOnKinds.${h.kind}))
            "${p}.runsOn: a ${h.kind} cannot run on ${h.runsOn} (kind ${(get h.runsOn).kind}; allowed: ${
              concatStringsSep ", " runsOnKinds.${h.kind}
            })"
        ++ optional (
          h ? runsOn && h ? inside
        ) "${p}: runsOn and inside exclude each other - a VM is not built into anything"
        ++ optional (
          h ? manages && h.kind != "kvm"
        ) "${p}.manages: only kind kvm manages other hosts (kind is ${h.kind})"
        ++ optional (h ? manages && elem id h.manages) "${p}.manages: a KVM cannot manage itself"
        ++ optional (
          !(h ? site) && !(h ? runsOn) && !(h ? inside)
        ) "${p}.site: required field missing (only entries with runsOn or inside inherit it)"
        ++ optional (
          !(h ? site) && (h ? runsOn || h ? inside) && !(elem id inCycle) && siteOf id == null
        ) "${p}.site: nothing along runsOn/inside has a site to inherit - set one"
        ++ optionals (h ? unlock) (
          let
            u = h.unlock;
            n = length u.methods;
          in
          optional (
            n == 0 && !(u ? fallback)
          ) "${p}.unlock: no methods and no fallback - nobody can unlock it"
          ++ optional (n == 0 && u ? threshold) "${p}.unlock.threshold: meaningless without methods"
          ++ optional (
            u ? threshold && u.threshold > n && n > 0
          ) "${p}.unlock.threshold: ${toString u.threshold} is more than the ${toString n} method(s) given"
          ++ optional (
            elem "nbde" u.methods && !(u ? tang && u.tang != [ ])
          ) "${p}.unlock.tang: required with method nbde"
          ++ optional (
            !(elem "nbde" u.methods) && u ? tang
          ) "${p}.unlock.tang: only meaningful with method nbde"
          ++ optional (u ? tang && elem id u.tang) "${p}.unlock.tang: a host cannot be its own Tang server"
        )
      ) hosts
    )
    ++
      optional (inCycle != [ ])
        "hosts: runsOn/inside/power form a cycle through ${concatStringsSep ", " (sort lib.lessThan inCycle)}"
    ++ concatMap (
      u:
      let
        up = data.uplinks.${u};
      in
      map (k: "uplinks.${u}.${k}: only meaningful with ipv6 = true") (
        filter (k: up ? ${k} && !(up.ipv6 or false)) [
          "ipv6PrefixLength"
          "ipv6Static"
        ]
      )
      # Something to track: a public IPv4 or a native IPv6 that is dynamic.
      ++ optional (
        up ? dyndnsName
        && !((up.ipv4 or null) == "public" && !(up.ipv4Static or false))
        && !((up.ipv6 or false) && !(up.ipv6Static or false))
      ) "uplinks.${u}.dyndnsName: the line has no dynamic public address to track"
    ) (ids "uplinks")
    ++ map (s: "sites.${s}.uplinks: needs at least one uplink") (
      filter (s: data.sites.${s}.uplinks == [ ]) (ids "sites")
    )
    # Inherited site must agree with an explicitly given one.
    ++ concatMap (
      id:
      let
        h = get id;
        parent = if h ? runsOn then h.runsOn else h.inside or null;
        ps = if parent == null || parent == id then null else (get parent).site or null;
      in
      optional (h ? site && ps != null && ps != h.site)
        "hosts.${id}.site: ${showValue h.site} differs from ${showValue ps}, the site of ${parent} it is in/on"
    ) hostIds
    # Nothing defined that nobody uses.
    ++ map (u: "uplinks.${u}: not used by any site") (
      subtractLists (concatMap (s: data.sites.${s}.uplinks) (ids "sites")) (ids "uplinks")
    )
    ++ map (s: "sites.${s}: no host is there") (
      subtractLists (unique (filter (x: x != null) (map (id: siteOf id) hostIds))) (ids "sites")
    )
    ++ map (o: "owners.${o}: owns no host") (
      subtractLists (map (id: (get id).owner) hostIds) (ids "owners")
    )
    ++ map (d: "hosts.${d.x}.serial: ${(get d.x).serial} is also the serial of hosts.${d.first}") (
      firstEarlier (id: (get id).serial or null) hostIds
    )
    ++ sshErrors
    ++ interfaceErrors
    ++ networkErrors
    ++ overlayErrors
    ++ serviceErrors
    ++ contractErrors
    # The flake and the inventory agree on which hosts it configures.
    ++ optionals (configHosts != null) (
      map (n: "hosts.${n}: missing - it is a configuration in flake.nix") (
        filter (n: !(hosts ? ${n})) configNames
      )
      ++ map (n: "hosts.${n}.managed: must be true - it is a configuration in flake.nix") (
        filter (n: hosts ? ${n} && !(get n).managed) configNames
      )
      ++ map (n: "hosts.${n}.managed: true, but flake.nix has no configuration of that name") (
        filter (n: !(elem n configNames)) (hostsWhere (h: h.managed))
      )
      ++ map (n: "hosts.${n}.osFamily: read from flake.nix (${flakeOsFamily n}) - leave it out") (
        filter (n: hosts ? ${n} && (get n).managed && (get n) ? osFamily) configNames
      )
    )
    # Hosts the repository configures for an OS family outside the flake
    # (an OpenWrt config per device, say): a reflashed device fails here,
    # not only on the device.
    ++ optionals (osFamilyHosts != null) (
      concatLists (
        mapAttrsToList (
          family: ids:
          map (
            id:
            if !(hosts ? ${id}) then
              "hosts.${id}: missing - the repository configures it as ${family}"
            else
              "hosts.${id}.osFamily: must be ${family} - the repository configures it as ${family}, the inventory says ${(get id).osFamily or "nothing"}"
          ) (filter (id: !(hosts ? ${id}) || (get id).osFamily or null != family) ids)
        ) osFamilyHosts
      )
    );

  # All configurations of the flake, and the OS family one of them runs.
  configNames = if configHosts == null then [ ] else concatLists (attrValues configHosts);
  flakeOsFamily =
    id:
    if configHosts == null then
      null
    else
      findFirst (family: elem id configHosts.${family}) null (attrNames configHosts);

  # For every element of a list: the earlier elements with the same key -
  # duplicates are reported at their second occurrence, naming the first.
  firstEarlier =
    key: xs:
    concatLists (
      lib.imap0 (
        i: x:
        let
          prev = filter (y: key y == key x) (lib.take i xs);
        in
        optional (key x != null && prev != [ ]) {
          inherit x;
          first = lib.head prev;
        }
      ) xs
    );

  # --- SSH host keys ---

  allKeys = concatMap (
    id:
    lib.imap0 (i: k: {
      path = "hosts.${id}.sshHostKeys[${toString i}]";
      host = id;
      key = k;
    }) ((get id).sshHostKeys or [ ])
  ) hostIds;

  sshErrors =
    concatMap (
      k:
      let
        parts = lib.splitString " " k.key;
        type = lib.head parts;
      in
      optional (
        !(lib.hasPrefix sshBlobPrefix.${type} (lib.elemAt parts 1))
      ) "${k.path}: the key data is not a ${type} key"
    ) allKeys
    ++ map (d: "${d.x.path}: same key as ${d.first.path} - a cloned machine that kept its host key?") (
      firstEarlier (k: k.key) allKeys
    );

  # --- Addresses ---

  pow2 = n: if n == 0 then 1 else 2 * pow2 (n - 1);
  parseIp = s: lib.foldl' (a: b: a * 256 + lib.toInt b) 0 (lib.splitString "." s);
  showIp =
    n:
    concatMapStringsSep "." toString [
      (n / 16777216)
      (lib.mod (n / 65536) 256)
      (lib.mod (n / 256) 256)
      (lib.mod n 256)
    ];
  parsePrefix =
    s:
    let
      parts = lib.splitString "/" s;
      base = parseIp (lib.head parts);
      len = lib.toInt (lib.last parts);
      size = pow2 (32 - len);
      net = base - lib.mod base size;
    in
    {
      inherit
        base
        len
        size
        net
        ;
      last = net + size - 1;
    };
  inPrefix = p: ip: ip >= p.net && ip <= p.last;

  hexDigits = lib.stringToCharacters "0123456789abcdef";
  parseHex =
    s:
    lib.foldl' (a: c: a * 16 + lib.lists.findFirstIndex (d: d == c) 0 hexDigits) 0 (
      lib.stringToCharacters s
    );
  macOctets = mac: map parseHex (lib.splitString ":" mac);
  isMulticast = mac: lib.mod (lib.head (macOctets mac)) 2 == 1;
  isLocal = mac: lib.mod (lib.head (macOctets mac) / 2) 2 == 1;

  # Stand-in for a MAC that still has to be looked up: lets an entry carry a
  # reserved lease (which requires mac) before the real address is known.
  # Never passed on - the derived view has mac = null there, it is left out
  # of the reservations and of the duplicate check, and listed in `pending`
  # Replace it in the data.
  placeholderMac = "aa:bb:cc:dd:ee:ff";
  isPlaceholderMac = mac: mac == placeholderMac;
  realMac = i: if i ? mac && !isPlaceholderMac i.mac then i.mac else null;

  # fe80:: + modified EUI-64 (RFC 4291 appendix A): flip the U/L bit of the
  # first octet, put ff:fe into the middle. Only the first group of the
  # interface id can be zero, and then it joins the run of zeros after
  # fe80 - so dropping it is the RFC 5952 short form.
  eui64Groups =
    mac:
    let
      at = lib.elemAt (macOctets mac);
    in
    [
      (builtins.bitXor (at 0) 2 * 256 + at 1)
      (at 2 * 256 + 255)
      (254 * 256 + at 3)
      (at 4 * 256 + at 5)
    ];
  hexGroup = n: lib.toLower (lib.toHexString n);
  eui64LinkLocal =
    mac:
    let
      groups = eui64Groups mac;
      shown = if lib.head groups == 0 then lib.tail groups else groups;
    in
    "fe80::${concatMapStringsSep ":" hexGroup shown}";
  # The same interface id on its own, all four groups: the middle two are
  # never zero, so no run of zeros to shorten.
  eui64Iid = mac: concatMapStringsSep ":" hexGroup (eui64Groups mac);

  # The interface id of a host's own IPv6 addresses in a network the lab
  # runs: the same in the site's ULA /64 and in the /64 of the
  # delegated prefix, so firewall rules match it by suffix and DNS builds
  # the addresses from whatever prefix is current.
  #  - eui64: the device forms it itself by SLAAC (linkLocal = "eui64";
  #    the kernel setting that makes the link-local EUI-64 does the same
  #    for the global addresses).
  #  - dhcpv6: an interface known to do IPv6 (linkLocal set) with a
  #    reserved IPv4 lease gets ::<last octet> by DHCPv6 from the network's
  #    DHCP server (OpenWrt hostid) - "185" for .185, read as hex like any
  #    address group. Without linkLocal nothing is known about its IPv6, so
  #    no address (and no AAAA record) is made up for it.
  ipv6Iid =
    netId: i:
    let
      net = nets.${netId} or { };
      reserved = (i.ipv4 or { }).mode or null == "reserved" && (i.ipv4 or { }) ? address;
    in
    if !(net ? ipv6SubnetId) || (data.sites.${net.site}.ipv6Ula or null) == null then
      null
    else if (i.linkLocal or null) == "eui64" && realMac i != null then
      {
        assign = "eui64";
        iid = eui64Iid i.mac;
      }
    else if reserved && realMac i != null && (i.linkLocal or null) != null then
      {
        assign = "dhcpv6";
        iid = lib.last (lib.splitString "." i.ipv4.address);
      }
    else
      null;
  # A network's ULA /64 without the "::/64": fd12:3456:789a:c0.
  ulaNet =
    netId:
    let
      net = nets.${netId};
    in
    "${lib.removeSuffix "::/48" data.sites.${net.site}.ipv6Ula}:${hexGroup net.ipv6SubnetId}";

  # --- Interfaces and networks ---

  nets = data.networks;
  netIds = attrNames nets;

  allInterfaces = concatMap (
    id:
    mapAttrsToList (n: i: {
      host = id;
      name = n;
      path = "hosts.${id}.interfaces.${n}";
      inherit i;
    }) ((get id).interfaces or { })
  ) hostIds;

  netPrefix = n: if nets.${n} ? ipv4 then parsePrefix nets.${n}.ipv4 else null;
  inPool =
    n: ip:
    let
      pool = nets.${n}.dhcpPool or null;
    in
    pool != null && ip >= parseIp pool.start && ip <= parseIp pool.end;

  interfaceErrors =
    concatMap (
      x:
      let
        i = x.i;
        p = x.path;
        n = i.network or null;
        net = if n == null then null else nets.${n};
        hs = siteOf x.host;
        mode = if i ? ipv4 then i.ipv4.mode else null;
        addr = if i ? ipv4 && i.ipv4 ? address then i.ipv4.address else null;
        pre = if n == null then null else netPrefix n;
        conn = i.connector or null;
        std = if i ? module && i.module ? standard then moduleStandards.${i.module.standard} else null;
        # The interface at the other end of the cable, when `peer` names one
        # that exists (a host that does not exist is a structural error).
        peerI =
          if i ? peer then ((get i.peer.host).interfaces or { }).${i.peer.interface} or null else null;
        peerP = if i ? peer then "hosts.${i.peer.host}.interfaces.${i.peer.interface}" else null;
      in
      optional (
        net != null && hs != null && net.site != hs
      ) "${p}.network: \"${n}\" is at site ${net.site}, the host at ${hs}"
      ++ optional (i ? ipv4 && net == null) "${p}.ipv4: needs network"
      ++ optional (
        elem mode [
          "reserved"
          "static"
        ]
        && addr == null
      ) "${p}.ipv4.address: required with mode ${mode}"
      ++ optional (
        mode == "dhcp" && addr != null
      ) "${p}.ipv4.address: not with mode dhcp - that lease is dynamic"
      ++ optional (mode == "reserved" && !(i ? mac)) "${p}.mac: required for a reserved lease"
      ++ optional (
        mode == "reserved" && net != null && !(net ? dhcpServer)
      ) "${p}.ipv4: reserved, but network ${n} has no dhcpServer"
      ++ optionals (addr != null && net != null) (
        let
          ip = parseIp addr;
        in
        if pre == null then
          [ "${p}.ipv4.address: network ${n} has no ipv4 prefix to check it against" ]
        else if !(inPrefix pre ip) then
          [ "${p}.ipv4.address: ${addr} is outside ${net.ipv4} of network ${n}" ]
        else
          optional (
            pre.len < 31 && (ip == pre.net || ip == pre.last)
          ) "${p}.ipv4.address: ${addr} is the network or broadcast address of ${net.ipv4}"
          ++ optional (
            mode == "static" && inPool n ip
          ) "${p}.ipv4.address: ${addr} is static but inside the DHCP pool of network ${n}"
      )
      ++ optional (i ? mac && isMulticast i.mac) "${p}.mac: ${i.mac} is a multicast address"
      ++
        optional (realMac i != null && isLocal i.mac && !(i.macLocal or false))
          "${p}.mac: ${i.mac} is locally administered - set macLocal if that is expected, a private (random) address does not belong here"
      ++ optional (
        (i.macLocal or false) && realMac i != null && !isLocal i.mac
      ) "${p}.macLocal: ${i.mac} is not locally administered"
      ++ optional ((i.linkLocal or null) == "eui64" && !(i ? mac)) "${p}.linkLocal: eui64 needs mac"
      ++ optional (
        (i.linkLocal or null) == "eui64" && i ? mac && isPlaceholderMac i.mac
      ) "${p}.linkLocal: eui64 needs the real mac, not the placeholder ${placeholderMac}"
      ++
        optional
          ((i.linkLocal or null) == "eui64" && (i.medium or null) == "wifi" && i ? mac && isLocal i.mac)
          "${p}.linkLocal: eui64 from a locally administered Wi-Fi MAC (${i.mac}) - most likely a private (random) address, the link-local address would not be stable"
      # The link: ethernet fields only on ethernet, the speed within what
      # the connector and the transceiver carry, the module matching its cage.
      ++ map (k: "${p}.${k}: only with medium ethernet") (
        optionals ((i.medium or null) != "ethernet") (
          filter (k: i ? ${k}) [
            "speed"
            "connector"
            "module"
            "peer"
          ]
        )
      )
      ++ optional (
        i ? wifiStandard && (i.medium or null) != "wifi"
      ) "${p}.wifiStandard: only with medium wifi"
      ++ optional (
        i ? speed && conn != null && i.speed > connectorMax.${conn}
      ) "${p}.speed: ${toString i.speed} is more than ${conn} carries (${toString connectorMax.${conn}})"
      ++ optional (
        i ? peer && i.peer.host == x.host && i.peer.interface == x.name
      ) "${p}.peer: an interface is not its own peer"
      ++ optional (
        i ? peer && !(i.peer.host == x.host && i.peer.interface == x.name) && peerI == null
      ) "${p}.peer: ${i.peer.host} has no interface ${i.peer.interface}"
      ++ optional (
        peerI != null && !(i.peer.host == x.host && i.peer.interface == x.name) && !(peerI ? peer)
      ) "${p}.peer: ${peerP} has no peer back"
      ++
        optional
          (
            peerI != null
            && !(i.peer.host == x.host && i.peer.interface == x.name)
            && peerI ? peer
            && !(peerI.peer.host == x.host && peerI.peer.interface == x.name)
          )
          "${p}.peer: ${peerP}.peer points at hosts.${peerI.peer.host}.interfaces.${peerI.peer.interface}, not back here"
      ++ optional (i ? module && conn == "rj45") "${p}.module: rj45 has no cage"
      ++ optional (i ? module && conn == null) "${p}.module: needs connector"
      ++ optional (
        std != null
        && elem i.module.kind [
          "dac"
          "aoc"
        ]
      ) "${p}.module.standard: not with kind ${i.module.kind} - a fixed cable has none"
      ++
        optional
          (
            std != null
            && elem i.module.kind [
              "sm"
              "mm"
              "copper"
            ]
            && !(elem i.module.kind std.kinds)
          )
          "${p}.module.kind: ${i.module.kind} does not match ${i.module.standard} (${concatStringsSep "/" std.kinds})"
      ++ optional (
        std != null && i ? speed && i.speed > std.rate
      ) "${p}.speed: ${toString i.speed} is more than ${i.module.standard} carries (${toString std.rate})"
    ) allInterfaces
    ++ map (d: "${d.x.path}.mac: ${d.x.i.mac} is also at ${d.first.path}") (
      firstEarlier (x: realMac x.i) allInterfaces
    )
    ++ map (d: "${d.x.path}.ipv4.address: ${d.x.i.ipv4.address} is also at ${d.first.path}") (
      firstEarlier (
        x:
        if x.i ? network && x.i ? ipv4 && x.i.ipv4 ? address then
          "${x.i.network} ${x.i.ipv4.address}"
        else
          null
      ) allInterfaces
    );

  overlayErrors = concatMap (
    o:
    let
      ov = data.overlays.${o};
      pre = parsePrefix ov.ipv4;
    in
    optional (pre.base != pre.net)
      "overlays.${o}.ipv4: ${ov.ipv4} has host bits set - the network is ${showIp pre.net}/${toString pre.len}"
  ) (ids "overlays");

  networkErrors =
    concatMap (
      n:
      let
        net = nets.${n};
        p = "networks.${n}";
        pre = netPrefix n;
        srv = net.dhcpServer or null;
        srvSite = if srv == null then null else siteOf srv;
        pool = net.dhcpPool or null;
        # How many /64s the primary uplink's delegated prefix holds - the
        # subnet id has to fit it (null: unknown or no delegation).
        siteUplinks = if data.sites ? ${net.site} then data.sites.${net.site}.uplinks else [ ];
        up = if siteUplinks == [ ] then null else lib.head siteUplinks;
        len =
          if up != null && data.uplinks ? ${up} then data.uplinks.${up}.ipv6PrefixLength or null else null;
        pow2 = k: if k == 0 then 1 else 2 * pow2 (k - 1);
        subnets = if len != null && len < 64 then pow2 (64 - len) else null;
      in
      optional (
        pre != null && pre.base != pre.net
      ) "${p}.ipv4: ${net.ipv4} has host bits set - the network is ${showIp pre.net}/${toString pre.len}"
      ++ optional (pool != null && pre == null) "${p}.dhcpPool: needs ipv4"
      ++ optional (pool != null && srv == null) "${p}.dhcpPool: needs dhcpServer"
      ++ optionals (pool != null && pre != null) (
        optional (
          !(inPrefix pre (parseIp pool.start))
        ) "${p}.dhcpPool.start: ${pool.start} is outside ${net.ipv4}"
        ++ optional (
          !(inPrefix pre (parseIp pool.end))
        ) "${p}.dhcpPool.end: ${pool.end} is outside ${net.ipv4}"
        ++ optional (
          parseIp pool.start > parseIp pool.end
        ) "${p}.dhcpPool: start ${pool.start} is after end ${pool.end}"
      )
      ++ optional (
        srv != null && srvSite != null && srvSite != net.site
      ) "${p}.dhcpServer: ${srv} is at site ${srvSite}, the network at ${net.site}"
      ++ optional (
        srv != null && !(any (x: x.host == srv && (x.i.network or null) == n) allInterfaces)
      ) "${p}.dhcpServer: ${srv} has no interface in this network"
      ++
        optional (subnets != null && net ? ipv6SubnetId && net.ipv6SubnetId >= subnets)
          "${p}.ipv6SubnetId: ${toString net.ipv6SubnetId} does not fit the /${toString len} that uplink ${up} delegates (0 to ${toString (subnets - 1)})"
    ) netIds
    ++
      map
        (
          d:
          "networks.${d.x}.ipv6SubnetId: ${
            toString nets.${d.x}.ipv6SubnetId
          } is also used by networks.${d.first} at site ${nets.${d.x}.site}"
        )
        (
          firstEarlier (
            n: if nets.${n} ? ipv6SubnetId then "${nets.${n}.site} ${toString nets.${n}.ipv6SubnetId}" else null
          ) netIds
        )
    ++
      map
        (
          d:
          "networks.${d.x}.vlan: ${toString nets.${d.x}.vlan} is also used by networks.${d.first} at site ${nets.${d.x}.site}"
        )
        (
          firstEarlier (
            n: if nets.${n} ? vlan then "${nets.${n}.site} ${toString nets.${n}.vlan}" else null
          ) netIds
        );

  # --- Services ---

  svcs = data.services;
  svcIds = attrNames svcs;
  svc = id: svcs.${id};
  critRank =
    c:
    if c == "core" then
      2
    else if c == "service" then
      1
    else
      0;
  critOf = x: x.criticality or "service";

  # Hard dependencies: dependsOn plus every service an endpoint is reached
  # through (the reverse proxy in front of it).
  requiresOf =
    s:
    unique (
      (s.dependsOn or [ ]) ++ filter (x: x != null) (map (e: e.via or null) (s.endpoints or [ ]))
    );
  svcDeps = id: if svcs ? ${id} then requiresOf (svc id) else [ ];
  svcInCycle = filter (id: elem id (reach svcDeps id)) svcIds;

  allEndpoints = concatMap (
    id:
    lib.imap0 (i: e: {
      path = "services.${id}.endpoints[${toString i}]";
      inherit e;
    }) ((svc id).endpoints or [ ])
  ) svcIds;

  serviceErrors =
    concatLists (
      mapAttrsToList (
        id: s:
        let
          p = "services.${id}";
          hs = s.hosts or [ ];
          unmanaged = filter (h: !(get h).managed) hs;
          intermittent = filter (h: ((get h).availability or "always-on") == "intermittent") hs;
          weaker = filter (d: critRank (critOf (svc d)) < critRank (critOf s)) (s.dependsOn or [ ]);
        in
        optional (
          !(s ? hosts) && !(s ? provider)
        ) "${p}: needs hosts (it runs in the lab) or provider (it is bought from outside)"
        ++ optional (s ? hosts && s ? provider) "${p}: hosts and provider exclude each other"
        ++ optional (s ? hosts && hs == [ ]) "${p}.hosts: needs at least one host"
        ++ optional (
          s ? package && s ? version
        ) "${p}.version: not with package - the version is read from it"
        ++ optional (s ? package && !(s ? hosts)) "${p}.package: only for a service on managed hosts"
        ++
          optional (s ? package && unmanaged != [ ])
            "${p}.package: ${concatStringsSep ", " unmanaged} is not managed - there is no configuration to read it from"
        ++
          optional (critRank (critOf s) > 0 && intermittent != [ ])
            "${p}: a ${critOf s} service cannot run on ${concatStringsSep ", " intermittent} (availability intermittent) - make it lab or move it"
        ++ optional (elem id (s.dependsOn or [ ])) "${p}.dependsOn: cannot point at itself"
        ++ optional (elem id (s.uses or [ ])) "${p}.uses: cannot point at itself"
        ++ map (d: "${p}.uses: ${d} is already in dependsOn") (
          filter (d: elem d (s.dependsOn or [ ])) (s.uses or [ ])
        )
        ++ map (
          d:
          "${p}.dependsOn: ${d} is ${critOf (svc d)}, less critical than this ${critOf s} service - raise it or move it to uses"
        ) weaker
        ++ concatLists (
          lib.imap0 (
            i: e:
            let
              ep = "${p}.endpoints[${toString i}]";
            in
            optional (e.exposure == "proxy" && !(e ? via)) "${ep}.via: required with exposure proxy"
            ++ optional (e.exposure == "loopback" && e ? via) "${ep}.via: not with exposure loopback"
            ++ optional ((e.via or null) == id) "${ep}.via: cannot point at itself"
          ) (s.endpoints or [ ])
        )
        ++ optional (
          s.data == "stateless" && (s.backup or [ ]) != [ ]
        ) "${p}.backup: a stateless service has nothing to back up"
        ++ concatLists (
          lib.imap0 (
            i: b:
            let
              bp = "${p}.backup[${toString i}]";
              copies = elem b.method [
                "restic"
                "arq"
              ];
              mayCopy = copies || b.method == "ha-backup";
            in
            optional (copies && !(b ? to)) "${bp}.to: required with method ${b.method}"
            ++ optional (
              !mayCopy && b ? to
            ) "${bp}.to: only with restic, arq or ha-backup - ${b.method} stays where the data is"
            ++ optional ((b.to or null) == id) "${bp}.to: cannot point at itself"
            ++ optional ((b.keep or null) == { }) "${bp}.keep: empty - leave it out instead"
            ++ optional ((b.keep.all or true) == false) "${bp}.keep.all: only true - leave it out instead"
            ++ optional (
              b ? keep && b.keep ? all && length (attrNames b.keep) > 1
            ) "${bp}.keep.all: not together with last, daily, weekly or monthly"
            ++ optional (
              b ? to && (svc b.to).data == "stateless"
            ) "${bp}.to: ${b.to} is stateless - a backup target keeps data"
          ) (s.backup or [ ])
        )
        ++ optional (
          s ? hosts && s ? contracts
        ) "${p}.contracts: only for a service bought from outside - the hosts carry their own"
      ) svcs
    )
    ++
      optional (svcInCycle != [ ])
        "services: dependsOn/via form a cycle through ${concatStringsSep ", " (sort lib.lessThan svcInCycle)}"
    # One name may serve several ports (e.g. MQTT with TLS via the proxy and
    # plain in the LAN), so a name counts twice only on the same port.
    ++ map (d: "${d.x.path}.fqdn: ${d.x.e.fqdn} is also at ${d.first.path}") (
      firstEarlier (x: "${x.e.fqdn}:${toString (x.e.port or "")}") allEndpoints
    );

  # --- Providers and contracts ---

  provIds = ids "providers";
  ctrs = data.contracts;
  ctrIds = attrNames ctrs;

  # Everything that names its contracts: [ { path, what, id, provider } ].
  # provider is the one the contract has to be with, or null when anyone
  # goes (a host at a site nobody runs, like a home).
  contractHolders =
    concatMap (
      id:
      let
        site = siteOf id;
      in
      map (c: {
        path = "hosts.${id}.contracts";
        what = "hosts";
        inherit id c;
        provider = if site == null then null else data.sites.${site}.provider or null;
        whose = "the site ${toString site}";
      }) ((get id).contracts or [ ])
    ) hostIds
    ++ concatMap (
      id:
      map (c: {
        path = "uplinks.${id}.contracts";
        what = "uplinks";
        inherit id c;
        provider = data.uplinks.${id}.provider or null;
        whose = "the line";
      }) (data.uplinks.${id}.contracts or [ ])
    ) (ids "uplinks")
    ++ concatMap (
      id:
      map (c: {
        path = "services.${id}.contracts";
        what = "services";
        inherit id c;
        provider = (svc id).provider or null;
        whose = "the service";
      }) ((svc id).contracts or [ ])
    ) svcIds;

  contractErrors =
    concatLists (
      mapAttrsToList (
        id: c:
        let
          p = "contracts.${id}";
          period = c.cost.period or null;
        in
        optional (
          period == "year" && !(c.cost ? dueMonth)
        ) "${p}.cost.dueMonth: required with period year - the month it is charged in"
        ++ optional (
          period != null && period != "year" && c.cost ? dueMonth
        ) "${p}.cost.dueMonth: only with period year"
        ++ optional (
          c ? since && c ? renews && c.renews < c.since
        ) "${p}.renews: ${c.renews} is before since ${c.since}"
      ) ctrs
    )
    ++ map (h: "${h.path}: ${h.c} is with ${ctrs.${h.c}.provider}, ${h.whose} with ${h.provider}") (
      filter (h: h.provider != null && ctrs.${h.c}.provider != h.provider) contractHolders
    )
    ++ map (h: "${h.path}: ${h.c} is with ${ctrs.${h.c}.provider}, but the line names no provider") (
      filter (h: h.what == "uplinks" && h.provider == null) contractHolders
    )
    ++ map (pv: "providers.${pv}: nothing refers to it (site, uplink, service or contract)") (
      subtractLists (unique (
        filter (x: x != null) (
          map (s: data.sites.${s}.provider or null) (ids "sites")
          ++ map (u: data.uplinks.${u}.provider or null) (ids "uplinks")
          ++ map (s: (svc s).provider or null) svcIds
          ++ map (c: ctrs.${c}.provider) ctrIds
        )
      )) provIds
    );

  # Effective site: own, else inherited along runsOn/inside. Guarded against
  # cycles (reported separately) by carrying the path walked so far.
  siteOf =
    let
      go =
        seen: id:
        let
          h = get id;
          parent = if h ? runsOn then h.runsOn else h.inside or null;
        in
        if h ? site then
          h.site
        else if parent == null || elem parent seen then
          null
        else
          go (seen ++ [ id ]) parent;
    in
    go [ ];

  # --- Graph helpers and unattended unlock -------------------------------------

  # Everything reachable from `start` over `edges` (start itself excluded
  # unless it is reachable from itself). Terminates on cycles.
  reach =
    edges: start:
    map (x: x.key) (
      builtins.genericClosure {
        startSet = map (key: { inherit key; }) (edges start);
        operator = x: map (key: { inherit key; }) (edges x.key);
      }
    );

  depsOf = id: if hosts ? ${id} then depEdges (get id) else [ ];

  inCycle = filter (id: elem id (reach depsOf id)) hostIds;

  # Unattended unlock: which hosts come back after a reboot without a human.
  # A host that needs Tang (nbde without tpm, or both required) only does
  # once one of its Tang servers is up unattended itself.
  needsTang =
    h:
    h ? unlock
    && elem "nbde" h.unlock.methods
    && (!(elem "tpm" h.unlock.methods) || (h.unlock.threshold or 1) >= 2);
  autoUnlocks = h: !(h ? unlock) || h.unlock.methods != [ ];
  unattended =
    let
      base = hostsWhere (h: autoUnlocks h && !(needsTang h));
      step =
        ok:
        let
          next = unique (ok ++ hostsWhere (h: needsTang h && any (s: elem s ok) h.unlock.tang));
        in
        if length next == length ok then ok else step next;
    in
    step base;

  graphErrors = map (
    id:
    "hosts.${id}.unlock: never unlocks unattended - none of its Tang servers (${concatStringsSep ", " (get id).unlock.tang}) comes up without a human"
  ) (filter (id: !(elem id unattended)) (hostsWhere needsTang));

  # The consumer's rules run with the built-in ones, once the structure
  # holds; they see the derived view, which is lazy, so a rule reads only
  # what it needs.
  consumerErrors = extraRules {
    inherit data;
    inventory = derived;
  };

  errors =
    if structuralErrors != [ ] then
      structuralErrors
    else if ruleErrors != [ ] || consumerErrors != [ ] then
      ruleErrors ++ consumerErrors
    else
      graphErrors;

  # --- Derived view ----------------------------------------------------------

  pointing = k: target: hostsWhere (h: opt h k == target);

  # Services and contracts, with defaults and what is derived from them.
  servicesView = mapAttrs (
    id: s:
    let
      hs = s.hosts or [ ];
      upstream = reach svcDeps id;
      offsite =
        b:
        b.to != null
        && (svcs.${b.to} ? provider || lib.intersectLists hs (svcs.${b.to}.hosts or [ ]) == [ ]);
    in
    {
      inherit id;
      software = null;
      hosts = [ ];
      provider = null;
      package = null;
      version = null;
      dependsOn = [ ];
      uses = [ ];
      contracts = [ ];
      note = null;
    }
    // mapAttrs (_: f: f.default) (filterAttrs (_: f: f ? default) spec.services)
    // s
    // rec {
      external = s ? provider;
      sites = unique (filter (x: x != null) (map siteOf hs));
      endpoints = map (
        e:
        {
          via = null;
          port = null;
          note = null;
        }
        // e
      ) (s.endpoints or [ ]);
      backup = map (
        b:
        let
          b' = {
            to = null;
            interval = null;
            keep = null;
            note = null;
          }
          // b;
        in
        b' // { offsite = offsite b'; }
      ) (s.backup or [ ]);
      offsiteBackup = any (b: b.offsite) backup;
      # Hard dependencies (dependsOn + via), then everything behind them,
      # nearest first.
      requires = requiresOf s;
      inherit upstream;
      # The machines it cannot work without: its own, the ones its upstream
      # services run on, and what all of them run on, sit in or draw power
      # from - the input for alert dependencies.
      upstreamHosts = unique (
        concatMap (x: (svcs.${x}.hosts or [ ]) ++ concatMap (reach depsOf) (svcs.${x}.hosts or [ ])) (
          [ id ] ++ upstream
        )
      );
      neededBy = filter (o: elem id (requiresOf (svc o))) svcIds;
      usedBy = filter (o: elem id ((svc o).uses or [ ])) svcIds;
    }
  ) svcs;

  holdersOf =
    what: c: unique (map (h: h.id) (filter (h: h.what == what && h.c == c) contractHolders));
  monthlyOf =
    c:
    if !(c ? cost) || c.cost.period == "once" then
      null
    else if c.cost.period == "month" then
      c.cost.amount
    else
      c.cost.amount / 12;
  # { EUR = 1234; USD = 56; } from [ { currency, amount } ].
  sumByCurrency = lib.foldl' (
    acc: x: acc // { ${x.currency} = (acc.${x.currency} or 0) + x.amount; }
  ) { };
  costed = filter (c: ctrs.${c} ? cost) ctrIds;
  monthlyTotal =
    cs:
    sumByCurrency (
      map (c: {
        inherit (ctrs.${c}.cost) currency;
        amount = monthlyOf ctrs.${c};
      }) (filter (c: ctrs.${c}.cost.period != "once") (filter (c: elem c costed) cs))
    );

  contractsView = mapAttrs (
    id: c:
    {
      inherit id;
      product = null;
      cost = null;
      since = null;
      renews = null;
      notice = null;
      note = null;
    }
    // c
    // {
      # Per month, a yearly amount spread over twelve (rounded down to the
      # cent); null for a one-off payment or an unknown cost.
      monthly = monthlyOf c;
      covers = genAttrs [ "hosts" "uplinks" "services" ] (w: holdersOf w id);
    }
  ) ctrs;

  derived = {
    # What still has to be filled in: every placeholder MAC, every contract
    # without a cost, every host outside the flake without an OS family.
    pending =
      map (x: "${x.path}.mac: placeholder ${placeholderMac} - look up the real address") (
        filter (x: x.i ? mac && isPlaceholderMac x.i.mac) allInterfaces
      )
      ++ map (c: "contracts.${c}.cost: not filled in yet") (filter (c: !(ctrs.${c} ? cost)) ctrIds)
      ++ map (id: "hosts.${id}.osFamily: not filled in yet") (
        hostsWhere (h: !h.managed && !(h ? osFamily))
      );
    # Allowed, but worth a look: data that never leaves its machine, and
    # contracts nothing refers to any more.
    gaps =
      map
        (
          id:
          let
            s = servicesView.${id};
          in
          "services.${id}: stateful, but no backup leaves its host${
            if length s.hosts == 1 then "" else "s"
          } (${
            if s.backup == [ ] then
              "no backup at all"
            else
              "only ${concatMapStringsSep ", " (b: b.method) s.backup}"
          })"
        )
        (
          filter (
            id:
            servicesView.${id}.data == "stateful"
            && !servicesView.${id}.external
            && !servicesView.${id}.offsiteBackup
          ) svcIds
        )
      ++ map (c: "contracts.${c}: nothing refers to it - still needed?") (
        filter (
          c:
          lib.all (w: contractsView.${c}.covers.${w} == [ ]) [
            "hosts"
            "uplinks"
            "services"
          ]
        ) ctrIds
      );
    services = servicesView;
    contracts = contractsView;
    providers = mapAttrs (
      id: pv:
      let
        own = filter (s: (svc s).provider or null == id) svcIds;
        # Hosts gone with the provider: at a site it runs, or at a site
        # whose every line is its.
        hostGone =
          h:
          let
            site = siteOf h;
          in
          site != null
          && (
            data.sites.${site}.provider or null == id
            || all (u: data.uplinks.${u}.provider or null == id) data.sites.${site}.uplinks
          );
        # Services gone with it: its own, and those whose every host is gone.
        down =
          own ++ filter (s: (svc s) ? hosts && (svc s).hosts != [ ] && all hostGone (svc s).hosts) svcIds;
        affects = filter (
          s: !(elem s own) && (elem s down || lib.intersectLists down servicesView.${s}.upstream != [ ])
        ) svcIds;
        cs = filter (c: ctrs.${c}.provider == id) ctrIds;
      in
      {
        url = null;
        contact = null;
        note = null;
      }
      // pv
      // {
        inherit id affects;
        services = own;
        contracts = cs;
        sites = filter (s: data.sites.${s}.provider or null == id) (ids "sites");
        uplinks = filter (u: data.uplinks.${u}.provider or null == id) (ids "uplinks");
        # Working without it, but degraded: what uses its services or
        # anything that needs them.
        degrades = filter (
          s:
          !(elem s own)
          && !(elem s affects)
          && lib.intersectLists (own ++ affects) ((svc s).uses or [ ]) != [ ]
        ) svcIds;
        monthly = monthlyTotal cs;
      }
    ) (data.providers);
    # What the lab costs: per month on average, and what is actually charged
    # in each calendar month (monthly amounts every month, yearly ones in
    # their dueMonth). Per currency, never converted; one-off payments left out.
    costs = {
      monthly = monthlyTotal ctrIds;
      byMonth = map (
        m:
        sumByCurrency (
          map (c: { inherit (ctrs.${c}.cost) currency amount; }) (
            filter (
              c:
              ctrs.${c}.cost.period == "month"
              || (ctrs.${c}.cost.period == "year" && ctrs.${c}.cost.dueMonth == m)
            ) costed
          )
        )
      ) (lib.range 1 12);
    };
    owners = mapAttrs (
      id: o:
      o
      // {
        inherit id;
        hosts = hostsWhere (h: h.owner == id);
      }
    ) data.owners;
    uplinks = mapAttrs (
      id: u:
      u
      // {
        inherit id;
        sites = filter (s: elem id data.sites.${s}.uplinks) (ids "sites");
      }
    ) data.uplinks;
    sites = mapAttrs (
      id: s:
      {
        ipv6Ula = null;
      }
      // s
      // {
        inherit id;
        hosts = filter (h: siteOf h == id) hostIds;
      }
    ) data.sites;
    hosts = mapAttrs (
      id: h:
      let
        site = siteOf id;
        unlock =
          if h ? unlock then
            {
              threshold = 1;
              tang = [ ];
              fallback = null;
            }
            // h.unlock
          else
            null;
      in
      {
        inherit id;
        osFamily = null;
        vendor = null;
        model = null;
        productId = null;
        serial = null;
        runsOn = null;
        inside = null;
        power = null;
        manages = [ ];
        note = null;
      }
      // mapAttrs (_: f: f.default) (filterAttrs (_: f: f ? default) spec.hosts)
      // h
      // {
        inherit site unlock;
        osFamily = if flakeOsFamily id != null then flakeOsFamily id else h.osFamily or null;
        virtual = elem h.kind virtualKinds;
        uplinks = data.sites.${site}.uplinks;
        # Reverse relations - stored in one direction only, derived here.
        guests = pointing "runsOn" id;
        contains = pointing "inside" id;
        powers = pointing "power" id;
        managedBy = hostsWhere (o: elem id (o.manages or [ ]));
        sshHostKeys = h.sshHostKeys or [ ];
        contracts = h.contracts or [ ];
        # The services running on it.
        services = filter (s: elem id ((svc s).hosts or [ ])) svcIds;
        interfaces = mapAttrs (
          n: i:
          {
            mac = null;
            medium = null;
            speed = null;
            connector = null;
            peer = null;
            expectedSpeed = null;
            module = null;
            wifiStandard = null;
            linkLocal = null;
            dhcpv6Duid = null;
            network = null;
            ipv4 = null;
            note = null;
          }
          // i
          // {
            name = n;
            mac = realMac i;
            # The slower end of the cable decides what the link can do: the
            # smaller of the two speeds, null when there is no peer or
            # either end has none.
            expectedSpeed =
              let
                other =
                  if i ? peer then ((get i.peer.host).interfaces or { }).${i.peer.interface} or null else null;
              in
              if i ? speed && other != null && other ? speed then lib.min i.speed other.speed else null;
            vlan = if i ? network then nets.${i.network}.vlan or null else null;
            # The link-local address when it is known: computed for eui64,
            # as given for a fixed one, null for stable-privacy/random.
            ipv6LinkLocal =
              if (i.linkLocal or null) == "eui64" then
                eui64LinkLocal i.mac
              else if lib.hasPrefix "fe80:" (i.linkLocal or "") then
                i.linkLocal
              else
                null;
          }
          // (
            let
              t = if i ? network then ipv6Iid i.network i else null;
            in
            {
              # How the host gets its IPv6 addresses' interface id, and the
              # id itself (see ipv6Iid above); null outside the lab's networks.
              ipv6Assign = if t == null then null else t.assign;
              ipv6Iid = if t == null then null else t.iid;
              # Its fixed address in the network's ULA. The global one is
              # the delegated prefix's /64 with the same interface id.
              ipv6UlaAddress =
                if t == null then
                  null
                else if t.assign == "eui64" then
                  "${ulaNet i.network}:${t.iid}"
                else
                  "${ulaNet i.network}::${t.iid}";
            }
          )
        ) (h.interfaces or { });
        tangClients = hostsWhere (o: o ? unlock && elem id (o.unlock.tang or [ ]));
        # Everything this host cannot work without, transitively, nearest
        # first: what it runs on / sits in / draws power from.
        upstream = reach depsOf id;
        # Comes back after a reboot or power cut without anybody typing a
        # passphrase (Tang chains included).
        unattendedBoot = elem id unattended;
      }
    ) hosts;
    overlays = mapAttrs (
      id: o:
      {
        ipv6 = null;
        software = null;
        note = null;
      }
      // o
      // {
        inherit id;
      }
    ) (sectionData "overlays");
    networks = mapAttrs (
      id: net:
      let
        members = filter (x: (x.i.network or null) == id) allInterfaces;
        entry = x: {
          inherit (x) host;
          interface = x.name;
          mac = realMac x.i;
          address = if x.i ? ipv4 then x.i.ipv4.address or null else null;
          mode = if x.i ? ipv4 then x.i.ipv4.mode else null;
        };
        byAddress = sort (a: b: parseIp a.address < parseIp b.address);
      in
      {
        vlan = null;
        ipv4 = null;
        ipv6 = null;
        ipv6SubnetId = null;
        dhcpServer = null;
        dhcpPool = null;
        note = null;
      }
      // net
      // {
        inherit id;
        # The subnet id in hex - what routers take (OpenWrt ip6hint) - and
        # the network's /64 inside the site's ULA.
        ipv6SubnetHex = if net ? ipv6SubnetId then lib.toLower (lib.toHexString net.ipv6SubnetId) else null;
        ipv6Ula =
          let
            ula = data.sites.${net.site}.ipv6Ula or null;
          in
          if net ? ipv6SubnetId && ula != null then
            "${lib.removeSuffix "::/48" ula}:${lib.toLower (lib.toHexString net.ipv6SubnetId)}::/64"
          else
            null;
        interfaces = map entry members;
        # What the DHCP server has to hand out by MAC, sorted by address -
        # the list to enter (or later push) on dhcpServer.
        # Not one with the placeholder MAC - nothing to enter yet.
        reservations = byAddress (
          map (e: removeAttrs e [ "mode" ]) (
            filter (e: e.mode == "reserved" && e.mac != null) (map entry members)
          )
        );
      }
    ) nets;
  }
  # Sections from extraSpec, as written.
  // genAttrs extraSections sectionData;

  # --- known_hosts -----------------------------------------------------------
  # Every host with SSH host keys, under every name a client may use for it:
  # its id, its mesh name (managed hosts) and its fixed IPv4 addresses
  # (static or reserved). Shaped for programs.ssh.knownHosts on NixOS and
  # nix-darwin: one entry per key, named after the host (<host>-<n> when it
  # has several keys).

  knownHostNames =
    id:
    let
      h = derived.hosts.${id};
    in
    [ id ]
    ++ optional (h.managed && meshDomain != null) "${id}.${meshDomain}"
    ++ filter (a: a != null) (
      mapAttrsToList (_: i: if i.ipv4 == null then null else i.ipv4.address or null) h.interfaces
    );

  knownHosts = lib.listToAttrs (
    concatMap (
      id:
      let
        keys = derived.hosts.${id}.sshHostKeys;
      in
      lib.imap1 (n: key: {
        name = if length keys == 1 then id else "${id}-${toString n}";
        value = {
          hostNames = knownHostNames id;
          publicKey = key;
        };
      }) keys
    ) hostIds
  );

  # The same as a known_hosts file, for machines outside the flake.
  knownHostsFile = lib.concatStrings (
    mapAttrsToList (_: e: "${concatStringsSep "," e.hostNames} ${e.publicKey}\n") knownHosts
  );

  valid =
    x:
    if errors == [ ] then
      x
    else
      throw "inventory.json is invalid:\n${concatMapStringsSep "\n" (e: "  - ${e}") errors}";

  # --- JSON Schema -----------------------------------------------------------
  # For the editor (completion, hover, red squiggles) - the authority is the
  # validation above. Generated from the same `spec`, committed as
  # inventory.schema.json, kept fresh by checks.inventory-schema.

  schemaOf =
    ty:
    if ty.type == "str" then
      {
        type = "string";
      }
      // lib.optionalAttrs (ty ? pattern) {
        pattern = "^(${ty.pattern})$";
        # The format in words - for the docs' field tables (gen-reference.py).
        "$comment" = ty.what;
      }
    else if ty.type == "bool" then
      { type = "boolean"; }
    else if ty.type == "int" then
      {
        type = "integer";
        minimum = ty.min;
      }
      // lib.optionalAttrs (ty ? max) { maximum = ty.max; }
    else if ty.type == "attrs" then
      {
        type = "object";
        propertyNames.pattern = "^(${ty.keyPattern})$";
        additionalProperties = schemaOf ty.item;
      }
    else if ty.type == "enum" then
      { enum = ty.values; }
    else if ty.type == "ref" then
      {
        type = "string";
        pattern = idPattern;
        "$comment" = "id of an entry in ${ty.section}";
      }
    else if ty.type == "list" then
      {
        type = "array";
        items = schemaOf ty.item;
        uniqueItems = true;
      }
    else
      objectSchema ty.fields;

  objectSchema = fields: {
    type = "object";
    additionalProperties = false;
    required = attrNames (filterAttrs (_: f: f.required) fields);
    properties = mapAttrs (
      _: f:
      schemaOf f.type
      // {
        inherit (f) description;
      }
      // lib.optionalAttrs (f ? default) { inherit (f) default; }
    ) fields;
  };

  jsonSchema = {
    "$schema" = "https://json-schema.org/draft/2020-12/schema";
    # A consumer sets its own with jsonSchema // { title = ...; }.
    title = "Homelab inventory";
    description = "Generated by mkInventory - do not edit. Covers the structure only; references and rules are checked by evaluating the inventory.";
    type = "object";
    additionalProperties = false;
    required = sections;
    properties = {
      "$schema" = {
        type = "string";
      };
    }
    // genAttrs sections (s: {
      type = "object";
      propertyNames.pattern = idPattern;
      additionalProperties =
        objectSchema spec.${s}
        // lib.optionalAttrs (s == "hosts") {
          allOf = [
            {
              "if".properties.kind.enum = [ "kvm" ];
              "else".not.required = [ "manages" ];
            }
            {
              "if".properties.kind.enum = virtualKinds;
              "else".not.required = [ "runsOn" ];
            }
          ];
        };
    });
  };

  # --- Diagram -------------------------------------------------------------
  # Every section as a table of its fields (nested objects flattened:
  # unlock.methods, endpoints[].fqdn, interfaces.<name>.mac), an arrow from
  # each reference field to the section it points at - except into its own
  # section (hosts.runsOn, services.dependsOn): those arrows only crossed
  # the table, the type column says "→ hosts" anyway. Graphviz source: a
  # consumer renders it with dot -Tsvg; stamping the SVG with this text's
  # hash lets a check notice a stale picture.

  typeText =
    ty:
    if ty.type == "str" then
      "string"
    else if ty.type == "bool" then
      "boolean"
    else if ty.type == "int" then
      "integer"
    else if ty.type == "enum" then
      "enum"
    else if ty.type == "ref" then
      "→ ${ty.section}"
    else if ty.type == "list" then
      "[${typeText ty.item}]"
    else if ty.type == "attrs" then
      "{name: ${typeText ty.item}}"
    else
      "object";

  refOf =
    ty:
    if ty.type == "ref" then
      ty.section
    else if ty.type == "list" && ty.item.type == "ref" then
      ty.item.section
    else
      null;

  diagramRows =
    prefix: fields:
    concatLists (
      mapAttrsToList (
        k: f:
        let
          path = "${prefix}${k}";
          ty = f.type;
        in
        [
          {
            inherit path;
            inherit (f) required;
            text = typeText ty;
            ref = refOf ty;
            port = "p_" + lib.replaceStrings [ "." "[" "]" "<" ">" ] [ "_" "" "" "" "" ] path;
          }
        ]
        ++ (
          if ty.type == "object" then
            diagramRows "${path}." ty.fields
          else if ty.type == "list" && ty.item.type == "object" then
            diagramRows "${path}[]." ty.item.fields
          else if ty.type == "attrs" && ty.item.type == "object" then
            diagramRows "${path}.<name>." ty.item.fields
          else
            [ ]
        )
      ) fields
    );

  html = lib.replaceStrings [ "&" "<" ">" ] [ "&amp;" "&lt;" "&gt;" ];

  # Anchor of a field's row in the docs' field tables: hosts.unlock.methods
  # -> "hosts-unlock-methods", interfaces.<name>.mac -> "...-interfaces-name-mac".
  # A docs generator that writes those tables has to build the same ids.
  fieldAnchor =
    section: path:
    lib.toLower (
      concatStringsSep "-" (
        filter (x: isString x && x != "") (builtins.split "[^A-Za-z0-9]+" "${section}.${path}")
      )
    );

  # Links in the diagram (docsUrl): a section's head leads to the anchor of
  # the section, a field to the anchor of its row (fieldAnchor). Without
  # docsUrl the boxes carry tooltips only.
  linkTo =
    anchor: tooltip:
    lib.optionalString (docsUrl != null) ''href="${docsUrl}#${anchor}" '' + ''tooltip="${tooltip}"'';

  diagramDot =
    let
      node =
        s:
        let
          rows = diagramRows "" spec.${s};
          link = path: linkTo (fieldAnchor s path) "${s}.${html path}";
          row =
            r:
            ''<tr><td align="left" ${link r.path}>${
              if r.required then "<b>${html r.path}</b>" else html r.path
            }</td><td align="left" port="${r.port}" ${link r.path}><font color="#5f5e5a">${html r.text}</font></td></tr>'';
        in
        ''
          "${s}" [label=<<table border="0" cellborder="1" cellspacing="0" cellpadding="3" color="#b4b2a9" bgcolor="#f1efe8"><tr><td colspan="2" port="h" bgcolor="#d3d1c7" ${linkTo s s}><b>${s}</b></td></tr>${lib.concatStrings (map row rows)}</table>>];
        '';
      edges =
        s:
        concatMap (r: optional (r.ref != null && r.ref != s) ''"${s}":"${r.port}":e -> "${r.ref}":h;'') (
          diagramRows "" spec.${s}
        );
    in
    ''
      digraph inventory {
        graph [rankdir=LR, bgcolor="transparent", nodesep=0.3, ranksep=0.9, fontname="Liberation Sans,Helvetica,Arial,sans-serif"];
        node [shape=plain, fontname="Liberation Sans,Helvetica,Arial,sans-serif", fontsize=10, fontcolor="#2c2c2a", style="filled", fillcolor="#f1efe8"];
        edge [color="#888780", arrowsize=0.6, penwidth=1.1];
      ${lib.concatStrings (map node sections)}
      ${lib.concatStringsSep "\n" (concatMap edges sections)}
      }
    '';
in
{
  inherit
    errors
    jsonSchema
    spec
    diagramDot
    ;

  # The validated, derived inventory. Throws with every error at once.
  inventory = valid derived;
  knownHosts = valid knownHosts;
  knownHostsFile = valid knownHostsFile;
  # For the tests: the link-local computation on its own.
  inherit eui64LinkLocal;
}
