# Expose secrets as part of the tree, making it possible to validate
# their paths at eval time.
#
# Only the files declared in secrets.nix are copied into the store — they
# are expected to be encrypted (age) ciphertexts. Never copy the raw working
# directory: gitignored plaintext (decrypted files, age keys, editor backups)
# would end up world-readable in /nix/store and in any binary cache that
# receives the closure.
{ dev, pkgs, ... }:

let
  buildSecret =
    path: name: value:
    let
      formatInvalidMsg =
        keys:
        let
          keyList = [ "" ] ++ keys;
          keyMsg = pkgs.lib.concatStringsSep "\n - " keyList;
        in
        "The following public keys are invalid:\n${keyMsg}";

      # Valid recipients are ssh-* keys (ssh-ed25519 et al) and age-native
      # recipients (age1…), including the post-quantum age1pq1… keys.
      isPublicKey = key: pkgs.lib.hasPrefix "ssh-" key || pkgs.lib.hasPrefix "age1" key;

      invalidPublicKeys = builtins.filter (key: !isPublicKey key) value.publicKeys;

      path_ =
        if (builtins.length invalidPublicKeys > 0) then
          throw (formatInvalidMsg invalidPublicKeys)
        else
          path;

    in
    # NOTE: everything above is only for validation of the public keys given
    # in the value, which aren't actually used otherwise (they're only used at
    # encryption and decryption time, and pasting the wrong value here could
    # be a sad time in future.
    "${path_}/${name}";
in
path: secrets:
let
  names = builtins.attrNames secrets;
  entries = builtins.readDir path;
  nonRegular = builtins.filter (name: (entries.${name} or null) != "regular") names;

  # Copy only the declared top-level regular files to the store. Separate from
  # the git-tracked source filter in default.nix because this receives the
  # raw working-tree path and must not depend on .gitignore.
  filtered = builtins.path {
    inherit path;
    name = "secrets";
    filter =
      p: type:
      type == "regular"
      && builtins.dirOf (toString p) == toString path
      && builtins.elem (baseNameOf (toString p)) names;
  };
in
if nonRegular != [ ] then
  throw (
    "secrets: declared secrets must be top-level regular files: "
    + builtins.concatStringsSep ", " nonRegular
  )
else
  dev.nix.readTree.drvTargets (builtins.mapAttrs (buildSecret filtered) secrets)
