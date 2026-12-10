#!/usr/bin/env python3
"""A proxy between an ACK controller and moto that injects the faults of
the model into AWS calls.

    python3 proxy.py LISTEN_PORT MOTO_URL RULES_JSON

RULES_JSON is read again whenever it changes:

    {"drop": [{"action": "CreateRole", "match": "Value=ns-a"}],
     "lose": [{"action": "CreateRole", "match": "...", "times": 1}],
     "hide": {"action": "CreateRole", "read": "GetRole",
              "key": "RoleName", "seconds": 30}}

drop: close the connection before the call reaches moto (a connection
  error, not an AWS API error: the call did not happen).
lose: send the call to moto, then close the connection instead of
  answering (the call happened, the response is lost).
hide: after a successful `action`, answer `read` for the same `key` with
  NoSuchEntity for `seconds` (an eventually consistent read).
rewrite: in the response to `action`, replace the regular expression `re`
  with `to`, e.g. a status the service would report:
    {"rewrite": [{"action": "GET /clusters/c1",
                  "re": "\"status\": *\"ACTIVE\"", "to": "\"status\": \"UPDATING\""}]}
  Or, with "merge" instead of "re" and "to", merge a JSON object into a
  JSON response, e.g. fields the service returns and moto does not:
    {"action": "GET /clusters/c1", "merge": {"cluster": {"deletionProtection": false}}}
action: the Action of a query-protocol call (IAM, STS), or "METHOD /path"
  for a REST call (EKS, Lambda, ...).
match: a substring of the request body; times: how many calls a rule
  applies to (default: all).
Every call is logged on stdout, one line each.
"""
import http.server
import json
import os
import re
import socket
import struct
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

PORT, MOTO, RULES = int(sys.argv[1]), sys.argv[2], sys.argv[3]
lock = threading.Lock()
state = {"mtime": None, "rules": {}, "used": {}, "created": {}}

NOT_FOUND = ('<ErrorResponse xmlns="https://iam.amazonaws.com/doc/2010-05-08/">'
             '<Error><Type>Sender</Type><Code>NoSuchEntity</Code>'
             '<Message>The role with name {0} cannot be found.</Message></Error>'
             '<RequestId>hidden-by-proxy</RequestId></ErrorResponse>')


def rules():
    try:
        m = os.stat(RULES).st_mtime
    except FileNotFoundError:
        return {}
    if m != state["mtime"]:
        with open(RULES) as f:
            state["rules"] = json.load(f)
        state["mtime"] = m
        state["used"] = {}
    return state["rules"]


def applies(kind, action, body):
    for i, r in enumerate(rules().get(kind, [])):
        if r["action"] != action or r.get("match", "") not in body:
            continue
        n = state["used"].get((kind, i), 0)
        if "times" in r and n >= r["times"]:
            continue
        state["used"][(kind, i)] = n + 1
        return True
    return False


def merge(a, b):
    for k, v in b.items():
        a[k] = merge(a.get(k) or {}, v) if isinstance(v, dict) else v
    return a


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def reset(self):
        # RST instead of FIN: the client sees "connection reset by peer".
        self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
        self.close_connection = True
        self.connection.close()

    def handle_any(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        text = body.decode("utf-8", "replace")
        form = urllib.parse.parse_qs(text)
        action = form.get("Action", [None])[0] or "%s %s" % (self.command, self.path.split("?")[0])
        name = next((form[k][0] for k in ("RoleName", "UserName", "PolicyName", "GroupName") if k in form), "")
        with lock:
            r = rules()
            hide = r.get("hide")
            if applies("drop", action, text):
                log(action, name, "DROP")
                return self.reset()
            lose = applies("lose", action, text)
            if hide and action == hide["read"]:
                key = form.get(hide["key"], [""])[0]
                until = state["created"].get(key, 0)
                if time.time() < until:
                    log(action, name, "HIDDEN %.0fs more" % (until - time.time()))
                    data = NOT_FOUND.format(key).encode()
                    self.send_response(404)
                    self.send_header("Content-Type", "text/xml")
                    self.send_header("Content-Length", str(len(data)))
                    self.end_headers()
                    self.wfile.write(data)
                    return
        req = urllib.request.Request(MOTO + self.path, data=body if body else None, method=self.command)
        for k, v in self.headers.items():
            if k.lower() not in ("host", "content-length", "connection"):
                req.add_header(k, v)
        try:
            resp = urllib.request.urlopen(req, timeout=30)
            status, headers, data = resp.status, resp.headers, resp.read()
        except urllib.error.HTTPError as e:
            status, headers, data = e.code, e.headers, e.read()
        for rw in rules().get("rewrite", []):
            if rw["action"] == action and status == 200:
                if "merge" in rw:
                    new = json.dumps(merge(json.loads(data), rw["merge"])).encode()
                    data = new
                    continue
                new = re.sub(rw["re"].encode(), rw["to"].encode(), data)
                if new != data:
                    action += " REWRITTEN"
                data = new
        with lock:
            if hide and action == hide["action"] and status == 200:
                key = form.get(hide["key"], [""])[0]
                state["created"][key] = time.time() + hide["seconds"]
        if lose:
            log(action, name, status, "LOST RESPONSE")
            return self.reset()
        log(action, name, status)
        self.send_response(status)
        for k, v in headers.items():
            if k.lower() not in ("content-length", "connection", "transfer-encoding", "server", "date"):
                self.send_header(k, v)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = handle_any


http.server.ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
