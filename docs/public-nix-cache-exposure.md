# Public read-only exposure of the nix cache

Plan for making `nix-cache.denbeigh.cloud` reachable without tailscale,
written ahead of implementation (2025) so the design survives the gap.

## Current state

- `aviary` runs harmonia on `localhost:5000`, fronted by nginx via
  `modules/nixos/reverse-proxy` (`modules/nixos/nix-cache.nix` enables the
  service with `tailscale = true`, so the vhost listens on the tailscale
  address `100.71.134.67` only).
- `nix-cache.denbeigh.cloud` resolves publicly as a CNAME into tailscale
  space (`aviary.tailscale.denbeigh.cloud` → `100.71.134.67`) — see
  `infra/terraform/dns.denbeigh.cloud.tf` (`tailscale_aliases`).
- Clients default to that URL in
  `users/denbeigh/modules/home-manager/use-nix-cache.nix` with
  `connect-timeout = 3` so off-tailnet machines fall back to
  `cache.nixos.org`.
- Firewall already opens 80/443 (`openFirewall = true` in
  `systems/machines/aviary.nix`); nothing on the public interface answers
  except the `return 444` default vhost on :80.
- ACME is DNS-01 via the existing `cloudflareApiToken` secret; it does not
  depend on A records or proxy state.
- Uploads go over SSH (`nix-copy-receiver` user in
  `modules/nixos/nix-cache.nix`) and stay that way regardless of what the
  read path becomes.

## Threat model (why this is safe enough)

Harmonia is an unauthenticated read-only HTTP binary cache with zero auth
support. "Full access" to it means *reading* store paths. Integrity is
already handled by signatures: clients only trust paths signed by the
serve key, so a public endpoint cannot poison machines. The residual
exposures are:

1. **Metadata.** Fetching a narinfo requires knowing the store path hash,
   which is unguessable for private builds. Crawlers only enumerate hashes
   scraped from public caches, so the practical leak is "this host
   mirrors parts of cache.nixos.org" — acceptable.
2. **Bandwidth/CPU abuse.** The real risk. Mitigated at nginx (below);
   rate limits are the only brake between a crawler and the OVH bill
   since we are deliberately *not* proxying through Cloudflare.

Note: harmonia is taken from nixpkgs (2026.05 at time of writing), not a
vendored checkout. It still has no auth; don't go looking for an auth knob.
Since it tracks nixpkgs, its settings/behaviour move with nixpkgs bumps —
keep the settings block minimal so bumps stay quiet.

## Rejected alternatives

- **Orange-cloud CF proxying**: default CF caching skips both `.nar` and
  `.narinfo` (not in the cacheable-extensions list), so it's a pure
  pass-through with no abuse benefit unless Cache Rules are added; adds
  `real_ip` complexity and free-plan ToS exposure for bulk non-HTML
  serving. Only revisit if nginx limits prove insufficient.
- **cfworker-nix-cache** (`~/dev/cfworker-nix-cache`): an exercise in
  building with limitations (R2/D1-backed caching worker). No deploy
  pipeline in this repo; would still need a reachable origin. Not now.
- **nginx basic auth + netrc**: vanilla Nix can't send custom headers or
  client certs on substituter fetches; netrc is the only credential
  mechanism, and multi-user Nix fetches run in the daemon with
  HOME=/var/empty, requiring `nix.settings.netrc-file` plumbing per
  machine. More pain than it buys.
- **Attic migration**: real per-cache ACLs, but pull-side auth collides
  with the same Nix header limitation. Revisit only if the threat model
  changes.

## Change inventory

### 1. `modules/nixos/nix-cache.nix` — flip the vhost public

```nix
services.dev.reverse-proxy.services.nix-cache = {
  enable = true;
  backend = "http://localhost:5000";
  tailscale = false;  # was: true — binds 0.0.0.0 instead of the TS addr
};
```

Everything else in the module carries over unchanged (signing key,
receiver user, harmonia settings). The `tailscaleAddr` assertion in the
reverse-proxy module still holds for the ahoy media vhosts, which stay
tailscale-bound.

### 2. `modules/nixos/reverse-proxy/default.nix` — abuse controls

The module has no http-context hook today. Add zone definitions via
`services.nginx.commonHttpConfig` (or `appendHttpConfig`) and per-vhost
limits through the existing `extraConfig` merge.

Design notes:

- Nix clients open ~8–16 parallel connections and narinfo traffic is
  tiny-but-bursty. A naive `rate=10r/s` breaks real builds.
- `limit_conn` (cap concurrent connections per IP, ~16) is the primary
  control; pair with a generous `limit_req` burst on the narinfo path.
- Optional: `proxy_cache` for `.narinfo` with a short TTL so crawler
  storms eat cached responses instead of reaching harmonia. Leave NARs
  unproxied-cache (big, immutable; origin hit is fine).
