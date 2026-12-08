"""Runs the conformance cases against PstCoverageCheck.ps1.
usage: python -I conformance/run.py [powershell|pwsh] [case-name ...]
Written by Claude (Anthropic)."""
import csv
import datetime as dt
import http.server
import json
import os
import re
import subprocess
import sys
import threading
import time
import urllib.parse

sys.stdout.reconfigure(errors="backslashreplace")
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SCRIPT = os.path.join(ROOT, "PstCoverageCheck.ps1")
CASES = os.path.join(HERE, "cases")
SELECT = {"internetMessageId", "receivedDateTime", "sentDateTime", "subject", "from", "isDraft", "parentFolderId"}


# ------------------------------------------------------------------ mock Microsoft Graph
class Mock:
    def __init__(self, scenario):
        self.sc = scenario
        self.requests = []
        self.errors = []
        self.throttled = False
        self.by_id = {}

        def index(fs):
            for f in fs:
                self.by_id[f["id"]] = f
                index(f.get("children", []))
        index(scenario.get("folders", []))

    def folder_json(self, f):
        off = self.sc.get("total_off_by", {}).get(f["id"], 0)
        kids = 0 if f["id"] in self.sc.get("hide_child_count", []) else len(f.get("children", []))
        return {"id": f["id"], "displayName": f["displayName"], "childFolderCount": kids,
                "totalItemCount": len(f.get("messages", [])) + off, "unreadItemCount": 0, "isHidden": False}

    def page(self, items, q, base, kind=None, fid=None):
        size = self.sc.get("page_size", 10)
        skip = int(q.get("$skip", q.get("$skiptoken", ["0"]))[0])
        out = {"value": items[skip:skip + size]}
        if skip + size < len(items):
            nq = dict((k, v[0]) for k, v in q.items() if k not in ("$skip", "$skiptoken"))
            host = base.split("/v1.0/")[0]
            if self.sc.get("foreign_next"):
                port = int(host.rsplit(":", 1)[1])
                host = f"http://127.0.0.1:{port + 1}"
            if self.sc.get("odd_links") and kind == "messages":
                # Graph-style: lower-case segment, key in parentheses, $skiptoken, extra $select field
                nq["$skiptoken"] = str(skip + size)
                if "$select" in nq:
                    nq["$select"] += ",parentFolderId"
                out["@odata.nextLink"] = f"{host}/v1.0/me/mailfolders('{fid}')/messages?" + urllib.parse.urlencode(nq)
            elif self.sc.get("odd_links") and kind == "folders":
                nq["$skiptoken"] = str(skip + size)
                out["@odata.nextLink"] = f"{host}/v1.0/users('u-1')/mailFolders?" + urllib.parse.urlencode(nq)
            else:
                nq["$skip"] = str(skip + size)
                out["@odata.nextLink"] = host + "/v1.0/" + base.split("/v1.0/", 1)[1] + "?" + urllib.parse.urlencode(nq)
        return out

    def handle(self, h):
        self.requests.append((h.command, h.path))
        if h.command != "GET":
            self.errors.append(f"non-GET request {h.command} {h.path}")
            return 405, {}
        if h.headers.get("Authorization") != "Bearer test-token":
            self.errors.append("missing or wrong Authorization header")
            return 401, {"error": {"code": "InvalidAuthenticationToken"}}
        fail = self.sc.get("fail")
        if fail:
            return fail["status"], {"error": {"code": "x", "message": "SECRET-SERVER-TEXT"}}
        if self.sc.get("throttle_once") and not self.throttled and "/messages" in h.path:
            self.throttled = True
            return 429, {"error": {"code": "TooManyRequests"}}, {"Retry-After": "1"}
        u = urllib.parse.urlsplit(h.path)
        q = urllib.parse.parse_qs(u.query)
        base = f"http://127.0.0.1:{h.server.server_address[1]}{u.path}"
        raw_parts = urllib.parse.unquote(u.path).strip("/").split("/")
        if raw_parts[:1] != ["v1.0"]:
            self.errors.append(f"path without /v1.0: {h.path}")
            return 404, {}
        parts = []
        for seg in raw_parts[1:]:          # accept Graph forms: users('x') == me, mailfolders('id') == mailFolders/id
            if "('" in seg and seg.endswith("')"):
                name, key = seg[:-2].split("('", 1)
                if name.lower() == "users":
                    parts.append("me")
                else:
                    parts += [name, key]
            else:
                parts.append(seg)
        parts = [("mailFolders" if s.lower() == "mailfolders" else "childFolders" if s.lower() == "childfolders" else s)
                 for s in parts]
        if parts == ["me"]:
            if self.sc.get("me_status"):
                return self.sc["me_status"], {"error": {"code": "Authorization_RequestDenied"}}
            return 200, {"userPrincipalName": self.sc["account"], "mail": self.sc["account"], "displayName": "Tester"}
        if parts == ["me", "mailFolders"]:
            if q.get("includeHiddenFolders", [""])[0].lower() != "true":
                self.errors.append("mailFolders listed without includeHiddenFolders=true")
            return 200, self.page([self.folder_json(f) for f in self.sc["folders"]], q, base, "folders")
        if len(parts) == 4 and parts[:2] == ["me", "mailFolders"] and parts[3] == "childFolders":
            f = self.by_id.get(parts[2])
            if f is None:
                return 404, {}
            if q.get("includeHiddenFolders", [""])[0].lower() != "true":
                self.errors.append("childFolders listed without includeHiddenFolders=true")
            return 200, self.page([self.folder_json(c) for c in f.get("children", [])], q, base, "folders")
        if len(parts) == 4 and parts[:2] == ["me", "mailFolders"] and parts[3] == "messages":
            f = self.by_id.get(parts[2])
            if f is None:
                return 404, {}
            sel = set((q.get("$select", [""])[0]).split(","))
            if not sel or not sel <= SELECT or "internetMessageId" not in sel:
                self.errors.append(f"bad $select: {sel}")
            if "$filter" in q or "$search" in q:
                self.errors.append("unexpected $filter/$search")
            msgs = [dict(m, id=f"{f['id']}-{i}") for i, m in enumerate(f.get("messages", []))]
            return 200, self.page(msgs, q, base, "messages", f["id"])
        self.errors.append(f"unexpected path {h.path}")
        return 404, {}


