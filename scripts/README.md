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
    releases/<sha>/       Caddyfile, docker-compose.yml, smoke/, MANIFEST.sha256
```

The container runs `caddy run --config /etc/caddy/current/Caddyfile`. The mount is
the directory, so the symlink is resolved inside the container and a swap is
picked up on reload. Mounting `current` itself would pin the release that was
current at container start.

## Host-only settings (`proxy.env`)

The file is `/opt/proxy/proxy.env`, mode `0600`, owned by root, and is passed to the
container with `env_file`; Caddy substitutes its values when it loads the config.
The current `Caddyfile` reads none of them. The `OPS_USER_{1,2,3}_*` keys it still
holds served the metrics and Cronicle identity pages, which no longer pass through
Caddy, and can be deleted from Infisical.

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
