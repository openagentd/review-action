#!/usr/bin/env python3
"""A local stand-in for the GitHub API, the Actions OIDC endpoint and the
token service and AWS STS, for test/run.sh. Nothing reaches GitHub or AWS.

    mock_github.py PORT STATE_FILE

STATE_FILE is JSON the test edits between runs: `diff_status`, `diff`,
`service_status`, `service_body`, `sts_error`. Comments it holds and the
requests it saw are written back to it.
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs

PORT, STATE = int(sys.argv[1]), sys.argv[2]


def load():
    with open(STATE) as f:
        return json.load(f)


def save(state):
    with open(STATE, "w") as f:
        json.dump(state, f)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, body, content_type="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}")

    def do_GET(self):
        s = load()
        auth = self.headers.get("Authorization", "")
        if self.path.startswith("/oidc"):
            s.setdefault("oidc_requests", []).append(self.path)
            save(s)
            return self.reply(200, {"value": "oidc-jwt"})
        if self.path == "/repos/o/r/pulls/7":
            if s.get("diff_status", 200) != 200:
                return self.reply(s["diff_status"], {"message": "no"})
            return self.reply(200, s.get("diff", "").encode(), "text/plain")
        if self.path.startswith("/repos/o/r/issues/7/comments"):
            s.setdefault("auth_seen", []).append(auth)
            save(s)
            return self.reply(200, s.get("comments", []))
        self.reply(404, {"message": "Not Found"})

    def do_POST(self):
        s = load()
        if self.path == "/sts":
            n = int(self.headers.get("Content-Length") or 0)
            form = {k: v[0] for k, v in parse_qs(self.rfile.read(n).decode()).items()}
            s.setdefault("sts_requests", []).append(form)
            save(s)
            ns = "https://sts.amazonaws.com/doc/2011-06-15/"
            if s.get("sts_error"):
                xml = f'<ErrorResponse xmlns="{ns}"><Error><Code>{s["sts_error"]}</Code><Message>Not authorized for arn:aws:iam::123456789012:role/x</Message></Error></ErrorResponse>'
                return self.reply(403, xml.encode(), "text/xml")
            xml = (f'<AssumeRoleWithWebIdentityResponse xmlns="{ns}"><AssumeRoleWithWebIdentityResult><Credentials>'
                   "<AccessKeyId>ASIAMOCK</AccessKeyId><SecretAccessKey>secretmock</SecretAccessKey>"
                   "<SessionToken>sessionmock</SessionToken></Credentials></AssumeRoleWithWebIdentityResult></AssumeRoleWithWebIdentityResponse>")
            return self.reply(200, xml.encode(), "text/xml")
        if self.path == "/token":
            s.setdefault("service_auth", []).append(self.headers.get("Authorization"))
            save(s)
            return self.reply(s.get("service_status", 200), s.get("service_body", {"token": "ghs_bot"}))
        if self.path == "/repos/o/r/issues/7/comments":
            c = {"id": len(s.get("comments", [])) + 100, "user": {"login": s.get("login", "openagentd[bot]")}, "body": self.body()["body"]}
            s.setdefault("comments", []).append(c)
            s.setdefault("auth_seen", []).append(self.headers.get("Authorization"))
            save(s)
            return self.reply(201, c)
        self.reply(404, {"message": "Not Found"})

    def do_PATCH(self):
        s = load()
        for c in s.get("comments", []):
            if self.path == f"/repos/o/r/issues/comments/{c['id']}":
                c["body"] = self.body()["body"]
                s.setdefault("patched", []).append(c["id"])
                save(s)
                return self.reply(200, c)
        self.reply(404, {"message": "Not Found"})


HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
