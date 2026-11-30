# What each service of the inventory actually runs: for every service with
# a `package` (an option path in its hosts' configurations), the package
# behind that option on each host - name, version, license, language and
# its direct dependencies. Read from the evaluated configurations, never
# written down, so it cannot go stale; nothing is built.
#
# The language is a guess from how the package was built: buildGoModule
# leaves goModules, buildRustPackage cargoDeps, the JS builders their
# dependency caches, a Python application a dist output. Anything else
# built with a C compiler in its stdenv is taken to be C/C++ -
# languageGuessed says so; without one (a static site) it is null. Go and
# Rust modules are fetched in one piece, so their dependencies are not
# visible here; an SBOM of the host has the full closure.
#
# The flake exposes it as lib.mkSoftware; `errors` lists every package path
# that leads nowhere, for a check of the consumer's:
#   (mkSoftware { inherit inventory configurations; }).services
{
  lib,
  inventory,
  configurations,
}:
let
  inherit (lib)
    attrByPath
    concatMap
    filter
    filterAttrs
    head
    isAttrs
    isList
    mapAttrs
    splitString
    unique
    ;

  # A package at an option path on a host, or null when the path does not
  # lead to one.
  lookup =
    host: path:
    let
      cfg = configurations.${host} or null;
      r = builtins.tryEval (attrByPath (splitString "." path) null cfg.config);
    in
    if cfg == null || !r.success || !(isAttrs r.value) || !(r.value ? outPath) then null else r.value;

  licenseOf =
    p:
    let
      l = p.meta.license or null;
      one = x: x.spdxId or x.shortName or null;
    in
    if l == null then
      [ ]
    else if isList l then
      filter (x: x != null) (map one l)
    else
      filter (x: x != null) [ (one l) ];

  deps = p: filter isAttrs ((p.propagatedBuildInputs or [ ]) ++ (p.buildInputs or [ ]));

  language =
    p:
    if p ? goModules then
      "Go"
    else if p ? cargoDeps then
      "Rust"
    else if p ? npmDeps || p ? yarnOfflineCache || p ? pnpmDeps || p ? offlineCache then
      "JavaScript"
    else if lib.elem "dist" (p.outputs or [ ]) then
      "Python"
    else if p.stdenv.hasCC or false then
      "C/C++"
    else
      null;

  describe = p: {
    name = p.pname or (builtins.parseDrvName p.name).name;
    version = p.version or (builtins.parseDrvName p.name).version;
    license = licenseOf p;
    language = language p;
    languageGuessed = language p == "C/C++";
    # Direct dependencies as the package declares them (Python packages
    # for a Python application, libraries for C/C++); the interpreter
    # itself left out.
    dependencies = unique (
      map (d: {
        name = d.pname or (builtins.parseDrvName d.name).name;
        version = d.version or (builtins.parseDrvName d.name).version;
      }) (filter (d: !(d ? pythonVersion && d ? interpreter)) (deps p))
    );
  };

  withPackage = filterAttrs (_: s: s.package != null) inventory.services;

  services = mapAttrs (
    _id: s:
    let
      found = map (h: {
        host = h;
        pkg = lookup h s.package;
      }) s.hosts;
      ok = filter (x: x.pkg != null) found;
    in
    {
      inherit (s) package hosts;
      # Per host - they can differ, e.g. one host on a newer pin.
      perHost = lib.listToAttrs (
        map (x: {
          name = x.host;
          value = removeAttrs (describe x.pkg) [ "dependencies" ];
        }) ok
      );
    }
    // (if ok == [ ] then { } else describe (head ok).pkg)
  ) withPackage;

  errors = concatMap (
    id:
    let
      s = withPackage.${id};
    in
    map (h: "services.${id}.package: ${s.package} is no package on ${h}") (
      filter (h: lookup h s.package == null) s.hosts
    )
  ) (builtins.attrNames withPackage);
in
{
  inherit errors;
  services =
    if errors == [ ] then
      services
    else
      throw "inventory: package paths that lead nowhere:\n${
        lib.concatMapStringsSep "\n" (e: "  - ${e}") errors
      }";
}
