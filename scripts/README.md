# Host scripts

The deploy script, the host layout it manages and the settings that live only on the host. Commands below run as root on the host from a checkout of the repository root. How a push deploys and rolls back is in the [root README](../README.md#deployment).

## Host layout

```
/opt/proxy/
  docker-compose.yml      copy of the repo file (deploy-managed)
  proxy.env               host-only settings, root 0600, never in git (see below)
  deploy.log              one line per deploy, rollback and refusal
  config/                 mounted read-only as /etc/caddy
    current -> releases/<sha>   the live release (symlink swapped by deploys)
    releases/<sha>/       Caddyfile, docker-compose.yml, smoke/, sites/, MANIFEST.sha256
    certs/                origin certificate pairs (host-only)
  sites/                  mounted read-only as /srv (static roots)
```

The container runs `caddy run --config /etc/caddy/current/Caddyfile`. The mount is
the directory, so the symlink is resolved inside the container and a swap is
picked up on reload. Mounting `current` itself would pin the release that was
current at container start.

## Host-only settings (`proxy.env`)

`OPS_USER_{1,2,3}_{EMAIL,USERNAME,FULL_NAME}` are the named operator accounts.
Both panels use the same keys: the metrics vhost passes the Access email through
to Beszel only when it equals one of the `OPS_USER_n_EMAIL` values (exact match;
anyone else is shown the shared viewer), and the Cronicle identity page answers
with that user's username and full name. They are kept out of git on purpose. The
file is `/opt/proxy/proxy.env`, mode `0600`, owned by root, and is passed to the
container with `env_file`. Caddy substitutes the values when it loads the config.
CI uses dummy values (`ops{1,2,3}@example.invalid`), so validation never sees the
real list, and the edge policy refuses any regex, empty or wildcard match on the
Access email header.

The file is rendered by `infisical-agent` from Infisical (`droplet-deploy`, `prod`,
`/proxy`). To change a value, change it in Infisical. Within a minute the agent
re-renders the file and runs `deploy-proxy apply-env`, which:

1. does nothing if the file's hash equals the last applied one;
2. refuses an empty render, and a render it already rejected;
3. runs `caddy validate` on the current release in a throwaway container with the
   same image, mounts and `env_file` (`docker compose run`);
4. recreates `proxy-caddy` (Caddy reads env only at container creation) and
   smokes every hostname against the current release's `smoke/baseline.txt`;
5. on any failure puts the last applied `proxy.env` back (kept as
   `/var/lib/infisical-agent/proxy.env.applied`), recreates again if it had
   already recreated, and logs `apply-env: ROLLBACK` to `deploy.log`. Fix the
   value in Infisical; the next render is tried again.

It takes the deploy lock, so it never runs alongside a deploy. The deploy key
cannot trigger it: the forced command gets no arguments.
