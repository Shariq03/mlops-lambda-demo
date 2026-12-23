# Phase 4: Continuous Deployment (access keys, then OIDC)

Goal: merging to `main` automatically builds the image, deploys it to `dev` with Terraform, and
proves it is live. First done with a stored access key, then with OIDC so no secret is stored.

## The pipeline (`.github/workflows/deploy.yml`)

Triggers: push to `main` (and manual `workflow_dispatch`). **Never on pull requests**, so code from a
PR cannot reach AWS credentials. One deploy at a time (`concurrency`, no cancelling mid-apply).

```
push to main
   |
   v
build:  assume AWS role -> ECR login -> does an image for this commit exist? -> if not:
        train model (version = git SHA) -> docker build -> docker push :<sha>
   |
   v
deploy-dev:  assume AWS role -> terraform init -> terraform apply -var image_tag=<sha>
             -> smoke test: GET /health, POST /predict
                must return prediction "setosa" and model_version == the commit SHA
```

Design points:

- **Image tag = git commit SHA.** ECR tags are immutable, so the tag always identifies exactly one
  build. The model's `model_version` is the same SHA, so `/predict` tells you which commit answered.
- **Idempotent:** if the image for the commit already exists, the build is skipped (re-running a
  deploy does not fail on the immutable tag).
- **`terraform apply -var image_tag=<sha>`** changes `image_uri`, which publishes a new Lambda
  version and moves the `live` alias to it.
- **The smoke test checks the SHA**, so it proves the new version is serving traffic, not just that
  Terraform finished.

## The deploy permissions (`infra/ci-access`)

One IAM policy, `mlops-iris-deploy`, reused by both identities below. It allows only:

| Area | Allowed |
|---|---|
| ECR | login; push/read on repository `mlops-iris` only |
| State bucket | list and read/write/delete objects under `dev/`, `staging/`, `prod/` only. **Not** `bootstrap/`, `shared/` or `ci-access/`, so the pipeline cannot alter its own permissions or the state bucket |
| Lambda | everything on functions named `mlops-iris-*` |
| IAM | create/manage roles named `mlops-iris-*-exec`; attach **only** `AWSLambdaBasicExecutionRole`; `PassRole` **only** to the Lambda service |
| Logs | everything on `/aws/lambda/mlops-iris-*` log groups |

It was written from what Terraform and the pipeline actually call, and worked on the first run.

## Part A: access keys (the older way)

1. Terraform created IAM user `github-deployer` with the policy attached.
2. The access key was created with the AWS CLI and sent directly to
   `gh secret set AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`, never printed and never in
   Terraform state (a key created by Terraform would sit in the state file).
3. Workflow: `aws-actions/configure-aws-credentials` with `aws-access-key-id` and
   `aws-secret-access-key` from `secrets.*`.

Result: green pipeline on the first run, live URL reported `model_version` = commit SHA.

Where secrets live in GitHub: **the repository's** Settings, Secrets and variables, Actions. The
Codespaces secrets page under your account settings is a different store.

## Part B: OIDC (no stored secrets)

### How it works

1. The job asks GitHub for a signed JWT (needs `permissions: id-token: write`).
2. The job sends it to AWS STS (`AssumeRoleWithWebIdentity`).
3. AWS checks the signature against GitHub's published keys and the claims against the role's
   **trust policy**.
4. If both pass, AWS returns credentials that expire after an hour.

### Terraform (`infra/ci-access/main.tf`)

- `aws_iam_openid_connect_provider`: tells AWS to trust `token.actions.githubusercontent.com`
  with audience `sts.amazonaws.com`.
- `aws_iam_role` `github-deploy` with a trust policy requiring:
  - `aud` = `sts.amazonaws.com`
  - `sub` = `repo:<owner>@<owner_id>/<repo>@<repo_id>:ref:refs/heads/main`
- The `mlops-iris-deploy` policy attached to the role.

The role ARN is stored as a GitHub **variable** (`AWS_DEPLOY_ROLE_ARN`), not a secret: it is just an
address, useless without a valid GitHub token.

Workflow: `role-to-assume: ${{ vars.AWS_DEPLOY_ROLE_ARN }}`.

### Lesson: the `sub` claim now contains numeric IDs

The first version of the trust policy used `repo:Shariq03/mlops-lambda-demo:ref:refs/heads/main`
and every run failed with:

```
Could not assume role with OIDC: Not authorized to perform sts:AssumeRoleWithWebIdentity
```

