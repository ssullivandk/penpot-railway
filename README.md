# penpot-railway

The Penpot **frontend** image, adapted for Railway.

Penpot's backend, exporter and MCP server all run on Railway from their
published images with environment variables alone. The frontend needs this one
layer on top of `penpotapp/frontend`, for gaps no Railway setting reaches:

| Gap | Why the published image cannot cover it |
|---|---|
| `worker_processes auto` | Counts the host's 48 cores, not the container's CPU quota; with `worker_connections 65535` that is >1 GB of connection state at boot. The image's main-context include sits below the directive, and nginx rejects a duplicate. |
| Resolver address family | Railway's private network routes IPv6 only, but `*.railway.internal` also answers with an unroutable 10.x A record. nginx proxies internal upstreams through variables, so it re-resolves per request and round-robins onto the dead address. |
| Resolver, the other way | The same nginx proxies object storage, Google Fonts and raw.githubusercontent.com — none of which publish AAAA — so those locations need IPv4 back. |
| Empty upstream references | `${{service.RAILWAY_PRIVATE_DOMAIN}}` renders empty until that service owns a deployment, baking `http://:6060` into nginx on a template's first boot. |
| Health check target | The image's `/readyz` proxies to the backend, so Railway would fail the frontend's deploy over a dependency it does not own. |

`entrypoint-railway.sh` handles the first four at boot and execs the image's own
entrypoint with `CMD` intact. `nginx-railway-healthz.conf` adds a local
`/healthz` returning 200.

## Build

```
docker build -t penpot-frontend-railway .
```

## Environment

Everything the upstream image reads still applies. This layer only *defaults*
`PENPOT_BACKEND_URI`, `PENPOT_EXPORTER_URI`, `PENPOT_MCP_URI`,
`PENPOT_MCP_URI_WS` and `PENPOT_PUBLIC_URI` when they arrive empty, and sets
`PENPOT_INTERNAL_RESOLVER` when it is unset. Set any of them explicitly to take
over.

Pinned to Penpot **2.17.1**: the frontend, backend, exporter and MCP server
share a secret-key derivation and an API contract, and the MCP plugin treats a
version mismatch as incompatible, so all four move together.

## Licence

Penpot is MPL-2.0. This repository only adds the Dockerfile and the two files
above.
