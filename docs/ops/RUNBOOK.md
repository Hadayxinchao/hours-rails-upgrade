# Hours operations runbook

How Hours runs in production (phase 2, step 6): deploy with Kamal, error tracking, tracing, backups
and the restore drill. Every optional part is switched on by an environment variable and is off
without it.

## Shape

One server (any VPS with Docker and SSH), deployed with [Kamal 2](../../config/deploy.yml):

| Container | What |
|---|---|
| `hours-web` | Puma behind kamal-proxy; zero-downtime deploys gated on `GET /up` |
| `hours-job` | Solid Queue (`bin/jobs`): emails, webhooks, budget checks, AI requests, backups |
| `hours-db` | Postgres 17 accessory, data in `/root/hours-db/data` on the host |
| `hours-tunnel` | Cloudflare Tunnel accessory: TLS and wildcard subdomains, no inbound ports |

Why a tunnel: every account is a subdomain (`acme.hours.example.com`). kamal-proxy's automatic
HTTPS needs one fixed host and Let's Encrypt can't issue wildcard certificates over HTTP, so TLS ends
at Cloudflare and the tunnel reaches kamal-proxy inside the server. The firewall only needs SSH.

`/up` answers 200 when the app is booted and Postgres answers, 503 otherwise. It needs no host,
session or sign-in, and is excluded from the HTTPS redirect and the request log.

## First deploy

1. Server: install Docker, allow SSH only. Point `hours.example.com` and `*.hours.example.com`
   at a Cloudflare Tunnel whose public hostname routes to `http://kamal-proxy:80`.
2. Secrets in your shell or password manager (names in [`.kamal/secrets`](../../.kamal/secrets);
   the file holds no values): `KAMAL_REGISTRY_PASSWORD` (GitHub token with `write:packages`),
   `SECRET_KEY_BASE` (`bin/rails secret`), `POSTGRES_PASSWORD`, `TUNNEL_TOKEN`, SMTP and S3
   credentials, and the optional ones below.
3. `KAMAL_HOST=<server ip> bin/kamal setup`. It boots the accessories, builds and pushes the
   image, and starts web and job. The entrypoint prepares the databases and migrates every tenant
   schema.

## Releases

| Task | Command (prefix `KAMAL_HOST=<ip>`) |
|---|---|
| Deploy | `bin/kamal deploy` (new container must pass `/up` before traffic moves) |
| Roll back | `bin/kamal rollback <version>`; versions: `bin/kamal app containers` |
| Logs | `bin/kamal logs` (tagged with subdomain and request id) |
| Console | `bin/kamal console` |
| psql | `bin/kamal dbc` |

Migrations run on boot of the new version, before it takes traffic. Keep them backward compatible
with the running version (add columns first, remove them a release later).

## Error tracking

Set `SENTRY_DSN` to a Sentry project or a self-hosted [GlitchTip](https://glitchtip.com)
(Sentry-compatible, open source). Reported: unhandled exceptions in requests and jobs, and
everything the app reports with `Rails.error.report` (e.g. a failed Claude API call). Each event
carries the **tenant**, the **numeric user id**, the **request id** and the **release**
(`KAMAL_VERSION`, i.e. the git commit). Not sent: names, emails, IP addresses, cookies, request
bodies (`send_default_pii = false`, checked in `spec/requests/error_tracking_spec.rb`).

## Tracing

Set `OTEL_EXPORTER_OTLP_ENDPOINT` (and `OTEL_EXPORTER_OTLP_HEADERS` for a hosted backend such as
Grafana Cloud or Honeycomb) to export OpenTelemetry traces over OTLP/HTTP. Instrumented: Rack and
controllers, Active Record and raw `pg` queries (statements obfuscated), views, mailers, Active Job,
`Net::HTTP` (webhooks, Slack), and the Anthropic SDK's own `anthropic.messages.create` span. Spans
carry `hours.tenant` and `enduser.id`.

Only traces that start with a request or a job are kept (`Observability::RequestAndJobSampler`).
Without it, Solid Queue and Solid Cable polling Postgres every second would make most of the traces.
Set `OTEL_TRACES_SAMPLER` to override it (e.g. `parentbased_traceidratio` with
`OTEL_TRACES_SAMPLER_ARG=0.1` on a busy install).

## Backups

Set `BACKUP_S3_BUCKET` (+ `BACKUP_S3_ENDPOINT` for R2/B2/MinIO, `BACKUP_S3_REGION`,
`BACKUP_S3_ACCESS_KEY_ID`, `BACKUP_S3_SECRET_ACCESS_KEY`), or `BACKUP_DIR` for a directory. Then
the job container runs:

| When (UTC) | Job | What |
|---|---|---|
| Daily 02:30 | `DatabaseBackupJob` | `pg_dump --format=custom` of the primary database (all tenant schemas) and a JSON manifest: SHA-256, size, and the row count of every table, taken from the **same snapshot** as the dump (`pg_export_snapshot`). Keeps the newest `BACKUP_KEEP` (14). |
| Sunday 04:00 | `BackupVerifyJob` | The restore drill: downloads the newest backup, checks the checksum, restores it into a scratch database on the same server, compares every table's row count with the manifest, drops the scratch database. |

A failure in either raises, so it shows up in error tracking and as a failed job. The cache and
queue databases are not backed up: the cache is disposable, and losing queued jobs on a restore is
acceptable here (recurring jobs reschedule themselves).

Use a bucket only for backups, with a key that can't delete (or object lock/versioning), so a
compromised server can't remove its own backups. Encryption at rest is the bucket's.

By hand:

    bin/kamal backup          # backup now
    bin/kamal backup-check    # restore drill now
    bin/kamal backups         # list

## Restoring for real

1. Pick the backup (`bin/kamal backups`) and run the drill on it first:
   `bin/kamal app exec --roles=job --reuse "bin/rails backup:verify NAME=hours-20261212T023000Z"`.
2. Stop web and jobs so nothing writes meanwhile: `bin/kamal app stop`.
3. Restore in a one-off container (no `--reuse`). This replaces all data, so the task asks for the
   database name as confirmation. It checks the checksum, then runs `pg_restore --clean
   --single-transaction --exit-on-error` (all or nothing):
   `bin/kamal app exec --roles=job "bin/rails backup:restore NAME=hours-20261212T023000Z CONFIRM=hours_production"`.
4. `bin/kamal app boot`, check `/up`, sign in to one account, and compare a few counts with the
   manifest.

Recovery point: up to 24 hours of data. For less, add WAL archiving (e.g. pgBackRest or WAL-G);
not set up here.
