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
ghost: an asynchronous delete. For `seconds` after a successful `delete`,
  `read` returns the last body moto gave it with `merge` applied (e.g. a
  DELETING status), and `create`, when its body contains `match`, gets
  `create_status` with `create_body`, as from a service that still has the
  resource:
    {"ghost": {"delete": "DELETE /clusters/c/node-groups/ng",
               "read": "GET /clusters/c/node-groups/ng",
               "create": "POST /clusters/c/node-groups", "match": "\"ng\"",
               "seconds": 60, "merge": {"nodegroup": {"status": "DELETING"}},
               "create_status": 409,
               "create_body": {"__type": "ResourceInUseException", "message": "..."}}}
answer: calls moto does not implement, answered by the proxy:
    {"answer": [{"action": "GET /2019-09-30/functions/f/provisioned-concurrency",
                 "status": 404, "body": {"__type": "ProvisionedConcurrencyConfigNotFoundException"}}]}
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
state = {"mtime": None, "rules": {}, "used": {}, "created": {}, "ghost_body": None, "ghost_until": 0}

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

    def answer(self, status, obj, error_type=None):
        data = json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        if error_type:
            self.send_header("X-Amzn-ErrorType", error_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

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
            for a in r.get("answer", []):
                if a["action"] == action:
                    log(action, name, "ANSWERED %d" % a["status"])
                    return self.answer(a["status"], a["body"], a["body"].get("__type"))
            g = r.get("ghost")
            if g and time.time() < state["ghost_until"]:
                left = state["ghost_until"] - time.time()
                if action == g["read"] and state["ghost_body"]:
                    log(action, name, "GHOST %s, %.0fs more" % (json.dumps(g["merge"]), left))
                    return self.answer(200, merge(json.loads(state["ghost_body"]), g["merge"]))
                if action == g["create"] and g.get("match", "") in text:
                    log(action, name, "GHOST %d, %.0fs more" % (g["create_status"], left))
                    return self.answer(g["create_status"], g["create_body"], g["create_body"].get("__type"))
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
            g = rules().get("ghost")
            if g and status == 200 and action == g["read"]:
                state["ghost_body"] = data
            if g and status == 200 and action == g["delete"]:
                state["ghost_until"] = time.time() + g["seconds"]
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
