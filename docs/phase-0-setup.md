# Phase 0: Setup

Goal: a safe AWS account, a working toolchain, and authenticated CLIs, so every later phase
can start from "it runs on my machine and talks to AWS".

## What you need to complete

### 1. Install tools

Already present: Git, Python 3.12, Docker Desktop.

```powershell
winget install -e --id Hashicorp.Terraform
winget install -e --id Amazon.AWSCLI
winget install -e --id GitHub.cli
```

Open a **new terminal** afterwards so PATH picks up the installs.

Verify:

```powershell
terraform -version
aws --version
gh --version
docker ps          # fails if Docker Desktop is not running
```

### 2. Create and secure the AWS account

- [ ] Sign up and choose the **Free plan** (credit-based: $100 credits, 6 months, no charges beyond credits).
- [ ] Pick one region and keep it for the whole project: **`ap-southeast-2` (Sydney)**.
      This account's organization policy denies some actions elsewhere (S3 bucket creation in
      `us-east-1` was refused), and the console defaults to Sydney. See `phase-3-terraform.md`.
- [ ] Enable **MFA on the root user** (account menu, Security credentials, Assign MFA device).
- [ ] Do **not** create access keys for root. If you did, delete them.
- [ ] Do **not** upgrade the account just to get IAM Identity Center. Upgrading ends the Free plan's
      spend protection.

Budget alert: optional on the Free plan. Billing shows "No charges while on the free plan".
Check Billing now and then to see how much credit remains.

### 3. Create a day-to-day identity

Done in the console while signed in as root, once:

- [ ] IAM, Users, Create user: `shariq`
- [ ] Attach the managed policy `AdministratorAccess`
- [ ] Enable console access (set a password) so you can sign in as this user
- [ ] Sign out of root, sign in as `shariq` (IAM user sign-in, with the account ID)

Then, signed in as `shariq` (top-right of the console must show the user, not "Root user"):

- [ ] Security credentials, Assign MFA device
- [ ] Security credentials, Create access key, use case "Command Line Interface"

### 4. Connect the AWS CLI

```powershell
aws configure --profile mlops
# Access key ID, Secret access key, region: ap-southeast-2, output: json

aws sts get-caller-identity --profile mlops
```

**Checkpoint:** the `Arn` must end in `user/shariq`. If it ends in `root`, the key is a root key:
delete it and create one as the IAM user.

### 5. Connect GitHub

```powershell
gh auth login      # GitHub.com, HTTPS, login with a web browser
gh auth status
```

**Checkpoint:** `Logged in to github.com account <your user>`.

## Done criteria

- [ ] `terraform -version`, `aws --version`, `gh --version` work
- [ ] Root MFA on, IAM user `shariq` with MFA
- [ ] `aws sts get-caller-identity --profile mlops` shows `user/shariq`
- [ ] `gh auth status` shows logged in
- [ ] Docker Desktop running (`docker ps` works)

## Why these choices

| Choice | Reason |
|---|---|
| Free plan, no upgrade | AWS cannot bill beyond credits while on it. |
| No root usage | Root cannot be restricted; one leaked key means total account loss. |
| IAM user instead of IAM Identity Center | Identity Center needed an account upgrade. The long-lived key is acceptable for a learning account; we delete it at the end. |
| OIDC for GitHub Actions later | The pipeline never gets stored AWS keys, only short-lived tokens. (Phase 4) |

## Troubleshooting seen along the way

- **`aws`/`terraform`/`gh` "not recognized"** right after installing: the terminal has a stale PATH. Open a new terminal.
- **"Assign MFA device" missing**: you are probably on a page for a different identity. Check the top-right of the console to see whether you are root or `shariq`.
- **Docker: `failed to connect to the docker API ... dockerDesktopLinuxEngine`**: Docker Desktop is not running. Start it and wait for "Engine running". If it will not start, run `wsl --update` in an admin PowerShell and restart.
- **Never commit** access keys, `.env` files or `*.tfstate`. The `.gitignore` already excludes them.

## Cleanup at the end of the project (Phase 8)

- `terraform destroy` in every environment
- Delete the IAM access key for `shariq`
- Confirm in Billing that credits are not being consumed
