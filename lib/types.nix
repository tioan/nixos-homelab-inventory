# Building blocks of the inventory format: value formats and field types.
# lib/inventory.nix describes its sections with them, and a consumer uses
# the same ones for its own fields (`extraSpec` of mkInventory). No
# arguments: import ./types.nix.
#
#   with homelab-inventory.lib.types;
#   { rack = field (t.intRange 1 42) "Height unit in the rack."; }
let
  idPattern = "^[a-z0-9][a-z0-9-]*$";

  # Value formats, as POSIX ERE for builtins.match (which always matches the
  # whole string); the JSON Schema gets them anchored.
  octet = "(25[0-5]|2[0-4][0-9]|1[0-9][0-9]|[1-9]?[0-9])";
  re = {
    ipv4 = "${octet}(\\.${octet}){3}";
    ipv4Prefix = "${octet}(\\.${octet}){3}/(3[0-2]|[12]?[0-9])";
    ipv6Prefix = "[0-9a-f:]*:[0-9a-f:]*/([0-9]|[1-9][0-9]|1[01][0-9]|12[0-8])";
    ula48 = "fd[0-9a-f]{2}(:[0-9a-f]{1,4}){2}::/48";
    mac = "([0-9a-f]{2}:){5}[0-9a-f]{2}";
    linkLocal = "eui64|stable-privacy|random|fe80:[0-9a-f:]+";
    duid = "([0-9a-f]{2})+";
    sshKey = "(ssh-ed25519|ecdsa-sha2-nistp256|ecdsa-sha2-nistp384|ecdsa-sha2-nistp521|ssh-rsa) [A-Za-z0-9+/]+={0,2}";
    ifName = "[A-Za-z0-9][A-Za-z0-9._-]*";
    date = "[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])";
    fqdn = "([a-z0-9]([a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,}";
  };

  t = {
    str = {
      type = "str";
    };
    # A string in a given format (one of `re`), with a readable name for it.
    fmt = pattern: what: {
      type = "str";
      inherit pattern what;
    };
    bool = {
      type = "bool";
    };
    int = min: {
      type = "int";
      inherit min;
    };
    intRange = min: max: {
      type = "int";
      inherit min max;
    };
    # An object whose keys are names (matching keyPattern), every value of
    # the same type - e.g. interfaces by name.
    attrsOf = keyPattern: item: {
      type = "attrs";
      inherit keyPattern item;
    };
    enum = values: {
      type = "enum";
      inherit values;
    };
    ref = section: {
      type = "ref";
      inherit section;
    };
    list = item: {
      type = "list";
      inherit item;
    };
    object = fields: {
      type = "object";
      inherit fields;
    };
  };

  field = type: description: {
    inherit type description;
    required = false;
  };
  required = f: f // { required = true; };
  withDefault = default: f: f // { inherit default; };
in
{
  inherit
    idPattern
    re
    t
    field
    required
    withDefault
    ;
}
