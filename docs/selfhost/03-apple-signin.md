# 03 · Sign in with Apple

Optional. Email/password works without any of this, and so does Google. You need a
**paid Apple Developer account** ($99/yr) for Sign in with Apple.

Note that if you ship your build on the App Store *and* you offer any other
third-party login, Apple's guidelines require you to offer Sign in with Apple too.

There are two separate flows, and they're configured differently:

| Flow | Used by | What it needs |
|---|---|---|
| **Native** | The iOS app | An App ID with the capability, and the bundle ID registered in Supabase |
| **Web / OAuth** | The SketchUp desktop extension | A Services ID, a `.p8` key, and a JWT client secret |

If you only care about the phone, you only need the native flow — it's much less work.

---

## Native flow (iOS app)

1. **Apple Developer › Certificates, Identifiers & Profiles › Identifiers.**
   Open your App ID (the bundle ID you set in `Config/Local.xcconfig`) and enable
   the **Sign In with Apple** capability. Save.

2. **The entitlement is already in the repo** — `project.yml` declares
   `com.apple.developer.applesignin`. Just regenerate:

   ```bash
   xcodegen generate
   ```

3. **Supabase › Authentication › Providers › Apple.** Enable it, and set
   **Client IDs** to your bundle ID, e.g. `com.yourorg.scantosketchup`.

That's it. The native flow does **not** use the "Secret Key (for OAuth)" field: the
app sends Apple's `identityToken` to `POST /v1/auth/apple`, and it's validated
against Apple's public keys plus the audience you just registered.

---

## Web / OAuth flow (SketchUp extension)

Needed only so that a user who signed up with Apple on their phone can log into the
desktop extension and see the same scans.

### 1. Create a Services ID

Apple Developer › Identifiers › **+** › Services IDs. Give it an identifier
distinct from your bundle ID — the convention is to suffix it, e.g.
`com.yourorg.scantosketchup.signin`.

Then **Configure** it:

| Field | Value |
|---|---|
| Primary App ID | your App ID (`com.yourorg.scantosketchup`) |
| Domains and Subdomains | `<your-ref>.supabase.co` |
| Return URLs | `https://<your-ref>.supabase.co/auth/v1/callback` |

Done › Continue › **Save**. The Save is easy to miss and nothing works without it.

### 2. Create a sign-in key

Apple Developer › **Keys** › **+**. Enable **Sign in with Apple**, associate it with
your Primary App ID, and download the `.p8`.

> **Apple lets you download a `.p8` exactly once.** Store it somewhere safe and
> backed up. If you lose it you must revoke the key and create a new one. Note the
> **Key ID** shown next to it — you need that too.
>
> The `.p8` is the only real secret in this whole flow. It must never enter the
> repository. `.gitignore` already excludes `*.p8`, `*.pem` and `*.key`.

### 3. Generate the client secret

Supabase's **Secret Key (for OAuth)** field does not accept a raw `.p8` — it wants
an **ES256 JWT signed with** that key.

```bash
pip install pyjwt cryptography

export APPLE_TEAM_ID=ABCDE12345               # Developer › Membership › Team ID
export APPLE_KEY_ID=XXXXXXXXXX                # the Key ID from step 2
export APPLE_SERVICE_ID=com.yourorg.scantosketchup.signin
python scripts/gen_apple_secret.py ~/Downloads/AuthKey_XXXXXXXXXX.p8
```

The script copies the JWT to your clipboard rather than printing it, and tells you
the expiry date.

### 4. Paste it into Supabase

Authentication › Providers › Apple:

- **Secret Key (for OAuth):** paste the JWT.
- **Client IDs:** now comma-separated — `com.yourorg.scantosketchup, com.yourorg.scantosketchup.signin`.

Save.

---

## ⏰ The 6-month expiry

**Apple caps the client secret JWT at 6 months.** When it expires, Apple *web*
login silently stops working — native keeps going, which makes it confusing to
diagnose. Nothing warns you.

Put a calendar reminder for ~5 months out, and when it fires, repeat steps 3 and 4.
The `.p8` doesn't expire, only the JWT built from it, so it's a two-minute job.

## Cross-provider identity

By default GoTrue treats Apple-on-phone and Google-on-desktop as **two different
users** even with the same email address, unless you turn on identity linking. If
you want phone↔desktop sync to work, either use the same provider on both sides or
enable linking in Supabase.

## Next

→ [04 · Sign in with Google](04-google-signin.md)
