#!/usr/bin/env bash
# Collect what the devices report about themselves into an inventory file
# (the format of lib/inventory.nix): SSH host keys, interfaces with MAC,
# medium and link-local mode, hardware (vendor, model, product id, serial)
# and, for unmanaged devices with a Linux shell, the OS family.
#
#   inventory-collect --mesh-domain DOMAIN [options] [HOST...]
#
#   --mesh-domain D   managed hosts are reached as <host>.D (required)
#   --inventory F     the inventory file to update (default inventory.json)
#   --darwin-hosts L  space-separated managed hosts that are Macs, read with
#                     networksetup/system_profiler instead of /sys
#   --mac-user U      login on those Macs (default: $USER)
#   --linux-user U    login on the other managed hosts and, without an
#                     ~/.ssh/config entry, on unmanaged devices (default root)
#   --force, -f       overwrite differing values with what the device reports
#   HOST...           only these hosts
#
# Without --force a value that differs is only printed - a changed host key
# should be a decision. Values the device does not report (network, ipv4,
# notes, interfaces it no longer has) are never touched, not even with
# --force. Needs jq, ssh and ssh-keyscan.
set -euo pipefail
inventory=inventory.json mesh="" darwin_hosts="" mac_user="${USER:-root}" linux_user=root
force=0; only=()
while [ $# -gt 0 ]; do
  case "$1" in
    --force|-f) force=1 ;;
    --inventory) inventory=${2:?--inventory needs a file}; shift ;;
    --mesh-domain) mesh=${2:?--mesh-domain needs a domain}; shift ;;
    --darwin-hosts) darwin_hosts=${2-}; shift ;;
    --mac-user) mac_user=${2:?--mac-user needs a user}; shift ;;
    --linux-user) linux_user=${2:?--linux-user needs a user}; shift ;;
    -*) echo "unknown option $1" >&2; exit 2 ;;
    *) only+=("$1") ;;
  esac
  shift
done
[ -n "$mesh" ] || { echo "--mesh-domain is required" >&2; exit 2; }
[ -f "$inventory" ] || { echo "$inventory: no such file" >&2; exit 2; }
JQ=jq
for o in "${only[@]}"; do
  $JQ -e --arg h "$o" '.hosts | has($h)' "$inventory" >/dev/null || { echo "$o is not in $inventory" >&2; exit 2; }
