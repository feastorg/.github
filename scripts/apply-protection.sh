#!/usr/bin/env bash
#
# apply-protection.sh
#
# Applies the org's protection to every repository in REPOS:
#   - ruleset `protect-main` on the default branch: pull request required with
#     no approvals, the `ok` check required and up to date, no force-push or
#     deletion. Repository admins bypass on pull requests only: they can merge
#     a PR whose checks fail, but cannot push to the branch directly.
#   - ruleset `protect-release-tags`: release tags (`v*.*`), schema tags
#     (`schema-*`) and board revision tags (`g*-r*` for a Slice or a Loaf,
#     `r<n>` for a Grain) cannot be deleted or moved. Creating them stays
#     allowed.
#   - `delete_branch_on_merge` on.
#
# Repository rulesets are free on public repositories; org-level rulesets need
# a paid plan. Each ruleset is found by name and updated, or created if absent,
# so a rerun changes nothing on a repository that already conforms. See #7.
#
# Usage:
#   scripts/apply-protection.sh            # apply to every repository in REPOS
#   scripts/apply-protection.sh --dry-run  # print what would be applied
#
# Needs gh authenticated as an admin of each repository.

set -euo pipefail

ORG=feastorg
DRY_RUN=false
[[ "${1:-}" == "--dry-run" ]] && DRY_RUN=true

# Every repository here MUST have a CI job named `ok` that runs on every pull
# request, with no path filter. Without it no PR in that repository can merge.
REPOS=(
  bread-infra
  dcmotorservo
  feastorg.github.io
  l298n
  lmd18200
  Loaf_x004
  nano-328p
  nano-4809
  nano-io-shield
  Slice_ACAR_L2L
  Slice_ACAR_S2L
  Slice_AOEM
  Slice_AQDO
  Slice_AQEC
  Slice_AQOR
  Slice_AQPH
  Slice_BUCK
  Slice_DCMT
  Slice_FPSG
  Slice_GDHB
  Slice_HEAT
  Slice_IAQM
  Slice_IOAC
  Slice_IOCT
  Slice_LEPD
  Slice_LOAD
  Slice_LVAI
  Slice_PRTO_CONN_S2L
  Slice_PRTO_SMT_S2L
  Slice_PRTO_THT_S2L
  Slice_PRTO_THTA_S2L
  Slice_RLAY
  Slice_RLHT
  Slice_RTDM
  Slice_SERV
  Slice_SOLR
  Slice_STEP
  Slice_STPC
  Slice_TEMP_NANO_S2L
  Slice_TEMP_NUCL_L4L
  Slice_TEMP_NUCL_S4L
  Slice_TEMP_PICO_L4L
  Slice_TEMP_PICO_S2L
  Slice_THMX
  Slice_THRM_31855
  Slice_THRM_31856
  Slice_USBP
  Slice_VCAC
  Slice_VCDC
)

# actor_id 5 is the built-in Repository admin role.
read -r -d '' MAIN_RULESET <<'JSON' || true
{
  "name": "protect-main",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["~DEFAULT_BRANCH"], "exclude": [] } },
  "bypass_actors": [
    { "actor_id": 5, "actor_type": "RepositoryRole", "bypass_mode": "pull_request" }
  ],
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    {
      "type": "pull_request",
      "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": false,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": false
      }
    },
    {
      "type": "required_status_checks",
      "parameters": {
        "strict_required_status_checks_policy": true,
        "required_status_checks": [{ "context": "ok" }]
      }
    }
  ]
}
JSON

# Immutable tags always carry a dot, the schema- prefix or a board revision
# (`g3-r1`, or `r1` on a Grain, which has no generation), so moving aliases
# such as `v1` stay free. Nothing matched is meant to move: no bypass. The
# Grain pattern spells its digits out: GitHub documents character sets in
# ruleset patterns, not ranges such as [0-9].
read -r -d '' TAG_RULESET <<'JSON' || true
{
  "name": "protect-release-tags",
  "target": "tag",
  "enforcement": "active",
  "conditions": {
    "ref_name": {
      "include": ["refs/tags/v*.*", "refs/tags/schema-*", "refs/tags/g*-r*", "refs/tags/r[0123456789]*"],
      "exclude": []
    }
  },
  "bypass_actors": [],
  "rules": [{ "type": "deletion" }, { "type": "non_fast_forward" }]
}
JSON

read -r -d '' REPO_SETTINGS <<'JSON' || true
{ "delete_branch_on_merge": true }
JSON

# Update the named ruleset if it exists, otherwise create it. A failed listing
# fails the repository rather than falling through to a create: GitHub allows
# duplicate names, and no later run would clean the duplicate up.
upsert_ruleset() {
  local repo="$1" name="$2" body="$3" id
  if ! id="$(gh api "repos/${ORG}/${repo}/rulesets" \
      --jq "[.[] | select(.name == \"${name}\") | .id] | first // empty")"; then
    return 1
  fi
  if [[ -n "$id" ]]; then
    gh api -X PUT "repos/${ORG}/${repo}/rulesets/${id}" --input - <<<"$body" >/dev/null
  else
    gh api -X POST "repos/${ORG}/${repo}/rulesets" --input - <<<"$body" >/dev/null
  fi
}

declare -a ok_repos=() skipped_repos=() failed_repos=()

for repo in "${REPOS[@]}"; do
  if [[ "$DRY_RUN" == true ]]; then
    printf 'would apply protect-main, protect-release-tags and repo settings to %s/%s\n' "$ORG" "$repo"
    continue
  fi

  printf '%s/%s ... ' "$ORG" "$repo"

  if ! archived="$(gh api "repos/${ORG}/${repo}" --jq .archived 2>/dev/null)"; then
    echo "FAILED (repository lookup failed)"
    failed_repos+=("$repo")
    continue
  fi
  if [[ "$archived" == "true" ]]; then
    echo "SKIPPED (archived)"
    skipped_repos+=("$repo")
    continue
  fi

  if upsert_ruleset "$repo" protect-main "$MAIN_RULESET" \
     && upsert_ruleset "$repo" protect-release-tags "$TAG_RULESET" \
     && gh api -X PATCH "repos/${ORG}/${repo}" --input - <<<"$REPO_SETTINGS" >/dev/null; then
    echo "ok"
    ok_repos+=("$repo")
  else
    echo "FAILED"
    failed_repos+=("$repo")
  fi
done

[[ "$DRY_RUN" == true ]] && exit 0

# Enrollment stays deliberate, since requiring `ok` where CI lacks it blocks
# every PR. This only lists the public repositories not yet in REPOS.
echo
echo "=== not enrolled ==="
if org_list="$(gh repo list "$ORG" --no-archived --visibility public --limit 200 \
    --json name --jq '.[].name')" && [[ -n "$org_list" ]]; then
  comm -23 <(sort <<<"$org_list") <(printf '%s\n' "${REPOS[@]}" | sort) | sed 's/^/  - /'
else
  echo "WARNING: could not list the org's repositories"
fi

echo
echo "=== summary ==="
printf 'OK:      %d  %s\n' "${#ok_repos[@]}" "${ok_repos[*]}"
printf 'SKIPPED: %d  %s\n' "${#skipped_repos[@]}" "${skipped_repos[*]}"
printf 'FAILED:  %d  %s\n' "${#failed_repos[@]}" "${failed_repos[*]}"

((${#failed_repos[@]} == 0))
