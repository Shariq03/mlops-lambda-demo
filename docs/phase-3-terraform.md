# Phase 3: Terraform and AWS infrastructure

Goal: everything in AWS is defined as code, reviewed in a PR, and reproducible with
`terraform apply` / removable with `terraform destroy`.

**Region for the whole project: `ap-southeast-2` (Sydney).** See "The region surprise" below.

## What was built

```
infra/
├── bootstrap/     S3 bucket that stores Terraform state for every stack
├── shared/        ECR repository (one, shared by all environments)
├── modules/api/   Reusable: log group, IAM role, Lambda, alias, Function URL
└── envs/dev/      Calls the module with dev settings
```

| Stack | State key in S3 | Creates |
|---|---|---|
| `bootstrap` | `bootstrap/terraform.tfstate` | State bucket: versioned, encrypted, public access blocked, old versions expire after 30 days |
| `shared` | `shared/terraform.tfstate` | ECR repo `mlops-iris`: immutable tags, scan on push, keep last 3 images |
| `envs/dev` | `dev/terraform.tfstate` | Lambda `mlops-iris-dev` and everything around it (8 resources) |

Why separate stacks: each has its own state, so a mistake in one environment cannot touch
another, and `shared` (the image repo) outlives any single environment.

### The `api` module

| Resource | Why it exists |
|---|---|
| `aws_cloudwatch_log_group` | Created first with **7-day retention**. Without it, logs are kept forever. |
| `aws_iam_role` + `AWSLambdaBasicExecutionRole` | The identity the function runs as. It can write logs and nothing else (least privilege). |
| `aws_lambda_function` | Runs the container image. 1024 MB, 15 s timeout, x86_64. `publish = true` makes every image change an immutable numbered **version**. |
| `aws_lambda_alias` `live` | A stable name pointing at one version. Phase 5 uses alias traffic weights for canary rollouts. |
| `aws_lambda_function_url` | A public HTTPS endpoint on the alias. No API Gateway, so no extra cost. |
| two `aws_lambda_permission`s | A public URL needs both `InvokeFunctionUrl` and `InvokeFunction` (via the URL) granted to `*`. |

## Commands

Run from the stack directory. Set the profile once per terminal:

```powershell
$env:AWS_PROFILE = 'mlops'
```

### Bootstrap (once)

State has to live somewhere before the bucket exists, so the first apply uses local state, and
the state is then moved into the bucket it created:

```powershell
cd infra\bootstrap
terraform init
terraform apply
# add the backend "s3" block to main.tf, then:
terraform init -migrate-state -force-copy
terraform plan        # expect: No changes
```

### Shared stack

```powershell
cd infra\shared
terraform init
terraform apply
```

### Push an image to ECR (what CD automates in Phase 4)

```powershell
$registry = '<account-id>.dkr.ecr.ap-southeast-2.amazonaws.com'
python -m training.train --version manual-1
cmd /c "aws ecr get-login-password --region ap-southeast-2 | docker login --username AWS --password-stdin $registry"
docker build --provenance=false --sbom=false -t "$registry/mlops-iris:manual-1" .
docker push "$registry/mlops-iris:manual-1"
```

- `--provenance=false --sbom=false`: Docker's newer builder attaches extra attestation
  manifests, which Lambda rejects.
- `cmd /c` for the login: Windows PowerShell 5.1 corrupts the piped password
  (`400 Bad Request`).
- Image size: 1.2 GB on disk, **293 MB** compressed in ECR.

### Dev environment

```powershell
cd infra\envs\dev
terraform init
terraform plan  -var image_tag=manual-1
terraform apply -var image_tag=manual-1
terraform output function_url
```

Changing `image_tag` and re-applying publishes a new Lambda version and moves the `live` alias.

### Calling it

```powershell
$url = (terraform output -raw function_url).TrimEnd('/')
Invoke-RestMethod "$url/health"
Invoke-RestMethod -Method Post -Uri "$url/predict" -ContentType 'application/json' `
  -Body '{"sepal_length":5.1,"sepal_width":3.5,"petal_length":1.4,"petal_width":0.2}'
