import json
import logging
import os
import sqlite3
import threading
import time
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

MODE = os.environ.get("APP_MODE", "web")
BACKEND = os.environ.get("BACKEND_URL", "http://notes-api:8080")
POD = os.environ.get("POD_NAME", "local")
NODE = os.environ.get("NODE_NAME", "local")
STARTED = time.time()
DB = Path(os.environ.get("DATA_DIR", "/data")) / "notes.db"
LOCK = threading.Lock()
REQUESTS = 0
ERRORS = 0
logging.basicConfig(level=logging.INFO, format="%(message)s")

if MODE == "api":
    DB.parent.mkdir(parents=True, exist_ok=True)
    with sqlite3.connect(DB) as connection:
        connection.execute("PRAGMA journal_mode=WAL")
        connection.execute(
            "CREATE TABLE IF NOT EXISTS notes "
            "(id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT NOT NULL, created TEXT NOT NULL)"
        )


class Handler(BaseHTTPRequestHandler):
    server_version = "AKSLabNotes/1.0"

    def log_message(self, format_string, *args):
        logging.info(json.dumps({
            "event": "http_request", "pod": POD, "mode": MODE,
            "method": self.command, "path": self.path.split("?")[0],
            "message": format_string % args,
        }))

    def respond(self, status, value, content_type="application/json; charset=utf-8"):
        body = value if isinstance(value, bytes) else json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        if content_type.startswith("text/html"):
            self.send_header(
                "Content-Security-Policy",
                "default-src 'self'; script-src 'self' 'unsafe-inline'; "
                "style-src 'self' 'unsafe-inline'; connect-src 'self'; "
                "frame-ancestors 'none'; base-uri 'none'",
            )
        self.end_headers()
        try:
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            logging.info(json.dumps({"event": "client_disconnected", "pod": POD}))

    def proxy(self, body=None):
        request = urllib.request.Request(
            BACKEND + self.path, data=body, method=self.command,
            headers={"Content-Type": "application/json"},
        )
        try:
            with urllib.request.urlopen(request, timeout=5) as response:
                data = response.read(1024 * 1024 + 1)
                if len(data) > 1024 * 1024:
                    self.respond(502, {"error": "Backend response exceeded the lab limit"})
                    return
                self.respond(response.status, data)
        except urllib.error.HTTPError as error:
            self.respond(error.code, error.read(4096))
        except (urllib.error.URLError, TimeoutError, OSError) as error:
            logging.error(json.dumps({"event": "backend_unavailable", "pod": POD, "type": type(error).__name__}))
            self.respond(503, {"error": "Backend unavailable; inspect notes-api readiness and logs"})

    def dispatch(self, body=None):
        path = self.path.split("?")[0]
        if path == "/healthz" and self.command == "GET":
            self.respond(200, {"status": "alive", "pod": POD, "mode": MODE})
        elif path == "/readyz" and self.command == "GET":
            if MODE == "web":
                try:
                    with urllib.request.urlopen(BACKEND + "/readyz", timeout=2) as response:
                        if response.status != 200:
                            self.respond(503, {"status": "backend not ready"})
                            return
                    self.respond(200, {"status": "ready", "pod": POD})
                except (urllib.error.URLError, TimeoutError, OSError):
                    self.respond(503, {"status": "backend not ready"})
            else:
                try:
                    with LOCK, sqlite3.connect(DB, timeout=3) as connection:
                        connection.execute("SELECT count(*) FROM notes").fetchone()
                    self.respond(200, {"status": "ready", "storage": "sqlite-on-pvc"})
                except sqlite3.Error as error:
                    logging.error(json.dumps({"event": "storage_not_ready", "type": type(error).__name__}))
                    self.respond(503, {"status": "storage not ready"})
        elif path == "/metrics" and self.command == "GET":
            payload = (
                "# HELP lab_notes_requests_total HTTP requests handled by this process.\n"
                "# TYPE lab_notes_requests_total counter\n"
                f"lab_notes_requests_total {REQUESTS}\n"
                "# HELP lab_notes_errors_total Internal request failures.\n"
                "# TYPE lab_notes_errors_total counter\n"
                f"lab_notes_errors_total {ERRORS}\n"
                "# HELP lab_notes_uptime_seconds Process uptime in seconds.\n"
                "# TYPE lab_notes_uptime_seconds gauge\n"
                f"lab_notes_uptime_seconds {time.time() - STARTED:.2f}\n"
            )
            self.respond(200, payload.encode(), "text/plain; version=0.0.4")
        elif path == "/api/info" and self.command == "GET":
            self.respond(200, {
                "pod": POD, "node": NODE, "mode": MODE,
                "architecture": "2 web replicas -> 1 SQLite API -> Azure Disk PVC",
                "warning": "Private lab only; no end-user authentication or production HA",
            })
        elif path.startswith("/api/notes") and MODE == "web":
            self.proxy(body)
        elif path == "/api/notes" and MODE == "api" and self.command == "GET":
            with LOCK, sqlite3.connect(DB, timeout=5) as connection:
                rows = connection.execute(
                    "SELECT id,text,created FROM notes ORDER BY id DESC LIMIT 100"
                ).fetchall()
            self.respond(200, [{"id": row[0], "text": row[1], "created": row[2]} for row in rows])
        elif path == "/api/notes" and MODE == "api" and self.command == "POST":
            try:
                value = json.loads(body)
            except (json.JSONDecodeError, UnicodeDecodeError):
                self.respond(400, {"error": "Body must be valid JSON"})
                return
            text = value.get("text") if isinstance(value, dict) else None
            if not isinstance(text, str) or not text.strip() or len(text) > 500:
                self.respond(400, {"error": "Enter 1-500 characters"})
                return
            created = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
            with LOCK, sqlite3.connect(DB, timeout=5) as connection:
                cursor = connection.execute(
                    "INSERT INTO notes(text,created) VALUES(?,?)", (text.strip(), created)
                )
                note_id = cursor.lastrowid
            self.respond(201, {"id": note_id, "text": text.strip(), "created": created})
        elif path.startswith("/api/notes/") and MODE == "api" and self.command == "DELETE":
            identifier = path[len("/api/notes/"):]
            if not identifier.isdigit():
                self.respond(400, {"error": "Invalid note ID"})
                return
            with LOCK, sqlite3.connect(DB, timeout=5) as connection:
                cursor = connection.execute("DELETE FROM notes WHERE id=?", (int(identifier),))
            self.respond(200 if cursor.rowcount else 404, {"deleted": cursor.rowcount > 0})
        elif path == "/" and MODE == "web" and self.command == "GET":
            self.respond(200, Path("/app/index.html").read_bytes(), "text/html; charset=utf-8")
        else:
            self.respond(404, {"error": "Not found"})

    def handle_request(self):
        global REQUESTS, ERRORS
        with LOCK:
            REQUESTS += 1
        body = None
        if self.command in ("POST", "DELETE"):
            origin = self.headers.get("Origin")
            if origin and origin != "http://" + self.headers.get("Host", ""):
                self.respond(403, {"error": "Cross-origin requests are not allowed"})
                return
            if self.command == "POST":
                if self.headers.get("Content-Type", "").split(";")[0] != "application/json":
                    self.respond(415, {"error": "Use application/json"})
                    return
                try:
                    length = int(self.headers.get("Content-Length", "0"))
                except ValueError:
                    self.respond(400, {"error": "Invalid content length"})
                    return
                if length <= 0 or length > 8192:
                    self.respond(413, {"error": "Body must be 1-8192 bytes"})
                    return
                body = self.rfile.read(length)
        try:
            self.dispatch(body)
        except (sqlite3.Error, OSError) as error:
            with LOCK:
                ERRORS += 1
            logging.error(json.dumps({"event": "request_failed", "pod": POD, "type": type(error).__name__}))
            self.respond(500, {"error": "Internal storage or filesystem error; inspect application logs"})

    do_GET = handle_request
    do_POST = handle_request
    do_DELETE = handle_request


logging.info(json.dumps({"event": "started", "pod": POD, "mode": MODE, "port": 8080}))
server = ThreadingHTTPServer(("0.0.0.0", 8080), Handler)
server.daemon_threads = True
try:
    server.serve_forever()
finally:
    server.server_close()
