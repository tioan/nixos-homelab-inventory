# inventory-collect against the example inventory, without a network: ssh
# and ssh-keyscan are stand-ins that answer as the example's devices would.
# A first run fills in what is missing and only prints what differs; a
# second one with --force takes the device's value for one host.
{
  pkgs,
  inventoryCollect,
  example,
}:
let
  key = name: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAI${name}";
  nasKey = key "NasNasNasNasNasNasNasNasNasNasNasNasNas";
  vpsKey = key "VpsVpsVpsVpsVpsVpsVpsVpsVpsVpsVpsVpsVps";
  vpsNewKey = key "NewNewNewNewNewNewNewNewNewNewNewNewNew";
  routerKey = key "RouterRouterRouterRouterRouterRouterRo";

  sshKeyscan = pkgs.writeShellScript "ssh-keyscan" ''
    for a; do host=$a; done
    case "$host" in
      nas.mesh.example) echo "$host ${nasKey}" ;;
      vps.mesh.example) echo "$host ${vpsNewKey}" ;;
      192.0.2.1) echo "$host ${routerKey}" ;;
    esac
  '';
  ssh = pkgs.writeShellScript "ssh" ''
    echo "$*" >> "$CALLS"
    while [ $# -gt 0 ]; do
      case "$1" in
        -o) shift 2 ;;
        -G) echo "hostname $2"; exit 0 ;;
        -*) shift ;;
        *) break ;;
      esac
    done
    target=$1; shift
    case "$target:$*" in
      root@nas.mesh.example:*sys/class/net*)
        printf '%s\n' "eno1 52:54:00:12:34:56 ethernet fe80::5054:ff:fe12:3456" "eno2 52:54:00:12:34:57 ethernet" ;;
      root@nas.mesh.example:*dmi*)
        printf '%s\n' "sys_vendor=Example Corp" "product_name=NAS 4" "product_version=" "product_serial=NAS0001" ;;
      root@club-vm.mesh.example:*sys/class/net*)
        echo "ens18 bc:24:11:aa:bb:cc ethernet" ;;
      admin@laptop.mesh.example:*networksetup*)
        echo "wlan0 aa:bb:cc:dd:ee:02 wifi" ;;
      admin@laptop.mesh.example:*system_profiler*)
        printf '%s\n' "      Model Name: Book 14" "      Model Identifier: EX14,1" "      Serial Number (system): BOOK0001" ;;
      root@192.0.2.1:*os-release*)
        printf '%s\n' 'ID="openwrt"' GLINET=1 ;;
      *) exit 255 ;;
    esac
  '';
in
pkgs.runCommand "inventory-collect-test"
  {
    nativeBuildInputs = [
      inventoryCollect
      pkgs.jq
    ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    mkdir bin
    ln -s ${ssh} bin/ssh
    ln -s ${sshKeyscan} bin/ssh-keyscan
    export PATH=$PWD/bin:$PATH CALLS=$PWD/calls
    cp ${example} inventory.json
    chmod u+w inventory.json
    run() { inventory-collect --inventory inventory.json --mesh-domain mesh.example --darwin-hosts laptop --mac-user admin "$@"; }

    # First run: fill in, print differences, keep them.
    run > out1
    cat out1
    jq -e --slurpfile o ${example} '
      .hosts.router.sshHostKeys == ["${routerKey}"]
      and .hosts.router.osFamily == "openwrt"
      and .hosts.vps.sshHostKeys == ["${vpsKey}"]
      and .hosts.nas.interfaces.eno2 == { mac: "52:54:00:12:34:57", medium: "ethernet" }
      and .hosts.laptop.productId == "EX14,1"
      and .hosts.laptop.serial == "BOOK0001"
      and .hosts.laptop.vendor == "Example Corp"
      # nothing else changed
      and (del(.hosts.router.sshHostKeys, .hosts.nas.interfaces.eno2, .hosts.laptop.productId, .hosts.laptop.serial)
           == ($o[0] | del(.hosts.router.sshHostKeys)))
    ' inventory.json > /dev/null || fail "first run: unexpected inventory"
    grep -qF "hosts.router.osFamily: inventory has openwrt, the device runs glinet - reflashed? (kept" out1 || fail "router's OS family difference not printed"
    grep -qF "hosts.vps.sshHostKeys: inventory has" out1 || fail "vps's host key difference not printed"
    grep -qF "hosts.laptop.vendor: inventory has Example Corp, the device reports Apple (kept" out1 || fail "laptop's vendor difference not printed"
    grep -qF "pve (198.51.100.2): no SSH host key, skipped" out1 || fail "pve not skipped"
    grep -q " admin@laptop.mesh.example " calls || fail "Mac not logged in as --mac-user"
    grep -q " root@nas.mesh.example " calls || fail "Linux host not logged in as root"
    cp inventory.json after1.json

    # Second run, only vps, with --force: the device's key wins.
    run --force vps > out2
    jq -e --slurpfile a after1.json '
      .hosts.vps.sshHostKeys == ["${vpsNewKey}"]
      and (del(.hosts.vps.sshHostKeys) == ($a[0] | del(.hosts.vps.sshHostKeys)))
    ' inventory.json > /dev/null || fail "second run: unexpected inventory"

    # Bad arguments.
    inventory-collect --inventory inventory.json 2>/dev/null && fail "ran without --mesh-domain"
    run nope 2>/dev/null && fail "ran for a host that is not in the inventory"
    touch $out
  ''