def start_mock(scenario):
    mock = Mock(scenario)

    class H(http.server.BaseHTTPRequestHandler):
        def _go(self):
            r = mock.handle(self)
            status, body = r[0], r[1]
            hdrs = r[2] if len(r) > 2 else {}
            data = json.dumps(body).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(data)))
            for k, v in hdrs.items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(data)
        do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = _go

        def log_message(self, *a):
            pass
    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    return srv, mock


# ------------------------------------------------------------------ write handle on the PST
# lock=True: no sharing. lock="outlook": read+write sharing, as Outlook opens a PST it has loaded.
def lock_file(path, share=0):
    import ctypes
    from ctypes import wintypes
    k = ctypes.WinDLL("kernel32", use_last_error=True)
    k.CreateFileW.restype = wintypes.HANDLE
    k.CreateFileW.argtypes = [wintypes.LPCWSTR, wintypes.DWORD, wintypes.DWORD, wintypes.LPVOID,
                              wintypes.DWORD, wintypes.DWORD, wintypes.HANDLE]
    h = k.CreateFileW(path, 0x80000000 | 0x40000000, share, None, 3, 0x80, None)
    if h == wintypes.HANDLE(-1).value:
        raise OSError("could not lock")
    return k, h


# ------------------------------------------------------------------ checks
def t_eq(a, b):
    """compare ISO times as instants"""
    if a is None or b is None:
        return a == b
    return dt.datetime.fromisoformat(a) == dt.datetime.fromisoformat(b)


