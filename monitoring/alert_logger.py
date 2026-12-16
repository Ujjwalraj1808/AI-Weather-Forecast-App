"""Tiny webhook receiver: prints one line per alert that Alertmanager sends."""

import json
from http.server import BaseHTTPRequestHandler, HTTPServer


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        for alert in json.loads(body).get("alerts", []):
            print(
                f"{alert['status'].upper()} {alert['labels']['alertname']}: "
                f"{alert['annotations'].get('summary', '')}"
            )
        self.send_response(200)
        self.end_headers()

    def log_message(self, *args):
        pass


HTTPServer(("0.0.0.0", 5001), Handler).serve_forever()