done
wanted() { [ ${#only[@]} = 0 ] && return 0; local o; for o in "${only[@]}"; do [ "$o" = "$1" ] && return 0; done; return 1; }
ssh_opts=(-o BatchMode=yes -o ConnectTimeout=5)
darwin=$(tr ' ' '\n' <<<"$darwin_hosts")
# fe80:: + modified EUI-64 of a MAC, in the kernel's short form.
eui64() {
  IFS=: read -r a b c d e f <<<"$1"
  local g1=$(( (0x$a ^ 2) * 256 + 0x$b ))
  local rest; rest=$(printf '%x:%x:%x' $(( 0x$c * 256 + 255 )) $(( 254 * 256 + 0x$d )) $(( 0x$e * 256 + 0x$f )))
  if [ "$g1" = 0 ]; then echo "fe80::$rest"; else printf 'fe80::%x:%s\n' "$g1" "$rest"; fi
}
# "<host> <type> <base64>" lines -> JSON list, ed25519 alone when there is one.
keys_json() { $JQ -R -s -c 'split("\n") | map(select(length > 0) | split(" ") | .[1] + " " + .[2]) | (map(select(startswith("ssh-ed25519 "))) | if length > 0 then . else empty end) // .'; }
# DMI/system_profiler placeholders that mean "nothing".
clean() { case "$1" in ""|None|"Not Specified"|"Default string"|"To be filled by O.E.M."|"System Product Name"|"System Version"|"System Serial Number"|0123456789) echo "" ;; *) echo "$1" ;; esac; }
hw_json() { $JQ -n -c --arg vendor "$1" --arg model "$2" --arg productId "$3" --arg serial "$4" '{vendor: $vendor, model: $model, productId: $productId, serial: $serial} | with_entries(select(.value != ""))'; }
# OS family from /etc/os-release plus the markers of the firmwares built on
# another distribution (GL.iNet on OpenWrt, Proxmox VE on Debian). Prints
# "?<ID>" for an ID without a family here.
os_family() {
  local out id; out=$(cat)
  if grep -qx GLINET=1 <<<"$out"; then echo glinet; return; fi
  if grep -qx PVE=1 <<<"$out"; then echo proxmox; return; fi
  id=$(sed -n 's/^ID=//p' <<<"$out" | tr -d '"' | head -n1)
  case "$id" in
    openwrt|nixos|haos) echo "$id" ;;
    "") ;;
    *) echo "?$id" ;;
  esac
}
os_probe='cat /etc/os-release 2>/dev/null; [ -e /etc/glversion ] && echo GLINET=1; [ -d /etc/pve ] && echo PVE=1; true'
observed='{}'
for host in $($JQ -r '.hosts | to_entries[] | select(.value.managed) | .key' "$inventory"); do
  wanted "$host" || continue
  addr="$host.$mesh"
  virtual=$($JQ -r --arg h "$host" '.hosts[$h].kind | IN("vm", "container")' "$inventory")
  if grep -qx "$host" <<<"$darwin"; then login="$mac_user@$addr"; mac_os=1; else login="$linux_user@$addr"; mac_os=0; fi
  keys=$(ssh-keyscan -T 5 "$addr" 2>/dev/null | grep -v '^#' | keys_json || true)
  hw='{}'
  if [ "$mac_os" = 1 ]; then
    # macOS: hardware ports (Ethernet, Wi-Fi) - without the Thunderbolt
    # bridge and the "Ethernet Adapter (enN)" ports, which are virtual
    # NICs with random MACs for USB-C/Thunderbolt peers.
    raw=$(ssh "${ssh_opts[@]}" "$login" 'networksetup -listallhardwareports | awk "/^Hardware Port:/{p=substr(\$0,16)} /^Device:/{d=\$2} /^Ethernet Address:/{if (p !~ /Thunderbolt|Ethernet Adapter/) print d, \$3, (p ~ /Wi-Fi/ ? \"wifi\" : \"ethernet\")}" | while read -r n m w; do ll=$(ifconfig "$n" 2>/dev/null | awk "/inet6 fe80/{print \$2}" | cut -d% -f1 | head -n1); echo "$n $m $w $ll"; done' || true)
    if [ "$virtual" = false ]; then
      sp=$(ssh "${ssh_opts[@]}" "$login" 'system_profiler SPHardwareDataType' || true)
      field() { sed -n "s/^ *$1: *//p" <<<"$sp" | head -n1; }
      name=$(field 'Model Name'); chip=$(field 'Chip'); mem=$(field 'Memory')
      model="$name"; [ -n "$chip" ] && [ -n "$mem" ] && model="$name (${chip#Apple }, $mem)"
      [ -n "$name" ] && hw=$(hw_json Apple "$model" "$(field 'Model Identifier')" "$(field 'Serial Number (system)')")
    fi
  else
    # Linux: everything with a device behind it (hardware or virtio) -
    # no lo, mesh, tunnels, bridges or veths.
    raw=$(ssh "${ssh_opts[@]}" "$login" 'for d in /sys/class/net/*; do n=${d##*/}; [ -e "$d/device" ] || continue; w=ethernet; [ -d "$d/wireless" ] && w=wifi; ll=$(ip -6 -o addr show dev "$n" scope link | awk "{print \$4}" | cut -d/ -f1 | head -n1); echo "$n $(cat "$d/address") $w $ll"; done' || true)
    if [ "$virtual" = false ]; then
      dmi=$(ssh "${ssh_opts[@]}" "$login" 'cd /sys/class/dmi/id && for f in sys_vendor product_name product_version product_serial; do printf "%s=%s\n" "$f" "$(cat "$f" 2>/dev/null)"; done' || true)
      dmif() { clean "$(sed -n "s/^$1=//p" <<<"$dmi" | head -n1 | sed 's/[[:space:]]*$//')"; }
      v=$(dmif sys_vendor); pn=$(dmif product_name); pv=$(dmif product_version); sn=$(dmif product_serial)
      # Lenovo puts the model name into product_version and the machine
      # type into product_name; everybody else the model into product_name.
      if [ "$v" = LENOVO ]; then hw=$(hw_json Lenovo "$pv" "$pn" "$sn"); elif [ -n "$v$pn" ]; then hw=$(hw_json "$v" "$pn" "" "$sn"); fi
    fi
  fi
  if [ -z "$raw" ] && [ "${keys:-[]}" = "[]" ]; then echo "$host: not reachable over the mesh, skipped"; continue; fi
  ifaces='{}'
  while read -r n m w ll; do
    [[ "$m" =~ ^([0-9a-f]{2}:){5}[0-9a-f]{2}$ ]] || continue
    mode="$ll"
    if [ -z "$ll" ]; then mode=""; elif [ "$ll" = "$(eui64 "$m")" ]; then mode=eui64; fi
    ifaces=$($JQ -c --arg n "$n" --arg m "$m" --arg w "$w" --arg l "$mode" '.[$n] = ({mac: $m, medium: $w} + (if $l == "" then {} else {linkLocal: $l} end))' <<<"$ifaces")
  done <<<"$raw"
  observed=$($JQ -c --arg h "$host" --argjson k "${keys:-[]}" --argjson i "$ifaces" --argjson hw "$hw" '.[$h] = {sshHostKeys: $k, interfaces: $i, hardware: $hw}' <<<"$observed")
done
# Unmanaged devices: host keys, at their fixed addresses; and for those
# with a Linux shell (osFamily below, or not known yet) the OS family, from
# a login - through their entry in ~/.ssh/config when there is one, else as
# --linux-user at that address. A device without a login keeps its value
# unchecked; where the repository configures it (osFamilyHosts of
# mkInventory), the offline check still holds it to that family.
while read -r host ip family; do
  wanted "$host" || continue
  keys=$(ssh-keyscan -T 5 "$ip" 2>/dev/null | grep -v '^#' | keys_json || true)
  [ -n "$keys" ] && [ "$keys" != "[]" ] || { echo "$host ($ip): no SSH host key, skipped"; continue; }
  os='{}'
  case "$family" in
    openwrt|glinet|haos|proxmox|nixos|-)
      target="$linux_user@$ip"
      [ "$(ssh -G "$host" 2>/dev/null | awk '$1 == "hostname" {print $2}')" != "$host" ] && target="$host"
      # -n: ssh would otherwise read the rest of this loop's input.
      fam=$(ssh -n "${ssh_opts[@]}" "$target" "$os_probe" 2>/dev/null | os_family || true)
      case "$fam" in
        "") echo "$host: no login as $target - osFamily not checked on the device" ;;
        \?*) echo "$host: the device reports ID=${fam#?}, which has no OS family here - osFamily not checked" ;;
        *) os=$($JQ -n -c --arg f "$fam" '{osFamily: $f}') ;;
      esac
      ;;
  esac
  observed=$($JQ -c --arg h "$host" --argjson k "$keys" --argjson os "$os" '.[$h] = {sshHostKeys: $k, interfaces: {}, hardware: {}, os: $os}' <<<"$observed")