def check_folder_list(got, want, label, fails, keys):
    gp = [f.get("path") for f in got]
    wp = [f["path"] for f in want]
    if gp != wp:
        fails.append(f"{label}: folder paths/order differ\n  got  {gp}\n  want {wp}")
        return
    for g_, w in zip(got, want):
        for k in keys:
            if k in w and g_.get(k) != w[k]:
                fails.append(f"{label} {w['path']}.{k}: got {g_.get(k)!r} want {w[k]!r}")


def run_case(shell, name):
    d = os.path.join(CASES, name)
    case = json.load(open(os.path.join(d, "case.json"), encoding="utf-8"))
    args = [a.replace("{dir}", d) for a in case["args"]]
    env = dict(os.environ)
    for k in list(env):
        if k.startswith("PSTCC_"):
            del env[k]
    env.update(case.get("env", {}))
    srv = mock = None
    if "graph" in case:
        srv, mock = start_mock(case["graph"])
        env["PSTCC_GRAPH_BASE"] = f"http://127.0.0.1:{srv.server_address[1]}"
        env["PSTCC_TEST_TOKEN"] = "test-token"
    for f in ("missing.csv", "missing.csv.partial", "m.csv"):
        p = os.path.join(d, f)
        if os.path.exists(p):
            os.remove(p)
    pst_before = None
    if os.path.exists(os.path.join(d, "input.pst")) and not case.get("lock"):
        with open(os.path.join(d, "input.pst"), "rb") as fh:
            pst_before = (os.path.getmtime(os.path.join(d, "input.pst")), hash(fh.read()))
    lock = (lock_file(os.path.join(d, "input.pst"), 3 if case["lock"] == "outlook" else 0)
            if case.get("lock") else None)
    denied = False
    if case.get("deny_read"):
        subprocess.run(["icacls", os.path.join(d, "input.pst"), "/deny", f"{os.environ['USERNAME']}:(R)"],
                       capture_output=True, check=True)
        denied = True
    t0 = time.time()
    cmd = [shell, "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", SCRIPT] + args
    try:
        p = subprocess.run(cmd, capture_output=True, env=env, timeout=case.get("max_seconds", 60) + 30)
        out, err, code = p.stdout.decode("utf-8", "replace"), p.stderr.decode("utf-8", "replace"), p.returncode
    except subprocess.TimeoutExpired:
        return [f"timed out (> {case.get('max_seconds', 60) + 30}s)"]
    finally:
        if lock:
            lock[0].CloseHandle(lock[1])
        if denied:
            subprocess.run(["icacls", os.path.join(d, "input.pst"), "/remove:d", os.environ["USERNAME"]],
                           capture_output=True)
        if srv:
            srv.shutdown()
    took = time.time() - t0
    fails = []
    if took > case.get("max_seconds", 60):
        fails.append(f"took {took:.1f}s, limit {case.get('max_seconds', 60)}s")
    if code != case.get("exit", 0):
        fails.append(f"exit {code}, want {case.get('exit', 0)}; stderr: {err.strip()[:300]}")
    if pst_before:
        with open(os.path.join(d, "input.pst"), "rb") as fh:
            if (os.path.getmtime(os.path.join(d, "input.pst")), hash(fh.read())) != pst_before:
                fails.append("the PST was modified")
    for bad in ("Exception", "   at ", "SECRET-SERVER-TEXT", "test-token", "ScriptStackTrace"):
        if bad in out or bad in err:
            fails.append(f"output contains {bad!r}")
    if mock:
        fails += [f"graph: {e}" for e in mock.errors]
    if case.get("usage") or case.get("stdout_empty"):
        if out.strip():
            fails.append(f"stdout should be empty: {out[:200]!r}")
        lines = [l for l in err.splitlines() if l.strip()]
        if len(lines) != 1 or not lines[0].startswith("Error:"):
            fails.append(f"stderr must be one 'Error:' line, got {err.strip()[:300]!r}")
    if "stderr_contains" in case and case["stderr_contains"] not in err:
        fails.append(f"stderr lacks {case['stderr_contains']!r}: {err.strip()[:300]!r}")
    if case.get("usage") or case.get("stdout_empty"):
        return fails
    if "-Json" in args:
        try:
            j = json.loads(out)
        except ValueError:
            return fails + [f"stdout is not one JSON object: {out[:300]!r}"]
        fails += check_json(j, case["expect"], d)
    else:
        lines = out.rstrip("\r\n").splitlines()
        for s in case.get("text_contains", []):
            if s not in out:
                fails.append(f"text lacks {s!r}")
        for s in case.get("text_not_contains", []):
            if s in out:
                fails.append(f"text contains {s!r}")
        if "text_last_line" in case and (not lines or lines[-1].strip() != case["text_last_line"]):
            fails.append(f"last line {lines[-1] if lines else ''!r}, want {case['text_last_line']!r}")
        if any(len(l) > 120 for l in lines[:8]):
            fails.append("a header line is wider than 120 characters")
    if "csv_expect" in case:
        fails += check_csv(os.path.join(d, "missing.csv"), case["csv_expect"])
    return fails


