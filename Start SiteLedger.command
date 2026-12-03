#!/bin/bash
# Double-click in Finder. Keep this Terminal window open while testing.
set -euo pipefail
cd "$(dirname "$0")"
PROJECT_DIR="$(pwd -P)"
BACKEND_PID=""
cleanup() {
  if [ -n "$BACKEND_PID" ]; then
    kill "$BACKEND_PID" 2>/dev/null || true
    wait "$BACKEND_PID" 2>/dev/null || true
  fi
}
failed() {
  trap - ERR
  echo
  echo "SiteLedger could not start. Read the error above."
  echo "Backend log: $PROJECT_DIR/.siteledger/mac-launcher.log"
  read -r -p "Press Return to close... " || true
  exit 1
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap failed ERR

# Finder does not always inherit the PATH from your normal Terminal.
export PATH="$HOME/flutter/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
command -v python3 >/dev/null || { echo "Python 3 is required."; false; }
command -v flutter >/dev/null || { echo "Flutter was not found. Install Flutter or add its bin folder to PATH."; false; }

echo "Preparing SiteLedger for this Mac..."
# Prefer a supported Python rather than a newer Homebrew prerelease.
PYTHON_BASE=""
for candidate in python3.13 python3.12 python3.11 python3.10 /usr/bin/python3 python3; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c 'import sys; sys.exit(not ((3,9) <= sys.version_info[:2] < (3,15)))' 2>/dev/null; then
    PYTHON_BASE="$candidate"
    break
  fi
done
if [ -z "$PYTHON_BASE" ]; then
  echo "Install Python 3.12 to run this backend."
  false
fi
mkdir -p .siteledger
VENV="$PROJECT_DIR/.siteledger/mac-venv"
if [ ! -x "$VENV/bin/python" ]; then
  "$PYTHON_BASE" -m venv "$VENV"
fi
PYTHON="$VENV/bin/python"
# Install once, then repeat only if backend requirements change.
if ! cmp -s backend/requirements.txt "$VENV/siteledger-requirements.txt"; then
  "$PYTHON" -m pip install -r backend/requirements.txt
  cp backend/requirements.txt "$VENV/siteledger-requirements.txt"
fi

# A separate available port avoids interfering with an already running service.
PORT="$("$PYTHON" -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()')"
export SITELEDGER_DEMO_PASSWORD='local_demo_only'
export SITELEDGER_DB="$PROJECT_DIR/.siteledger/demo.sqlite"
"$PYTHON" -m uvicorn backend.app:app --host 127.0.0.1 --port "$PORT" > .siteledger/mac-launcher.log 2>&1 &
BACKEND_PID=$!
"$PYTHON" - "$PORT" "$BACKEND_PID" <<'PYTHON_READY'
import os, sys, time, urllib.request
port, pid = map(int, sys.argv[1:])
for _ in range(120):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        sys.exit("Backend stopped. See .siteledger/mac-launcher.log.")
    try:
        with urllib.request.urlopen(f"http://127.0.0.1:{port}/openapi.json", timeout=1) as response:
            if response.status == 200:
                break
    except (OSError, urllib.error.URLError):
        time.sleep(0.5)
else:
    sys.exit("Backend did not become ready. See .siteledger/mac-launcher.log.")
PYTHON_READY

echo
echo "Sign in with account: headoffice"
echo "Password: local_demo_only"
echo "Other demo accounts: technician, supervisor, siteengineer, pm"
echo "Keep this window open. Quit SiteLedger with Command-Q when finished."
echo "Press Control-C here if you need to stop the local backend."
echo "The first launch can take a few minutes to compile."
echo
cd "$PROJECT_DIR/client"
flutter pub get
flutter build macos --debug --dart-define=SITELEDGER_DEMO_LOGIN=true --dart-define="API_URL=http://127.0.0.1:$PORT"
open -W "$PROJECT_DIR/client/build/macos/Build/Products/Debug/siteledger.app"
echo "SiteLedger stopped. Your saved test data is kept."