- If CF proxying is ever added later, per-IP limits key on CF edge IPs
  unless `real_ip` is configured off `CF-Connecting-IP`. Document the
  interplay now, pay for it only if needed.

Sketch:

```nix
# http context, once
services.nginx.commonHttpConfig = ''
  limit_conn_zone $binary_remote_addr zone=nixcache_conn:10m;
  limit_req_zone  $binary_remote_addr zone=nixcache_req:10m rate=100r/s;
'';

# per-vhost, via the service's extraConfig
extraConfig = {
  locations."/nix-cache-info".extraConfig = ''
    limit_req zone=nixcache_req burst=40 nodelay;
    limit_conn nixcache_conn 16;
  '';
  # ... similarly for narinfo and nar paths
};
```

Exact numbers to be tuned against real build behavior after rollout.

### 3. Minor: SNI catch-all on :443

Once `nix-cache` is the only :443 listener on 0.0.0.0, an unknown-SNI TLS
connection to the public IP falls through to the nix-cache vhost and gets
proxied to harmonia. Likely harmless (harmonia 404s unknown paths), but
if it bothers: the module's `defaultVhost` option doesn't currently set up
a TLS listener — small tweak to support an SSL catch-all returning 444.
Optional; decide during implementation.

### 4. `infra/terraform/dns.denbeigh.cloud.tf` — name + record

Chosen approach: keep the existing name, drop the tailscale alias.

- Remove `nix-cache` from `tailscale_aliases`.
- Add `nix-cache A 51.81.46.167` with `proxied = false`.

One name, works on and off tailnet; tailnet machines take the public path
(same box, so no real loss). No ACME change needed — the cert for the
existing name is DNS-01 and A-record-independent.

Also update the stale zone comment ("All records on this zone must stay
proxied = false ... the nix binary cache's origin model"): it remains true
for `aviary.denbeigh.cloud` (direct SSH), but must stop implying the cache
record. Comments lying about invariants burn future-us.

Small freebie: `aviary` has no AAAA record (wikirace does). If the OVH box
has v6, add one while in the file.

### 5. Client side — `users/denbeigh/modules/home-manager/use-nix-cache.nix`

Nothing functional to change: once the name resolves publicly, off-tailnet
machines just start working. Housekeeping only:

- Reword the `connect-timeout = 3` comment; its rationale ("sometimes we
  may not be connected to Tailscale") stops being the reason for the
  timeout. Decide whether the timeout is still wanted (probably yes, for
  outage fallback to cache.nixos.org).

### 6. Verified as needing no change

- Firewall (80/443 already open).
- ACME / `cloudflareApiToken.age`.
- The harmonia serve key — internal to the harmonia service, not exposed.
- SSH upload path (`nix-copy-receiver`, stays on SSH forever).
- `esmerelda.nix` and `users/denbeigh/modules/nixos/cloud/` explicitly
  disable the cache; unaffected.

## Follow-ups after implementation

- Watch nginx logs the first week; tune `limit_conn`/`limit_req` numbers.
- Confirm off-tailnet machines actually substitute from the cache.
- Revisit the SNI catch-all decision.
- If abuse appears despite limits: reconsider CF Cache Rules for
  `.nar`/`.narinfo` (the rejected orange-cloud path) as the escalation.

## Implementation notes (2025)

Implemented as planned, in the real files (`modules/nix-cache/nixos.nix`,
`modules/reverse-proxy/{default,nixos}.nix` — the paths above are stale):

- `tailscale = false` on the nix-cache vhost; abuse zones
  (`nixcache_conn`, `nixcache_req` via `commonHttpConfig`) and
  vhost-level `limit_conn` 16 / `limit_req` burst=40 defined in the
  nix-cache module.
- SNI catch-all: implemented, via a new `defaultVhost.rejectTls` option
  using `ssl_reject_handshake on` on `0.0.0.0:443`; enabled on `aviary`.
  Nginx needs no cert to reject handshakes, but the NixOS module
  unconditionally emits `ssl_certificate` for any ssl listener, so the
  module requires a cert path it never reads. A systemd one-shot
  (`reverse-proxy-reject-tls-cert`) generates a throwaway self-signed
  pair into `/var/lib/reverse-proxy-reject-tls-cert/` on first start
  (`ConditionPathExists` makes it a no-op afterwards), so the cert is
  stable across rebuilds and reboots. The catch-all also pins an explicit `:80` `default_server`
  listener so the pre-existing `return 444` behaviour on HTTP is
  preserved.
- `.narinfo` `proxy_cache` deliberately deferred to the tuning follow-up.
- AAAA record skipped pending verification that the OVH box has v6.
- DNS: `nix-cache` dropped from `tailscale_aliases`, added as a direct A
  record to `51.81.46.167`; the stale zone comment rewritten.
