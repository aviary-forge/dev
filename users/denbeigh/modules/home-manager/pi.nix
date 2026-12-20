# pi-coding-agent deployment, built on upstream home-manager's
# programs.pi-coding-agent module.
#
# Upstream installs the package and, with mutableSettings = true, merges the
# declared `packages`/`skills` keys into the writable ~/.pi/agent/settings.json
# at activation (pi rewrites that file at runtime: lastChangelogVersion,
# defaultProvider, ...).
#
# GAP: upstream's identity-based package merge never removes entries dropped
# from the declaration (nix-community/home-manager#10021). Local package
# identity is the normalized absolute path, so a bumped/rehashed
# /nix/store/<hash>-... path is a *different* identity and the old path would
# stay in settings.json; pi dedupes by that identity and would load both old
# and new copies (or fail once GC removes the old path). Superseded ad-hoc
# "npm:..." entries also stay behind. The post-merge prune pass
# (dev.nix.mkPiPackage.pruneSettings) removes exactly those leftovers.
{
  config,
  lib,
  dev,
  ...
}:

let
  inherit (lib) mkIf;

  piPackages = with dev.third_party.pi-extensions; [
    context-mode
    pi-intercom
    pi-prompt-template-model
    pi-subagents
    pi-spinner
    plannotator
    rpiv-ask-user-question
    rpiv-todo
  ];

  cfg = config.programs.pi-coding-agent;

  packagesJson = builtins.toJSON (map (p: p.piPackageDir) piPackages);
  # The ad-hoc "npm:..." settings entries each nix package supersedes.
  removeJson = builtins.toJSON (map (p: p.npmSourceString) piPackages);
in
{
  config = {
    programs.pi-coding-agent = {
      # Host wrapper adds the async-runner peer packages (chord/pi-server/...)
      # the plain nixpkgs build lacks; background subagent children need them.
      package = dev.third_party.pi-extensions.pi-coding-agent-host;
      mutableSettings = true;
      settings = {
        packages = map (p: p.piPackageDir) piPackages;
        skills = [ "${config.home.homeDirectory}/dev/chess-agent-skills/.agents/skills" ];
      };
    };

    home.activation.piPruneStalePackages = mkIf (cfg.enable && cfg.mutableSettings) (
      lib.hm.dag.entryAfter [ "piCodingAgentMutableSettings" ] ''
        SETTINGS_FILE="${cfg.configDir}/settings.json" \
        PACKAGES_JSON=${lib.escapeShellArg packagesJson} \
        REMOVE_JSON=${lib.escapeShellArg removeJson} \
          ${dev.nix.mkPiPackage.pruneSettings}
      ''
    );
  };
}
