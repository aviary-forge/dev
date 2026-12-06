# Persona pins for the personal nix cache. Single source of truth,
# consumed by both the system-level persona values (variables.nix) and
# the home-manager client module — a serving-key rotation only touches
# this file.
#
# Serving-key rotation protocol: trust both keys here, deploy clients,
# swap the key on the serve side, then drop the old key from this list.
# The new key below is a PLACEHOLDER until the rotation lands.
{
  url = "https://nix-cache.denbeigh.cloud";
  publicKeys = [
    "nix-cache.denbeigh.cloud-1:UeYPpNKlT8gTl7jRqOb+hawFbI5B20pPfSUbpWvSe9U="

    # PLACEHOLDER: replace with the real "-2" public key when the serving
    # key is rotated (nix key convert-secret-to-public < new.key).
    "nix-cache.denbeigh.cloud-2:PLACEHOLDER-REPLACE-ME-BEFORE-DEPLOY="
  ];
}
