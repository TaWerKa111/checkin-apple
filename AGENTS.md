# checkin-apple

## Branch & release pipeline

- Flow: `feature/*` → `dev` → `main` → release (tag `v*` from `main` only).
- Branch new work from `origin/dev` and open PRs to `dev`. Before merging, run `git fetch origin && git rebase origin/dev`, push with `git push --force-with-lease`, and merge with **Rebase and merge**.
- To release, open a PR from `dev` to `main`, verify builds/tests locally, merge with **Rebase and merge** (do not delete `dev`), and tag `vX.Y.Z` on `main`.
