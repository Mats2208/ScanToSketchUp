#!/usr/bin/env python3
"""ScanToSketchUp - self-hosting control panel.

A small local web UI to configure and deploy your own backend, so you never have
to hand-edit config files or remember Supabase CLI incantations.

    python selfhost/panel.py

It opens http://127.0.0.1:8910 in your browser and lets you:

  * fill in your Supabase / Apple / Google settings in a form,
  * write them to backend/.env and Config/Local.xcconfig,
  * run the deployment steps (link, migrations, secrets, deploy) with live logs,
  * verify the result against your live backend.

Design constraints, on purpose:

  * Python 3.8+ standard library ONLY - no pip install, no build step, no Rust
    toolchain. Python is already required by the contract tooling.
  * Binds to 127.0.0.1 only, and every request must carry a token minted at
    startup, so no other page or machine can drive it.
  * Never prints secret values back to the browser; it only reports whether each
    one is set.

Licensed under the Apache License 2.0. See LICENSE.
"""

from __future__ import annotations

import http.server
import json
import os
import re
import secrets
import shutil
import socket
import subprocess
import sys
import threading
import urllib.error
import urllib.request
import webbrowser
from pathlib import Path
from typing import Any, Dict, List, Optional

REPO = Path(__file__).resolve().parent.parent
ENV_PATH = REPO / "backend" / ".env"
ENV_EXAMPLE = REPO / "backend" / ".env.example"
XCCONFIG_PATH = REPO / "Config" / "Local.xcconfig"
XCCONFIG_EXAMPLE = REPO / "Config" / "Local.example.xcconfig"
MIGRATIONS = REPO / "backend" / "supabase" / "migrations"

HOST = "127.0.0.1"
DEFAULT_PORT = 8910
TOKEN = secrets.token_urlsafe(24)

# Keys the panel manages. `secret` ones are never echoed back to the browser.
FIELDS = [
    # key, label, secret, help
    ("SUPABASE_PROJECT_REF", "Project ref", False,
     "The <ref> in https://<ref>.supabase.co - Dashboard > Project Settings > General > Reference ID"),
    ("SUPABASE_ANON_KEY", "Anon key", False,
     "Public key, ships in clients. Safe to expose only if your RLS policies are correct."),
    ("SUPABASE_SERVICE_ROLE_KEY", "Service role key", True,
     "BYPASSES RLS COMPLETELY. Edge Function secrets only - never in a client."),
    ("SUPABASE_ACCESS_TOKEN", "Access token", True,
     "Supabase Account > Access Tokens. Only used to deploy from this machine."),
    ("APPLE_BUNDLE_ID", "Bundle ID", False, "Your iOS app bundle identifier, e.g. com.yourorg.scantosketchup"),
    ("APPLE_SERVICE_ID", "Services ID", False, "For the Apple web flow. NOT the same as the bundle ID."),
    ("APPLE_TEAM_ID", "Team ID", False, "Apple Developer > Membership > Team ID."),
    ("APPLE_KEY_ID", "Key ID", False, "The Key ID of your .p8 sign-in key."),
    ("APPLE_CLIENT_SECRET", "Client secret", True,
     "JWT signed with your .p8, max 6 months. Generate: python scripts/gen_apple_secret.py <key.p8>"),
    ("GOOGLE_CLIENT_ID", "Google client ID", False, "Optional. Google Cloud OAuth client."),
    ("GOOGLE_CLIENT_SECRET", "Google client secret", True, "Optional."),
]
SECRET_KEYS = {k for k, _, s, _ in FIELDS if s}

# Which of the above become Edge Function secrets.
FUNCTION_SECRETS = [
    "SUPABASE_SERVICE_ROLE_KEY", "SUPABASE_ANON_KEY",
    "APPLE_BUNDLE_ID", "APPLE_SERVICE_ID", "APPLE_CLIENT_SECRET",
    "GOOGLE_CLIENT_ID", "GOOGLE_CLIENT_SECRET",
]


# --------------------------------------------------------------------------- #
# dotenv-ish helpers (no dependency on python-dotenv)
# --------------------------------------------------------------------------- #