def check_json(j, e, d):
    fails = []
    if j.get("tool") != "PstCoverageCheck" or j.get("version") != "0.1.0":
        fails.append("tool/version wrong")
    if "verdict" in e and j.get("verdict") != e["verdict"]:
        fails.append(f"verdict {j.get('verdict')!r}, want {e['verdict']!r}")
    codes = [f.get("code") for f in j.get("findings", [])]
    if "findings" in e and codes != e["findings"]:
        fails.append(f"findings {codes}, want {e['findings']}")
    for c in e.get("findings_include", []):
        if c not in codes:
            fails.append(f"finding {c} missing (got {codes})")
    for c in e.get("findings_exclude", []):
        if c in codes:
            fails.append(f"finding {c} should not be there")
    for c, words in e.get("finding_text", {}).items():
        msgs = [f.get("message", "") for f in j.get("findings", []) if f.get("code") == c]
        for w in words:
            if not any(w.lower() in m.lower() for m in msgs):
                fails.append(f"{c} message lacks {w!r}: {msgs}")
    for c, words in e.get("finding_text_absent", {}).items():
        msgs = [f.get("message", "") for f in j.get("findings", []) if f.get("code") == c]
        for w in words:
            if any(w.lower() in m.lower() for m in msgs):
                fails.append(f"{c} message should not say {w!r}: {msgs}")
    for f in j.get("findings", []):
        if re.search(r"\b0 unreadable", f.get("message", "")):
            fails.append(f"{f.get('code')} message says '0 unreadable': {f['message']!r}")
    sev = {"error": 0, "warning": 1, "info": 2}
    order = [sev.get(f.get("severity"), 9) for f in j.get("findings", [])]
    if order != sorted(order):
        fails.append("findings not ordered errors, warnings, info")
    pst = j.get("pst") or {}
    if os.path.normcase(os.path.abspath(pst.get("path", ""))) != os.path.normcase(os.path.join(d, "input.pst")):
        fails.append(f"pst.path {pst.get('path')!r}")
    if e.get("pst_only_path") and set(pst) - {"path", "size_bytes"}:
        fails.append(f"pst should hold only path and size_bytes, has {sorted(pst)}")
    for k in ("encryption", "display_name"):
        if k in e and pst.get(k) != e[k]:
            fails.append(f"pst.{k} {pst.get(k)!r}, want {e[k]!r}")
    if "pst" in e:
        w = e["pst"]
        for k in ("items", "mail_items", "unreadable_items"):
            if pst.get(k) != w[k]:
                fails.append(f"pst.{k} {pst.get(k)}, want {w[k]}")
        for k in ("oldest_mail", "newest_mail"):
            try:
                if not t_eq(pst.get(k), w[k]):
                    fails.append(f"pst.{k} {pst.get(k)}, want {w[k]}")
            except ValueError:
                fails.append(f"pst.{k} is not ISO 8601: {pst.get(k)!r}")
        check_folder_list(pst.get("folders", []), w["folders"], "pst", fails,
                          ("items", "mail_items", "unreadable", "by_year", "classes"))
        for f in pst.get("folders", []):
            keys = list(f.get("by_year", {}))
            want_order = sorted([k for k in keys if k != "unknown"]) + (["unknown"] if "unknown" in keys else [])
            if keys != want_order:
                fails.append(f"by_year keys out of order in {f.get('path')}: {keys}")
    if "mailbox" in e:
        mb, w = j.get("mailbox") or {}, e["mailbox"]
        for k in ("account", "messages", "in_pst", "missing", "after_export", "only_in_pst"):
            if mb.get(k) != w[k]:
                fails.append(f"mailbox.{k} {mb.get(k)!r}, want {w[k]!r}")
        check_folder_list(mb.get("folders", []), w["folders"], "mailbox", fails, ("messages", "missing", "by_year_missing"))
        got = mb.get("missing_sample", [])
        if len(got) != len(w["missing_sample"]):
            fails.append(f"missing_sample has {len(got)}, want {len(w['missing_sample'])}")
        else:
            for a, b in zip(got, w["missing_sample"]):
                if a.get("folder") != b["folder"] or a.get("subject") != b["subject"] or not t_eq(a.get("date"), b["date"]):
                    fails.append(f"missing_sample entry {a} want {b}")
                    break
        try:
            dt.datetime.fromisoformat(mb.get("snapshot_utc", "").replace("Z", "+00:00"))
        except ValueError:
            fails.append("mailbox.snapshot_utc missing or not ISO 8601")
    elif not e.get("has_mailbox") and j.get("mailbox") is not None:
        fails.append("mailbox should be null without -Mailbox")
    text = json.dumps(j)
    if e.get("account_null") and (j.get("mailbox") or {}).get("account", "x") is not None:
        fails.append("mailbox.account should be null when /me fails")
    if any(x in text for x in ("a1@ex", "old1@", "old2@", "old3@", "gap@", "dup@", "new1@", "s1@ex", "h1@ex", "c1@ex",
                               "z1@ex", "n1@ex", "sh1@ex", "@shop.example", "@big.example")):
        fails.append("JSON contains message ids")
    return fails


