# feastorg/.github

## Branch and tag protection

`scripts/apply-protection.sh` applies the org's protection to each repository
in its `REPOS` list: a `protect-main` ruleset that requires a pull request and
the `ok` check, a `protect-release-tags` ruleset, and delete-branch-on-merge.
Run it by hand as an admin after changing the list; `--dry-run` prints what it
would apply. Enroll a repository only once its CI has an `ok` job that runs on
every pull request. Decisions are in #7.
