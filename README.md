# nixos-homelab-inventory

A homelab inventory as one JSON file, validated in Nix: hosts, sites, uplinks, networks, overlays, services, providers and contracts, with what a NixOS config does not hold – what a device is and where it stands, what it runs on, where its power comes from, how its disk unlocks after a reboot, its interfaces and addresses, its SSH host keys, what each service needs and where its data is backed up to.

From that file the flake derives what is deliberately not stored, so it cannot go stale: reverse relations (guests, contents, powered devices, KVMs, Tang clients), the effective site of a VM, the transitive upstream of every host and service, whether a host comes back unattended after a power cut, DHCP reservations per network, stable IPv6 interface ids, costs per month. It also gives `programs.ssh.knownHosts` for every host, a JSON Schema for the editor, a Graphviz diagram of the format, a tool that collects what the devices report about themselves, and an interactive lab map for a docs site.

| Output | What it is |
|---|---|
| `lib.mkInventory` | The validator and its derived view, `knownHosts`, `knownHostsFile`, `errors`, `jsonSchema`, `diagramDot` |
| `lib.mkSoftware` | What the inventory's services run, read from the host configurations: name, version, license, language, direct dependencies |
| `lib.types` | Field types for your own fields (`extraSpec`) |
| `packages.<system>.inventory-collect` | SSH host keys, interfaces, hardware and OS family from the devices, into the inventory file |
| `packages.<system>.lab-map` | The lab map as HTML for a Markdown page, with its script and stylesheet |

Everything in `lib` is pure evaluation: no build, no host evaluated (except `mkSoftware`, which reads the configurations). The format is described in [docs/format.md](docs/format.md); every field with its type and meaning is in the JSON Schema, which editors show as hover help. [examples/inventory.json](examples/inventory.json) is a complete, fictional inventory to start from.

Tested with nixpkgs 26.05 on x86_64-linux and aarch64-darwin.

## Usage

```nix
{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
  inputs.homelab-inventory.url = "github:tioan/nixos-homelab-inventory/v0.1.0";
  inputs.homelab-inventory.inputs.nixpkgs.follows = "nixpkgs";

  outputs =
    { self, nixpkgs, homelab-inventory, ... }:
    let
      inv = homelab-inventory.lib.mkInventory {
        data = builtins.fromJSON (builtins.readFile ./inventory.json);
        # Every configuration must be in the inventory as managed, and every
        # managed entry must be a configuration; their osFamily is read from here.
        configHosts.nixos = builtins.attrNames self.nixosConfigurations;
        # Managed hosts also get <host>.mesh.example in known_hosts.
        meshDomain = "mesh.example";
      };
    in
    {
      lib.inventory = inv;

      nixosConfigurations.nas = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        # One validated value for every host and module - never readFile the JSON there.
        specialArgs.inventory = inv.inventory;
        modules = [
          { programs.ssh.knownHosts = inv.knownHosts; }
          ./hosts/nas/configuration.nix
        ];
      };

      checks.x86_64-linux.inventory = builtins.deepSeq inv.inventory (
        nixpkgs.legacyPackages.x86_64-linux.runCommand "inventory-valid" { } "touch $out"
      );
    };
}
```

A module then reads what it needs:

```nix
{ inventory, ... }:
{
  # Fixed leases for the router, from every reserved interface in the LAN.
  services.kea.dhcp4.settings.subnet4 = [
    {
      id = 1;
      subnet = inventory.networks.lan.ipv4;
      reservations = map (r: {
        hw-address = r.mac;
        ip-address = r.address;
      }) inventory.networks.lan.reservations;
    }
  ];
}
```

An invalid inventory fails the evaluation with every error at once, each with its path:

```
inventory.json is invalid:
  - hosts.nas.interfaces.eno1.mac: "52-54-00-12-34-56" is not a lower-case MAC address like aa:bb:cc:dd:ee:ff
  - hosts.app.runsOn: "pve2" is not in hosts
```

### mkInventory arguments

| Argument | Default | Meaning |
|---|---|---|
| `data` | – | The parsed inventory JSON |
| `configHosts` | `null` | The flake's configurations by OS family, `{ nixos = [ … ]; macos = [ … ]; }`; `null` skips the comparison |
| `osFamilyHosts` | `null` | Hosts the repository configures outside the flake, by OS family (`{ openwrt = [ … ]; }`); each must have that `osFamily` |
| `meshDomain` | `null` | Domain of the managed hosts' mesh names in known_hosts |
| `extraSpec` | `{ }` | Your own fields per section, and your own sections |
| `extraRules` | `_: [ ]` | Your own rules: `{ data, inventory }` → list of error strings |
| `docsUrl` | `null` | Base URL the diagram's boxes and rows link to (`<docsUrl>#hosts-unlock-methods`) |

The result:

| Attribute | What it is |
|---|---|
| `inventory` | The validated inventory with everything derived (throws on errors) |
| `knownHosts` | `programs.ssh.knownHosts` value: every host key under the host's id, mesh name and fixed IPv4 addresses |
| `knownHostsFile` | The same as known_hosts text |
| `errors` | The list of errors, empty when valid |
| `jsonSchema` | JSON Schema of the format, for the editor (`jsonSchema // { title = "…"; }` to name it) |
| `diagramDot` | Graphviz source of the format: one table per section, an arrow per reference |
| `spec` | The format itself, as data |

### Your own fields and rules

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

Your fields are validated like the built-in ones, are in the JSON Schema and the diagram, and are passed through to the derived view; a new section is passed through as written. Without `extraSpec` a field of your own fails with `hosts.nas.rack: unknown field (known: …)`. See [docs/format.md](docs/format.md#extending-the-format), which also shows how to run your own test cases on the base inventory of `tests/inventory.nix`.

### Collecting from the devices

```
nix run github:tioan/nixos-homelab-inventory/v0.1.0#inventory-collect -- \
  --inventory inventory.json --mesh-domain mesh.example --darwin-hosts "laptop" --mac-user me
```

Managed hosts are reached as `<host>.<mesh domain>`, unmanaged ones at their first fixed IPv4 address. Missing values are filled in; a value that differs – a changed host key, a reflashed device – is only printed, and taken with `--force`. ssh and ssh-keyscan come from your `PATH`, so your own ssh config and agent do the logins.

### The lab map

```
nix run github:tioan/nixos-homelab-inventory/v0.1.0#lab-map -- en examples/inventory.json docs/lab-map.md
```

replaces `<!-- lab-map -->` in the page with the map: sites with their uplinks and networks, hosts as cards, services as chips, and what is bought from outside by provider. Copy `share/lab-map/lab-map.js` and `lab-map.css` of the package into the site's assets and load them (Zensical or Material for MkDocs: `extra_javascript`, `extra_css`): a click on a service or host then draws its relations and shows its entry. Labels in German (`de`) and English (`en`). Host keys, serials, product ids and MAC addresses are left out of the map; for a public site, run it on an example inventory rather than the real one.

## Checks

```
nix flake check
```

On x86_64-linux, aarch64-linux and aarch64-darwin, without a VM:

- `inventory-tests`: a complete, fictional inventory and one case per rule, with the exact errors or derived values expected; `examples/inventory.json` stays valid; `extraSpec`, `extraRules` and `docsUrl`.
- `inventory-collect`: the tool against stand-in `ssh` and `ssh-keyscan` – filling in, printing differences, `--force`.
- `lab-map`: the example's map in both languages, with nothing on it that must be left out.

## Licence

MIT, see [LICENSE](LICENSE).
