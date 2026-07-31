<p align="center">
  <img src="./assets/readme/hero.svg" width="100%" alt="Repo Health Check audits GitHub settings drift that source-code search cannot see.">
</p>

# repo-health-check

Audits GitHub repo settings for silent drift — the stuff `grep` can't surface
because it lives in repo settings, not code. Born from finding rally-hq had
347 dead `vercel[bot]` deployment records and a stale `.vercel.app` About
link, then finding the same About-link rot on 7 other repos.

## Checks

Per non-archived, non-fork repo:

1. Homepage/About link actually resolves (catches dead `.vercel.app` links
   left over from a host migration)
2. Default branch has protection
3. Latest GitHub Actions run on default branch isn't a failure
4. No open Dependabot alerts
5. No GitHub Environment whose latest deployment is `failure`/`error`
   (orphaned deploy integration — e.g. Vercel still wired up after
   migrating to Cloudflare)
6. No open PR older than 30 days

## Usage

```bash
./repo-health.sh                  # nino-chavez, up to 200 repos
./repo-health.sh some-org
./repo-health.sh nino-chavez --limit 50
```

Requires `gh` (authenticated), `curl`, `jq`, `python3`. Progress is printed
to stderr; the report (markdown) goes to stdout.

## Notes

- Only checks non-archived, non-fork repos — archived repos are read-only by
  design, so a dead link there isn't worth fixing.
- Dependabot/CI checks silently skip (no flag) if the repo has neither
  enabled — that's not drift, just an inapplicable check.
