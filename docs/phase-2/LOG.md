# Phase 2 log

## Step 1: invoicing (tag `phase2/1-invoicing`)

Design and decisions: [PLAN.md](PLAN.md#step-1-invoicing).

### What was built

| Area | Change |
|---|---|
| Rates | `projects.hourly_rate_cents`, `mileage_rate_cents`; `clients.currency` (ISO code, 8 supported). Forms take decimals ("85.50"); `MoneyAttribute` converts to integer minor units |
| Invoices | `invoices` + `invoice_lines`; `hours.invoice_id` / `mileages.invoice_id` with foreign keys |
| Building | `InvoiceBuilder`: locks the selected entries `FOR UPDATE`, re-checks them (right client, billable, not billed, rate set), groups hours by project + category and mileage by project, snapshots unit prices, applies tax (half-up), marks entries billed, all in one transaction |
| Numbering | `YYYY-NNNN` per account and year under `pg_advisory_xact_lock`, plus a unique index |
| Lifecycle | draft → sent → paid; sent → void; drafts can be deleted. Void and delete release entries; void keeps the number |
| Locking | An entry on an invoice can't change hours, date, project, category or user, and can't be deleted. The edit and delete screens now show the reason (they used to say "deleted" or a generic error) |
| UI | "Ready to invoice" per client on Billables, with value at current rates; invoice form (issue date, payment term, tax, notes, entry selection); invoice list with overdue status; invoice page with actions |
| PDF | Prawn + prawn-table, DejaVu Sans (added `fonts-dejavu-core` to the image) so `€ £ ₫` and accented names render |
| Demo | Demo clients in USD/EUR/GBP with rates; each client has a paid and a sent (some overdue) invoice |

### Findings

- **Proving the numbering is race-free.** A spec runs four invoice creations in parallel threads, each
  on its own connection, released at the same moment. With the advisory lock all four get
  `2026-0001…0004`. With the lock commented out the same spec fails in 2 of 3 runs with
  `PG::UniqueViolation`, so the test really exercises the race. (The first version used 8 threads
  and hung: the pool has 5 connections, so threads waited for a connection forever behind the
  barrier. That was a test problem, not an app one.)
- **Prawn pins `bigdecimal` to 3.x** through `ttfunk`, which moved it from 4.1.3 to 3.3.1. That's
  fine on Ruby 3.4 (no advisories), and it's noted here so a future bump isn't a surprise.
- **Refused deletes reported success.** `EntriesController#destroy` ignored the return value of
  `destroy`, which never mattered before because nothing could block a delete. With invoice locking
  it would have said "deleted" while keeping the entry. Fixed, with feature specs.

### Result

330 examples, 0 failures (+22). Brakeman 0, bundler-audit 0, `zeitwerk:check` clean.
Verified in the browser on the demo stack: rates, "Ready to invoice", creating an invoice with
21% tax, the PDF, and the status flow.

## Step 2: timer and Hotwire (tag `phase2/2-timer`)

### What was built

| Area | Change |
|---|---|
| Hotwire | importmap-rails + turbo-rails + stimulus-rails, served by Sprockets next to the existing jQuery bundle. Turbo Drive is **off** for now: the jQuery code binds on page load and would not re-run after a Drive visit. The new features opt in with `data-turbo="true"` |
| Quarter hours | `hours.value` integer → `decimal(6,2)`, in 0.25 steps (15 min), max 24 per entry. Read back as `3` or `1.5`, never `3.0` or BigDecimal's `0.15e1`, so views, CSV, chart JSON and the audit trail keep their format |
| Timer | One running timer per user, stored on the server (survives reloads, tabs, devices). Start/stop/discard answer with Turbo Streams that replace the panel and a navbar badge; without JavaScript the same forms post and redirect. Stopping rounds up to the next quarter hour and logs an entry dated on the start day; over 24 h it refuses and keeps the timer. A Stimulus controller shows the clock |
| Live feed | New entries appear in everyone's activity feed in the same account: Action Cable over **Solid Cable** (Postgres, still no Redis), Turbo Stream `prepend`. `relative-date` Stimulus controller replaces `feed.js` (which only ran on page load, so it missed live entries) |
| Inline editing | "My Entries" rows switch to an inline form (Turbo Stream `replace`) and back on save or cancel; errors stay in the row. The classic edit page still works |

### Findings

- **Multi-tenancy, twice more.**
  - *WebSocket connections* are opened outside any controller, so Apartment is still on the public
    schema. Loading the Warden user there finds nobody, or another account's user with the same id.
    `ApplicationCable::Connection` resolves the account from the subdomain and loads the user inside
    that tenant (spec'd).
  - *Broadcast rendering* runs in a job. Turbo's `broadcast_*_later` job is a plain
    `ActiveJob::Base`, so it would render the entry from the public schema. `BroadcastActivityJob`
    is an `ApplicationJob` (tenant-aware). The spec puts an entry and a user named "Mallory" with
    the same ids in the public schema and checks that the broadcast says "Alice". The stream name
    includes the account and is signed, so a page can only subscribe to its own account's feed.
- **The single-database fallback from hop 5 never worked.** `cache`/`queue` (and now `cable`) fell
  back to `DATABASE_URL`, i.e. the primary database itself. Then `db:prepare` sees an existing
  database, only migrates, and never loads the Solid schemas. Verified on a fresh database: zero
  Solid Cache/Queue/Cable tables. It went unnoticed because every compose file set separate URLs.
  The demo only hit it because the new `cable` entry had no explicit URL, and the live feed stayed
  silent with `relation "solid_cable_messages" does not exist`. They now default to
  `<primary>_cache`, `_queue` and `_cable` on the same server (the Rails 8 layout). Re-verified:
  1, 13 and 1 tables created from `DATABASE_URL` alone.
- **`has_one` + `build_*` deletes.** `current_user.build_timer` on a user who already has a timer
  replaces it, and with `dependent: :destroy` deletes the running one. The controller checks first;
  a request spec starts twice and asserts the first start time survives.
- **`belongs_to` isn't required in this app.** The app still runs with the old framework default,
  so a timer without a category reached the database and hit `NOT NULL`. Found by the "missing
  category" feature spec; explicit validations added.
- **Audit page crashed on changes without a user** (console, imports, jobs): `link_to user_path(nil)`.
  Now shown as "System", with a spec. This surfaced because running a job inline in a feature spec
  resets `CurrentAttributes`, where `audited` keeps the acting user.
- **Account deletion rendered the navbar after dropping the schema.** It's harmless until the
  navbar queries a tenant table (the timer badge). The user is now signed out before the goodbye
  page.
- **Specs that relied on the old rules were updated, not deleted:** "hours must be integers" became
  "quarter hours are accepted, other fractions are rejected"; 100- and 1,000-hour test entries
  became realistic values.

### Not done in this step

Replacing select2, Pikaday and the other jQuery plugins, and turning Turbo Drive on. That's a
page-by-page migration better done separately; the new UI (timer, inline editing) already uses
plain `<select>` and `<input type="date">`.

### Result

352 examples, 0 failures (+21). Brakeman 0, bundler-audit 0, `zeitwerk:check` clean.
Verified in the browser on the production-mode demo stack: the timer starts and stops without a
reload (40 min → 0.75 h), the navbar badge ticks on every page, an entry created by another user in
a separate process appears in the open dashboard's feed, and inline editing saves in place.

## Step 3: budget alerts (tag `phase2/3-budget-alerts`)

### What was built

| Area | Change |
|---|---|
| Money budgets | `projects.budget_amount_cents` next to the existing hours budget, in the client's currency. "Spent" is the logged hours and kilometres at the project's current rates; it's unknown (and the amount budget is skipped) while work is logged without a rate |
| Status | Each budget shows a meter on project cards and pages: neutral below 80%, amber "almost used up" from 80%, red "over budget" from 100% (`role="meter"` with ARIA values) |
| Alerts | `BudgetMonitor` records each reached threshold (80 / 100, per hours and amount) in `budget_alerts` and emails the account owner (everyone in single-tenant mode) through Solid Queue. Each alert goes out once. Passing several thresholds at once sends one email, for the highest. Dropping back below (budget raised, entry deleted) re-arms it |
| Triggers | After hours or mileage are created, changed or deleted (both projects when an entry moves), and after a budget or rate changes: `BudgetCheckJob`, tenant-aware like the other jobs |
| Demo | Projects have amount budgets in three states (under, warning, over). Their current state is recorded without email on reset, so only new crossings alert |

### Findings

- **Exactly-once without locks.** Two entries saved at the same moment start two checks. Each
  inserts its thresholds with `INSERT … ON CONFLICT DO NOTHING RETURNING threshold` on the unique
  index, and only the check that actually inserted a row sends the email. A spec pre-inserts the
  row ("the other check won") and asserts no email.
- **`saved_changes` outlives the save it describes.** The "re-check when a budget or rate changes"
  condition first read `saved_changes` in `after_update_commit`. A project created and then touched
  by an entry in the same flow still carried the create's changes, so it checked twice. The change
  is now noted in `after_update` and acted on at commit; a spec checks that a touch doesn't trigger.
- **`Project#reload` kept stale totals.** `total_hours_spent` and friends are memoized (part of
  the hop 6 performance work), and `reload` only refreshes attributes. Harmless in requests and
  jobs, which load fresh objects, but wrong for any caller that reloads. `reload` now clears them.
  The monitor spec caught it.

### Result

366 examples, 0 failures (+14). Brakeman 0, `zeitwerk:check` clean.
Verified on the demo stack: cutting a project's amount budget from $46,000 to $40,000 in the form
sent "Webshop relaunch has used 83% of its budget" to the owner through Solid Queue (seen in
Mailpit), with the amounts and a link into the account.

## Step 4: API and integrations (tag `phase2/4-api`)

### What was built

| Area | Change |
|---|---|
| API tokens | Profile → API tokens: named personal tokens (`hrs_…`), shown once. Only a SHA-256 digest is stored; tokens can be revoked; last use is recorded (throttled to one write a minute) |
| REST API v1 | `/api/v1`: `me`, projects (with budget usage), categories, hours (filters, create/update/delete own, invoiced entries locked), timer (start/stop/discard). JSON errors with a code and per-field details; `Link` + `X-Total-Count` pagination; 300 requests/minute per token via Rails 8 `rate_limit` on Solid Cache |
| OpenAPI | [`docs/api/openapi.yaml`](../api/openapi.yaml) (3.1), served at `/api/v1/openapi.yaml` with the account's own server URL. Request specs validate every response against it (json_schemer), and a spec fails if a route is undocumented or a documented path doesn't exist |
| Webhooks | Integrations (owner): endpoints subscribe to `hour.created/updated/deleted`, `invoice.sent/paid`. Signed (`Hours-Signature: t=…,v1=HMAC-SHA256`, Stripe-style), with a delivery id for de-duplication, retried with backoff on 5xx/408/429/timeouts, turned off after 15 consecutive failures, "Send test" button. Secrets are encrypted with Active Record Encryption |
| Slack | `/hours 1.5h booking dev Fixed reminders #backend`, `start`, `stop`, `status`. Durations like 2h, 45m, 1h30m (rounded up to quarter hours); projects and categories by slug, name or a unique prefix. Requests verified with Slack's signature (and a 5-minute replay window); the workspace maps to the account, and a Slack user is linked to a Hours user through a signed, expiring link that only works on that account |

### Security decisions

- **SSRF:** webhook URLs are user input that the server will request. `WebhookUrlGuard` requires
  https and no credentials in the URL. It resolves the host and refuses loopback, private,
  link-local (including the cloud metadata address 169.254.169.254), CGNAT, multicast and IPv6
  equivalents, including IPv4-mapped IPv6. It refuses if *any* answer is private. Delivery
  connects to the checked IP (`Net::HTTP#ipaddr=`, TLS name unchanged), so DNS rebinding between
  the check and the connection can't redirect it. It is checked on save and again on every
  delivery.
- **Tenant isolation** for the new entry points, each with a spec: API tokens live in the account
  schema and the schema is chosen from the subdomain before the token lookup, so one account's
  token is a 401 on another account's address. Slack link codes are signed, expire after 15
  minutes and are rejected on any other account. Webhook delivery jobs are tenant-aware.
- **Public demo:** every visitor is the owner, so creating webhooks and connecting Slack are
  disabled in demo mode (otherwise the demo server could be used to POST to arbitrary URLs).
  API tokens stay available.
- **Keys:** Active Record Encryption keys come from `ACTIVE_RECORD_ENCRYPTION_*`, or are derived
  from `SECRET_KEY_BASE`. If you rotate `SECRET_KEY_BASE`, set the old derived keys explicitly
  first, or webhook secrets become unreadable (re-creating the webhooks also works).

### Findings

- **The production image didn't contain the OpenAPI file.** `Dockerfile.dockerignore` excludes
  `docs/`, so `/api/v1/openapi.yaml` returned 500 in the image while every spec passed. Found by
  calling it on the demo stack; `docs/api` is now re-included. (An inline comment on the same
  line as the `!` pattern silently became part of the pattern on the first try.)
- **Order-dependent failures from the existing suite.** Three old specs call `Timecop.scale(600)`
  and never `Timecop.return`. Every later spec in the process ran with time 600× faster, so the
  new rate-limit spec's one-minute counter expired mid-test, depending on test order. A global
  `after { Timecop.return }` fixes it; the suite passed three times in a row afterwards.
- **`rate_limit` keeps its store from class-load time**, so specs couldn't point it at a memory
  store (the test env's cache is a null store, which never limits). A small delegating store module
  solves it without test-only branches in the controller.
- Rack is 2.2 here, so RSpec's `have_http_status(:unprocessable_content)` doesn't know the
  symbol; Rails itself accepts it. Specs use 422.

### Result

411 examples, 0 failures (+45). Brakeman 0, bundler-audit 0, `zeitwerk:check` clean.
Verified on the production-mode demo stack: a token created in the UI works against `/me`,
`/projects` (pagination headers, budget usage) and `POST /hours` (201, tags from the description,
422 with a field error for 1.1 h), and a wrong token gets 401. Signed Slack commands (generated
like Slack signs them) went through linking in the browser, then `1.5h`, `50m` (rounded),
`start`/`status`/`stop`. All of them appeared in the open dashboard's live feed. A forged
signature got 401. Webhook delivery to an external receiver was verified with WebMock in specs
rather than against a real third-party URL.

## Extra: command-line client (`cli/`)

A `hours` command built on the step 4 API: [`cli/README.md`](../../cli/README.md).

| | |
|---|---|
| Packaging | Gem `hours-cli` in `cli/`, Ruby ≥ 3.1, **standard library only** (net/http, json, optparse), so it installs anywhere with no dependency conflicts |
| Commands | `login`/`logout`/`whoami`, `projects`, `categories`, `log`, `list`, `edit`, `delete`, `start`/`stop`/`status`/`discard`, `report` |
| Conventions | Same as Slack: durations `2h`/`45m`/`1h30m`, rounded up to quarter hours; fuzzy project/category names that refuse to guess between several matches |
| Config | `~/.config/hours/config.json` (0600, token checked before saving), overridable by `HOURS_URL`/`HOURS_TOKEN` or flags |
| Scripting | `--json` everywhere; distinct exit codes for usage, auth, not found, rejected, network and rate limit; errors on stderr with the server's reason |
| Pagination | Follows the API's `Link: rel="next"` headers, so reports cover every page |

### Findings

- **WebMock was still 1.18.0 (2014).** Its fake socket has no `close`, so `Net::HTTP.start`
  blocks failed on Ruby 3.4. Phase 1 never hit it because no spec used that pattern. Updated to
  3.40.0 (test-only; it's the same change as the open Dependabot PR); the full suite still passes.
- **WebMock's `to_rack` shares one session hash across all requests of a stub**, which broke
  Rack 2.2's session middleware from the second request on. The spec drops those keys before
  calling Rails, like a real CLI request without cookies.
- **Server errors were printed twice** (message, then the same text as `base:`). Fixed; only
  field-specific details are listed under the message.

### Result

422 examples, 0 failures (+11 CLI end-to-end specs). The gem builds and installs cleanly.
Verified from a terminal (Ruby 3.4.6) against the demo stack: login (config written 0600), every
command, `--json | jq`, and the error exit codes (3 not found, 4 invoiced entry, 1 unknown
project, 2 revoked token).

## Step 5: AI assistance (tag `phase2/5-ai`)

Two features on the Claude API, both shown only when the server has credentials
(`ANTHROPIC_API_KEY`, or `AI_ENABLED=true` after `ant auth login`).

| | |
|---|---|
| Natural-language entry | On the dashboard: "2h yesterday booking app fixing reminders #backend, 45m standup" becomes rows to review (project, category, hours, date, description), replaced in place with Turbo Streams. **Nothing is saved until the user ticks rows and clicks Save**, and saving goes through the normal `Hour` validations, all or nothing |
| Not guessing | Claude gets the account's projects and categories as id lists and must answer `0` when a name doesn't clearly match. Every value is checked again on the server (ids exist and aren't archived, 0 < hours ≤ 24 rounded up to the quarter, date within the last year). A row with anything unresolved is highlighted and starts unticked |
| Client update | On the client page: pick a period and language (English, Vietnamese, Dutch), get a short summary and highlights to edit and copy. **Totals per project and category are computed by Hours** and shown next to the draft; the model is told not to mention hours or money |
| Privacy | The summary request carries project/category names, dates and work descriptions only: no user names or emails (asserted in a spec). Repeated descriptions are sent once with their dates |
| Request | `Ai::Claude` is the only class that talks to the API: model `claude-opus-5-5`, structured outputs (`output_config.format` with a JSON schema), effort `low` for parsing and `medium` for writing, system prompt sent with `cache_control`. Server-side refusal fallback is on (`fallbacks: :default`, beta `server-side-fallback-2026-07-01`) |
| Cost control | Every call is written to `ai_requests` with input, output and cache-read tokens and duration. Each user gets `AI_DAILY_LIMIT` requests a day (100, or 10 in demo mode); the limit is checked before calling the API |
| Failures | Refusal, truncated answer, rate limit, bad credentials and connection errors each give a plain message in the panel, so the user can enter time by hand |

### Findings

- **Tenant schemas were never migrated on deploy.** `bin/docker-entrypoint` ran `db:prepare`,
  which migrates the public schema only. Apartment migrates tenants from the `db:migrate` *task*.
  Earlier steps didn't show it because the demo database had been rebuilt from scratch each
  time; this step's first browser check on an existing database gave a 500 (`ai_requests` missing
  in the tenant). The entrypoint now runs `db:migrate` after `db:prepare` (a no-op when every
  tenant is current), and boot logs show `Succeeded: 1/1 tenants`. Specs couldn't catch it: they
  create tenants fresh from `schema.rb`.
- **New advisories since step 4** (bundler-audit): `image_processing` 1.14 (2 critical: code and
  command execution through operation/option names), `websocket-driver` 0.9.0 (3 high, memory
  exhaustion), `rack` 2.2.25 and `addressable` 2.9.2 (medium/low). Updated to image_processing
  2.3.1, websocket-driver 0.9.2, rack 2.2.26 (kept on 2.2: a plain update jumped to Rack 3) and
  addressable 2.10.0. image_processing 2 no longer depends on MiniMagick or ruby-vips, so
  `mini_magick` is now in the Gemfile; a client logo variant still renders 100×100.
- The `anthropic` gem's Ruby bindings for structured outputs and fallbacks aren't in its README;
  they were read from the installed gem source, and a spec checks the exact JSON the SDK sends
  (model, `output_config`, `fallbacks`, beta header, `cache_control`) against a WebMock endpoint.

### Result

444 examples, 0 failures (+22: gateway against a fake API endpoint, suggester, summarizer,
Turbo Stream request specs, feature spec). Brakeman 0, bundler-audit 0, `zeitwerk:check` clean.
Verified in the browser on the production-mode demo stack with a local stand-in for the Claude
endpoint (canned answers, no API calls): a two-task note gave one matched row and one
highlighted row; picking the project and saving created both entries (hashtag became a tag) and
logged the request's tokens; the client update showed correct totals (52 h) and the draft. No
request was made to the real Claude API, so the prompts haven't been checked against the model
yet.

## Step 6: operations (tag `phase2/6-ops`)

Running it for real. Full procedures: [`docs/ops/RUNBOOK.md`](../ops/RUNBOOK.md).

| | |
|---|---|
| Deploy | [Kamal 2](../../config/deploy.yml): web and job roles plus Postgres 17 and Cloudflare Tunnel accessories on one server; zero-downtime deploys gated on `/up`; rollback to any previous version. `.kamal/secrets` lists where each secret comes from and holds no values. CI checks that the config resolves |
| TLS and subdomains | Every account is a subdomain, but kamal-proxy's automatic HTTPS needs one fixed host and Let's Encrypt can't issue wildcards over HTTP. TLS therefore ends at Cloudflare and the tunnel reaches kamal-proxy, so only SSH is open on the server |
| Health | `GET /up`: 200 when booted and Postgres answers, 503 otherwise; no host, session or sign-in; excluded from the HTTPS redirect and the request log |
| Error tracking | Sentry SDK, pointed at Sentry or a self-hosted GlitchTip by `SENTRY_DSN`. Request and job crashes and `Rails.error.report` calls, tagged with tenant, numeric user id, request id and release. No names, emails, IPs, cookies or bodies (asserted in a spec) |
| Tracing | OpenTelemetry over OTLP (`OTEL_EXPORTER_OTLP_ENDPOINT`): requests, SQL (obfuscated), jobs, mailers, outgoing HTTP, plus the Anthropic SDK's own span; `hours.tenant` and `enduser.id` on every trace |
| Backups | Nightly `pg_dump` to an S3-compatible bucket (or a directory) with a manifest of per-table row counts taken from the same snapshot as the dump; a weekly restore drill restores into a scratch database and compares every count; `backup:restore` for a real recovery, in one transaction and only with the database name as confirmation |

### Findings

- **The AI features from step 5 would have failed in production.** `Rack::Timeout` ends every
  request after 5 seconds (`TIMEOUT_IN_SECONDS`), and a Claude call usually takes longer. Specs
  don't run rack-timeout, and step 5's local check used a fake endpoint that answered in 1.2 s.
  AI requests now run in a job (`AiRequestJob`): asking creates a pending `AiRequest` and answers
  at once, and the panel polls `/ai_requests/:token` until the result is there. Polling uses a
  Turbo Stream every 1.5 s rather than a broadcast, which avoids the job finishing before the page
  subscribes. Without JavaScript, the page refreshes itself. A request that hasn't finished after
  3 minutes is shown as failed. Re-checked with a fake Claude that takes 8 s: the POST returns in
  99 ms, and the suggestions appear after the job.
- **Traces were mostly noise.** Solid Queue and Solid Cable poll Postgres every second, and each
  poll became its own trace. A sampler now keeps only traces that start with a request or a job,
  and the standard `OTEL_TRACES_SAMPLER` still overrides it.
- **Job traces had no tenant.** The tag was set in `perform_now`, before Active Job's span starts.
  Moved to `before_perform`.
- **A backup's counts must come from the dump's own snapshot.** If counting ran next to `pg_dump`,
  writes in between would make a correct backup fail its check. The backup now exports a
  repeatable-read snapshot, counts inside it, and runs `pg_dump --snapshot` on it.
- **The local test database was still Postgres 9.6**, from phase 1, while CI and production run 17.
  Tests now run on 17 locally too (all passed unchanged), and CI installs `postgresql-client-17`,
  because `pg_dump` refuses a newer server.

### Result

470 examples, 0 failures (+26: async AI requests, health check, error tracking including what an
event contains, sampler, and backups that really dump, restore and compare). Brakeman 0,
bundler-audit 0, `zeitwerk:check` clean, `kamal config` resolves.

Verified on the production image with local stand-ins (nothing sent to outside services):

- `/up` answered 200 over plain HTTP.
- At boot, Sentry was initialized and its error subscriber registered. A fake Sentry receiver got
  an event with tenant, user id 1, release and environment, and no email.
- Jaeger showed request traces and the AI job's trace (tenant, the 8 s Claude span), with no
  polling traces.
- `backup:create` then `backup:verify` on the demo database restored and matched 46 tables and
  1,660 rows in 1.1 s, and the scratch database was dropped.

Not verified: an actual `kamal setup`/`deploy` to a server and a real Cloudflare Tunnel, which
need a server and a domain.