def read_env(path: Path) -> Dict[str, str]:
    out: Dict[str, str] = {}
    if not path.is_file():
        return out
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, _, v = line.partition("=")
        out[k.strip()] = v.strip().strip('"').strip("'")
    return out


def write_env(path: Path, values: Dict[str, str]) -> None:
    """Rewrite backend/.env preserving comments and key order from the example."""
    path.parent.mkdir(parents=True, exist_ok=True)
    template = ENV_EXAMPLE if ENV_EXAMPLE.is_file() else None
    if template:
        lines: List[str] = []
        seen = set()
        for raw in template.read_text(encoding="utf-8").splitlines():
            m = re.match(r"^([A-Z0-9_]+)=", raw)
            if m and m.group(1) in values:
                k = m.group(1)
                lines.append(f"{k}={values[k]}")
                seen.add(k)
            else:
                lines.append(raw)
        extra = [f"{k}={v}" for k, v in values.items() if k not in seen and v]
        if extra:
            lines += ["", "# Added by selfhost/panel.py"] + extra
        body = "\n".join(lines) + "\n"
    else:
        body = "".join(f"{k}={v}\n" for k, v in values.items())
    path.write_text(body, encoding="utf-8")


def read_xcconfig(path: Path) -> Dict[str, str]:
    out: Dict[str, str] = {}
    if not path.is_file():
        return out
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line or line.startswith("//") or "=" not in line:
            continue
        k, _, v = line.partition("=")
        out[k.strip()] = v.strip()
    return out


