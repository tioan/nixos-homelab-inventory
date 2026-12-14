# Tests for lib/inventory.nix - checks.inventory-tests of the flake.
#
# One small, fictional but complete inventory (`base`) exercises every field
# and relation. Each case changes one thing in it and states the exact
# errors the validator must report - in the order it reports them - or, for
# a valid variant, values of the derived view. A changed error message
# therefore fails here: keep docs/format.md, which quotes some of them, in
# step.
#
# A consumer with its own fields and rules (extraSpec, extraRules) can run
# its cases on the same base with `runCases`:
#
#   (import "${homelab-inventory}/tests/inventory.nix" { inherit lib; }).runCases
#     { extraRules = ...; }
#     ({ base, set, del, pipe }: [ { name = ...; data = ...; expect = [ ... ]; } ])
#
# which returns { count, failures } like this file does for its own cases.
{ lib }:
let
  types = import ../lib/types.nix;

  # A case may bring its own mkInventory arguments (extraSpec, extraRules,
  # docsUrl), on top of those every case of a runCases call shares.
  run =
    shared: c:
    import ../lib/inventory.nix (
      {
        inherit lib;
        inherit (c) data;
        configHosts = c.configHosts or baseConfigHosts;
        osFamilyHosts = c.osFamilyHosts or baseOsFamilyHosts;
        meshDomain = "peer.example";
      }
      // shared
      // c.args or { }
    );

  # Set a value at a path, replacing whatever is there (no deep merge, so an
  # object like `unlock` is swapped out whole).
  set =
    path: value: d:
    lib.recursiveUpdateUntil (
      p: _: _:
      p == path
    ) d (lib.setAttrByPath path value);
  # Remove the key at a path.
  del =
    path: d:
    lib.updateManyAttrsByPath [
      {
        path = lib.init path;
        update = old: removeAttrs old [ (lib.last path) ];
      }
    ] d;
  pipe = d: fs: lib.pipe d fs;

  # Well-formed but made-up host keys (right type prefix, junk after it).
  keys = {
    router = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIRouterRouterRouterRouterRouterRouterRo";
    nas = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINasNasNasNasNasNasNasNasNasNasNasNasNas";
    vps = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIVpsVpsVpsVpsVpsVpsVpsVpsVpsVpsVpsVpsVps";
    vpsRsa = "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQVpsRsaVpsRsaVpsRsa";
  };

  baseConfigHosts = {
    nixos = [
      "app"
      "nas"
      "vps"
    ];
    macos = [ "laptop" ];
  };

  # The router is configured outside the flake, like openwrt/<id>/ in the lab.
  baseOsFamilyHosts.openwrt = [ "router" ];

  base = {
    "$schema" = "./inventory.schema.json";
    owners = {
      lab.name = "Example lab";
      club.name = "Example club";
    };
    providers = {
      isp.name = "Example ISP";
      hoster = {
        name = "Example Hosting";
        url = "https://hosting.example";
      };
      mail.name = "Example Mail";
    };
    contracts = {
      isp-fiber = {
        provider = "isp";
        cost = {
          amount = 4995;
          currency = "EUR";
          period = "month";
        };
      };
      vps-plan = {
        provider = "hoster";
        product = "VPS M";
        cost = {
          amount = 12000;
          currency = "EUR";
          period = "year";
          dueMonth = 3;
        };
        since = "2025-03-01";
        renews = "2027-03-01";
      };
      vps-ipv4 = {
        provider = "hoster";
        cost = {
          amount = 150;
          currency = "EUR";
          period = "month";
        };
      };
      mail-plan = {
        provider = "mail";
        cost = {
          amount = 2400;
          currency = "USD";
          period = "year";
          dueMonth = 3;
        };
      };
    };
    services = {
      auth = {
        name = "Login";
        hosts = [ "vps" ];
        criticality = "core";
        package = "services.auth.package";
        endpoints = [
          {
            fqdn = "auth.example.org";
            exposure = "public";
          }
        ];
        uses = [ "mail" ];
        data = "stateful";
        backup = [
          {
            method = "restic";
            to = "storage";
          }
        ];
      };
      proxy = {
        name = "Reverse proxy";
        hosts = [ "vps" ];
        criticality = "core";
        package = "services.proxy.package";
        endpoints = [
          {
            fqdn = "proxy.example.org";
            exposure = "public";
          }
        ];
        data = "stateless";
      };
      storage = {
        name = "S3";
        hosts = [ "nas" ];
        version = "2.1";
        data = "stateful";
        backup = [ { method = "btrbk"; } ];
      };
      docs = {
        name = "Docs";
        hosts = [
          "app"
          "nas"
        ];
        criticality = "lab";
        endpoints = [
          {
            fqdn = "docs.example.org";
            exposure = "proxy";
            via = "proxy";
          }
        ];
        uses = [ "auth" ];
        data = "stateless";
      };
      notes = {
        name = "Notes";
        hosts = [ "app" ];
        dependsOn = [ "auth" ];
        data = "stateful";
        backup = [
          { method = "pgdump"; }
          {
            method = "restic";
            to = "storage";
          }
        ];
      };
      mail = {
        name = "Mail";
        provider = "mail";
        contracts = [ "mail-plan" ];
        data = "stateful";
      };
    };
    uplinks = {
      fiber-home = {
        provider = "isp";
        contracts = [ "isp-fiber" ];
        asn = 64496;
        medium = "fiber";
        bandwidth = {
          down = 1000;
          up = 500;
        };
        ipv4 = "cgnat";
        ipv6 = true;
        ipv6PrefixLength = 56;
        ipv6Static = false;
      };
      lte-backup.medium = "lte";
      dc-net = {
        provider = "hoster";
        asn = 64497;
        medium = "datacenter";
        ipv4 = "public";
        ipv4Static = true;
        ipv6 = true;
      };
    };
    sites = {
      home = {
        city = "Exampletown";
        kind = "residential";
        uplinks = [
          "fiber-home"
          "lte-backup"
        ];
        ipv6Ula = "fd12:3456:789a::/48";
      };
      dc = {
        city = "Exampleburg";
        kind = "datacenter";
        provider = "hoster";
        uplinks = [ "dc-net" ];
      };
    };
    networks = {
      lan = {
        name = "Home LAN";
        site = "home";
        ipv4 = "192.0.2.0/24";
        ipv6 = "2001:db8:1::/64";
        ipv6SubnetId = 192;
        dhcpServer = "router";
        dhcpPool = {
          start = "192.0.2.100";
          end = "192.0.2.199";
        };
      };
      iot = {
        name = "IoT";
        site = "home";
        vlan = 20;
        ipv4 = "198.51.100.0/24";
      };
      # Same VLAN id as iot, but at another site - allowed.
      dcnet = {
        name = "Hoster network";
        site = "dc";
        vlan = 20;
      };
    };
    overlays = {
      mesh = {
        name = "Mesh";
        ipv4 = "100.64.0.0/10";
      };
    };
    hosts = {
      router = {
        kind = "router";
        osFamily = "openwrt";
        site = "home";
        owner = "lab";
        managed = false;
        sshHostKeys = [ keys.router ];
        interfaces.lan = {
          network = "lan";
          ipv4 = {
            mode = "static";
            address = "192.0.2.1";
          };
        };
      };
      ups1 = {
        kind = "ups";
        osFamily = "vendor";
        site = "home";
        owner = "lab";
        managed = false;
      };
      pve = {
        kind = "hypervisor";
        osFamily = "proxmox";
        site = "home";
        owner = "club";
        managed = false;
        power = "ups1";
        serial = "PVE0001";
      };
      app = {
        kind = "vm";
        runsOn = "pve";
        owner = "lab";
        managed = true;
        interfaces.ens18 = {
          mac = "bc:24:11:aa:bb:cc";
          linkLocal = "stable-privacy";
          network = "lan";
          ipv4 = {
            mode = "reserved";
            address = "192.0.2.11";
          };
        };
        unlock = {
          methods = [ "nbde" ];
          tang = [ "nas" ];
        };
      };
      nas = {
        kind = "nas";
        vendor = "Example Corp";
        model = "Example NAS";
        productId = "EX-1000";
        serial = "NAS0001";
        site = "home";
        owner = "lab";
        managed = true;
        sshHostKeys = [ keys.nas ];
        interfaces = {
          eno1 = {
            mac = "52:54:00:12:34:56";
            macLocal = true;
            medium = "ethernet";
            speed = 10000;
            connector = "sfp-plus";
            module = {
              kind = "mm";
              standard = "10gbase-sr";
            };
            linkLocal = "eui64";
            network = "lan";
            ipv4 = {
              mode = "reserved";
              address = "192.0.2.10";
            };
          };
          "eno1.20" = {
            network = "iot";
            linkLocal = "fe80::1234";
            ipv4.mode = "dhcp";
          };
        };
        unlock = {
          methods = [
            "tpm"
            "nbde"
          ];
          threshold = 2;
          tang = [ "vps" ];
        };
      };
      vps = {
        kind = "vm";
        site = "dc";
        owner = "lab";
        managed = true;
        criticality = "core";
        contracts = [
          "vps-plan"
          "vps-ipv4"
        ];
        sshHostKeys = [
          keys.vps
          keys.vpsRsa
        ];
        interfaces.eth0 = {
          mac = "52:54:00:00:00:99";
          macLocal = true;
        };
      };
      kvmcard = {
        kind = "kvm";
        osFamily = "vendor";
        inside = "nas";
        power = "nas";
        manages = [ "nas" ];
        owner = "lab";
        managed = false;
      };
      laptop = {
        kind = "laptop";
        site = "home";
        owner = "lab";
        managed = true;
        availability = "intermittent";
        interfaces.wlan0 = {
          mac = "aa:bb:cc:dd:ee:02";
          macLocal = true;
          medium = "wifi";
          wifiStandard = "wifi6";
          linkLocal = "random";
          network = "lan";
          ipv4.mode = "dhcp";
        };
        unlock = {
          methods = [ ];
          fallback = "console";
        };
      };
    };
  };

  allOsFamilies = "nixos, macos, ios, ipados, watchos, tvos, android, openwrt, glinet, haos, proxmox, esphome, wled, awtrix, openepaperlink, vendor";
  allKinds = "server, hypervisor, vm, container, router, switch, ap, pdu, ups, kvm, nas, workstation, laptop, phone, tablet, watch, appliance";

  # A cable between the router's lan port and the NAS's eno1, both ends
  # naming each other; the router end is a 1G copper port, the NAS end 10G.
  cabled = pipe base [
    (set [ "hosts" "router" "interfaces" "lan" "medium" ] "ethernet")
    (set [ "hosts" "router" "interfaces" "lan" "speed" ] 1000)
    (set [ "hosts" "router" "interfaces" "lan" "connector" ] "rj45")
    (set [ "hosts" "router" "interfaces" "lan" "peer" ] {
      host = "nas";
      interface = "eno1";
    })
    (set [ "hosts" "nas" "interfaces" "eno1" "peer" ] {
      host = "router";
      interface = "lan";
    })
  ];
  cases = [
    # --- valid ---------------------------------------------------------------
    {
      name = "base inventory is valid, derived view";
      data = base;
      expect = [ ];
      derived = inv: {
        "app.site (inherited from pve)" = [
          inv.hosts.app.site
          "home"
        ];
        "osFamily: read from the flake (app, laptop), by hand elsewhere (router)" = [
          [
            inv.hosts.app.osFamily
            inv.hosts.laptop.osFamily
            inv.hosts.router.osFamily
          ]
          [
            "nixos"
            "macos"
            "openwrt"
          ]
        ];
        "app.virtual" = [
          inv.hosts.app.virtual
          true
        ];
        "vps.virtual (rented, no runsOn)" = [
          inv.hosts.vps.virtual
          true
        ];
        "nas.virtual" = [
          inv.hosts.nas.virtual
          false
        ];
        "app.uplinks (via its site, primary first)" = [
          inv.hosts.app.uplinks
          [
            "fiber-home"
            "lte-backup"
          ]
        ];
        "app.upstream (transitive, nearest first)" = [
          inv.hosts.app.upstream
          [
            "pve"
            "ups1"
          ]
        ];
        "kvmcard.upstream (inside + power, once)" = [
          inv.hosts.kvmcard.upstream
          [ "nas" ]
        ];
        "pve.guests" = [
          inv.hosts.pve.guests
          [ "app" ]
        ];
        "nas.contains" = [
          inv.hosts.nas.contains
          [ "kvmcard" ]
        ];
        "nas.powers" = [
          inv.hosts.nas.powers
          [ "kvmcard" ]
        ];
        "ups1.powers" = [
          inv.hosts.ups1.powers
          [ "pve" ]
        ];
        "nas.managedBy" = [
          inv.hosts.nas.managedBy
          [ "kvmcard" ]
        ];
        "nas.tangClients" = [
          inv.hosts.nas.tangClients
          [ "app" ]
        ];
        "vps.tangClients" = [
          inv.hosts.vps.tangClients
          [ "nas" ]
        ];
        "app.unattendedBoot (Tang chain app -> nas -> vps)" = [
          inv.hosts.app.unattendedBoot
          true
        ];
        "laptop.unattendedBoot (human only)" = [
          inv.hosts.laptop.unattendedBoot
          false
        ];
        "vps.unattendedBoot (unencrypted)" = [
          inv.hosts.vps.unattendedBoot
          true
        ];
        "app.unlock defaults" = [
          inv.hosts.app.unlock
          {
            methods = [ "nbde" ];
            tang = [ "nas" ];
            threshold = 1;
            fallback = null;
          }
        ];
        "vps.unlock (none)" = [
          inv.hosts.vps.unlock
          null
        ];
        "pve.criticality default" = [
          inv.hosts.pve.criticality
          "service"
        ];
        "vps.criticality given" = [
          inv.hosts.vps.criticality
          "core"
        ];
        "laptop.availability" = [
          inv.hosts.laptop.availability
          "intermittent"
        ];
        "pve.availability default" = [
          inv.hosts.pve.availability
          "always-on"
        ];
        "vps.model default" = [
          inv.hosts.vps.model
          null
        ];
        "sites.home.hosts" = [
          inv.sites.home.hosts
          [
            "app"
            "kvmcard"
            "laptop"
            "nas"
            "pve"
            "router"
            "ups1"
          ]
        ];
        "uplinks.fiber-home.sites" = [
          inv.uplinks.fiber-home.sites
          [ "home" ]
        ];
        "owners.club.hosts" = [
          inv.owners.club.hosts
          [ "pve" ]
        ];
        "nas hardware" = [
          {
            inherit (inv.hosts.nas)
              vendor
              model
              productId
              serial
              ;
          }
          {
            vendor = "Example Corp";
            model = "Example NAS";
            productId = "EX-1000";
            serial = "NAS0001";
          }
        ];
        "vps hardware defaults" = [
          [
            inv.hosts.vps.vendor
            inv.hosts.vps.productId
            inv.hosts.vps.serial
          ]
          [
            null
            null
            null
          ]
        ];
        "nas.eno1.ipv6LinkLocal (EUI-64 of a QEMU MAC)" = [
          inv.hosts.nas.interfaces.eno1.ipv6LinkLocal
          "fe80::5054:ff:fe12:3456"
        ];
        "nas.eno1.20 (fixed link-local, VLAN from its network)" = [
          {
            inherit (inv.hosts.nas.interfaces."eno1.20") ipv6LinkLocal vlan name;
          }
          {
            ipv6LinkLocal = "fe80::1234";
            vlan = 20;
            name = "eno1.20";
          }
        ];
        "nas.eno1 IPv6 interface id (eui64 by SLAAC)" = [
          {
            inherit (inv.hosts.nas.interfaces.eno1) ipv6Assign ipv6Iid ipv6UlaAddress;
          }
          {
            ipv6Assign = "eui64";
            ipv6Iid = "5054:ff:fe12:3456";
            ipv6UlaAddress = "fd12:3456:789a:c0:5054:ff:fe12:3456";
          }
        ];
        "app.ens18 IPv6 interface id (last octet by DHCPv6)" = [
          {
            inherit (inv.hosts.app.interfaces.ens18) ipv6Assign ipv6Iid ipv6UlaAddress;
          }
          {
            ipv6Assign = "dhcpv6";
            ipv6Iid = "11";
            ipv6UlaAddress = "fd12:3456:789a:c0::11";
          }
        ];
        "router.lan no IPv6 interface id (static, router)" = [
          inv.hosts.router.interfaces.lan.ipv6Iid
          null
        ];
        "nas.eno1.20 no IPv6 interface id (dynamic lease)" = [
          inv.hosts.nas.interfaces."eno1.20".ipv6Iid
          null
        ];
        "laptop.wlan0.ipv6LinkLocal (random)" = [
          inv.hosts.laptop.interfaces.wlan0.ipv6LinkLocal
          null
        ];
        "router.lan defaults" = [
          inv.hosts.router.interfaces.lan.mac
          null
        ];
        "pve.interfaces / sshHostKeys defaults" = [
          [
            inv.hosts.pve.interfaces
            inv.hosts.pve.sshHostKeys
          ]
          [
            { }
            [ ]
          ]
        ];
        "networks.lan.reservations (by address)" = [
          inv.networks.lan.reservations
          [
            {
              host = "nas";
              interface = "eno1";
              mac = "52:54:00:12:34:56";
              address = "192.0.2.10";
            }
            {
              host = "app";
              interface = "ens18";
              mac = "bc:24:11:aa:bb:cc";
              address = "192.0.2.11";
            }
          ]
        ];
        "networks.iot.interfaces" = [
          (map (e: "${e.host}/${e.interface}") inv.networks.iot.interfaces)
          [ "nas/eno1.20" ]
        ];
        "networks.dcnet.ipv4 default" = [
          inv.networks.dcnet.ipv4
          null
        ];
        "networks.lan subnet id in hex and the ULA /64 from the site" = [
          [
            inv.networks.lan.ipv6SubnetHex
            inv.networks.lan.ipv6Ula
          ]
          [
            "c0"
            "fd12:3456:789a:c0::/64"
          ]
        ];
        "networks.iot without a subnet id, sites.dc without a ULA" = [
          [
            inv.networks.iot.ipv6SubnetHex
            inv.networks.iot.ipv6Ula
            inv.sites.dc.ipv6Ula
          ]
          [
            null
            null
            null
          ]
        ];
        "knownHosts.nas (id, mesh name, reserved address)" = [
          inv.knownHosts.nas
          {
            hostNames = [
              "nas"
              "nas.peer.example"
              "192.0.2.10"
            ];
            publicKey = keys.nas;
          }
        ];
        "knownHosts.router (unmanaged: no mesh name)" = [
          inv.knownHosts.router.hostNames
          [
            "router"
            "192.0.2.1"
          ]
        ];
        "knownHosts: one entry per key" = [
          (builtins.attrNames inv.knownHosts)
          [
            "nas"
            "router"
            "vps-1"
            "vps-2"
          ]
        ];
        "knownHostsFile line" = [
          (lib.hasInfix "router,192.0.2.1 ${keys.router}\n" inv.knownHostsFile)
          true
        ];
      };
    }
    {
      name = "a container may run on a VM";
      data = set [ "hosts" "ctr" ] {
        kind = "container";
        runsOn = "app";
        owner = "lab";
        managed = false;
      } base;
      expect = [ ];
      derived = inv: {
        "ctr.site" = [
          inv.hosts.ctr.site
          "home"
        ];
        "ctr.upstream" = [
          inv.hosts.ctr.upstream
          [
            "app"
            "pve"
            "ups1"
          ]
        ];
      };
    }
    {
      name = "tpm OR nbde (threshold 1) breaks a Tang loop";
      data = pipe base [
        (set [ "hosts" "nas" "unlock" "threshold" ] 1)
        (set [ "hosts" "vps" "unlock" ] {
          methods = [ "nbde" ];
          tang = [ "nas" ];
        })
      ];
      expect = [ ];
      derived = inv: {
        "vps.unattendedBoot" = [
          inv.hosts.vps.unattendedBoot
          true
        ];
        "nas.tangClients" = [
          inv.hosts.nas.tangClients
          [
            "app"
            "vps"
          ]
        ];
      };
    }
    {
      name = "the flake check is skipped with configHosts = null";
      data = set [ "hosts" "pve" "managed" ] true base;
      configHosts = null;
      expect = [ ];
      derived = inv: {
        "osFamily without a flake: as given, or nothing" = [
          [
            inv.hosts.pve.osFamily
            inv.hosts.nas.osFamily
          ]
          [
            "proxmox"
            null
          ]
        ];
      };
    }

    # --- structure -----------------------------------------------------------
    {
      name = "unknown top-level key";
      data = base // {
        hostz = { };
      };
      expect = [
        "hostz: unknown top-level key (known: $schema, contracts, hosts, networks, overlays, owners, providers, services, sites, uplinks)"
      ];
    }
    {
      name = "missing top-level key";
      data = del [ "owners" ] base;
      expect = [ "owners: required top-level key missing" ];
    }
    {
      name = "typo in a field name";
      data = pipe base [
        (del [
          "hosts"
          "vps"
          "criticality"
        ])
        (set [ "hosts" "vps" "critcality" ] "core")
      ];
      expect = [
        "hosts.vps.critcality: unknown field (known: availability, contracts, criticality, description, inside, interfaces, kind, managed, manages, model, note, osFamily, owner, power, productId, runsOn, serial, site, sshHostKeys, unlock, vendor)"
      ];
    }
    {
      name = "value outside an enum";
      data = set [ "hosts" "vps" "kind" ] "vps" base;
      expect = [ "hosts.vps.kind: \"vps\" is not one of ${allKinds}" ];
    }
    {
      name = "required field missing";
      data = del [ "hosts" "vps" "owner" ] base;
      expect = [ "hosts.vps.owner: required field missing" ];
    }
    {
      name = "wrong type";
      data = set [ "uplinks" "fiber-home" "asn" ] "AS64496" base;
      expect = [ "uplinks.fiber-home.asn: expected a whole number, got \"AS64496\"" ];
    }
    {
      name = "number below its minimum, nested object";
      data = set [ "uplinks" "fiber-home" "bandwidth" "down" ] 0 base;
      expect = [ "uplinks.fiber-home.bandwidth.down: must be at least 1, got 0" ];
    }
    {
      name = "reference to nothing";
      data = set [ "hosts" "app" "runsOn" ] "pve2" base;
      expect = [ "hosts.app.runsOn: \"pve2\" is not in hosts" ];
    }
    {
      name = "reference into the wrong section";
      data = set [ "hosts" "vps" "site" ] "dc-net" base;
      expect = [ "hosts.vps.site: \"dc-net\" is not in sites" ];
    }
    {
      name = "invalid id";
      data = set [ "hosts" "Bad_Name" ] {
        kind = "switch";
        site = "home";
        owner = "lab";
        managed = false;
      } base;
      expect = [
        "hosts.Bad_Name: invalid id - lower-case letters, digits and dashes, starting with a letter or digit"
      ];
    }
    {
      name = "duplicates in a list";
      data = set [ "sites" "home" "uplinks" ] [ "fiber-home" "fiber-home" ] base;
      expect = [ "sites.home.uplinks: contains duplicates" ];
    }

    # --- rules between entries -----------------------------------------------
    {
      name = "runsOn on something that is not virtual";
      data = set [ "hosts" "nas" "runsOn" ] "pve" base;
      expect = [ "hosts.nas.runsOn: only kind vm or container runs on another host (kind is nas)" ];
    }
    {
      name = "a VM on something that is not a hypervisor";
      data = set [ "hosts" "app" "runsOn" ] "nas" base;
      expect = [ "hosts.app.runsOn: a vm cannot run on nas (kind nas; allowed: hypervisor)" ];
    }
    {
      name = "runsOn and inside together";
      data = set [ "hosts" "app" "inside" ] "nas" base;
      expect = [ "hosts.app: runsOn and inside exclude each other - a VM is not built into anything" ];
    }
    {
      name = "manages on something that is not a KVM";
      data = set [ "hosts" "nas" "manages" ] [ "app" ] base;
      expect = [ "hosts.nas.manages: only kind kvm manages other hosts (kind is nas)" ];
    }
    {
      name = "a KVM managing itself";
      data = set [ "hosts" "kvmcard" "manages" ] [ "nas" "kvmcard" ] base;
      expect = [ "hosts.kvmcard.manages: a KVM cannot manage itself" ];
    }
    {
      name = "self reference (also a cycle)";
      data = set [ "hosts" "pve" "power" ] "pve" base;
      expect = [
        "hosts.pve.power: cannot point at itself"
        "hosts: runsOn/inside/power form a cycle through pve"
      ];
    }
    {
      name = "dependency cycle";
      data = set [ "hosts" "ups1" "power" ] "pve" base;
      expect = [ "hosts: runsOn/inside/power form a cycle through pve, ups1" ];
    }
    {
      name = "site missing on a standalone host";
      data = del [ "hosts" "vps" "site" ] base;
      expect = [
        "hosts.vps.site: required field missing (only entries with runsOn or inside inherit it)"
        "sites.dc: no host is there"
      ];
    }
    {
      name = "nothing to inherit a site from";
      data = del [ "hosts" "pve" "site" ] base;
      expect = [
        "hosts.app.site: nothing along runsOn/inside has a site to inherit - set one"
        "hosts.pve.site: required field missing (only entries with runsOn or inside inherit it)"
      ];
    }
    {
      name = "explicit site disagrees with the inherited one";
      data = set [ "hosts" "app" "site" ] "dc" base;
      expect = [
        "hosts.app.site: \"dc\" differs from \"home\", the site of pve it is in/on"
        "hosts.app.interfaces.ens18.network: \"lan\" is at site home, the host at dc"
      ];
    }
    {
      name = "site without uplinks";
      data = set [ "sites" "dc" "uplinks" ] [ ] base;
      expect = [
        "sites.dc.uplinks: needs at least one uplink"
        "uplinks.dc-net: not used by any site"
      ];
    }
    {
      name = "unused uplink and owner";
      data = pipe base [
        (set [ "uplinks" "spare" ] { medium = "dsl"; })
        (set [ "owners" "nobody" ] { name = "Nobody"; })
      ];
      expect = [
        "uplinks.spare: not used by any site"
        "owners.nobody: owns no host"
      ];
    }
    {
      name = "inventory and flake disagree";
      data = base;
      configHosts = {
        nixos = [
          "app"
          "nas"
          "vps"
          "pve"
          "ghost"
        ];
        macos = [ ];
      };
      expect = [
        "hosts.ghost: missing - it is a configuration in flake.nix"
        "hosts.pve.managed: must be true - it is a configuration in flake.nix"
        "hosts.laptop.managed: true, but flake.nix has no configuration of that name"
      ];
    }

    # --- OS family -------------------------------------------------------------
    {
      name = "OS family with a version in it";
      data = set [ "hosts" "router" "osFamily" ] "openwrt25" base;
      expect = [ "hosts.router.osFamily: \"openwrt25\" is not one of ${allOsFamilies}" ];
    }
    {
      name = "OS family by hand on a flake configuration";
      data = set [ "hosts" "nas" "osFamily" ] "nixos" base;
      expect = [ "hosts.nas.osFamily: read from flake.nix (nixos) - leave it out" ];
    }
    {
      name = "OS family by hand differs from what the repository configures";
      data = set [ "hosts" "router" "osFamily" ] "glinet" base;
      expect = [
        "hosts.router.osFamily: must be openwrt - the repository configures it as openwrt, the inventory says glinet"
      ];
    }
    {
      name = "OS family missing on a host the repository configures";
      data = del [ "hosts" "router" "osFamily" ] base;
      expect = [
        "hosts.router.osFamily: must be openwrt - the repository configures it as openwrt, the inventory says nothing"
      ];
    }
    {
      name = "the repository configures a host the inventory does not have";
      data = base;
      osFamilyHosts.openwrt = [
        "router"
        "ghost-ap"
      ];
      expect = [ "hosts.ghost-ap: missing - the repository configures it as openwrt" ];
    }
    {
      name = "OS family not known yet: null in the view, listed as pending";
      data = del [ "hosts" "ups1" "osFamily" ] base;
      expect = [ ];
      derived = inv: {
        "ups1.osFamily" = [
          inv.hosts.ups1.osFamily
          null
        ];
        "pending" = [
          inv.pending
          [ "hosts.ups1.osFamily: not filled in yet" ]
        ];
      };
    }

    # --- unlock ----------------------------------------------------------------
    {
      name = "no way to unlock at all";
      data = set [ "hosts" "laptop" "unlock" ] { methods = [ ]; } base;
      expect = [ "hosts.laptop.unlock: no methods and no fallback - nobody can unlock it" ];
    }
    {
      name = "threshold above the number of methods";
      data = set [ "hosts" "nas" "unlock" "threshold" ] 3 base;
      expect = [ "hosts.nas.unlock.threshold: 3 is more than the 2 method(s) given" ];
    }
    {
      name = "threshold without methods";
      data = set [ "hosts" "laptop" "unlock" "threshold" ] 1 base;
      expect = [ "hosts.laptop.unlock.threshold: meaningless without methods" ];
    }
    {
      name = "nbde without Tang servers";
      data = set [ "hosts" "app" "unlock" ] { methods = [ "nbde" ]; } base;
      expect = [ "hosts.app.unlock.tang: required with method nbde" ];
    }
    {
      name = "Tang servers without nbde";
      data = set [ "hosts" "vps" "unlock" ] {
        methods = [ "tpm" ];
        tang = [ "nas" ];
      } base;
      expect = [ "hosts.vps.unlock.tang: only meaningful with method nbde" ];
    }
    {
      name = "own Tang server";
      data = set [ "hosts" "nas" "unlock" "tang" ] [ "nas" ] base;
      expect = [ "hosts.nas.unlock.tang: a host cannot be its own Tang server" ];
    }
    {
      name = "Tang loop: nobody comes up unattended";
      data = set [ "hosts" "vps" "unlock" ] {
        methods = [ "nbde" ];
        tang = [ "nas" ];
      } base;
      expect = [
        "hosts.app.unlock: never unlocks unattended - none of its Tang servers (nas) comes up without a human"
        "hosts.nas.unlock: never unlocks unattended - none of its Tang servers (vps) comes up without a human"
        "hosts.vps.unlock: never unlocks unattended - none of its Tang servers (nas) comes up without a human"
      ];
    }
    {
      name = "Tang server that itself waits for a human";
      data = set [ "hosts" "nas" "unlock" ] {
        methods = [ "nbde" ];
        tang = [ "laptop" ];
      } base;
      expect = [
        "hosts.app.unlock: never unlocks unattended - none of its Tang servers (nas) comes up without a human"
        "hosts.nas.unlock: never unlocks unattended - none of its Tang servers (laptop) comes up without a human"
      ];
    }

    # --- uplinks ---------------------------------------------------------------
    {
      name = "IPv6 prefix length out of range";
      data = set [ "uplinks" "fiber-home" "ipv6PrefixLength" ] 129 base;
      expect = [ "uplinks.fiber-home.ipv6PrefixLength: must be at most 128, got 129" ];
    }
    {
      name = "IPv6 details without IPv6";
      data = set [ "uplinks" "fiber-home" "ipv6" ] false base;
      expect = [
        "uplinks.fiber-home.ipv6PrefixLength: only meaningful with ipv6 = true"
        "uplinks.fiber-home.ipv6Static: only meaningful with ipv6 = true"
      ];
    }

    # --- hardware --------------------------------------------------------------
    {
      name = "hardware fields on a VM";
      data = pipe base [
        (set [ "hosts" "vps" "serial" ] "VPS0001")
        (set [ "hosts" "vps" "vendor" ] "Example Hosting")
      ];
      expect = [
        "hosts.vps.vendor: a vm has no hardware of its own - only model (the plan) applies"
        "hosts.vps.serial: a vm has no hardware of its own - only model (the plan) applies"
      ];
    }
    {
      name = "a VM may have a model (its plan)";
      data = set [ "hosts" "vps" "model" ] "VPS M" base;
      expect = [ ];
    }
    {
      name = "the same serial twice";
      data = set [ "hosts" "pve" "serial" ] "NAS0001" base;
      expect = [ "hosts.pve.serial: NAS0001 is also the serial of hosts.nas" ];
    }

    # --- SSH host keys ---------------------------------------------------------
    {
      name = "SSH key in the wrong format";
      data = set [ "hosts" "nas" "sshHostKeys" ] [ "AAAAC3NzaC1lZDI1NTE5AAAAINas" ] base;
      expect = [
        "hosts.nas.sshHostKeys[0]: \"AAAAC3NzaC1lZDI1NTE5AAAAINas\" is not an OpenSSH public key \"<type> <base64>\" without comment"
      ];
    }
    {
      name = "SSH key with a comment";
      data = set [ "hosts" "nas" "sshHostKeys" ] [ "${keys.nas} root@nas" ] base;
      expect = [
        "hosts.nas.sshHostKeys[0]: \"${keys.nas} root@nas\" is not an OpenSSH public key \"<type> <base64>\" without comment"
      ];
    }
    {
      name = "SSH key data of another type";
      data = set [ "hosts" "vps" "sshHostKeys" ] [ "ssh-rsa AAAAC3NzaC1lZDI1NTE5AAAAIVps" ] base;
      expect = [ "hosts.vps.sshHostKeys[0]: the key data is not a ssh-rsa key" ];
    }
    {
      name = "the same SSH key on two hosts";
      data = set [ "hosts" "router" "sshHostKeys" ] [ keys.nas ] base;
      expect = [
        "hosts.router.sshHostKeys[0]: same key as hosts.nas.sshHostKeys[0] - a cloned machine that kept its host key?"
      ];
    }

    # --- interfaces ------------------------------------------------------------
    {
      name = "MAC in the wrong format";
      data = set [ "hosts" "nas" "interfaces" "eno1" "mac" ] "52-54-00-12-34-56" base;
      expect = [
        "hosts.nas.interfaces.eno1.mac: \"52-54-00-12-34-56\" is not a lower-case MAC address like aa:bb:cc:dd:ee:ff"
      ];
    }
    {
      name = "invalid interface name";
      data = set [ "hosts" "nas" "interfaces" "-x" ] { } base;
      expect = [ "hosts.nas.interfaces.-x: invalid name" ];
    }
    {
      name = "link-local neither a mode nor fe80::";
      data = set [ "hosts" "nas" "interfaces" "eno1.20" "linkLocal" ] "2001:db8::1" base;
      expect = [
        "hosts.nas.interfaces.eno1.20.linkLocal: \"2001:db8::1\" is not eui64, stable-privacy, random or an fe80:: address"
      ];
    }
    {
      name = "the same MAC twice";
      data = set [ "hosts" "app" "interfaces" "ens18" "macLocal" ] true (
        set [ "hosts" "app" "interfaces" "ens18" "mac" ] "52:54:00:12:34:56" base
      );
      expect = [
        "hosts.nas.interfaces.eno1.mac: 52:54:00:12:34:56 is also at hosts.app.interfaces.ens18"
      ];
    }
    {
      name = "multicast MAC";
      data = set [ "hosts" "laptop" "interfaces" "wlan0" "macLocal" ] false (
        set [ "hosts" "laptop" "interfaces" "wlan0" "mac" ] "01:00:5e:00:00:01" base
      );
      expect = [ "hosts.laptop.interfaces.wlan0.mac: 01:00:5e:00:00:01 is a multicast address" ];
    }
    {
      name = "locally administered MAC without macLocal";
      data = set [ "hosts" "nas" "interfaces" "eno1" "macLocal" ] false base;
      expect = [
        "hosts.nas.interfaces.eno1.mac: 52:54:00:12:34:56 is locally administered - set macLocal if that is expected, a private (random) address does not belong here"
      ];
    }
    {
      name = "macLocal on a globally administered MAC";
      data = set [ "hosts" "app" "interfaces" "ens18" "macLocal" ] true base;
      expect = [ "hosts.app.interfaces.ens18.macLocal: bc:24:11:aa:bb:cc is not locally administered" ];
    }
    {
      name = "eui64 from a private Wi-Fi MAC";
      data = set [ "hosts" "laptop" "interfaces" "wlan0" "linkLocal" ] "eui64" base;
      expect = [
        "hosts.laptop.interfaces.wlan0.linkLocal: eui64 from a locally administered Wi-Fi MAC (aa:bb:cc:dd:ee:02) - most likely a private (random) address, the link-local address would not be stable"
      ];
    }
    {
      name = "eui64 without a MAC";
      data = set [ "hosts" "router" "interfaces" "lan" "linkLocal" ] "eui64" base;
      expect = [ "hosts.router.interfaces.lan.linkLocal: eui64 needs mac" ];
    }
    {
      name = "speed not a link speed";
      data = set [ "hosts" "nas" "interfaces" "eno1" "speed" ] 2400 base;
      expect = [
        "hosts.nas.interfaces.eno1.speed: 2400 is not one of 10, 100, 1000, 2500, 5000, 10000, 25000, 40000, 100000"
      ];
    }
    {
      name = "link fields on a Wi-Fi interface";
      data = set [ "hosts" "laptop" "interfaces" "wlan0" "speed" ] 1000 base;
      expect = [ "hosts.laptop.interfaces.wlan0.speed: only with medium ethernet" ];
    }
    {
      name = "wifiStandard on ethernet";
      data = set [ "hosts" "nas" "interfaces" "eno1" "wifiStandard" ] "wifi6" base;
      expect = [ "hosts.nas.interfaces.eno1.wifiStandard: only with medium wifi" ];
    }
    {
      name = "speed beyond the connector";
      data = set [ "hosts" "nas" "interfaces" "eno1" "connector" ] "sfp" base;
      expect = [
        "hosts.nas.interfaces.eno1.speed: 10000 is more than sfp carries (1000)"
      ];
    }
    {
      name = "speed beyond the transceiver";
      data = set [ "hosts" "nas" "interfaces" "eno1" "module" ] {
        kind = "mm";
        standard = "1000base-sx";
      } base;
      expect = [
        "hosts.nas.interfaces.eno1.speed: 10000 is more than 1000base-sx carries (1000)"
      ];
    }
    {
      name = "module in an RJ45 port";
      data = set [ "hosts" "nas" "interfaces" "eno1" "connector" ] "rj45" base;
      expect = [ "hosts.nas.interfaces.eno1.module: rj45 has no cage" ];
    }
    {
      name = "module without a connector";
      data = del [ "hosts" "nas" "interfaces" "eno1" "connector" ] base;
      expect = [ "hosts.nas.interfaces.eno1.module: needs connector" ];
    }
    # --- cable peers -----------------------------------------------------------
    {
      name = "cable between two interfaces: the slower end is the expected speed";
      data = cabled;
      expect = [ ];
      derived = inv: {
        "router.lan peer" = [
          inv.hosts.router.interfaces.lan.peer
          {
            host = "nas";
            interface = "eno1";
          }
        ];
        "router.lan expectedSpeed (1G port, 10G port)" = [
          inv.hosts.router.interfaces.lan.expectedSpeed
          1000
        ];
        "nas.eno1 expectedSpeed (the same link from the other end)" = [
          inv.hosts.nas.interfaces.eno1.expectedSpeed
          1000
        ];
        "an interface without a peer has none" = [
          inv.hosts.app.interfaces.ens18.expectedSpeed
          null
        ];
      };
    }
    {
      name = "cable to an end without a speed: no expected speed";
      data = del [ "hosts" "router" "interfaces" "lan" "speed" ] cabled;
      expect = [ ];
      derived = inv: {
        "nas.eno1 expectedSpeed" = [
          inv.hosts.nas.interfaces.eno1.expectedSpeed
          null
        ];
      };
    }
    {
      name = "peer without a peer back";
      data = del [ "hosts" "nas" "interfaces" "eno1" "peer" ] cabled;
      expect = [
        "hosts.router.interfaces.lan.peer: hosts.nas.interfaces.eno1 has no peer back"
      ];
    }
    {
      name = "peer that points elsewhere";
      data = set [ "hosts" "nas" "interfaces" "eno1" "peer" ] {
        host = "app";
        interface = "ens18";
      } cabled;
      expect = [
        "hosts.nas.interfaces.eno1.peer: hosts.app.interfaces.ens18 has no peer back"
        "hosts.router.interfaces.lan.peer: hosts.nas.interfaces.eno1.peer points at hosts.app.interfaces.ens18, not back here"
      ];
    }
    {
      name = "peer on an interface that does not exist";
      data = set [ "hosts" "router" "interfaces" "lan" "peer" "interface" ] "eth9" cabled;
      expect = [
        "hosts.nas.interfaces.eno1.peer: hosts.router.interfaces.lan.peer points at hosts.nas.interfaces.eth9, not back here"
        "hosts.router.interfaces.lan.peer: nas has no interface eth9"
      ];
    }
    {
      name = "an interface as its own peer";
      data = set [ "hosts" "router" "interfaces" "lan" "peer" ] {
        host = "router";
        interface = "lan";
      } (del [ "hosts" "nas" "interfaces" "eno1" "peer" ] cabled);
      expect = [ "hosts.router.interfaces.lan.peer: an interface is not its own peer" ];
    }
    {
      name = "peer on a Wi-Fi interface";
      data = set [ "hosts" "laptop" "interfaces" "wlan0" "peer" ] {
        host = "nas";
        interface = "eno1";
      } cabled;
      expect = [
        "hosts.laptop.interfaces.wlan0.peer: only with medium ethernet"
        "hosts.laptop.interfaces.wlan0.peer: hosts.nas.interfaces.eno1.peer points at hosts.router.interfaces.lan, not back here"
      ];
    }
    {
      name = "module kind against its standard";
      data = set [ "hosts" "nas" "interfaces" "eno1" "module" "kind" ] "sm" base;
      expect = [
        "hosts.nas.interfaces.eno1.module.kind: sm does not match 10gbase-sr (mm)"
      ];
    }
    {
      name = "a standard on a DAC";
      data = set [ "hosts" "nas" "interfaces" "eno1" "module" "kind" ] "dac" base;
      expect = [
        "hosts.nas.interfaces.eno1.module.standard: not with kind dac - a fixed cable has none"
      ];
    }
    {
      name = "1000base-lx over multimode";
      data = set [ "hosts" "nas" "interfaces" "eno1" ] {
        mac = "52:54:00:12:34:56";
        macLocal = true;
        medium = "ethernet";
        speed = 1000;
        connector = "sfp";
        module = {
          kind = "mm";
          standard = "1000base-lx";
        };
        network = "lan";
        ipv4 = {
          mode = "reserved";
          address = "192.0.2.10";
        };
      } base;
      expect = [ ];
    }
    {
      name = "interface in a network at another site";
      data = set [ "hosts" "vps" "interfaces" "eth0" "network" ] "lan" base;
      expect = [ "hosts.vps.interfaces.eth0.network: \"lan\" is at site home, the host at dc" ];
    }
    {
      name = "ipv4 without a network";
      data = del [ "hosts" "laptop" "interfaces" "wlan0" "network" ] base;
      expect = [ "hosts.laptop.interfaces.wlan0.ipv4: needs network" ];
    }
    {
      name = "reserved without an address";
      data = del [ "hosts" "nas" "interfaces" "eno1" "ipv4" "address" ] base;
      expect = [ "hosts.nas.interfaces.eno1.ipv4.address: required with mode reserved" ];
    }
    {
      name = "dhcp with an address";
      data = set [ "hosts" "laptop" "interfaces" "wlan0" "ipv4" "address" ] "192.0.2.50" base;
      expect = [
        "hosts.laptop.interfaces.wlan0.ipv4.address: not with mode dhcp - that lease is dynamic"
      ];
    }
    {
      name = "reserved without a MAC";
      data = del [ "hosts" "app" "interfaces" "ens18" "mac" ] base;
      expect = [ "hosts.app.interfaces.ens18.mac: required for a reserved lease" ];
    }
    {
      name = "reserved in a network without DHCP server";
      data = set [ "hosts" "nas" "interfaces" "eno1.20" ] {
        network = "iot";
        mac = "52:54:00:12:34:57";
        macLocal = true;
        ipv4 = {
          mode = "reserved";
          address = "198.51.100.5";
        };
      } base;
      expect = [ "hosts.nas.interfaces.eno1.20.ipv4: reserved, but network iot has no dhcpServer" ];
    }
    {
      name = "address outside the network";
      data = set [ "hosts" "nas" "interfaces" "eno1" "ipv4" "address" ] "198.51.100.10" base;
      expect = [
        "hosts.nas.interfaces.eno1.ipv4.address: 198.51.100.10 is outside 192.0.2.0/24 of network lan"
      ];
    }
    {
      name = "broadcast address";
      data = set [ "hosts" "nas" "interfaces" "eno1" "ipv4" "address" ] "192.0.2.255" base;
      expect = [
        "hosts.nas.interfaces.eno1.ipv4.address: 192.0.2.255 is the network or broadcast address of 192.0.2.0/24"
      ];
    }
    {
      name = "static address inside the DHCP pool";
      data = set [ "hosts" "router" "interfaces" "lan" "ipv4" "address" ] "192.0.2.150" base;
      expect = [
        "hosts.router.interfaces.lan.ipv4.address: 192.0.2.150 is static but inside the DHCP pool of network lan"
      ];
    }
    {
      name = "address in a network without prefix";
      data = set [ "hosts" "vps" "interfaces" "eth0" ] {
        network = "dcnet";
        ipv4 = {
          mode = "static";
          address = "203.0.113.5";
        };
      } base;
      expect = [
        "hosts.vps.interfaces.eth0.ipv4.address: network dcnet has no ipv4 prefix to check it against"
      ];
    }
    {
      name = "the same address twice in a network";
      data = set [ "hosts" "app" "interfaces" "ens18" "ipv4" "address" ] "192.0.2.10" base;
      expect = [
        "hosts.nas.interfaces.eno1.ipv4.address: 192.0.2.10 is also at hosts.app.interfaces.ens18"
      ];
    }

    # --- networks --------------------------------------------------------------
    {
      name = "prefix in the wrong format";
      data = set [ "networks" "lan" "ipv4" ] "192.0.2.0" base;
      expect = [ "networks.lan.ipv4: \"192.0.2.0\" is not an IPv4 prefix like 192.0.2.0/24" ];
    }
    {
      name = "VLAN id out of range";
      data = set [ "networks" "iot" "vlan" ] 4095 base;
      expect = [ "networks.iot.vlan: must be at most 4094, got 4095" ];
    }
    {
      name = "the same VLAN twice at one site";
      data = set [ "networks" "lan" "vlan" ] 20 base;
      expect = [ "networks.lan.vlan: 20 is also used by networks.iot at site home" ];
    }
    {
      name = "subnet id beyond the delegated prefix";
      data = set [ "networks" "lan" "ipv6SubnetId" ] 256 base;
      expect = [
        "networks.lan.ipv6SubnetId: 256 does not fit the /56 that uplink fiber-home delegates (0 to 255)"
      ];
    }
    {
      name = "the same subnet id twice at one site";
      data = set [ "networks" "iot" "ipv6SubnetId" ] 192 base;
      expect = [ "networks.lan.ipv6SubnetId: 192 is also used by networks.iot at site home" ];
    }
    {
      name = "site ULA that is not a /48 in fd00::/8";
      data = set [ "sites" "home" "ipv6Ula" ] "fc00:1:2::/48" base;
      expect = [
        "sites.home.ipv6Ula: \"fc00:1:2::/48\" is not a ULA /48 like fd12:3456:789a::/48"
      ];
    }
    {
      name = "prefix with host bits";
      data = set [ "networks" "iot" "ipv4" ] "198.51.100.7/24" base;
      expect = [
        "networks.iot.ipv4: 198.51.100.7/24 has host bits set - the network is 198.51.100.0/24"
      ];
    }
    {
      name = "overlay prefix with host bits";
      data = set [ "overlays" "mesh" ] {
        name = "Mesh";
        ipv4 = "100.64.0.1/10";
      } base;
      expect = [
        "overlays.mesh.ipv4: 100.64.0.1/10 has host bits set - the network is 100.64.0.0/10"
      ];
    }
    {
      name = "DHCP pool backwards and outside";
      data = set [ "networks" "lan" "dhcpPool" ] {
        start = "192.0.2.200";
        end = "203.0.113.50";
      } base;
      expect = [ "networks.lan.dhcpPool.end: 203.0.113.50 is outside 192.0.2.0/24" ];
    }
    {
      name = "DHCP pool start after end";
      data = set [ "networks" "lan" "dhcpPool" ] {
        start = "192.0.2.200";
        end = "192.0.2.100";
      } base;
      expect = [ "networks.lan.dhcpPool: start 192.0.2.200 is after end 192.0.2.100" ];
    }
    {
      name = "pool and reservations without a DHCP server";
      data = del [ "networks" "lan" "dhcpServer" ] base;
      expect = [
        "hosts.app.interfaces.ens18.ipv4: reserved, but network lan has no dhcpServer"
        "hosts.nas.interfaces.eno1.ipv4: reserved, but network lan has no dhcpServer"
        "networks.lan.dhcpPool: needs dhcpServer"
      ];
    }
    {
      name = "DHCP server without an interface in the network";
      data = set [ "networks" "lan" "dhcpServer" ] "pve" base;
      expect = [ "networks.lan.dhcpServer: pve has no interface in this network" ];
    }
    {
      name = "DHCP server at another site";
      data = set [ "networks" "lan" "dhcpServer" ] "vps" base;
      expect = [
        "networks.lan.dhcpServer: vps is at site dc, the network at home"
        "networks.lan.dhcpServer: vps has no interface in this network"
      ];
    }
    # --- services, providers, contracts --------------------------------------
    {
      name = "services, providers and contracts: derived view";
      data = base;
      expect = [ ];
      derived = inv: {
        "docs.requires (via counts)" = [
          inv.services.docs.requires
          [ "proxy" ]
        ];
        "docs.upstreamHosts (own hosts, what they run on, the proxy's host)" = [
          inv.services.docs.upstreamHosts
          [
            "app"
            "nas"
            "pve"
            "ups1"
            "vps"
          ]
        ];
        "notes.upstream" = [
          inv.services.notes.upstream
          [ "auth" ]
        ];
        "auth.neededBy / usedBy" = [
          [
            inv.services.auth.neededBy
            inv.services.auth.usedBy
          ]
          [
            [ "notes" ]
            [ "docs" ]
          ]
        ];
        "proxy.neededBy (through via)" = [
          inv.services.proxy.neededBy
          [ "docs" ]
        ];
        "notes.backup offsite (pgdump stays, restic to another host leaves)" = [
          (map (b: b.offsite) inv.services.notes.backup)
          [
            false
            true
          ]
        ];
        "notes.offsiteBackup" = [
          inv.services.notes.offsiteBackup
          true
        ];
        "docs.sites (from its hosts)" = [
          inv.services.docs.sites
          [ "home" ]
        ];
        "mail.external / sites" = [
          [
            inv.services.mail.external
            inv.services.mail.sites
          ]
          [
            true
            [ ]
          ]
        ];
        "notes.criticality default" = [
          inv.services.notes.criticality
          "service"
        ];
        "docs.endpoints defaults" = [
          inv.services.docs.endpoints
          [
            {
              fqdn = "docs.example.org";
              exposure = "proxy";
              via = "proxy";
              port = null;
              note = null;
            }
          ]
        ];
        "hosts.vps.services / contracts" = [
          [
            inv.hosts.vps.services
            inv.hosts.vps.contracts
          ]
          [
            [
              "auth"
              "proxy"
            ]
            [
              "vps-plan"
              "vps-ipv4"
            ]
          ]
        ];
        "hosts.nas.services" = [
          inv.hosts.nas.services
          [
            "docs"
            "storage"
          ]
        ];
        "providers.hoster" = [
          {
            inherit (inv.providers.hoster)
              sites
              uplinks
              contracts
              monthly
              ;
          }
          {
            sites = [ "dc" ];
            uplinks = [ "dc-net" ];
            contracts = [
              "vps-ipv4"
              "vps-plan"
            ];
            monthly.EUR = 1150;
          }
        ];
        "providers.hoster.affects (everything on vps, and what needs it)" = [
          inv.providers.hoster.affects
          [
            "auth"
            "docs"
            "notes"
            "proxy"
          ]
        ];
        "providers.isp.affects (home has a backup line of another provider)" = [
          inv.providers.isp.affects
          [ ]
        ];
        "providers.mail (services, degrades auth, affects nothing)" = [
          {
            inherit (inv.providers.mail) services affects degrades;
          }
          {
            services = [ "mail" ];
            affects = [ ];
            degrades = [ "auth" ];
          }
        ];
        "contracts.vps-plan monthly / covers" = [
          {
            inherit (inv.contracts.vps-plan) monthly covers;
          }
          {
            monthly = 1000;
            covers = {
              hosts = [ "vps" ];
              uplinks = [ ];
              services = [ ];
            };
          }
        ];
        "costs.monthly (per currency)" = [
          inv.costs.monthly
          {
            EUR = 6145;
            USD = 200;
          }
        ];
        "costs.byMonth January and March (yearly amounts in their dueMonth)" = [
          [
            (lib.elemAt inv.costs.byMonth 0)
            (lib.elemAt inv.costs.byMonth 2)
          ]
          [
            { EUR = 5145; }
            {
              EUR = 17145;
              USD = 2400;
            }
          ]
        ];
        "gaps (storage only snapshots locally; mail is external)" = [
          inv.gaps
          [ "services.storage: stateful, but no backup leaves its host (only btrbk)" ]
        ];
      };
    }
    {
      name = "provider: a site's only line takes the site's hosts with it";
      data = set [ "sites" "home" "uplinks" ] [ "fiber-home" ] (del [ "uplinks" "lte-backup" ] base);
      expect = [ ];
      derived = inv: {
        "providers.isp.affects (everything at home, and what needs it)" = [
          inv.providers.isp.affects
          [
            "docs"
            "notes"
            "storage"
          ]
        ];
      };
    }
    {
      name = "contract without cost is pending, one nobody holds is a gap";
      data = pipe base [
        (set [ "contracts" "spare" ] { provider = "hoster"; })
      ];
      expect = [ ];
      derived = inv: {
        "pending" = [
          inv.pending
          [ "contracts.spare.cost: not filled in yet" ]
        ];
        "gaps" = [
          (lib.last inv.gaps)
          "contracts.spare: nothing refers to it - still needed?"
        ];
        "spare.monthly" = [
          inv.contracts.spare.monthly
          null
        ];
      };
    }
    {
      name = "service: neither hosts nor provider, then both";
      data = pipe base [
        (del [
          "services"
          "notes"
          "hosts"
        ])
        (set [ "services" "storage" "provider" ] "hoster")
      ];
      expect = [
        "services.notes: needs hosts (it runs in the lab) or provider (it is bought from outside)"
        "services.storage: hosts and provider exclude each other"
      ];
    }
    {
      name = "service: empty hosts, package with version, package on an unmanaged host";
      data = pipe base [
        (set [ "services" "notes" "hosts" ] [ ])
        (set [ "services" "auth" "version" ] "1.0")
        (set [ "services" "proxy" "hosts" ] [ "router" ])
      ];
      expect = [
        "services.auth.version: not with package - the version is read from it"
        "services.notes.hosts: needs at least one host"
        "services.proxy.package: router is not managed - there is no configuration to read it from"
      ];
    }
    {
      name = "service: package without hosts";
      data = pipe base [
        (set [ "services" "mail" "package" ] "services.mail.package")
      ];
      expect = [ "services.mail.package: only for a service on managed hosts" ];
    }
    {
      name = "service: core on an intermittent host";
      data = set [ "services" "proxy" "hosts" ] [ "laptop" ] base;
      expect = [
        "services.proxy: a core service cannot run on laptop (availability intermittent) - make it lab or move it"
      ];
    }
    {
      name = "service: a lab service on an intermittent host is fine";
      data = set [ "services" "docs" "hosts" ] [ "laptop" ] base;
      expect = [ ];
    }
    {
      name = "service: dependencies on itself, twice, on something less critical";
      data = pipe base [
        (set [ "services" "notes" "dependsOn" ] [ "notes" "auth" ])
        (set [ "services" "notes" "uses" ] [ "notes" "auth" ])
        (set [ "services" "auth" "dependsOn" ] [ "docs" ])
      ];
      expect = [
        "services.auth.dependsOn: docs is lab, less critical than this core service - raise it or move it to uses"
        "services.notes.dependsOn: cannot point at itself"
        "services.notes.uses: cannot point at itself"
        "services.notes.uses: notes is already in dependsOn"
        "services.notes.uses: auth is already in dependsOn"
        "services: dependsOn/via form a cycle through notes"
      ];
    }
    {
      name = "service: dependsOn and via form a cycle";
      data = pipe base [
        (set [ "services" "proxy" "dependsOn" ] [ "notes" ])
        (set [ "services" "notes" "criticality" ] "core")
        (set
          [ "services" "notes" "endpoints" ]
          [
            {
              fqdn = "notes.example.org";
              exposure = "proxy";
              via = "proxy";
            }
          ]
        )
      ];
      expect = [ "services: dependsOn/via form a cycle through notes, proxy" ];
    }
    {
      name = "service: endpoints - via missing, via on loopback, via itself, same name twice";
      data = pipe base [
        (set
          [ "services" "notes" "endpoints" ]
          [
            {
              fqdn = "notes.example.org";
              exposure = "proxy";
            }
            {
              fqdn = "auth.example.org";
              exposure = "loopback";
              via = "proxy";
            }
          ]
        )
        (set
          [ "services" "proxy" "endpoints" ]
          [
            {
              fqdn = "proxy.example.org";
              exposure = "mesh";
              via = "proxy";
            }
          ]
        )
      ];
      expect = [
        "services.notes.endpoints[0].via: required with exposure proxy"
        "services.notes.endpoints[1].via: not with exposure loopback"
        "services.proxy.endpoints[0].via: cannot point at itself"
        "services: dependsOn/via form a cycle through proxy"
        "services.notes.endpoints[1].fqdn: auth.example.org is also at services.auth.endpoints[0]"
      ];
    }
    {
      name = "service: endpoints - same name on another port is fine, on the same port it is not";
      data =
        set
          [ "services" "storage" "endpoints" ]
          [
            {
              fqdn = "s3.example.org";
              exposure = "lan";
              port = 3900;
            }
            {
              fqdn = "s3.example.org";
              exposure = "lan";
              port = 3902;
            }
            {
              fqdn = "s3.example.org";
              exposure = "mesh";
              port = 3900;
            }
          ]
          base;
      expect = [
        "services.storage.endpoints[2].fqdn: s3.example.org is also at services.storage.endpoints[0]"
      ];
    }
    {
      name = "service: endpoint name is checked as a domain";
      data =
        set
          [ "services" "proxy" "endpoints" ]
          [
            {
              fqdn = "Proxy.example.org";
              exposure = "public";
            }
          ]
          base;
      expect = [
        "services.proxy.endpoints[0].fqdn: \"Proxy.example.org\" is not a lower-case domain name like cloud.example.org"
      ];
    }
    {
      name = "service: backups - stateless, to missing, to on a local method, to itself, to a stateless target";
      data = pipe base [
        (set [ "services" "proxy" "backup" ] [ { method = "pgdump"; } ])
        (set
          [ "services" "notes" "backup" ]
          [
            { method = "restic"; }
            {
              method = "btrbk";
              to = "storage";
            }
            {
              method = "arq";
              to = "notes";
            }
            {
              method = "restic";
              to = "docs";
            }
            # Both fine: ha-backup may stay local or copy elsewhere.
            { method = "ha-backup"; }
            {
              method = "ha-backup";
              to = "storage";
              interval = "daily";
              keep.last = 1;
            }
            {
              method = "ha-backup";
              keep = { };
            }
            # Fine: never pruned.
            {
              method = "ha-backup";
              keep.all = true;
            }
            {
              method = "ha-backup";
              keep.all = false;
            }
            {
              method = "ha-backup";
              keep = {
                all = true;
                daily = 7;
              };
            }
          ]
        )
      ];
      expect = [
        "services.notes.backup[0].to: required with method restic"
        "services.notes.backup[1].to: only with restic, arq or ha-backup - btrbk stays where the data is"
        "services.notes.backup[2].to: cannot point at itself"
        "services.notes.backup[3].to: docs is stateless - a backup target keeps data"
        "services.notes.backup[6].keep: empty - leave it out instead"
        "services.notes.backup[8].keep.all: only true - leave it out instead"
        "services.notes.backup[9].keep.all: not together with last, daily, weekly or monthly"
        "services.proxy.backup: a stateless service has nothing to back up"
      ];
    }
    {
      name = "contracts: on a lab service, with the wrong provider";
      data = pipe base [
        (set [ "services" "notes" "contracts" ] [ "vps-plan" ])
        (set [ "services" "mail" "contracts" ] [ "vps-plan" ])
        (set [ "hosts" "vps" "contracts" ] [ "isp-fiber" ])
        (set [ "uplinks" "dc-net" "contracts" ] [ "isp-fiber" ])
        (set [ "uplinks" "lte-backup" "contracts" ] [ "isp-fiber" ])
      ];
      expect = [
        "services.notes.contracts: only for a service bought from outside - the hosts carry their own"
        "hosts.vps.contracts: isp-fiber is with isp, the site dc with hoster"
        "uplinks.dc-net.contracts: isp-fiber is with isp, the line with hoster"
        "services.mail.contracts: vps-plan is with hoster, the service with mail"
        "uplinks.lte-backup.contracts: isp-fiber is with isp, but the line names no provider"
      ];
    }
    {
      name = "contracts: dueMonth, renews before since";
      data = pipe base [
        (del [
          "contracts"
          "vps-plan"
          "cost"
          "dueMonth"
        ])
        (set [ "contracts" "vps-ipv4" "cost" "dueMonth" ] 5)
        (set [ "contracts" "vps-plan" "renews" ] "2024-12-31")
      ];
      expect = [
        "contracts.vps-ipv4.cost.dueMonth: only with period year"
        "contracts.vps-plan.cost.dueMonth: required with period year - the month it is charged in"
        "contracts.vps-plan.renews: 2024-12-31 is before since 2025-03-01"
      ];
    }
    {
      name = "contracts: amounts are whole cents, dates are dates";
      data = pipe base [
        (set [ "contracts" "vps-ipv4" "cost" "amount" ] 1.5)
        (set [ "contracts" "vps-plan" "since" ] "1.3.2025")
      ];
      expect = [
        "contracts.vps-ipv4.cost.amount: expected a whole number, got 1.5"
        "contracts.vps-plan.since: \"1.3.2025\" is not a date like 2026-10-22"
      ];
    }
    {
      name = "providers: unknown reference, unused provider";
      data = pipe base [
        (set [ "providers" "spare" ] { name = "Nobody"; })
      ];
      expect = [ "providers.spare: nothing refers to it (site, uplink, service or contract)" ];
    }
    {
      name = "providers: a line naming one that does not exist";
      data = set [ "uplinks" "fiber-home" "provider" ] "nope" base;
      expect = [ "uplinks.fiber-home.provider: \"nope\" is not in providers" ];
    }
    # --- the example ------------------------------------------------------------
    # examples/inventory.json is the README's starting point (and shown in
    # consumers' docs); it has to stay a valid inventory.
    {
      name = "examples/inventory.json is valid";
      data = lib.importJSON ../examples/inventory.json;
      configHosts = null;
      expect = [ ];
      derived = inv: {
        "gaps (the page explains the storage one)" = [
          inv.gaps
          [ "services.storage: stateful, but no backup leaves its host (only btrbk)" ]
        ];
        "pending (nothing)" = [
          inv.pending
          [ ]
        ];
      };
    }
    # --- placeholder MAC -------------------------------------------------------
    {
      name = "placeholder MAC: kept out of the derived view, listed as pending";
      data = set [ "hosts" "app" "interfaces" "ens18" "mac" ] "aa:bb:cc:dd:ee:ff" base;
      expect = [ ];
      derived = inv: {
        "app.ens18.mac" = [
          inv.hosts.app.interfaces.ens18.mac
          null
        ];
        "networks.lan.reservations (app left out)" = [
          (map (r: r.host) inv.networks.lan.reservations)
          [ "nas" ]
        ];
        "networks.lan.interfaces mac" = [
          (map (e: e.mac) (lib.filter (e: e.host == "app") inv.networks.lan.interfaces))
          [ null ]
        ];
        "pending" = [
          inv.pending
          [ "hosts.app.interfaces.ens18.mac: placeholder aa:bb:cc:dd:ee:ff - look up the real address" ]
        ];
      };
    }
    {
      name = "base inventory has nothing pending";
      data = base;
      expect = [ ];
      derived = inv: {
        "pending" = [
          inv.pending
          [ ]
        ];
      };
    }
    {
      name = "placeholder MAC: no eui64 link-local from it";
      data = set [ "hosts" "nas" "interfaces" "eno1" "mac" ] "aa:bb:cc:dd:ee:ff" base;
      expect = [
        "hosts.nas.interfaces.eno1.linkLocal: eui64 needs the real mac, not the placeholder aa:bb:cc:dd:ee:ff"
      ];
    }
    # --- the consumer's fields and rules (extraSpec, extraRules, docsUrl) -------
    {
      name = "extraSpec: a host field of the consumer's is validated and passed through";
      args.extraSpec.hosts.rack = with types; field (t.intRange 1 42) "Height unit in the rack.";
      data = set [ "hosts" "nas" "rack" ] 12 base;
      expect = [ ];
      derived = inv: {
        "hosts.nas.rack" = [
          inv.hosts.nas.rack
          12
        ];
        "in the JSON Schema" = [
          inv.jsonSchema.properties.hosts.additionalProperties.properties.rack.description
          "Height unit in the rack."
        ];
      };
    }
    {
      name = "extraSpec: a wrong value in a field of the consumer's";
      args.extraSpec.hosts.rack = with types; field (t.intRange 1 42) "Height unit in the rack.";
      data = set [ "hosts" "nas" "rack" ] 50 base;
      expect = [ "hosts.nas.rack: must be at most 42, got 50" ];
    }
    {
      name = "extraSpec: a field of the same name replaces the built-in one";
      args.extraSpec.hosts.note = with types; field t.str "Free text, as the consumer words it.";
      data = base;
      expect = [ ];
      derived = inv: {
        "note's description" = [
          inv.jsonSchema.properties.hosts.additionalProperties.properties.note.description
          "Free text, as the consumer words it."
        ];
      };
    }
    {
      name = "extraSpec: a section of the consumer's, with a reference into it";
      args.extraSpec = with types; {
        racks.name = required (field t.str "Display name.");
        hosts.rack = field (t.ref "racks") "The rack it is mounted in.";
      };
      data = pipe base [
        (set [ "racks" ] { main.name = "Main rack"; })
        (set [ "hosts" "nas" "rack" ] "main")
      ];
      expect = [ ];
      derived = inv: {
        "racks as written" = [
          inv.racks
          { main.name = "Main rack"; }
        ];
        "hosts.nas.rack" = [
          inv.hosts.nas.rack
          "main"
        ];
      };
    }
    {
      name = "extraSpec: a reference to a rack that does not exist";
      args.extraSpec = with types; {
        racks.name = required (field t.str "Display name.");
        hosts.rack = field (t.ref "racks") "The rack it is mounted in.";
      };
      data = pipe base [
        (set [ "racks" ] { main.name = "Main rack"; })
        (set [ "hosts" "nas" "rack" ] "attic")
      ];
      expect = [ "hosts.nas.rack: \"attic\" is not in racks" ];
    }
    {
      name = "extraSpec: a section of the consumer's is required like the others";
      args.extraSpec = with types; {
        racks.name = required (field t.str "Display name.");
      };
      data = base;
      expect = [ "racks: required top-level key missing" ];
    }
    {
      name = "extraRules: an error of the consumer's, from the derived view";
      # app has no site of its own: the derived view inherits it from pve.
      args.extraRules =
        { inventory, ... }:
        lib.optional (
          inventory.hosts.app.site == "home"
        ) "hosts.app: must not be at ${inventory.hosts.app.site}";
      data = base;
      expect = [ "hosts.app: must not be at home" ];
    }
    {
      name = "extraRules: reported after the built-in rules";
      args.extraRules = { data, ... }: [
        "consumer: ${toString (builtins.length (builtins.attrNames data.owners))} owners"
      ];
      data = set [ "hosts" "kvmcard" "manages" ] [ "nas" "kvmcard" ] base;
      expect = [
        "hosts.kvmcard.manages: a KVM cannot manage itself"
        "consumer: 2 owners"
      ];
    }
    {
      name = "extraRules: not run while the structure is broken";
      args.extraRules = _: [ "consumer rule ran" ];
      data = set [ "hosts" "vps" "critcality" ] "core" base;
      expect = [
        "hosts.vps.critcality: unknown field (known: availability, contracts, criticality, description, inside, interfaces, kind, managed, manages, model, note, osFamily, owner, power, productId, runsOn, serial, site, sshHostKeys, unlock, vendor)"
      ];
    }
    {
      name = "docsUrl: the diagram links only with it";
      args.docsUrl = "https://docs.example/inventory/";
      data = base;
      expect = [ ];
      derived = inv: {
        "a section's head links to its anchor" = [
          (lib.hasInfix ''href="https://docs.example/inventory/#hosts"'' inv.diagramDot)
          true
        ];
        "a field's row links to its anchor" = [
          (lib.hasInfix ''href="https://docs.example/inventory/#hosts-unlock-methods"'' inv.diagramDot)
          true
        ];
        "without docsUrl: no links" = [
          (lib.hasInfix "href=" (run { } { data = base; }).diagramDot)
          false
        ];
      };
    }
  ];

  checkCase =
    shared: c:
    let
      r = run shared c;
      got = r.errors;
      show = l: lib.concatMapStrings (e: "\n      ${e}") l;
      errorFailure = lib.optional (
        got != c.expect
      ) "${c.name}:\n    want:${show c.expect}\n    got:${show got}";
      derivedFailures = lib.optionals (got == [ ] && c ? derived) (
        lib.mapAttrsToList
          (
            what: pair:
            "${c.name}: ${what}: want ${builtins.toJSON (lib.elemAt pair 1)}, got ${builtins.toJSON (lib.head pair)}"
          )
          (
            lib.filterAttrs (_: pair: lib.head pair != lib.elemAt pair 1) (
              c.derived (
                r.inventory
                // {
                  inherit (r)
                    knownHosts
                    knownHostsFile
                    jsonSchema
                    diagramDot
                    ;
                }
              )
            )
          )
      );
      # A broken inventory must throw, not hand out half-validated data.
      throwFailure = lib.optional (
        c.expect != [ ] && (builtins.tryEval (builtins.deepSeq r.inventory null)).success
      ) "${c.name}: .inventory did not throw";
    in
    errorFailure ++ derivedFailures ++ throwFailure;

  runCases = shared: mkCases: {
    count = builtins.length (mkCases helpers);
    failures = lib.concatMap (checkCase shared) (mkCases helpers);
  };
  helpers = {
    inherit
      base
      set
      del
      pipe
      ;
  };
in
runCases { } (_: cases)
// {
  inherit runCases;
}
