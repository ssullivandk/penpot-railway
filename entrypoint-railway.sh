#!/usr/bin/env bash
#
# Railway shim for penpotapp/frontend. Runs before the image's own entrypoint,
# which it execs at the end with CMD untouched. See Dockerfile for the why.
set -euo pipefail

log() { echo "railway-shim: $*"; }

# ---------------------------------------------------------------- workers ---
# `worker_processes auto` reads the host's core count (48 here), not the
# container's CPU quota. Derive it from the cgroup so a resize retunes.
workers=2
if [ -r /sys/fs/cgroup/cpu.max ]; then
    read -r quota period _rest < /sys/fs/cgroup/cpu.max || true
    if [ "${quota:-max}" != "max" ] && [ -n "${period:-}" ] && [ "${period}" -gt 0 ] 2>/dev/null; then
        workers=$(( (quota + period - 1) / period ))
    fi
fi
[ "${workers}" -lt 1 ] 2>/dev/null && workers=1
[ "${workers}" -gt 8 ] 2>/dev/null && workers=8

# -------------------------------------------------------------- resolvers ---
# Same derivation the image uses, so an IPv6 nameserver arrives bracketed.
nameservers="$(awk 'BEGIN{ORS=" "} $1=="nameserver" { sub(/%.*$/,"",$2); print ($2 ~ ":")? "["$2"]": $2}' /etc/resolv.conf)"
nameservers="${nameservers%"${nameservers##*[![:space:]]}"}"

# Internal upstreams resolve IPv6-only: the A record `*.railway.internal` also
# answers with is unroutable between services, and nginx would round-robin onto
# it. Callers can still override the whole directive.
if [ -z "${PENPOT_INTERNAL_RESOLVER:-}" ] && [ -n "${nameservers}" ]; then
    export PENPOT_INTERNAL_RESOLVER="${nameservers} ipv4=off"
fi

# The external upstreams — object storage via @handle_redirect, Google Fonts and
# raw.githubusercontent.com via the location.d override — have no AAAA records,
# so they get a resolver of their own that keeps IPv4.
if [ -n "${nameservers}" ]; then
    printf 'resolver %s;\n' "${nameservers}" \
        > /etc/nginx/overrides/location.d/00-railway-resolver.conf
    awk -v ns="${nameservers}" -v workers="${workers}" '
        /^worker_processes / { print "worker_processes " workers ";"; next }
        { print }
        /location @handle_redirect \{/ { print "            resolver " ns ";" }
    ' /tmp/nginx.conf.template > /tmp/nginx.conf.template.railway
else
    awk -v workers="${workers}" '
        /^worker_processes / { print "worker_processes " workers ";"; next }
        { print }
    ' /tmp/nginx.conf.template > /tmp/nginx.conf.template.railway
fi
cat /tmp/nginx.conf.template.railway > /tmp/nginx.conf.template
rm -f /tmp/nginx.conf.template.railway
log "worker_processes=${workers} resolver='${PENPOT_INTERNAL_RESOLVER:-unset}'"

# ------------------------------------------------------------------- URIs ---
# A `${{service.RAILWAY_PRIVATE_DOMAIN}}` reference renders as an empty string
# until that service owns a deployment, which yields `http://:6060` — set, so
# neither the image's `:-` default nor nginx's own fallbacks rescue it.
default_uri() {
    local name="$1" fallback="$2" current="${!1:-}"
    case "${current}" in
        "" | "http://:"* | "https://:"*)
            export "${name}=${fallback}"
            log "defaulted ${name}"
            ;;
    esac
}
default_uri PENPOT_BACKEND_URI  "http://penpot-backend.railway.internal:6060"
default_uri PENPOT_EXPORTER_URI "http://penpot-exporter.railway.internal:6061"
default_uri PENPOT_MCP_URI      "http://penpot-mcp.railway.internal:4401"
default_uri PENPOT_MCP_URI_WS   "http://penpot-mcp.railway.internal:4402"

# The public URI is baked into the SPA's config.js at boot; recover it from
# Railway's own variable if the reference has not resolved yet.
case "${PENPOT_PUBLIC_URI:-}" in
    "" | "https://" | "http://")
        if [ -n "${RAILWAY_PUBLIC_DOMAIN:-}" ]; then
            export PENPOT_PUBLIC_URI="https://${RAILWAY_PUBLIC_DOMAIN}"
            log "defaulted PENPOT_PUBLIC_URI to ${PENPOT_PUBLIC_URI}"
        fi
        ;;
esac

exec /bin/bash /entrypoint.upstream.sh "$@"
