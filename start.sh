#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

PROJECT_DIR="$(pwd -P)"
PORT="${PORT:-3000}"
OPENCODE_WEB_DIR="${OPENCODE_WEB_DIR:-/home/runner/work/_temp/omgithub-web}"
DIST_DIR="$PROJECT_DIR/dist"

say_time() { /usr/bin/time -p "$@"; }

mkdir -p "$OPENCODE_WEB_DIR"

if [[ -f package.json ]] && [[ -d node_modules || ! -d node_modules ]]; then
  if [[ ! -d node_modules ]] || [[ package-lock.json -nt node_modules ]]; then
    say_time npm ci
  fi
fi

say_time mkdir -p "$DIST_DIR"
for asset in index.html game.js; do
  if [[ ! -f "$asset" ]]; then
    echo "Missing required static asset: $asset" >&2
    exit 1
  fi
  say_time cp "$asset" "$DIST_DIR/$asset"
done

say_time mkdir -p "$OPENCODE_WEB_DIR"
/usr/bin/time -p /usr/bin/python3 - "$OPENCODE_WEB_DIR/deployment-output.json" "$PROJECT_DIR" "$DIST_DIR" <<'PY'
import json, sys
out, project, directory = sys.argv[1:]
with open(out, 'w', encoding='utf-8') as f:
    json.dump({"project": project, "directory": directory}, f)
PY

say_time node -e '
const http = require("http");
const fs = require("fs");
const path = require("path");
const root = process.argv[1];
const port = Number(process.env.PORT || 3000);
const server = http.createServer((req, res) => {
  let pathname;
  try { pathname = decodeURIComponent(new URL(req.url, "http://localhost").pathname); }
  catch (_) { res.writeHead(400); res.end("Bad Request"); return; }
  let file = path.resolve(root, "." + (pathname === "/" ? "/index.html" : pathname));
  if (!file.startsWith(path.resolve(root) + path.sep) && file !== path.resolve(root)) {
    res.writeHead(403); res.end("Forbidden"); return;
  }
  fs.stat(file, (err, stat) => {
    if (err || !stat.isFile()) { res.writeHead(404); res.end("Not Found"); return; }
    const ext = path.extname(file).toLowerCase();
    const types = {".html":"text/html; charset=utf-8", ".js":"application/javascript; charset=utf-8", ".css":"text/css; charset=utf-8", ".png":"image/png", ".jpg":"image/jpeg", ".jpeg":"image/jpeg", ".svg":"image/svg+xml", ".ico":"image/x-icon"};
    res.writeHead(200, {"Content-Type": types[ext] || "application/octet-stream", "Cache-Control":"no-store"});
    fs.createReadStream(file).pipe(res);
  });
});
server.listen(port, "0.0.0.0", () => console.log(`Serving ${root} on http://0.0.0.0:${port}`));
' "$DIST_DIR"
