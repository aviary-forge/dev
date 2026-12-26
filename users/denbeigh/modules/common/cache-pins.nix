# Persona pins for the personal nix cache. Single source of truth,
# consumed by both the system-level persona values (variables.nix) and
# the home-manager client module — a serving-key rotation only touches
# this file.
#
# Serving-key rotation protocol: trust both keys here, deploy clients,
# swap the key on the serve side, then drop the old key from this list.
{
  url = "https://nix-cache.denbeigh.cloud";
  publicKeys = [
    "nix-cache.denbeigh.cloud-2:5tokBL59G3JRFDWikFIR+GuH45y9dkg6Ydts6vzh3QY=" # TODO: remove
    "nix-cache.denbeigh.cloud-3:sXQRBRCwDxU+3cleGiYvhJgAnwTsJf8RlR8UgSr6Xl8="
  ];
}
