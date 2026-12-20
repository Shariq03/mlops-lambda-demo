# Phase 2: Continuous Integration

Goal: every change is automatically checked (lint, types, tests, model quality, container
build, security scan) and **cannot be merged to `main` unless all checks pass**.

Repo: https://github.com/Shariq03/mlops-lambda-demo (public)

## What was built

| Piece | File | Purpose |
|---|---|---|
| Pinned dependencies | `requirements.lock` | Exact versions of runtime packages. Docker and dev installs use it, so builds are reproducible and the model is trained and served with the same scikit-learn. |
| Pre-commit hooks | `.pre-commit-config.yaml` | Catch problems on your machine before a commit exists. |
| CI workflow | `.github/workflows/ci.yml` | Runs the same checks on GitHub for every PR and every push to `main`. |
| Branch protection | GitHub settings (via API) | Makes the checks mandatory. |

## Pre-commit hooks

Runs on `git commit`: trailing whitespace, end-of-file, YAML syntax, large-file check,
`ruff check --fix`, `ruff format`, `mypy`.

Setup, once per clone (venv active):

```powershell
.\.venv\Scripts\Activate.ps1
pre-commit install
pre-commit run --all-files     # run everything manually
```

The mypy hook calls plain `mypy`, so **activate the venv** before committing. (pre-commit on
Windows could not resolve a relative `.venv/Scripts/mypy.exe` path.)

## The CI workflow

Triggers: `pull_request`, and `push` to `main`. A new push to the same branch cancels the
older run (`concurrency`). Token permissions are read-only (`contents: read`).

```
lint ----\
          >---> docker
test ----/
```

| Job | Steps |
|---|---|
| `lint` | `ruff check`, `ruff format --check`, `mypy` |
| `test` | `pytest` with coverage (includes the **accuracy gate**), train the real model with `--version <git sha>`, upload `models/` as an artifact |
| `docker` | needs `lint` and `test`. Download the model artifact, `docker build`, scan the image with Trivy (fails on fixable HIGH or CRITICAL) |

Design points:

- `lint` and `test` run in parallel. `docker` only runs if both pass.
- The model is built once in `test` and handed to `docker` as an artifact, so the image
  contains exactly the model that was tested. The model version is the git commit SHA.
- Trivy runs with `ignore-unfixed: true`: it only fails on vulnerabilities that have a fix
  available, because those are the ones you can act on.

## Branch protection on `main`

Required status checks: `lint`, `test`, `docker`. Branches must be up to date before
merging. A pull request is required (0 approvals, since this is a solo repo). Admins are
included (`enforce_admins`), force pushes and deletion are blocked.

Effect: nobody, including you, can push straight to `main`. Everything goes through a PR.

```powershell
git checkout -b my-change
# ... edit, commit ...
git push -u origin my-change
gh pr create --fill
gh pr checks --watch
gh pr merge --squash --delete-branch
```

## Checkpoint: proving the gate works

PR #2 raised the accuracy threshold from 0.90 to 0.99. The model scores 0.967.

| Job | Result |
|---|---|
| `lint` | passed |
| `test` | **failed** (accuracy gate) |
| `docker` | skipped (depends on `test`) |
| Merge | **blocked** by "the base branch policy prohibits the merge" |

The PR was closed without merging.

## Problems hit and how they were solved

| Problem | Cause | Fix |
|---|---|---|
| `docker` job failed in 2 s: `Unable to resolve action aquasecurity/trivy-action@0.28.0` | Release tags use a `v` prefix | `aquasecurity/trivy-action@v0.36.0` |
| Trivy failed with 30 OS vulnerabilities (glibc, rpm, sqlite-libs...), 0 in Python packages | AWS's Amazon Linux 2023 base image is rebuilt on its own schedule and lags behind published patches | `RUN dnf -y upgrade --releasever=latest` in the Dockerfile |
| `dnf upgrade` alone said "Nothing to do" | AL2023 pins repos to the image's release version | Add `--releasever=latest` |
| pre-commit local hook: `Executable .venv/Scripts/ruff not found` | Windows needs `.exe`, and relative paths are not resolved | ruff via the official `astral-sh/ruff-pre-commit` repo, mypy via the active venv |
| `gh api ... Problems parsing JSON` | PowerShell 5.1 `Set-Content -Encoding utf8` writes a BOM | Write the file with `UTF8Encoding($false)` |
| `Node.js 20 is deprecated` annotations | Action versions `checkout@v4`, `setup-python@v5`, `upload-artifact@v4` | Warning only. Newer major versions can be adopted later. |

## Security notes

- The Dockerfile patching step makes builds slightly non-reproducible (the base image plus
  whatever patches exist on build day). That is a deliberate trade: CI re-scans every build.
- GitHub Actions are referenced by tag. Pinning to a full commit SHA is stricter and is the
  production recommendation.
- Nothing in the repo is secret. No AWS credentials exist in GitHub yet; Phase 4 uses OIDC so
  none ever will.

## Done criteria

- [x] pre-commit hooks installed and passing
- [x] CI green on `main` (lint, test, docker incl. Trivy)
- [x] Branch protection requires all three checks
- [x] A deliberately failing PR was blocked from merging
- [x] Dependencies pinned in `requirements.lock`

## Next: Phase 3, Terraform

S3 remote state, ECR repository (with lifecycle rule), Lambda function, IAM roles, log group with
7-day retention. CI will gain `terraform fmt` and `terraform validate`.
