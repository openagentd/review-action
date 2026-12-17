#!/usr/bin/env python3
"""A local stand-in for the GitHub API, the Actions OIDC endpoint and the
token service and AWS STS, for test/run.sh. Nothing reaches GitHub or AWS.

    mock_github.py PORT STATE_FILE

STATE_FILE is JSON the test edits between runs: `diff_status`, `diff`,
`head_sha`, `title`, `body`, `service_status`, `service_body`, `sts_error`,
`review_status`.
Comments and reviews it holds and the requests it saw are written back to
it. Lists are served 100 per page.
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlsplit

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

    def page(self, items):
        q = parse_qs(urlsplit(self.path).query)
        per, n = int(q.get("per_page", ["30"])[0]), int(q.get("page", ["1"])[0])
        return self.reply(200, items[(n - 1) * per:n * per])

    def do_GET(self):
        s = load()
        auth = self.headers.get("Authorization", "")
        path = urlsplit(self.path).path
        if self.path.startswith("/oidc"):
            s.setdefault("oidc_requests", []).append(self.path)
            save(s)
            return self.reply(200, {"value": "oidc-jwt"})
        if path == "/repos/o/r/pulls/7" and "diff" not in self.headers.get("Accept", ""):
            return self.reply(200, {"head": {"sha": s.get("head_sha", "sha1")}, "title": s.get("title", "Add x"), "body": s.get("body")})
        if path == "/repos/o/r/pulls/7":
            if s.get("diff_status", 200) != 200:
                return self.reply(s["diff_status"], {"message": "no"})
            return self.reply(200, s.get("diff", "").encode(), "text/plain")
        if path == "/repos/o/r/issues/7/comments":
            s.setdefault("auth_seen", []).append(auth)
            save(s)
            return self.page(s.get("comments", []))
        if path == "/repos/o/r/pulls/7/reviews":
            return self.page(s.get("reviews", []))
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
        if self.path == "/repos/o/r/pulls/7/reviews":
            if s.get("review_status"):
                return self.reply(s["review_status"], {"message": "Resource not accessible by integration"})
            b = self.body()
            r = {"id": 1000 + len(s.get("reviews", [])), "user": {"login": s.get("login", "openagentd[bot]")},
                 "body": b["body"], "commit_id": b.get("commit_id"), "event": b.get("event")}
            s.setdefault("reviews", []).append(r)
            s.setdefault("auth_seen", []).append(self.headers.get("Authorization"))
            save(s)
            return self.reply(200, r)
        self.reply(404, {"message": "Not Found"})

    def do_PUT(self):
        s = load()
        for r in s.get("reviews", []):
            if self.path == f"/repos/o/r/pulls/7/reviews/{r['id']}":
                r["body"] = self.body()["body"]
                s.setdefault("updated", []).append(r["id"])
                save(s)
                return self.reply(200, r)
        self.reply(404, {"message": "Not Found"})

    def do_DELETE(self):
        s = load()
        for c in s.get("comments", []):
            if self.path == f"/repos/o/r/issues/comments/{c['id']}":
                s["comments"].remove(c)
                s.setdefault("deleted", []).append(c["id"])
                save(s)
                return self.reply(204, b"")
        self.reply(404, {"message": "Not Found"})


HTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
