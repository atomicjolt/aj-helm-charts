# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Chart Overview

This is the `catalyst-chart` Helm chart for deploying an Elixir (Phoenix/OTP) application called Catalyst. It manages three distinct deployment types (app, worker, lead-worker) plus a migrations Job, optional Redis subchart, and optional DNS sidecar.

## Common Commands

Build chart dependencies (required before packaging or linting):
```sh
helm dependencies build .
```

Lint the chart:
```sh
helm lint .
```

Render templates locally without installing:
```sh
helm template my-release . -f my-values.yaml
```

Package the chart:
```sh
cd ..  # go up to charts/ directory
helm package catalyst
```

Validate a values file renders correctly:
```sh
helm template my-release . -f my-values.yaml --debug
```

## Architecture: Deployment Types

All three deployments run the same container image (`.Values.image.repository`:`.Values.image.tag`) but are differentiated by their ConfigMap-injected `10-<role>.toml` (`10-app.toml`, `10-worker.toml`, ...), which controls which Catalyst subsystems activate.

| Deployment | Config | Scheduler | Regular jobs | Slow jobs | Phoenix endpoints |
|---|---|---|---|---|---|
| `catalyst-app` | `catalyst-app-config` | off | — | — | on |
| `catalyst-worker` | `catalyst-worker-config` | on | on | off | — |
| `catalyst-lead-worker` | `catalyst-lead-worker-config` | on | off | on | — |

The lead-worker runs `leadWorkerReplicaCount` replicas, which must be 1 (single instance for cluster coordination and slow job processing) or 0 to park an environment; any other value fails the render. Workers use `strategy: Recreate`.

## Config and Secrets

Each pod mounts a projected volume at `/etc/catalyst` that combines:
1. **ConfigMap** `catalyst-config-files` (only when `appConfig.files` is set) — non-secret settings, e.g. `00-default.toml`. Changing them rolls the Deployments (`checksum/config-files` pod annotation).
2. **ConfigMap** `catalyst-{app|worker|lead-worker|dap-worker}-config` — `10-<role>.toml`, role-specific TOML that activates/deactivates Catalyst subsystems. Migrations and cron jobs use the app's.
3. **Secret** `catalyst-config` — app secrets (database URL, vault keys, API keys, etc.), e.g. `20-credentials.toml`. Can be populated via `externalSecrets.config`.

Catalyst (from the release that added `Catalyst.TomlDirProvider`) loads every `*.toml` in `/etc/catalyst` in filename order, later files deep-merging over earlier ones, so the numeric prefixes set precedence. Older Catalyst images read only `shared.toml` and `specific.toml` and fail to boot with this chart. Filenames must be unique across the three sources; duplicate paths stop pods from starting.

The app also uses `REPLACE_OS_VARS=true` and `ERLANG_NAME` set from the pod IP (for Erlang clustering).

## Migrations

Migrations run as a Helm hook Job (`post-install,pre-upgrade`) that executes `Catalyst.ReleaseTasks.migrate(nil)`. Every deployment also has a `check-migrations` init container that blocks pod startup until migrations are current.

## DNS Sidecar (optional)

When `dnsSidecar.enabled: true`, the worker deployment gets an Unbound DNS caching sidecar (native Kubernetes sidecar: init container with `restartPolicy: Always`, requires Kubernetes 1.29+). It overrides the pod's DNS to `127.0.0.1` and forwards:
- `cluster.local.` → cluster DNS (CoreDNS)
- Zones in `clusterForwardZones` (default: `amazonaws.com.`) → CoreDNS
- All other traffic → `forwarders` (default: AWS Route53 at `169.254.169.253`)

The DNS sidecar config is rendered via `tpl` so it supports Helm template expressions. Metrics are exposed via the `cyb3rjak3/unbound-exporter` container when `dnsSidecar.metrics.enabled: true`.

## Redis (optional subchart)

When `redis.enabled: true`, the chart pulls in the `groundhog2k/redis` chart (v2.1.2). Key notes:
- Redis password is set via a Secret containing a `redis.conf` block with `requirepass`.
- The service name is `<release-name>-redis` (not `-redis-master` as in the old Bitnami chart — see `UPGRADING_REDIS.md`).
- External secret support available via `externalSecrets.redis`.

## Scheduled Scaling

When `scheduledScaling.enabled: true`, the chart creates CronJobs that use `kubectl patch` to adjust `catalyst-worker` replica counts on a schedule. This creates its own ServiceAccount, Role, and RoleBinding (`worker-scaler`).

## Key Values

Required values that have no defaults and must be provided:
- `image.repository`, `image.tag` — container image repository and tag for all Catalyst deployments (both required; there is no `appVersion` fallback for `tag`)
- `hostname` — used in the ALB Ingress rule and TLS host
- `appReplicaCount`, `workerReplicaCount` — replica counts
- `appResources`, `workerResources`, `leadWorkerResources` — resource requests/limits
- `appIngressClassName` — ingress class (e.g., `alb`)

Optional:
- `panelHostname` — host for the admin panel (`/panel`). When set, it gets its own Ingress rule and TLS host and is written to the app's `10-app.toml` as `panel_host`, and Catalyst 404s `/panel` on any other host. The ALB controller discovers certs for every TLS host, so only set it once an ACM cert covering it exists in that region, or the ingress fails to reconcile.

The `catalyst-config` Secret must exist before install unless `externalSecrets.config.enabled: true` (which creates it via the External Secrets Operator as a pre-install hook).
