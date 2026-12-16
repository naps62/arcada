# AGENTS.md

Arcada turns the Diário da República (Série I) into plain-language summaries, and separately collects a Braga municipality dataset. Elixir 1.18 / OTP 27, Phoenix LiveView, PostgreSQL, Oban. Live at https://arcada.naps.pt. See `README.md`, `PRODUCT.md`, `DESIGN.md`, `docs/`.

## Layout

- `lib/arcada/` domain code: `scraper/` (DRE ingest), `summarizer/` (LLM adapters, sweeper, ranking), `register.ex` (public act register), `search/`, `subscriptions/` (email digests), `accounts/`, `admin.ex`, `providers.ex` (LLM provider rows), `municipalities/braga/`, `release.ex`, `prom_ex.ex`.
- `lib/arcada_web/` Phoenix endpoint, router, LiveViews, components, plugs.
- `lib/mix/tasks/` `dre.scrape`, `braga.{ingest,status,probe,digest}`, `arcada.grafana`.
- `config/` `runtime.exs` reads env at boot; Oban queues and cron live in `config.exs`.
- `priv/repo/migrations`, `priv/municipalities/braga`, `priv/grafana` (dashboards, source of truth), `priv/render_fonts`.
- `docs/DEPLOY.md` is the detailed deploy and ops reference (env vars, hosts, Traefik, observability). Read it before touching deploy config.

## Build, test, format

CI (`.github/workflows/ci.yml`, Elixir 1.18.4 / OTP 27, throwaway Postgres on port 5433) runs, in order:

```sh
mix format --check-formatted
mix compile --warnings-as-errors
mix test
```

Local dev: `mix setup`, `mix phx.server` (port 4000), `mix test`. The `test` alias creates and migrates the DB first, so Postgres must be running (CI sets `DATABASE_PORT=5433`). Tests need `librsvg2-bin` and the fonts in `priv/render_fonts` for the OG image. Run scoped tests (`mix test test/arcada/municipalities`) and let CI run the full suite. Worktrees have no `deps/`; run `mix deps.get` first.

## Conventions

- Conventional commits, subject 50 chars max, PR per change, squash-merge when CI is green. Work in `worktrees/<branch>` (gitignored).
- Code must be `mix format` clean (includes HEEx) and compile without warnings.
- User-facing copy is Portuguese; Arcada is a signpost, never legal advice.
- `/admin` has no in-app auth; the edge gates it (Authelia on the public host, VPN on the private one). Do not add routes under `/admin` assuming otherwise.
- Never commit secrets. Env vars are listed in `docs/DEPLOY.md`.
- Add a migration for schema changes; `bin/migrate` runs on deploy.

## Braga municipality ingestion

Module `Arcada.Municipalities.Braga` (`lib/arcada/municipalities/braga*`). Separate from the DRE register; nothing is public yet.

- Sources (`Sources`, `Sources.Dre2`, `Sources.Web`): `dre2` (DRE Série II), `news`, `agenda`, `am` (Assembleia Municipal), `atas`, `editais`, `regulamentos`, `codigo`.
- `ingest/2` fetches one source and upserts into `municipalities_braga_items` on `{source, external_id}`; it is idempotent and records a `SourceRun`.
- Workers: `IngestWorker` (per source, args `%{source: ...}`), `TextWorker` (PDF text via `pdftotext`, from poppler-utils; ZIP-bundled atas handled), `SummarizeWorker`, `DigestWorker`. Pipeline (`Pipeline`, `DigestBuilder`, `Prompts`, `LLM`) writes per-item summaries and a daily digest using the active LLM provider.
- Queues: `municipalities` (1 slot) and `braga_llm` (2). Cron is in `config/config.exs`.
- Scheduled workers are no-ops unless `BRAGA_INGEST=true`; the digest needs `BRAGA_DIGEST=true`. Manual runs work regardless.
- Mix tasks: `mix braga.ingest [sources] [--backfill] [--pages N] [--text N]`, `mix braga.status`, `mix braga.probe` (no DB writes), `mix braga.digest [date | --days N]`.
- History load in prod: `Arcada.Municipalities.Braga.backfill()` via rpc (idempotent).

## Deploys

Dokploy on the homelab, Dockerfile build (multi-stage Elixir release, runtime `debian:bookworm-slim`). Dokploy project `arcada`, app service `oqm-app-byl8ru`, Postgres service `arcada-postgres-rogzxg` (database `arcada_prod`). Source is `naps62/arcada` on GitHub; merging to `main` is what ships. Check the deploy in Dokploy after a merge and confirm the app logs `Running ArcadaWeb.Endpoint`. Migrations run via `/app/bin/migrate` before `/app/bin/server`. Public host `arcada.naps.pt` (Cloudflare, `:8443` entrypoint), private `arcada.example.internal` (VPN). Details and env vars: `docs/DEPLOY.md`.

Logs are JSON on stdout, shipped to Loki (`{service="arcada-app"} | json`). Metrics on internal port 9091. Dashboards: `mix arcada.grafana`.

## Production access

Rules, whatever the mechanism:

- Read-only by default. Never run a write, DDL, `DELETE`, `UPDATE`, `Repo.delete_all`, job cancel/drain or similar without the operator's explicit approval in the thread.
- Never print, log or paste env vars or secrets (`DATABASE_URL`, `SECRET_KEY_BASE`, API keys). Do not run `System.get_env/0`, `env`, `printenv` or `Application.get_all_env` on prod.
- Prefer one-shot rpc calls that print only what you need, with `IO.inspect`, over an interactive shell.
- Bound every query (`LIMIT`, counts) and never dump whole tables.

Prod iex (authenticated eval endpoint, `POST /_eval`, see `docs/DEPLOY.md`):

- Run an expression (token file `~/.config/arcada/eval_token`, mode 600; never print it):
  `curl -s -X POST https://iex.arcada.a.naps.pt/_eval -H "authorization: Bearer $(cat ~/.config/arcada/eval_token)" -H 'content-type: application/json' -d '{"expression":"Arcada.Repo.aggregate(Arcada.Register.Act, :count)","timeout_ms":10000}'`
- Reply is `{"output": "<captured IO>", "result": "<inspect>"}`; errors and timeouts return 422 with `error`. Output is capped at 20 kB, timeout max 60 s.
- Only `/_eval` is routed on that host (admin ACL); everything else is 404. Read-only discipline applies: the endpoint runs arbitrary code.
- Every request is logged with a hash of the expression, so keep expressions small and deliberate.

Prod psql:

- Host `psql.arcada.a.naps.pt`, port 443 (Traefik TCP route, SNI, admin ACL: LAN/VPN only), database `arcada_prod`, role `arcada_ro`. The role is SELECT-only on `public`, with a 30 s statement timeout and 5 connections max.
- Needs a PG17 client for direct TLS (`sslmode=require sslnegotiation=direct`). yolo has none by default; use `nix shell nixpkgs#postgresql_17`.
- The password is in `~/.config/arcada/ro_password` on yolo. Never print or commit it. Verified command:
  `PGPASSWORD="$(cat ~/.config/arcada/ro_password)" nix shell nixpkgs#postgresql_17 -c psql 'host=psql.arcada.a.naps.pt port=443 dbname=arcada_prod user=arcada_ro sslmode=require sslnegotiation=direct' -c '\dt'`
- Writes need operator approval and a write-capable role, which agents do not have by default.
- Do not SSH or `docker exec` into the Dokploy VM; it exposes the whole VM. Convention for other projects: `<service>.<project>.a.naps.pt`.
