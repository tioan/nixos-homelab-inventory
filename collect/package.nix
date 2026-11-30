# inventory-collect: what the devices report about themselves, into an
# inventory file - see inventory-collect.sh for the options. ssh and
# ssh-keyscan come from PATH, so the user's own ssh (its config, agent and
# known_hosts) does the logins.
{
  writeShellApplication,
  coreutils,
  gawk,
  gnugrep,
  gnused,
  jq,
}:
writeShellApplication {
  name = "inventory-collect";
  runtimeInputs = [
    coreutils
    gawk
    gnugrep
    gnused
    jq
  ];
  text = builtins.readFile ./inventory-collect.sh;
  # jq programs in single quotes, on purpose.
  excludeShellChecks = [ "SC2016" ];
}
