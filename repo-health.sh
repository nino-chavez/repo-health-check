#!/usr/bin/env bash
# repo-health.sh — audit GitHub repo settings for silent drift.
#
# Checks, per non-archived, non-fork repo owned by $OWNER:
#   1. Homepage/About link resolves (not a dead .vercel.app or similar)
#   2. Default branch has protection
#   3. Latest Actions run on default branch isn't a failure
#   4. No open Dependabot alerts
#   5. No GitHub Environment whose latest deployment is failure/error
#      (stale/orphaned deploy integration — e.g. an old Vercel link left
#      behind after migrating to Cloudflare)
#   6. No open PR older than STALE_PR_DAYS
#
# Usage: ./repo-health.sh [owner] [--limit N]
# Requires: gh (authenticated), curl, jq, python3

set -uo pipefail

OWNER="${1:-nino-chavez}"
LIMIT="200"
STALE_PR_DAYS=30

if [ "${2:-}" = "--limit" ] && [ -n "${3:-}" ]; then
  LIMIT="$3"
fi

urlencode() {
  python3 -c "import urllib.parse,sys; print(urllib.parse.quote(sys.argv[1]))" "$1"
}

repos_json=$(gh repo list "$OWNER" --no-archived --source --limit "$LIMIT" \
  --json name,homepageUrl,defaultBranchRef,visibility)

total=0
flagged=0
report=""

while IFS= read -r row; do
  name=$(echo "$row" | jq -r '.name')
  homepage=$(echo "$row" | jq -r '.homepageUrl // empty')
  branch=$(echo "$row" | jq -r '.defaultBranchRef.name // empty')
  visibility=$(echo "$row" | jq -r '.visibility')

  total=$((total + 1))
  issues=()

  # 1. Homepage link health
  if [ -n "$homepage" ]; then
    code=$(curl -sIL -o /dev/null -w "%{http_code}" --max-time 8 "$homepage" 2>/dev/null)
    if [ -z "$code" ] || [ "$code" = "000" ] || [ "$code" -ge 400 ] 2>/dev/null; then
      issues+=("dead homepage link ($homepage -> ${code:-no response})")
    fi
  fi

  # 2. Branch protection
  if [ -n "$branch" ]; then
    if ! gh api "repos/$OWNER/$name/branches/$branch/protection" >/dev/null 2>&1; then
      issues+=("'$branch' branch is unprotected")
    fi
  fi

  # 3. Latest CI run status
  conclusion=$(gh api "repos/$OWNER/$name/actions/runs?per_page=1" \
    --jq '.workflow_runs[0].conclusion // empty' 2>/dev/null)
  if [ "$conclusion" = "failure" ]; then
    issues+=("latest Actions run failed")
  fi

  # 4. Open Dependabot alerts
  alert_count=$(gh api "repos/$OWNER/$name/dependabot/alerts?state=open&per_page=100" \
    --jq 'length' 2>/dev/null)
  if [ -n "$alert_count" ] && [ "$alert_count" -gt 0 ] 2>/dev/null; then
    issues+=("$alert_count open Dependabot alert(s)")
  fi

  # 5. Stale/broken deploy integrations
  envs=$(gh api "repos/$OWNER/$name/environments" --jq '.environments[].name' 2>/dev/null)
  if [ -n "$envs" ]; then
    while IFS= read -r env; do
      [ -z "$env" ] && continue
      enc=$(urlencode "$env")
      dep_id=$(gh api "repos/$OWNER/$name/deployments?environment=$enc&per_page=1" \
        --jq '.[0].id // empty' 2>/dev/null)
      if [ -n "$dep_id" ]; then
        dep_state=$(gh api "repos/$OWNER/$name/deployments/$dep_id/statuses" \
          --jq '.[0].state // empty' 2>/dev/null)
        if [ "$dep_state" = "failure" ] || [ "$dep_state" = "error" ]; then
          issues+=("environment '$env' latest deploy: $dep_state")
        fi
      fi
    done <<< "$envs"
  fi

  # 6. Stale open PRs
  old_prs=$(gh pr list --repo "$OWNER/$name" --state open --json createdAt \
    --jq "[.[] | select((now - (.createdAt | fromdateiso8601)) > ($STALE_PR_DAYS*86400))] | length" 2>/dev/null)
  if [ -n "$old_prs" ] && [ "$old_prs" -gt 0 ] 2>/dev/null; then
    issues+=("$old_prs open PR(s) older than ${STALE_PR_DAYS}d")
  fi

  if [ ${#issues[@]} -gt 0 ]; then
    flagged=$((flagged + 1))
    report+="## $name ($visibility)"$'\n'
    for i in "${issues[@]}"; do
      report+="- $i"$'\n'
    done
    report+=$'\n'
  fi

  echo "checked $name" >&2
done < <(echo "$repos_json" | jq -c '.[]')

echo
echo "# Repo health report — $OWNER"
echo
if [ -n "$report" ]; then
  echo "$report"
else
  echo "No issues found."
fi
echo "---"
echo "Checked $total repos, $flagged flagged."
