# webgooh-proxy

The edge config for a small shared server: one Caddy container in front of
several sites and apps, managed as code. Changes go through a pull request, a
validation gate, and an automatic deploy with rollback. Nobody edits the live
config on the server.

It is a real setup, not a demo: it routes 20 public hostnames on one host, most of
them behind Cloudflare, and it is what keeps them up.

## Features

- **Origin lock.** Sites behind Cloudflare only answer requests that come from
  Cloudflare's published ranges. Anything else is aborted, so Access and the WAF
  cannot be bypassed by hitting the server directly. Every origin-certificate site
  imports the same `cfonly` snippet; the policy check fails if one does not.
- **Admin hostnames off the public listener.** `cron`, `metrics` and `errors.webgooh.tech`
  trust the identity headers Cloudflare Access sets, so they listen on
  `127.0.0.1:8080` only and are reached through the Cloudflare Tunnel `webgooh-admin`
  (stack `cloudflared` in webgooh-stacks). No request to the server's address, from
  any Cloudflare account or none, can reach them or forge those headers. The Cronicle
  identity page `webgooh.tech/_cronicle-identity` is served the same way, by a tunnel
  path rule, because `webgooh.tech` itself goes through the tunnel to kamal-proxy. The policy
  check exempts loopback-only servers from `cfonly`, and the deploy smoke asks them on
  that origin (third column of `smoke/baseline.txt`).
- **Per-site headers.** Shared snippets set HSTS, `nosniff`, framing and referrer
  policy on static sites and strip server fingerprints. Cache headers, fallbacks and
  site-specific headers live in each site's own nginx image.
- **Loopback only.** Apps listen on `127.0.0.1`. The policy check fails on any
  `reverse_proxy` upstream that is not loopback.
- **Validated GitOps deploy.** A pull request must pass `caddy fmt`,
  `caddy validate` in the exact image the host runs, the edge policy on the
  adapted JSON, a secret scan of the full history, and the host-script tests.
  Merges to `main` deploy through a forced command on the host.
- **Automatic rollback.** The host validates the new release inside the running
  container, switches atomically, reloads, then checks every hostname against
  `smoke/baseline.txt`. Any difference restores the previous release, compose and
  helpers, and fails the run. Drift (a release edited on the host) blocks a deploy
  before anything changes.
- **Least privilege.** The deploy key can run one script, `restrict`-ed in
  `authorized_keys`. The workflow runs only on pushes to `main` and manual dispatch
  from the owner, in an environment restricted to `main`. Pull requests and forks
  never receive secrets.

## Architecture

```mermaid
flowchart LR
    V[Visitor] --> CF[Cloudflare<br/>cache, WAF, Access]
    CF -->|origin cert, cfonly| C
    CF -->|Cloudflare Tunnel, admin hostnames| T[cloudflared] -->|127.0.0.1:8080| C
    V2[Let's Encrypt site] -->|public TLS| C
    subgraph Droplet
        C[proxy-caddy<br/>this repo] -->|loopback| A1[app containers]
        C -->|/srv| S[helper pages]
    end
    G[git push / PR] --> CI[CI gate<br/>caddy validate, policy, gitleaks]
    CI --> D[deploy on main<br/>forced command]
    D -->|validated release + smoke| C
```

One `proxy-caddy` container on the host network serves every hostname from `Caddyfile`: Cloudflare-proxied sites behind the origin lock, admin hostnames only on loopback through the Cloudflare Tunnel, apps and static sites (nginx images deployed with Kamal) over loopback, and the Access helper pages in `sites/` from `/srv`. A pull request passes `scripts/check.sh` (format, `caddy validate` in the host's image, the edge policy on the adapted JSON), and a merge deploys through the host's `deploy-proxy` forced command, which smoke-tests every hostname against `smoke/baseline.txt` and rolls back on any difference. TLS keys and the sites' files never live here.

## Usage

### Add a site

1. Put the TLS material for the domain under `config/certs` on the host, or use
   `tls internal` / Let's Encrypt if the domain is not behind Cloudflare.
2. Add the site block to `Caddyfile`. If it is behind Cloudflare, `import cfonly`.
   Use `reverse_proxy 127.0.0.1:3100` (kamal-proxy) for apps and static sites, which
   ship as their own images.
3. Add the hostname and its expected status to `smoke/baseline.txt`. Get the status
   on the host: `curl -sk -o /dev/null -w '%{http_code}' --resolve host:443:127.0.0.1 https://host/`.
4. `scripts/check.sh` locally. Open a PR. The job summary lists added and removed
   hostnames. Merge, and the deploy runs.

The policy check fails if a hostname appears without a baseline entry, or if a
Cloudflare-proxied site lacks the origin lock.

## Development

```sh
scripts/check.sh
```

The same gate runs in CI and before every deploy on the host. `scripts/test/` tests the host script with fake `docker` and `curl`.

## Deployment

Merges to `main` deploy through a forced command on the host.

### Roll back

Automatic: a failed reload or smoke test rolls back on the host and the run fails.

Manual, to any commit already on `main`:

```
gh workflow run deploy.yml --repo Jubstaaa/webgooh-proxy --ref main -f ref=<commit-sha>
gh run watch --repo Jubstaaa/webgooh-proxy
```

The workflow refuses commits that are not on `main`. The release directories
kept on the host are the last 10, plus the current and previous one, so any recent
commit redeploys with no rebuild.

### Emergency (GitHub or the deploy path is down)

Only if `deploy-proxy` cannot run. As root on the host:

```
cd /opt/proxy
ls config/releases                                  # choose a known-good release
ln -s releases/<good-sha> config/.current.next && mv -T config/.current.next config/current
docker exec proxy-caddy caddy reload --config /etc/caddy/current/Caddyfile --adapter caddyfile
echo "$(date -u +%FT%TZ) MANUAL current -> <good-sha>" >> deploy.log
```

Then fix `main` through a PR and redeploy it. Never edit a file under
`config/releases/` in place: the next deploy refuses it as drift.

### Host

The host layout and the host-only settings in `proxy.env`: [scripts/README.md](scripts/README.md).

### Secrets and settings

| Name | Where | What |
| --- | --- | --- |
| `PROXY_DEPLOY_HOST` | repo secret | Address of the host, used only by `deploy.yml`. |
| `PROXY_DEPLOY_KNOWN_HOSTS` | repo secret | Pinned host key for that address. |
| `PROXY_DEPLOY_SSH_KEY` | repo secret | Private key for the forced command. Only the public half exists on the host. |
| `OPS_USER_{1,2,3}_{EMAIL,USERNAME,FULL_NAME}` | Infisical `droplet-deploy` / `prod` / `/proxy`, rendered to `/opt/proxy/proxy.env` | Named operator accounts for the metrics panel and the Cronicle identity page. |

The host's `authorized_keys` entry for the deploy key is
`restrict,command="/usr/local/bin/deploy-proxy"`. `restrict` disables pty,
forwarding and agent use. To rotate: add a new key line, update the secret, deploy,
then remove the old line.

The host script `/usr/local/bin/deploy-proxy` is a copy of `scripts/deploy-proxy.sh`,
installed by hand as root when the script itself changes (deliberately not by the
deploy: a release that could replace its own forced command would turn the deploy
key into root on the host). Install it from `main` after the PR merges. Check with
`cmp /usr/local/bin/deploy-proxy scripts/deploy-proxy.sh` from a checkout.

## License

[MIT](LICENSE)
