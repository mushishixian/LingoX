#!/usr/bin/env python3
"""Lightweight local CORS proxy for Flutter Web -> MaiMemo Open API."""

import http.server
import socketserver
import urllib.error
import urllib.request

UPSTREAM = "https://open.maimemo.com"
PORT = 18081


class ProxyHandler(http.server.BaseHTTPRequestHandler):
    def _send_cors_headers(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, DELETE, OPTIONS")
        self.send_header(
            "Access-Control-Allow-Headers",
            "Authorization, Content-Type, Accept",
        )

    def do_OPTIONS(self):
        self.send_response(204)
        self._send_cors_headers()
        self.end_headers()

    def _forward(self, method: str):
        if not self.path.startswith("/open/api/v1/"):
            self.send_response(404)
            self._send_cors_headers()
            self.end_headers()
            self.wfile.write(b'{"success":false,"errors":["Only /open/api/v1/* allowed"]}')
            return

        length = int(self.headers.get("Content-Length", "0") or 0)
        body = self.rfile.read(length) if length > 0 else None

        headers = {"Accept": "application/json"}
        for key in ("Authorization", "Content-Type"):
            val = self.headers.get(key)
            if val:
                headers[key] = val

        req = urllib.request.Request(
            f"{UPSTREAM}{self.path}",
            data=body,
            headers=headers,
            method=method,
        )
        try:
            with urllib.request.urlopen(req, timeout=20) as resp:
                raw = resp.read()
                self.send_response(resp.status)
                self._send_cors_headers()
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.end_headers()
                self.wfile.write(raw)
        except urllib.error.HTTPError as e:
            raw = e.read()
            self.send_response(e.code)
            self._send_cors_headers()
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.end_headers()
            self.wfile.write(raw)
        except Exception as e:
            self.send_response(502)
            self._send_cors_headers()
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.end_headers()
            self.wfile.write(f'{{"success":false,"errors":["{e}"]}}'.encode("utf-8"))

    def do_GET(self):
        self._forward("GET")

    def do_POST(self):
        self._forward("POST")

    def do_DELETE(self):
        self._forward("DELETE")

    def log_message(self, format, *args):
        return


class ReusableTCPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    allow_reuse_address = True


if __name__ == "__main__":
    with ReusableTCPServer(("0.0.0.0", PORT), ProxyHandler) as httpd:
        print(f"MaiMemo CORS proxy listening on http://0.0.0.0:{PORT}", flush=True)
        httpd.serve_forever()
