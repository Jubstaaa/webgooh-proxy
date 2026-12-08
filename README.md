# webgooh-proxy

The Caddy config for the one site on the shared server that is not behind
Cloudflare: `www.acwistanbul.com`, with `acwistanbul.com` redirected to it. Its DNS
is hosted elsewhere, so it is served on ports 80 and 443 with Let's Encrypt. Every
other hostname on the server reaches kamal-proxy through the Cloudflare Tunnel
(stack `cloudflared` in webgooh-stacks) and does not pass through this Caddy.
Changes go through a pull request, a validation gate, and an automatic deploy with
rollback. Nobody edits the live config on the server.

## Features

- **Client IP for the app.** Caddy overwrites `X-Forwarded-For`, `X-Real-IP` and
  `Cf-Connecting-IP` with the connecting address, so the app reads the same header
  (`Cf-Connecting-IP`) it reads behind the tunnel, and a client cannot spoof it.
- **Loopback only.** The site proxies to kamal-proxy on `127.0.0.1:3100`. The policy
  check fails on any `reverse_proxy` upstream that is not loopback, and on any
  Cloudflare-proxied site added without the `cfonly` origin lock.
- **Validated GitOps deploy.** A pull request must pass `caddy fmt`,
  `caddy validate` in the exact image the host runs, the edge policy on the
  adapted JSON, a secret scan of the full history, and the host-script tests.
  Merges to `main` deploy through a forced command on the host.
- **Automatic rollback.** The host validates the new release inside the running
  container, switches atomically, reloads, then checks every hostname against
  `smoke/baseline.txt`. Any difference restores the previous release and compose
  file, and fails the run. Drift (a release edited on the host) blocks a deploy
  before anything changes.
- **Least privilege.** The deploy key can run one script, `restrict`-ed in
  `authorized_keys`. The workflow runs only on pushes to `main` and manual dispatch
  from the owner, in an environment restricted to `main`. Pull requests and forks
  never receive secrets.

## Architecture

```mermaid
flowchart LR
    V[Visitor] -->|public TLS, Let's Encrypt| C
    subgraph Droplet
        C[proxy-caddy<br/>this repo] -->|127.0.0.1:3100| K[kamal-proxy] --> A[acw container]
    end
    G[git push / PR] --> CI[CI gate<br/>caddy validate, policy, gitleaks]
    CI --> D[deploy on main<br/>forced command]
    D -->|validated release + smoke| C
```

One `proxy-caddy` container on the host network serves the hostnames in `Caddyfile`. A pull request passes `scripts/check.sh` (format, `caddy validate` in the host's image, the edge policy on the adapted JSON), and a merge deploys through the host's `deploy-proxy` forced command, which smoke-tests every hostname against `smoke/baseline.txt` and rolls back on any difference. TLS keys never live here.

## Usage

### Add a site

A hostname on a Cloudflare zone does not belong here: add a tunnel ingress rule
to kamal-proxy and a proxied CNAME to the tunnel instead. For a site whose DNS is
not on Cloudflare:

1. Add the site block to `Caddyfile`, with `reverse_proxy 127.0.0.1:3100`.
2. Add the hostname and its expected status to `smoke/baseline.txt`. Get the status
   on the host: `curl -sk -o /dev/null -w '%{http_code}' --resolve host:443:127.0.0.1 https://host/`.
3. `scripts/check.sh` locally. Open a PR. The job summary lists added and removed
   hostnames. Merge, and the deploy runs.

The policy check fails if a hostname appears without a baseline entry.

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
| `proxy.env` | Infisical `droplet-deploy` / `prod` / `/proxy`, rendered to `/opt/proxy/proxy.env` | Host-only Caddy environment. The current `Caddyfile` reads none of it; the `OPS_USER_*` keys served the metrics and Cronicle pages that moved to the tunnel. |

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