The error never says *why*. I printed the non-secret claims from a throwaway workflow on a
temporary branch:

```
"sub": "repo:Shariq03@24293514/mlops-lambda-demo@1504556887:ref:refs/heads/<branch>"
```

GitHub now puts the **immutable numeric owner and repo IDs** in `sub`. The trust policy was fixed to
use them (IDs from `gh api repos/<owner>/<repo>`). This is also safer: if a repo is deleted or
renamed and someone registers the old name, their IDs differ and they cannot assume the role.

Mistake to avoid: an early run from a feature branch was refused and I took it as proof the
trust policy was scoped correctly. It was refused for the wrong reason (the policy matched nothing, so
*everything* failed, including `main`). A security control is only proven when the allowed case also
works.

Debug tip for any OIDC failure: print the token claims (never the token) and compare them with the
trust policy condition by eye.

### Retiring the key

After OIDC deployed successfully from `main`:

1. Confirmed the access key's *last used* time was the old key-based run, not the OIDC runs.
2. Deleted both GitHub secrets.
3. Deleted the access key.
4. Removed the user and its attachment from Terraform (`terraform apply` destroyed them).

## Access keys vs OIDC, as observed

| | Keys | OIDC |
|---|---|---|
| Secret stored in GitHub | yes, until deleted | none |
| Credential lifetime | until rotated | 1 hour |
| Where it can be used | anywhere | only a job of this repo on `main` |
| Setup | 3 resources + CLI + 2 secrets | provider + role + trust policy + 1 variable |
| Debugging | worked first time | needed the claims inspection above |
| AWS audit trail | "user github-deployer" | role session named after the workflow run |

## Commands

Apply the permissions/OIDC stack (done by a human with admin credentials; CI only validates it):

```powershell
$env:AWS_PROFILE = 'mlops'
cd infra\ci-access
terraform init
terraform apply
gh variable set AWS_DEPLOY_ROLE_ARN --body (terraform output -raw github_deploy_role_arn)
```

Trigger a deploy manually: `gh workflow run Deploy`.

Check what is live:

```powershell
$url = (terraform -chdir=infra/envs/dev output -raw function_url).TrimEnd('/')
Invoke-RestMethod -Method Post -Uri "$url/predict" -ContentType 'application/json' `
  -Body '{"sepal_length":5.1,"sepal_width":3.5,"petal_length":1.4,"petal_width":0.2}'
# model_version equals the commit SHA that is deployed
```

## Problems hit

| Problem | Cause | Fix |
|---|---|---|
| OIDC: `Not authorized to perform sts:AssumeRoleWithWebIdentity` | `sub` claim contains owner and repo IDs | Trust policy uses the ID form |
| Failed assume-role takes minutes to report | `configure-aws-credentials` retries with backoff | Be patient, or read the log for the first attempt |
| `gh pr merge` refused right after pushing | Branch protection waits for the checks on the *latest* commit | Wait for CI, then merge |
| `gh run watch` hung in scripts | Interactive refresh loop | Poll `gh run list --json` with a bounded loop |
| PowerShell mangled `gh --jq '"...\(.x)"'` | Backslash and quote handling | Use `ConvertFrom-Json` instead |

## Security notes

- The pipeline role cannot modify the `ci-access` stack, so a compromised workflow cannot widen its
  own permissions or edit the state bucket.
- Trust is limited to `main`. Because `main` is protected (PR plus passing checks), a deploy needs a
  reviewed-by-CI merge.
- In Phase 5 the trust will move from a branch to GitHub **Environments** (`dev`, `staging`,
  `prod`), so production deploys can require manual approval.
- `Node.js 20 is deprecated` annotations on the actions remain warnings; bump the major versions of
  the actions when convenient.
- The Function URL is still public with no auth (see Phase 3 notes).

## Done criteria

- [x] Merge to `main` builds, pushes and deploys automatically
- [x] Smoke test proves the live `model_version` equals the commit
- [x] Same pipeline worked with access keys and with OIDC
- [x] Keys, secrets and the IAM user are deleted; no long-lived AWS credential exists
- [x] Pipeline permissions are scoped to `mlops-iris-*` resources

## Next

Phase 4 follow-up: fix the cold start (load the model at startup, tune memory), shipped through this
pipeline. Then Phase 5: staging and prod, environments with approval, canary rollout via the
alias, and a rollback drill.
