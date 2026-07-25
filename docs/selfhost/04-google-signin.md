# 04 · Sign in with Google

Optional, and simpler than Apple: no paid developer account, no key files, no
six-month expiry.

## 1. Create an OAuth client

1. [Google Cloud Console](https://console.cloud.google.com) › create or pick a
   project.
2. **APIs & Services › OAuth consent screen.** Fill in the app name and support
   email. While it's in *Testing* you must add each user as a test user; publishing
   it removes that limit but may require verification depending on scopes. For a
   small crew, leaving it in Testing with a handful of test users is usually fine.
3. **APIs & Services › Credentials › Create Credentials › OAuth client ID.**
   - Application type: **Web application**
   - Authorised redirect URI: `https://<your-ref>.supabase.co/auth/v1/callback`

Copy the **Client ID** and **Client secret**.

## 2. Register it in Supabase

Authentication › Providers › **Google** › enable, then paste the client ID and
secret. Save.

## 3. Add it to the function secrets

```bash
cd backend
supabase secrets set GOOGLE_CLIENT_ID=... GOOGLE_CLIENT_SECRET=...
```

Or just fill the two fields in `python selfhost/panel.py` and press Save, then Run
deployment.

## Notes

- The redirect URI must match **exactly** — no trailing slash, `https`, and the
  right project ref. A mismatch produces `redirect_uri_mismatch`, which is the most
  common failure here by a wide margin.
- The extension uses a loopback OAuth flow: it opens your browser, you approve, and
  the browser hands the code back to a temporary local listener.
- See the note about cross-provider identity at the end of
  [03-apple-signin.md](03-apple-signin.md) — Google-on-desktop and Apple-on-phone
  are different users unless you enable identity linking.

## Next

→ [05 · Connecting the clients](05-clients.md)
