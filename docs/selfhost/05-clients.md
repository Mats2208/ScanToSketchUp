# 05 · Connecting the clients

Your base URL is:

```
https://<your-project-ref>.supabase.co/functions/v1/api
```

Nothing in the repository points at any particular backend — that's deliberate, so
that a clone never talks to someone else's server. You wire your own in two places.

## iOS app

The URL comes from `Config/Local.xcconfig`, which git ignores:

```
SCAN_CLOUD_BASE_URL = https://<your-ref>.supabase.co/functions/v1/api
```

Then regenerate the project so the value reaches `Info.plist`:

```bash
xcodegen generate
```

`python selfhost/panel.py` writes this for you.

**Leaving it empty is a supported configuration**, not a broken one: the app runs in
local mode — scan, measure, export `.scanpkg`, share via Files or AirDrop — and the
Cloud tab explains that no server is configured.

### Pointing at the local mock during development

Don't edit the xcconfig for this. Set an environment variable in the Xcode scheme
(Product › Scheme › Edit Scheme › Run › Arguments › Environment Variables):

```
SCAN_CLOUD_BASE_URL = http://127.0.0.1:8787
```

That override wins at runtime and doesn't touch your files. App Transport Security
already permits plain HTTP to local hostnames only — see `NSAllowsLocalNetworking`
in `project.yml`.

## SketchUp extension

There is no compiled-in default. Set it in the UI:

**Extensions › ScanToSketchUp › Settings › Server**

Paste your base URL and save. It persists in SketchUp's preferences
(`Sketchup.write_default`), so you do this once per machine.

For development, the same field takes `http://127.0.0.1:8787` to talk to the mock.

> **Upgrading from a build before this change?** Earlier versions had a hard-coded
> default server. After upgrading, the extension will have no server configured and
> will ask you for one. That's expected — set it once and it's persisted.

## Verifying

From the panel: press **Verify backend**.

By hand:

```bash
curl -i https://<your-ref>.supabase.co/functions/v1/api/v1/health
```

Then log in from the app or the extension. If login fails, see
[07 · Troubleshooting](07-troubleshooting.md).

## Next

→ [06 · Operating it](06-operating.md)