done < <($JQ -r '.hosts | to_entries[] | select(.value.managed | not) | .key as $h | .value.osFamily as $f | (.value.interfaces // {} | to_entries | map(.value.ipv4.address // empty) | first // empty) as $a | "\($h) \($a) \($f // "-")"' "$inventory")
# Differences first, against the file as it is.
$JQ -r --argjson obs "$observed" --argjson force "$force" '
  (if $force == 1 then "overwritten" else "kept - run with --force to take the device value" end) as $what
  | . as $inv | $obs | to_entries[] as $o | $inv.hosts[$o.key] as $cur
  | ( (if ($cur.sshHostKeys // []) != [] and $o.value.sshHostKeys != [] and ($cur.sshHostKeys - $o.value.sshHostKeys) != [] then "hosts.\($o.key).sshHostKeys: inventory has \($cur.sshHostKeys), the device offers \($o.value.sshHostKeys) - changed host key? (\($what))" else empty end),
      ($o.value.os // {} | to_entries[] | select($cur[.key] != null and $cur[.key] != .value)
       | "hosts.\($o.key).\(.key): inventory has \($cur[.key]), the device runs \(.value) - reflashed? (\($what))"),
      ($o.value.hardware | to_entries[] | select($cur[.key] != null and $cur[.key] != .value)
       | "hosts.\($o.key).\(.key): inventory has \($cur[.key]), the device reports \(.value) (\($what))"),
      ($o.value.interfaces | to_entries[] as $i | ($cur.interfaces[$i.key] // {}) as $c
       | $i.value | to_entries[] | select($c[.key] != null and $c[.key] != .value)
       | "hosts.\($o.key).interfaces.\($i.key).\(.key): inventory has \($c[.key]), the device reports \(.value) (\($what))") )
' "$inventory"
# Merge: missing fields always, differing ones only with --force. Keys
# already there keep their place in the file.
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
$JQ --argjson obs "$observed" --argjson force "$force" '
  def take($cur; $new): $cur + ($new | with_entries(select($force == 1 or $cur[.key] == null)));
  # A new osFamily goes where the hand-written ones are: after description,
  # or after kind.
  def place_os($cur; $new):
    if ($new.osFamily // null) == null or ($cur.osFamily != null and $force != 1) then $cur
    elif $cur.osFamily != null then $cur | .osFamily = $new.osFamily
    else ($cur | to_entries) as $e
      | ([$e | to_entries[] | select(.value.key == "description" or .value.key == "kind") | .key] | max) as $at
      | ($e[:$at + 1] + [{key: "osFamily", value: $new.osFamily}] + $e[$at + 1:]) | from_entries
    end;
  reduce ($obs | to_entries[]) as $o (.;
    .hosts[$o.key] |= place_os(.; $o.value.os // {})
    | .hosts[$o.key] |= take(.; $o.value.hardware)
    | (if $o.value.sshHostKeys != [] and ((.hosts[$o.key].sshHostKeys // []) == [] or $force == 1)
       then .hosts[$o.key].sshHostKeys = $o.value.sshHostKeys else . end)
    | reduce ($o.value.interfaces | to_entries[]) as $i (.;
        .hosts[$o.key].interfaces[$i.key] |= take(. // {}; $i.value)))
' "$inventory" > "$tmp"
chmod 0644 "$tmp"; mv "$tmp" "$inventory"; trap - EXIT
echo "Next: set network/ipv4 by hand where needed, then validate $inventory"
