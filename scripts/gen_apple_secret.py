#!/usr/bin/env python3
"""Generate the Sign in with Apple "client secret" (an ES256 JWT signed with your .p8).

This is what goes in Supabase -> Authentication -> Providers -> Apple ->
"Secret Key (for OAuth)". It is required for the WEB/OAuth flow (Apple login in the
desktop SketchUp extension). The native iOS flow does NOT use it - that one only
needs Client IDs = your bundle ID.

    python3 scripts/gen_apple_secret.py /path/to/AuthKey_XXXXXXXXXX.p8

The JWT is copied to your clipboard rather than printed, because it is a secret.
Falls back to printing only if no clipboard tool is available.

!! Apple caps this JWT at 6 MONTHS. When it expires, Apple *web* login silently
   stops working while native keeps going - which makes it confusing to diagnose.
   Nothing warns you. Set a reminder and re-run this.

Configuration comes from the environment or backend/.env - none of these values are
committed, because they identify YOUR Apple account:

    APPLE_TEAM_ID          Apple Developer -> Membership -> Team ID
    APPLE_KEY_ID           Key ID of the .p8 (Certificates, Identifiers & Profiles -> Keys)
    APPLE_SERVICE_ID       Services ID for the web flow (NOT the app bundle ID)
    APPLE_PRIVATE_KEY_PATH Optional default path to the .p8

`python selfhost/panel.py` fills these in for you.

Requires PyJWT:  pip install pyjwt cryptography
Full walkthrough: docs/selfhost/03-apple-signin.md
"""
import datetime
import os
import shutil
import subprocess
import sys
import time

try:
    import jwt  # PyJWT
except ImportError:
    sys.exit("X PyJWT is not installed.  pip install pyjwt cryptography")

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIX_MONTHS = 15777000  # seconds; the maximum Apple accepts for exp


def load_dotenv(path):
    """Minimal .env reader, so this script needs no python-dotenv."""
    values = {}
    try:
        with open(path, encoding="utf-8") as fh:
            for line in fh:
                line = line.strip()
                if line and not line.startswith("#") and "=" in line:
                    key, _, value = line.partition("=")
                    values[key.strip()] = value.strip().strip('"').strip("'")
    except OSError:
        pass
    return values


ENV = load_dotenv(os.path.join(REPO, "backend", ".env"))


def setting(name, hint, required=True):
    value = os.environ.get(name) or ENV.get(name)
    if not value and required:
        sys.exit(
            f"X Missing {name}.\n"
            f"    {hint}\n"
            f"  Set it in backend/.env or export it, then run this again.\n"
            f"  Or run: python selfhost/panel.py\n"
            f"  Details: docs/selfhost/03-apple-signin.md"
        )
    return value


def copy_to_clipboard(text):
    """Best-effort clipboard copy on macOS, Windows and Linux."""
    candidates = [
        ["pbcopy"],                            # macOS
        ["clip"],                              # Windows
        ["wl-copy"],                           # Wayland
        ["xclip", "-selection", "clipboard"],  # X11
        ["xsel", "--clipboard", "--input"],
    ]
    for cmd in candidates:
        if shutil.which(cmd[0]):
            try:
                subprocess.run(cmd, input=text.encode(), check=True)
                return cmd[0]
            except (subprocess.CalledProcessError, OSError):
                continue
    return None


def main():
    team_id = setting("APPLE_TEAM_ID", "Apple Developer -> Membership -> Team ID")
    key_id = setting("APPLE_KEY_ID", "Key ID of your .p8 sign-in key")
    service_id = setting(
        "APPLE_SERVICE_ID",
        "Services ID for the web flow, e.g. com.yourorg.scantosketchup.signin",
    )

    default_p8 = setting("APPLE_PRIVATE_KEY_PATH", "", required=False) or ""
    p8_path = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser(default_p8)
    if not p8_path:
        sys.exit(
            f"X Pass the path to your .p8:\n"
            f"    python3 {os.path.relpath(sys.argv[0])} /path/to/AuthKey_XXXXXXXXXX.p8"
        )
    if not os.path.isfile(p8_path):
        sys.exit(f"X No .p8 found at: {p8_path}")

    with open(p8_path, encoding="utf-8") as fh:
        private_key = fh.read()

    now = int(time.time())
    token = jwt.encode(
        {
            "iss": team_id,
            "iat": now,
            "exp": now + SIX_MONTHS,
            "aud": "https://appleid.apple.com",
            "sub": service_id,
        },
        private_key,
        algorithm="ES256",
        headers={"kid": key_id, "alg": "ES256"},
    )

    expires = datetime.datetime.fromtimestamp(now + SIX_MONTHS).strftime("%Y-%m-%d")
    tool = copy_to_clipboard(token)

    if tool:
        print("OK  Client secret JWT generated and copied to your clipboard.")
    else:
        print("OK  Client secret JWT generated (no clipboard tool found, printing it):\n")
        print(token + "\n")
    print("    Paste it into Supabase -> Authentication -> Providers -> Apple")
    print("    -> 'Secret Key (for OAuth)' -> Save.")
    print(f"    Valid until: {expires}   << Apple's 6-month cap. Set a reminder now.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
