# Post-merge prune pass for ~/.pi/agent/settings.json.
#
# Runs after upstream programs.pi-coding-agent's mutableSettings merge. That
# merge replaces matching package identities and preserves everything else, so
# entries dropped from the declaration linger (nix-community/home-manager#10021).
# For local packages the identity is the normalized absolute path: a rebuilt
# extension lands at a new /nix/store/<hash>-... path, which is a *different*
# identity, so the old path would remain alongside the new one and pi would
# load both copies. Superseded ad-hoc "npm:..." entries also remain.
#
# This script removes only those leftovers from `packages`:
#   - /nix/store/* strings not in PACKAGES_JSON (stale store paths)
#   - npm entries whose npm package name matches REMOVE_JSON (superseded by
#     nix packages, regardless of version/ref suffix)
# Object-form package entries (pi package filters), non-store paths, and every
# other settings key are left untouched. The file is rewritten only if the
# result differs, preserving its mode.
#
# Environment:
#   SETTINGS_FILE  path to settings.json (no-op if missing)
#   PACKAGES_JSON  JSON array of declared package source strings (store paths)
#   REMOVE_JSON    JSON array of package source strings ("npm:...") to drop
{ pkgs }:
let
  coreutils = "${pkgs.coreutils}/bin";
  jq = "${pkgs.jq}/bin/jq";
  cmp = "${pkgs.diffutils}/bin/cmp";
in
pkgs.writeShellScript "pi-prune-settings" ''
  set -euo pipefail

  : "''${SETTINGS_FILE:?SETTINGS_FILE must be set}"
  : "''${PACKAGES_JSON:?PACKAGES_JSON must be set}"
  REMOVE_JSON="''${REMOVE_JSON:-[]}"

  if [ ! -f "$SETTINGS_FILE" ]; then
    exit 0
  fi

  tmp="$("${coreutils}/mktemp" "$("${coreutils}/dirname" "$SETTINGS_FILE")/.pi-settings-XXXXXX.json")"
  trap '"${coreutils}/rm" -f -- "$tmp"' EXIT
  "${coreutils}/cp" -p -- "$SETTINGS_FILE" "$tmp"

  ${jq} --argjson pkgs "$PACKAGES_JSON" \
     --argjson rm "$REMOVE_JSON" \
     '
    def npm_name:
      if startswith("npm:") then
        .[4:] | gsub("^\\s+|\\s+$"; "")
        | capture("^(?<name>@?[^@]+(?:/[^@]+)?)(?:@.+)?$").name
      else null end;
    [$rm[] | npm_name] as $rmNames
    | . as $root
    | .packages =
        (($root.packages // [])
         | map(select(
             (type == "object")
             or (. as $p
                 | ($p | npm_name) as $pkgName
                 | ($pkgName == null or ($rmNames | index($pkgName)) == null)
                   and (if ($p | startswith("/nix/store/")) then
                          ($pkgs | index($p)) != null
                        else true end)))))
  ' "$SETTINGS_FILE" > "$tmp"

  if ! ${cmp} -s -- "$tmp" "$SETTINGS_FILE"; then
    if [ -L "$SETTINGS_FILE" ]; then
      # Keep symlinked configs (e.g. impermanence) linked, like upstream's
      # merger does; write through the link instead of replacing it.
      "${coreutils}/cat" -- "$tmp" > "$SETTINGS_FILE"
    else
      "${coreutils}/mv" -f -- "$tmp" "$SETTINGS_FILE"
    fi
  fi
''
