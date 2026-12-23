# Changelog

## v0.3.0 – 2026-12-23

The site kind `hackerspace` is now called `hackspace`.

- **Breaking:** `sites.<name>.kind` takes `hackspace` instead of `hackerspace`. Replace the value in your inventory; the validator rejects the old one.
- The lab map, the docs and the example inventory say "hack/makespace".

## v0.2.0 – 2026-12-14

Ethernet interfaces can name the other end of their cable.

- New field `peer` (`{ "host": ..., "interface": ... }`, ethernet only). Both ends have to name each other, the other interface has to exist, and an interface is not its own peer; the validator checks this.
- The derived view carries `expectedSpeed` on every interface with a `peer`: the smaller of the two `speed` values, `null` when either end has none. A monitoring that compares the negotiated speed with `speed` alone reads a 1G port on a 2.5G card as a fault.

## v0.1.0 – 2026-11-30

First release: a homelab inventory as one JSON file, validated in Nix.

- `lib.mkInventory` validates hosts, sites, uplinks, networks, overlays, services, providers and contracts, and derives reverse relations, upstream chains, DHCP reservations, costs, `knownHosts`, a JSON Schema and a Graphviz diagram.
- `lib.mkSoftware` reads what the inventory's services run from the host configurations.
- `packages.<system>.inventory-collect` collects SSH host keys, interfaces, hardware and OS family from the devices.
