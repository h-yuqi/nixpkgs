{
  pkgs,
  lib,
  ...
}:
let
  page = pkgs.writeText "nyxt-test.html" ''
    <!doctype html>
    <meta charset="utf-8">
    <title>Nyxt startup</title>
    <h1>Nyxt renderer test</h1>
    <script>document.title = "Nyxt renderer ready";</script>
  '';

  checkRendererSandbox = pkgs.writeShellScript "check-nyxt-renderer-sandbox" ''
    pids=$(pgrep -f '^${pkgs.nyxt}/lib/nyxt/cef/cl-cef-helper .*--type=renderer( |$)') || exit 1
    for pid in $pids; do
      awk '
        $1 == "NSpid:" { nested_pid = NF > 2 }
        $1 == "NoNewPrivs:" { no_new_privileges = $2 == 1 }
        $1 == "Seccomp:" { seccomp_filter = $2 == 2 }
        END { exit !(nested_pid && no_new_privileges && seccomp_filter) }
      ' "/proc/$pid/status" || exit 1
    done
  '';
in
{
  name = "nyxt";

  meta.maintainers = with lib.maintainers; [ ethancedwards8 ];

  nodes.machine = {
    imports = [
      ./common/user-account.nix
      ./common/x11.nix
    ];

    test-support.displayManager.auto.user = "alice";
    environment.variables.XAUTHORITY = "/home/alice/.Xauthority";

    virtualisation.memorySize = 4096;
  };

  testScript = ''
    import shlex

    start_all()
    machine.wait_for_x()

    with subtest("Nyxt renders a local page"):
        launch = "${lib.getExe pkgs.nyxt} --no-config --no-auto-config file://${page}"
        machine.succeed("su - alice -c " + shlex.quote(launch + " >/tmp/nyxt.log 2>&1 & disown"))
        machine.wait_for_window("Nyxt renderer ready")
  ''
  + lib.optionalString (pkgs.nyxt.renderer == "cef") ''

    with subtest("CEF renderers run in the Chromium sandbox"):
        machine.wait_until_succeeds("${checkRendererSandbox}")
  '';
}
