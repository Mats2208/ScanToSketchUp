# CI / CD workflows

| Workflow | Trigger | What it does | Needs configuration? |
|---|---|---|---|
| `ios-build.yml` | PR/push touching the app | xcodegen + build + unit tests on a simulator | No |
| `extension-tests.yml` | PR/push touching the extension | Pure-Ruby unit tests + cloud integration test against the mock | No |
| `qa-conformance.yml` | PR/push touching the contract or its implementations | Black-box `/v1` conformance against the hermetic mock | No |
| `release-extension.yml` | Tag `ext-v*` | Builds the `.rbz` and publishes a GitHub Release | No |
| `deploy-edge-function.yml` | Push to `main` touching the Edge Function | Deploys to **your** Supabase project | **Yes — opt-in** |

Everything except the deploy runs with no setup, in any fork.

## Enabling continuous deployment (optional)

`deploy-edge-function.yml` deploys the Edge Function to a Supabase project. Nothing
about any particular project is committed here, so you supply your own:

| Kind | Name | Where | Value |
|---|---|---|---|
| Variable | `SUPABASE_PROJECT_REF` | Settings › Secrets and variables › Actions › **Variables** | your project ref |
| Secret | `SUPABASE_ACCESS_TOKEN` | Settings › Secrets and variables › Actions › **Secrets** | Supabase Account › Access Tokens |

**If either is missing the job skips itself** rather than failing, so a fork that
doesn't deploy keeps a green Actions tab.

See [`docs/selfhost/02-deploy.md`](../../docs/selfhost/02-deploy.md) for the manual
equivalent, and `python selfhost/panel.py` to deploy from your own machine instead.

## Releasing the extension

```bash
# bump ScanToSketchUp::VERSION in sketchup-extension/src/scan_to_sketchup/version.rb
git tag ext-v0.10.2
git push origin ext-v0.10.2
```

The workflow refuses to publish if the tag doesn't match `VERSION` in the code, then
runs the tests, builds the `.rbz` and attaches it with a SHA-256 sidecar.

## A note on `--no-verify-jwt`

The deploy passes `--no-verify-jwt`. That is not a security hole: the function
validates authentication itself, because `/v1/auth/login`, `/v1/auth/refresh` and
`/v1/auth/apple` have to be reachable unauthenticated — otherwise nobody could ever
obtain a token.