```

Observed: `/health` returns `{"status":"ok"}`, `/predict` returns `setosa` with
`model_version: "manual-1"`, bad input returns 422.

## The region surprise

`terraform apply` for the state bucket failed in `us-east-1`:

```
AccessDenied: ... is not authorized to perform: s3:CreateBucket ... with an explicit deny
in a service control policy: arn:aws:organizations::...
```

- A **service control policy (SCP)** is an organization-level guardrail. It overrides IAM:
  even `AdministratorAccess` cannot get past an explicit deny. Free plan accounts sit under one.
- The AWS console had been opening in `ap-southeast-2`, and creating a test bucket there worked.
- Re-running the same Terraform with `region = "ap-southeast-2"` succeeded.
- Lesson: when AWS says "explicit deny in a service control policy", the fix is never in your
  Terraform or IAM. Find which dimension (region, service, action) is restricted and work inside it.
  We did not try to get around the policy.

The CLI profile default region was also set to `ap-southeast-2`.

## Findings from the first live calls

CloudWatch `REPORT` lines from the first requests:

| Request | Lambda `Duration` | Note |
|---|---|---|
| First (`/health`, cold) | 29 ms | plus **Init Duration 3.8 s** (container start, imports) |
| First `/predict` | **9,090 ms** | the model is loaded lazily, importing scikit-learn inside the request |
| Warm `/predict` | **3 ms** | everything cached |

Times seen from a laptop (about 1.4 s warm) are dominated by the network round trip to Sydney.

Planned fix (Phase 4, first real deploy through the pipeline): load the model at import time, so
the cost lands in the init phase and not on the first user, and try more memory (more CPU).

## CI additions

A `terraform` job in `.github/workflows/ci.yml`:

- `terraform fmt -check -recursive infra`
- `terraform init -backend=false` and `terraform validate` for each stack (no AWS credentials needed)

`.terraform.lock.hcl` is committed in each stack, with hashes for Linux (CI) and Windows (laptop),
so every machine uses identical provider versions.

## Cost and safety notes

- **Public endpoint:** the Function URL uses `authorization_type = "NONE"`, so anyone who has
  the URL can call it. Fine for a tiny public demo model; the free plan limits the spend.
  A real service would use `AWS_IAM` auth or API Gateway with authentication and throttling.
- ECR: 3 images x 293 MB is under $0.10/month. The lifecycle rule keeps it there.
- Lambda: 1M requests and 400,000 GB-seconds a month are always free. Logs: 5 GB ingestion free.
- Nothing here has an hourly cost: no NAT gateway, load balancer, VPC or Fargate.
- State bucket has no `prevent_destroy`, so Phase 8 teardown can remove it.
- CI only validates Terraform for now. It cannot apply anything until Phase 4 adds OIDC.

## Problems hit

| Problem | Cause | Fix |
|---|---|---|
| `explicit deny in a service control policy` on S3 | Region restricted by the account's organization | Use `ap-southeast-2` |
| `docker login`: `400 Bad Request` | PowerShell 5.1 pipe adds stray bytes to the password | Pipe through `cmd /c` |
| (avoided) Lambda rejecting the image | Docker attestation manifests | `--provenance=false --sbom=false` |
| `Invalid JSON` style errors with `Set-Content -Encoding utf8` | PowerShell 5.1 writes a BOM | Use `[System.IO.File]::WriteAllText` with `UTF8Encoding($false)` |

## Done criteria

- [x] State bucket exists, its own state migrated into it
- [x] ECR repo with immutable tags and a lifecycle rule
- [x] Image pushed and visible in ECR
- [x] Lambda, alias, role, log group (7 days) and public URL created from code
- [x] `/health`, `/predict` and the 422 path work over HTTPS on AWS
- [x] CI validates all Terraform

## Next: Phase 4, CD with OIDC

An IAM role that GitHub Actions can assume with short-lived tokens (no stored keys), then a
workflow that builds, pushes to ECR, runs `terraform apply`, and smoke-tests the live URL. This is
also where the cold-start fix ships.
