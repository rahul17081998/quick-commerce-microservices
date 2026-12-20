# CI/CD

Everything the pipeline does is in this folder, and everything you can switch
is in [`../deploy.config`](../deploy.config). The GitHub workflows only call
these scripts, so the pipeline is reviewed, versioned and changed like code.

## Pipeline

```
push / pull request
        │
      plan ──────────── ci/detect-changes.sh   what changed? deploy this run?
        │
        ├── secrets ─── ci/security/secrets.sh        gitleaks on the new commits
        ├── backend ─── ci/backend.sh                 mvn verify, all services + tests
        ├── frontend ── ci/frontend.sh                npm ci, lint, vite build
        ├── audit ───── ci/security/dependencies.sh   npm audit (runtime deps gate)
        └── dependency-review (PRs only)              blocks new vulnerable deps
        │
      deploy ────────── ci/deploy-backend.sh   only if all above pass AND
                                                main + backend changed +
                                                BACKEND_DEPLOY_ENABLED=true
```

Separate workflows:

| Workflow | What |
|---|---|
| `.github/workflows/ci-cd.yml` | the pipeline above |
| `.github/workflows/codeql.yml` | CodeQL static analysis (Java + JS), PRs, main, weekly |
| `.github/workflows/db-keepalive.yml` | keeps free Upstash Redis + MongoDB Atlas alive |
| `.github/dependabot.yml` | weekly dependency update PRs (Maven, npm, Actions) |

The frontend is deployed by **Vercel** on every push to `main`; it is not part
of this deploy job.

## Switches (`deploy.config`)

| Key | Values | Effect |
|---|---|---|
| `BACKEND_DEPLOY_ENABLED` | `true` / `false` | deploy the backend on pushes to `main` that change it |
| `FRONTEND_LINT_BLOCKING` | `true` / `false` | fail the pipeline on lint errors |
| `AUDIT_FAIL_LEVEL` | `low` … `critical` | lowest runtime-dependency vulnerability that fails |

Commit the change; the next run uses it. Turning deploy on deploys on that push.

## Security checks

| Check | Tool | Blocks |
|---|---|---|
| Secrets in new commits | gitleaks (pinned, checksum-verified) | any finding |
| Vulnerable runtime npm deps | `npm audit --omit=dev` | ≥ `AUDIT_FAIL_LEVEL` |
| New vulnerable deps in a PR | GitHub dependency review (Maven + npm) | high / critical |
| Code vulnerabilities | CodeQL `security-extended` | reported in Security tab |
| Outdated deps | Dependabot | — (opens PRs) |

Also: least-privilege `GITHUB_TOKEN`, actions pinned to commit SHAs, SSH with a
pinned host key, deploy key written only to the runner's temp dir and removed.

## Deploy (backend → Oracle VM)

`ci/deploy-backend.sh`:
1. preflight — SSH with the pinned host key; refuse if the VM's checkout has local edits
2. sync — fast-forward the VM's repo to the deployed commit
3. upload — new release dir under `backend/.releases/`, verify `SHA256SUMS`
4. switch — stop services, back up current JARs, install new ones, start
5. verify — wait for `http://localhost:8080/actuator/health`
6. rollback — if unhealthy, restore the previous JARs and restart (job fails)

The last 3 releases are kept on the VM.

### Secrets (Settings → Secrets and variables → Actions)

| Name | Value |
|---|---|
| `VM_HOST` | VM public IP |
| `VM_USER` | `ubuntu` |
| `VM_SSH_KEY` | private key of a deploy-only key pair |
| `VM_HOST_KEY` | output of `ssh-keyscan -t ed25519 <VM_HOST>` (verified) |

Optional variable `VM_APP_DIR` (default `~/quick-commerce-microservices`).

## Run locally

```bash
ci/detect-changes.sh                 # what would CI do for HEAD?
ci/backend.sh                        # build + tests
ci/frontend.sh                       # lint + build (needs Node 20)
ci/security/dependencies.sh          # npm audit gate
ci/security/secrets.sh               # gitleaks on the last commit
SCAN_ALL=true ci/security/secrets.sh # gitleaks on the whole history
```
