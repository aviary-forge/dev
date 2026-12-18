{
  pkgs,
  ...
}:

let
  inherit (pkgs)
    gh
    git
    jq
    nix
    writeShellApplication
    ;

  ci-status = writeShellApplication {
    name = "ci-status";
    runtimeInputs = [
      git
      gh
      jq
    ];
    text = builtins.readFile ./ci-status.sh;
  };
in
{
  inherit ci-status;

  ci-watch = writeShellApplication {
    name = "ci-watch";
    runtimeInputs = [
      git
      ci-status
    ];
    text = builtins.readFile ./ci-watch.sh;
  };

  # Deliberately not taking dev.rust.ci as a runtime input: that would make
  # every `nix-shell` build the whole crane workspace. The script nix-builds
  # pipelines.tasks.ci-orchestrator on demand instead (as the Buildkite steps
  # do), so nix is the only tool it needs.
  ci-local = writeShellApplication {
    name = "ci-local";
    runtimeInputs = [
      git
      nix
      jq
    ];
    text = builtins.readFile ./ci-local.sh;
  };
}
