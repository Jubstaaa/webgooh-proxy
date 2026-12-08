# Host scripts

The deploy script and the host layout it manages. Commands below run as root on the host from a checkout of the repository root. How a push deploys and rolls back is in the [root README](../README.md#deployment).

## Host layout

```
/opt/proxy/
  docker-compose.yml      copy of the repo file (deploy-managed)
  deploy.log              one line per deploy, rollback and refusal
  config/                 mounted read-only as /etc/caddy
    current -> releases/<sha>   the live release (symlink swapped by deploys)
    releases/<sha>/       Caddyfile, docker-compose.yml, smoke/, MANIFEST.sha256
```

The container runs `caddy run --config /etc/caddy/current/Caddyfile`. The mount is
the directory, so the symlink is resolved inside the container and a swap is
picked up on reload. Mounting `current` itself would pin the release that was
current at container start.
