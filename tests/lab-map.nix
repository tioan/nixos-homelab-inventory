# The lab map from the example inventory, in both languages: the marker is
# replaced by the figure, every site and host is on it, and what the map
# must leave out (host keys, serials, MAC addresses) is not.
{
  pkgs,
  labMap,
  example,
}:
pkgs.runCommand "lab-map-test"
  {
    nativeBuildInputs = [
      labMap
      pkgs.jq
    ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    for lang in de en; do
      printf '# Map\n\n<!-- lab-map -->\n' > page.md
      lab-map "$lang" ${example} page.md
      grep -q '<!-- lab-map -->' page.md && fail "$lang: marker left in the page"
      grep -q '<figure class="nx-labmap"' page.md || fail "$lang: no figure"
      for id in $(jq -r '(.hosts, .sites) | keys[]' ${example}); do
        grep -qF "$id" page.md || fail "$lang: $id is not on the map"
      done
      for secret in $(jq -r '.hosts[] | (.sshHostKeys // [] | .[] | split(" ")[1]), (.serial // empty), (.interfaces // {} | .[] | .mac // empty)' ${example}); do
        grep -qF "$secret" page.md && fail "$lang: $secret is on the map"
      done
    done
    # A page without the marker is an error, not a silent no-op.
    printf '# Map\n' > empty.md
    lab-map en ${example} empty.md 2>/dev/null && fail "no error without the marker"
    test -f ${labMap}/share/lab-map/lab-map.js || fail "lab-map.js missing"
    test -f ${labMap}/share/lab-map/lab-map.css || fail "lab-map.css missing"
    touch $out
  ''
