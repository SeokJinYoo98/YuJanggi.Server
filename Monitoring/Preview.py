"""Local preview of the four public assets. No directory listing or DB access."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parent / "Public"
TYPES = {"index.html": "text/html", "report.json": "application/json",
         "style.css": "text/css", "report.js": "text/javascript"}


class PublicHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlsplit(self.path).path
        name = "index.html" if path == "/" else path[1:]
        if name not in TYPES or not path.startswith("/"):
            self.send_error(404)
            return
        content = (ROOT / name).read_bytes()
        self.send_response(200)
        self.send_header("Content-Type", TYPES[name] + "; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 5188), PublicHandler).serve_forever()