def check_csv(path, want):
    fails = []
    if not os.path.exists(path):
        return ["missing.csv was not written"]
    if os.path.exists(path + ".partial"):
        fails.append("missing.csv.partial left behind")
    raw = open(path, "rb").read()
    if not raw.startswith(b"\xef\xbb\xbf"):
        fails.append("CSV has no UTF-8 BOM")
    rows = list(csv.reader(raw.decode("utf-8-sig").splitlines()))
    if rows[:1] != [["Folder", "Received", "From", "Subject"]]:
        fails.append(f"CSV header {rows[:1]}")
    body = rows[1:]
    if len(body) != len(want):
        return fails + [f"CSV has {len(body)} rows, want {len(want)}"]
    for a, b in zip(body, want):
        same = len(a) == 4 and a[0] == b[0] and a[2] == b[2] and a[3] == b[3] and t_eq(a[1], b[1])
        if not same:
            fails.append(f"CSV row {a} want {b}")
            break
    return fails


def main():
    shell = sys.argv[1] if len(sys.argv) > 1 else "powershell"
    names = sys.argv[2:] or sorted(os.listdir(CASES))
    bad = 0
    for n in names:
        fails = run_case(shell, n)
        print(("PASS " if not fails else "FAIL ") + n)
        for f in fails:
            print("   - " + f)
        bad += bool(fails)
    print(f"{len(names) - bad}/{len(names)} passed ({shell})")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