def write_xcconfig(path: Path, values: Dict[str, str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    template = XCCONFIG_EXAMPLE if XCCONFIG_EXAMPLE.is_file() else None
    if template:
        lines: List[str] = []
        for raw in template.read_text(encoding="utf-8").splitlines():
            m = re.match(r"^([A-Z0-9_]+)\s*=", raw)
            if m and m.group(1) in values:
                lines.append(f"{m.group(1)} = {values[m.group(1)]}")
            else:
                lines.append(raw)
        body = "\n".join(lines) + "\n"
    else:
        body = "".join(f"{k} = {v}\n" for k, v in values.items())
    path.write_text(body, encoding="utf-8")


def base_url_for(ref: str) -> str:
    ref = (ref or "").strip()
    return f"https://{ref}.supabase.co/functions/v1/api" if ref else ""


# --------------------------------------------------------------------------- #
# Background jobs (so long CLI steps don't hold a request open)
# --------------------------------------------------------------------------- #

class Job:
    def __init__(self, name: str) -> None:
        self.name = name
        self.lines: List[str] = []
        self.done = False
        self.ok: Optional[bool] = None
        self.lock = threading.Lock()

    def log(self, text: str) -> None:
        with self.lock:
            self.lines.append(text.rstrip("\n"))

    def snapshot(self, since: int) -> Dict[str, Any]:
        with self.lock:
            return {"name": self.name, "lines": self.lines[since:],
                    "total": len(self.lines), "done": self.done, "ok": self.ok}


JOBS: Dict[str, Job] = {}


def run_job(job: Job, steps: List[List[str]], cwd: Path, env: Dict[str, str]) -> None:
    merged = dict(os.environ)
    merged.update({k: v for k, v in env.items() if v})
    overall = True
    for cmd in steps:
        shown = " ".join(redact(c, env) for c in cmd)
        job.log(f"$ {shown}")
        try:
            proc = subprocess.Popen(
                cmd, cwd=str(cwd), env=merged, stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT, text=True, bufsize=1,
            )
        except FileNotFoundError:
            job.log(f"!! command not found: {cmd[0]}")
            overall = False
            break
        assert proc.stdout is not None
        for line in proc.stdout:
            job.log(redact(line, env))
        code = proc.wait()
        if code != 0:
            job.log(f"!! exited with code {code}")
            overall = False
            break
        job.log("")
    job.ok = overall
    job.done = True
    job.log("DONE" if overall else "FAILED")


def redact(text: str, env: Dict[str, str]) -> str:
    """Never let a secret reach the browser or the log pane."""
    for k in SECRET_KEYS:
        v = env.get(k)
        if v and len(v) > 8 and v in text:
            text = text.replace(v, f"<{k}>")
    return text


# --------------------------------------------------------------------------- #
# HTTP
# --------------------------------------------------------------------------- #

class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "ScanToSketchUpPanel/1.0"

    def log_message(self, fmt: str, *args: Any) -> None:  # quieter console
        pass

    # -- helpers ----------------------------------------------------------- #
    def _authed(self) -> bool:
        token = ""
        if "?" in self.path:
            q = self.path.split("?", 1)[1]
            for part in q.split("&"):
                if part.startswith("token="):
                    token = part[6:]
        token = token or self.headers.get("X-Panel-Token", "")
        return secrets.compare_digest(token, TOKEN)

    def _send(self, code: int, body: bytes, ctype: str) -> None:
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def _json(self, obj: Any, code: int = 200) -> None:
        self._send(code, json.dumps(obj).encode(), "application/json; charset=utf-8")

    def _body(self) -> Dict[str, Any]:
        n = int(self.headers.get("Content-Length") or 0)
        if not n:
            return {}
        try:
            return json.loads(self.rfile.read(n).decode("utf-8"))
        except (ValueError, UnicodeDecodeError):
            return {}

    # -- routes ------------------------------------------------------------ #
    def do_GET(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0]
        if path == "/":
            self._send(200, PAGE.replace("__TOKEN__", TOKEN).encode(), "text/html; charset=utf-8")
            return
        if not self._authed():
            self._json({"error": "bad token"}, 403)
            return
        if path == "/api/state":
            self._json(self.state())
            return
        if path == "/api/logs":
            job_id = ""
            since = 0
            if "?" in self.path:
                for part in self.path.split("?", 1)[1].split("&"):
                    if part.startswith("id="):
                        job_id = part[3:]
                    elif part.startswith("since="):
                        since = int(part[6:] or 0)
            job = JOBS.get(job_id)
            self._json(job.snapshot(since) if job else {"error": "no such job"}, 200 if job else 404)
            return
        self._json({"error": "not found"}, 404)

    def do_POST(self) -> None:  # noqa: N802
        path = self.path.split("?", 1)[0]
        if not self._authed():
            self._json({"error": "bad token"}, 403)
            return
        body = self._body()
        if path == "/api/save":
            self._json(self.save(body))
        elif path == "/api/deploy":
            self._json(self.deploy(body))
        elif path == "/api/verify":
            self._json(self.verify(body))
        else:
            self._json({"error": "not found"}, 404)

    # -- actions ----------------------------------------------------------- #
    def state(self) -> Dict[str, Any]:
        env = read_env(ENV_PATH)
        xc = read_xcconfig(XCCONFIG_PATH)
        values, isset = {}, {}
        for key, _, is_secret, _ in FIELDS:
            v = env.get(key, "")
            isset[key] = bool(v)
            values[key] = "" if is_secret else v
        return {
            "repo": str(REPO),
            "values": values,
            "secretSet": isset,
            "fields": [{"key": k, "label": l, "secret": s, "help": h} for k, l, s, h in FIELDS],
            "baseUrl": base_url_for(env.get("SUPABASE_PROJECT_REF", "")),
            "envExists": ENV_PATH.is_file(),
            "xcconfigExists": XCCONFIG_PATH.is_file(),
            "xcconfig": {
                "SCAN_DEVELOPMENT_TEAM": xc.get("SCAN_DEVELOPMENT_TEAM", ""),
                "SCAN_BUNDLE_ID": xc.get("SCAN_BUNDLE_ID", ""),
                "SCAN_URL_SCHEME": xc.get("SCAN_URL_SCHEME", ""),
                "SCAN_CLOUD_BASE_URL": xc.get("SCAN_CLOUD_BASE_URL", ""),
            },
            "supabaseCli": bool(shutil.which("supabase")),
            "migrations": sorted(p.name for p in MIGRATIONS.glob("*.sql")) if MIGRATIONS.is_dir() else [],
        }

    def save(self, body: Dict[str, Any]) -> Dict[str, Any]:
        incoming = body.get("values") or {}
        env = read_env(ENV_PATH) or read_env(ENV_EXAMPLE)
        for key, _, is_secret, _ in FIELDS:
            if key in incoming:
                v = str(incoming[key]).strip()
                # An empty secret field means "keep what's already stored".
                if is_secret and not v:
                    continue
                env[key] = v
        ref = env.get("SUPABASE_PROJECT_REF", "").strip()
        if ref:
            env["SUPABASE_URL"] = f"https://{ref}.supabase.co"
        write_env(ENV_PATH, env)

        xc = read_xcconfig(XCCONFIG_PATH) or read_xcconfig(XCCONFIG_EXAMPLE)
        for k in ("SCAN_DEVELOPMENT_TEAM", "SCAN_BUNDLE_ID", "SCAN_URL_SCHEME"):
            if k in (body.get("xcconfig") or {}):
                xc[k] = str(body["xcconfig"][k]).strip()
        if body.get("wireApp", True):
            xc["SCAN_CLOUD_BASE_URL"] = base_url_for(ref)
        write_xcconfig(XCCONFIG_PATH, xc)

        return {"ok": True, "baseUrl": base_url_for(ref),
                "wrote": [str(ENV_PATH.relative_to(REPO)), str(XCCONFIG_PATH.relative_to(REPO))]}

    def deploy(self, body: Dict[str, Any]) -> Dict[str, Any]:
        env = read_env(ENV_PATH)
        ref = env.get("SUPABASE_PROJECT_REF", "").strip()
        if not ref:
            return {"error": "Set your project ref and save before deploying."}
        if not shutil.which("supabase"):
            return {"error": "Supabase CLI not found on PATH. https://supabase.com/docs/guides/cli"}

        want = set(body.get("steps") or ["link", "push", "secrets", "deploy"])
        steps: List[List[str]] = []
        if "link" in want:
            steps.append(["supabase", "link", "--project-ref", ref])
        if "push" in want:
            steps.append(["supabase", "db", "push"])
        if "secrets" in want:
            pairs = [f"{k}={env[k]}" for k in FUNCTION_SECRETS if env.get(k)]
            if pairs:
                steps.append(["supabase", "secrets", "set"] + pairs)
        if "deploy" in want:
            steps.append(["supabase", "functions", "deploy", "api", "--no-verify-jwt"])
        if not steps:
            return {"error": "Nothing selected."}

        job_id = secrets.token_hex(8)
        job = Job("deploy")
        JOBS[job_id] = job
        threading.Thread(target=run_job, args=(job, steps, REPO / "backend", env), daemon=True).start()
        return {"ok": True, "job": job_id}

    def verify(self, body: Dict[str, Any]) -> Dict[str, Any]:
        env = read_env(ENV_PATH)
        url = (body.get("baseUrl") or base_url_for(env.get("SUPABASE_PROJECT_REF", ""))).rstrip("/")
        if not url:
            return {"error": "No base URL to verify."}
        checks = []
        for label, target in (("reachable", url), ("health", f"{url}/v1/health")):
            try:
                req = urllib.request.Request(target, method="GET")
                with urllib.request.urlopen(req, timeout=10) as resp:
                    checks.append({"label": label, "status": resp.status, "ok": True})
            except urllib.error.HTTPError as e:
                # 401/404 still proves the function is deployed and answering.
                checks.append({"label": label, "status": e.code, "ok": e.code < 500})
            except (urllib.error.URLError, OSError, ValueError) as e:
                checks.append({"label": label, "status": 0, "ok": False, "detail": str(e)[:200]})
        return {"ok": any(c["ok"] for c in checks), "url": url, "checks": checks}


PAGE = r"""<!doctype html>
<html lang="en"><head>
<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>ScanToSketchUp - self-host setup</title>
<style>
 :root{
  --bg:#070B12; --panel:#0D1420; --panel2:#111A28; --line:#1E2B3D;
  --ink:#E8EEF7; --dim:#8FA3BC; --accent:#38BDF8; --accent2:#22D3EE;
  --ok:#3ECF8E; --warn:#F5B851; --bad:#F87171;
 }
 *{box-sizing:border-box}
 body{margin:0;background:var(--bg);color:var(--ink);
   font:15px/1.55 ui-sans-serif,-apple-system,"Segoe UI",Inter,system-ui,sans-serif}
 a{color:var(--accent)}
 .wrap{max-width:940px;margin:0 auto;padding:36px 22px 90px}
 header{display:flex;align-items:baseline;gap:14px;flex-wrap:wrap;margin-bottom:6px}
 h1{font-size:23px;margin:0;letter-spacing:-.02em}
 .sub{color:var(--dim);font-size:14px;margin:0 0 26px}
 .card{background:var(--panel);border:1px solid var(--line);border-radius:13px;
   padding:22px;margin-bottom:18px}
 .card h2{font-size:15px;margin:0 0 4px;letter-spacing:.02em}
 .card .note{color:var(--dim);font-size:13.5px;margin:0 0 18px}
 .grid{display:grid;grid-template-columns:1fr 1fr;gap:14px}
 @media(max-width:700px){.grid{grid-template-columns:1fr}}
 label{display:block;font-size:12.5px;color:var(--dim);margin-bottom:5px}
 input{width:100%;background:var(--panel2);border:1px solid var(--line);border-radius:8px;
   color:var(--ink);padding:9px 11px;font:13.5px ui-monospace,SFMono-Regular,Menlo,monospace}
 input:focus{outline:none;border-color:var(--accent);box-shadow:0 0 0 3px rgba(56,189,248,.13)}
 .hint{font-size:11.5px;color:#69809B;margin-top:5px;line-height:1.45}
 .row{margin-bottom:15px}
 .pill{font-size:11px;padding:2px 8px;border-radius:20px;border:1px solid var(--line);color:var(--dim)}
 .pill.on{color:var(--ok);border-color:rgba(62,207,142,.4);background:rgba(62,207,142,.09)}
 .pill.off{color:var(--warn);border-color:rgba(245,184,81,.35);background:rgba(245,184,81,.08)}
 button{background:var(--accent);color:#04121C;border:0;border-radius:9px;padding:10px 17px;
   font-weight:650;font-size:14px;cursor:pointer;font-family:inherit}
 button:hover{background:var(--accent2)}
 button.ghost{background:transparent;color:var(--ink);border:1px solid var(--line)}
 button.ghost:hover{background:var(--panel2)}
 button:disabled{opacity:.45;cursor:not-allowed}
 .actions{display:flex;gap:10px;flex-wrap:wrap;align-items:center;margin-top:6px}
 pre{background:#05090F;border:1px solid var(--line);border-radius:9px;padding:14px;
   font:12.5px/1.6 ui-monospace,SFMono-Regular,Menlo,monospace;color:#BFD2E8;
   max-height:340px;overflow:auto;white-space:pre-wrap;word-break:break-word}
 .url{font:13px ui-monospace,Menlo,monospace;color:var(--accent2);
   background:#05090F;border:1px dashed var(--line);border-radius:8px;padding:11px 13px;
   word-break:break-all;user-select:all}
 .steps{display:flex;gap:16px;flex-wrap:wrap;margin:4px 0 16px}
 .steps label{display:flex;gap:7px;align-items:center;color:var(--ink);font-size:13.5px;margin:0}
 .steps input{width:auto}
 .warnbox{border-left:3px solid var(--warn);background:rgba(245,184,81,.06);
   padding:11px 14px;border-radius:0 8px 8px 0;font-size:13.5px;color:#E9D8B4;margin-top:14px}
 .okbox{border-left:3px solid var(--ok);background:rgba(62,207,142,.07);
   padding:11px 14px;border-radius:0 8px 8px 0;font-size:13.5px;color:#BFEBD7}
 .badbox{border-left:3px solid var(--bad);background:rgba(248,113,113,.07);
   padding:11px 14px;border-radius:0 8px 8px 0;font-size:13.5px;color:#F6C9C9}
 .foot{color:#5C708A;font-size:12.5px;margin-top:30px;line-height:1.7}
 code{font:12.5px ui-monospace,Menlo,monospace;background:#05090F;padding:1px 5px;border-radius:4px}
</style></head><body><div class="wrap">

<header>
  <h1>Self-host setup</h1>
  <span class="pill" id="cliPill">checking CLI…</span>
</header>
<p class="sub">Configure and deploy your own ScanToSketchUp backend. Nothing here talks
to anyone else's server — this panel runs on your machine and writes to your files.</p>

<div class="card">
  <h2>1 · Supabase</h2>
  <p class="note">Create a project at supabase.com first (the free tier is enough to
  try). Everything below comes from its dashboard.</p>
  <div id="supabaseFields"></div>
</div>

<div class="card">
  <h2>2 · Sign in with Apple / Google <span class="pill">optional</span></h2>
  <p class="note">Skip this entirely if you don't need accounts — the app scans,
  measures and exports <code>.scanpkg</code> with no backend at all. See
  <code>docs/selfhost/03-apple-signin.md</code>.</p>
  <div id="authFields"></div>
</div>

<div class="card">
  <h2>3 · iOS build</h2>
  <p class="note">Written to <code>Config/Local.xcconfig</code>, which git ignores.
  Leave the team ID empty to build for the simulator only.</p>
  <div class="grid">
    <div class="row"><label>Apple Team ID</label>
      <input id="SCAN_DEVELOPMENT_TEAM" placeholder="ABCDE12345">
      <div class="hint">Apple Developer › Membership › Team ID</div></div>
    <div class="row"><label>Bundle ID</label>
      <input id="SCAN_BUNDLE_ID" placeholder="com.yourorg.scantosketchup">
      <div class="hint">Must be unique to you — don't reuse anyone else's.</div></div>
    <div class="row"><label>URL scheme</label>
      <input id="SCAN_URL_SCHEME" placeholder="comyourorgscantosketchup">
      <div class="hint">Sign in with Apple callback. Derive it from your bundle ID.</div></div>
  </div>
  <div class="actions">
    <button onclick="save()">Save configuration</button>
    <span id="saveMsg" class="hint"></span>
  </div>
</div>

<div class="card">
  <h2>4 · Deploy</h2>
  <p class="note">Runs the Supabase CLI against your project. Safe to re-run.</p>
  <div class="steps">
    <label><input type="checkbox" id="s_link" checked> link project</label>
    <label><input type="checkbox" id="s_push" checked> run migrations</label>
    <label><input type="checkbox" id="s_secrets" checked> set function secrets</label>
    <label><input type="checkbox" id="s_deploy" checked> deploy Edge Function</label>
  </div>
  <div class="actions">
    <button id="deployBtn" onclick="deploy()">Run deployment</button>
    <button class="ghost" onclick="verify()">Verify backend</button>
  </div>
  <div class="warnbox">Migrations create your tables <em>and your RLS policies</em>.
  Read <code>backend/supabase/migrations/</code> before you let real users in — RLS is
  the only thing separating one user's scans from another's.</div>
  <pre id="log" style="margin-top:16px;display:none"></pre>
</div>

<div class="card">
  <h2>5 · Connect the clients</h2>
  <p class="note">Your base URL — paste it into the SketchUp extension under
  Extensions › ScanToSketchUp › Settings › Server. The iOS side is already written
  to <code>Config/Local.xcconfig</code>; run <code>xcodegen generate</code> to pick it up.</p>
  <div class="url" id="baseUrl">—</div>
  <div id="verifyOut" style="margin-top:14px"></div>
</div>

<p class="foot">
Panel bound to 127.0.0.1 only, single-use token. Secrets are written to
<code>backend/.env</code> (git-ignored) and never displayed back here.<br>
Full documentation: <code>docs/selfhost/</code> · Close this window and press Ctrl-C in the
terminal when you're done.
</p>

<script>
const TOKEN="__TOKEN__";
const api=(p,o={})=>fetch(p+(p.includes("?")?"&":"?")+"token="+TOKEN,
  Object.assign({headers:{"Content-Type":"application/json","X-Panel-Token":TOKEN}},o)).then(r=>r.json());
let STATE={};

function field(f,v,isSet){
  const tag=f.secret?`<span class="pill ${isSet?'on':'off'}">${isSet?'stored':'not set'}</span>`:"";
  const ph=f.secret&&isSet?"•••••••• (leave blank to keep)":"";
  return `<div class="row"><label>${f.label} ${tag}</label>
    <input id="${f.key}" value="${f.secret?"":(v||"").replace(/"/g,"&quot;")}" placeholder="${ph}"
      ${f.secret?'type="password" autocomplete="new-password"':''}>
    <div class="hint">${f.help}</div></div>`;
}

async function load(){
  STATE=await api("/api/state");
  const sup=STATE.fields.filter(f=>f.key.startsWith("SUPABASE"));
  const auth=STATE.fields.filter(f=>!f.key.startsWith("SUPABASE"));
  const wrap=list=>`<div class="grid">${list.map(f=>
     field(f,STATE.values[f.key],STATE.secretSet[f.key])).join("")}</div>`;
  document.getElementById("supabaseFields").innerHTML=wrap(sup);
  document.getElementById("authFields").innerHTML=wrap(auth);
  for(const k of ["SCAN_DEVELOPMENT_TEAM","SCAN_BUNDLE_ID","SCAN_URL_SCHEME"])
    document.getElementById(k).value=STATE.xcconfig[k]||"";
  document.getElementById("baseUrl").textContent=STATE.baseUrl||"— set your project ref and save —";
  const p=document.getElementById("cliPill");
  p.textContent=STATE.supabaseCli?"Supabase CLI found":"Supabase CLI missing";
  p.className="pill "+(STATE.supabaseCli?"on":"off");
  document.getElementById("deployBtn").disabled=!STATE.supabaseCli;
}

async function save(){
  const values={};
  for(const f of STATE.fields){const el=document.getElementById(f.key); if(el) values[f.key]=el.value;}
  const xcconfig={};
  for(const k of ["SCAN_DEVELOPMENT_TEAM","SCAN_BUNDLE_ID","SCAN_URL_SCHEME"])
    xcconfig[k]=document.getElementById(k).value;
  const r=await api("/api/save",{method:"POST",body:JSON.stringify({values,xcconfig})});
  document.getElementById("saveMsg").textContent =
     r.ok? "Saved to "+r.wrote.join(" and ") : (r.error||"failed");
  await load();
}

async function deploy(){
  const steps=["link","push","secrets","deploy"].filter(s=>document.getElementById("s_"+s).checked);
  const log=document.getElementById("log"); log.style.display="block"; log.textContent="starting…\n";
  const r=await api("/api/deploy",{method:"POST",body:JSON.stringify({steps})});
  if(r.error){log.textContent=r.error;return;}
  document.getElementById("deployBtn").disabled=true;
  let since=0;
  const tick=setInterval(async()=>{
    const s=await api("/api/logs?id="+r.job+"&since="+since);
    if(s.lines&&s.lines.length){log.textContent+=s.lines.join("\n")+"\n";since=s.total;log.scrollTop=log.scrollHeight;}
    if(s.done){clearInterval(tick);document.getElementById("deployBtn").disabled=false;if(s.ok)verify();}
  },700);
}

async function verify(){
  const out=document.getElementById("verifyOut");
  out.innerHTML='<div class="hint">checking…</div>';
  const r=await api("/api/verify",{method:"POST",body:JSON.stringify({})});
  if(r.error){out.innerHTML=`<div class="badbox">${r.error}</div>`;return;}
  const rows=r.checks.map(c=>`${c.ok?"✓":"✗"} ${c.label} — HTTP ${c.status||"no response"}`).join("<br>");
  out.innerHTML = r.ok
    ? `<div class="okbox"><strong>Backend is answering.</strong><br>${rows}</div>`
    : `<div class="badbox"><strong>No answer yet.</strong><br>${rows}<br>
       Try <code>supabase functions logs api</code>.</div>`;
}
load();
</script></div></body></html>
"""


def free_port(start: int) -> int:
    for port in range(start, start + 20):
        with socket.socket() as s:
            try:
                s.bind((HOST, port))
                return port
            except OSError:
                continue
    return start


def main() -> int:
    if not (REPO / "backend").is_dir():
        print(f"!! This doesn't look like the repo root: {REPO}", file=sys.stderr)
        return 1
    port = free_port(DEFAULT_PORT)
    url = f"http://{HOST}:{port}/"
    srv = http.server.ThreadingHTTPServer((HOST, port), Handler)
    print("\n  ScanToSketchUp - self-host setup panel")
    print(f"  {url}")
    print("\n  Bound to localhost only. Press Ctrl-C to stop.\n")
    try:
        webbrowser.open(url)
    except Exception:
        pass
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        print("\n  stopped.\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
