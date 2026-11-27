# Penpot frontend (nginx) for Railway.
#
# Everything else in the Penpot stack — backend, exporter and MCP server — runs
# from its published image with environment variables alone. The frontend needs
# one thin layer, for two gaps that no Railway setting can close:
#
#   1. `nginx.conf.template` hardcodes `worker_processes auto;` in the main
#      context, which counts the *host's* cores (48 on Railway) rather than the
#      container's CPU quota. Combined with the file's `worker_connections
#      65535`, that pre-allocates well over a gigabyte of connection state at
#      boot. The image's own main-context include sits *below* that directive,
#      so an override file cannot restate it — nginx rejects a duplicate.
#
#   2. Every internal upstream is proxied through a variable, so nginx resolves
#      it per request through the configured resolver. Railway's private network
#      routes IPv6 only, yet `*.railway.internal` also answers with a 10.x A
#      record that is unroutable from a peer — so a dual-family resolver
#      round-robins onto a dead address. The internal resolver needs
#      `ipv4=off`. The *same* nginx also proxies object storage (via
#      `@handle_redirect`), Google Fonts and raw.githubusercontent.com, none of
#      which publish AAAA, so those locations need IPv4 handed back.
#
# The entrypoint additionally defaults each upstream URI on its shape, because a
# `${{service.RAILWAY_PRIVATE_DOMAIN}}` reference renders empty until that
# service owns a deployment — which would otherwise bake `http://:6060` into
# nginx on a template's very first boot.
FROM penpotapp/frontend:2.19.5

USER root

COPY entrypoint-railway.sh /entrypoint-railway.sh
COPY nginx-railway-healthz.conf /etc/nginx/overrides/server.d/00-railway-healthz.conf

RUN set -eux; \
    bash -n /entrypoint-railway.sh; \
    mv /entrypoint.sh /entrypoint.upstream.sh; \
    mv /entrypoint-railway.sh /entrypoint.sh; \
    chmod 0755 /entrypoint.sh /entrypoint.upstream.sh; \
    chown 1001:0 /etc/nginx/overrides/server.d/00-railway-healthz.conf; \
    chmod 0664 /etc/nginx/overrides/server.d/00-railway-healthz.conf; \
    chown 1001:0 /tmp/nginx.conf.template; \
    chmod 0664 /tmp/nginx.conf.template

USER penpot:penpot

# ENTRYPOINT and CMD are inherited: ["/bin/bash", "/entrypoint.sh"] runs the
# shim above, which execs the image's own entrypoint with CMD intact.
