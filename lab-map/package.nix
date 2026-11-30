# lab-map: gen-lab-map.py as a program, with the script and stylesheet the
# page needs in share/lab-map/ - copy those next to the site's assets and
# load them on the page (Zensical/MkDocs: extra_javascript, extra_css).
{ runCommand, python3 }:
runCommand "lab-map"
  {
    meta.mainProgram = "lab-map";
  }
  ''
    install -Dm644 ${./lab-map.js} $out/share/lab-map/lab-map.js
    install -Dm644 ${./lab-map.css} $out/share/lab-map/lab-map.css
    install -Dm755 ${./gen-lab-map.py} $out/bin/lab-map
    substituteInPlace $out/bin/lab-map \
      --replace-fail "#!/usr/bin/env python3" "#!${python3.interpreter}"
  ''
