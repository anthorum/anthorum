"""WebDAV for the test: rclone behind a check of If-Match, which rclone ignores
and Nextcloud does not. dav.py <folder> <port>"""
import http.client, http.server, subprocess, sys
root, port = sys.argv[1], int(sys.argv[2])
rc = subprocess.Popen(["rclone", "serve", "webdav", root, "--addr", f"127.0.0.1:{port+1000}", "--user", "rcuser", "--pass", "rcpass-1", "--dir-cache-time", "1s"], stderr=subprocess.DEVNULL)
class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def up(self, method, body, headers):
        c = http.client.HTTPConnection("127.0.0.1", port+1000, timeout=60); c.request(method, self.path, body, headers); r = c.getresponse(); return r, r.read()
    def do(self):
        if self.headers.get("Transfer-Encoding") == "chunked":
            body = b""
            while n := int(self.rfile.readline().split(b";")[0], 16): body += self.rfile.read(n); self.rfile.readline()
            self.rfile.readline()
        else: body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        h = {k: v for k, v in self.headers.items() if k.lower() not in ("host", "transfer-encoding", "content-length", "connection")}
        if "Destination" in h: h["Destination"] = h["Destination"].replace(f":{port}/", f":{port+1000}/")
        want, none = self.headers.get("If-Match"), self.headers.get("If-None-Match")
        if self.command in ("PUT", "DELETE", "MOVE") and (want or none):
            r, _ = self.up("HEAD", None, {"Authorization": self.headers.get("Authorization", "")})
            tag = (r.getheader("ETag") or "").replace("W/", "") if r.status == 200 else None
            if (want and want.replace("W/", "") != tag) or (none == "*" and tag is not None):
                print("412", self.command, self.path, want, tag, flush=True); return self.answer(412, [], b"")
        r, data = self.up(self.command, body, h)
        self.answer(r.status, [x for x in r.getheaders() if x[0].lower() not in ("transfer-encoding", "content-length", "connection")], data, r.getheader("Content-Length"))
    def answer(self, status, headers, data, length=None):
        self.send_response(status)
        for k, v in headers: self.send_header(k, v)
        self.send_header("Content-Length", length if self.command == "HEAD" and length else str(len(data))); self.end_headers(); self.wfile.write(data)
for m in ("GET", "HEAD", "PUT", "DELETE", "MOVE", "COPY", "MKCOL", "PROPFIND", "PROPPATCH", "OPTIONS", "LOCK", "UNLOCK", "REPORT", "POST"): setattr(H, "do_"+m, H.do)
try: http.server.ThreadingHTTPServer(("127.0.0.1", port), H).serve_forever()
finally: rc.kill()
