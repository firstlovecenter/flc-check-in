#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_IPA="$SCRIPT_DIR/../xtool/Hineni.ipa"
BUNDLE_ID="XTL-PXX56R2N8W.com.firstlovecenter.hineni"
FALLBACK_BUNDLE_ID="com.firstlovecenter.hineni"
CRASH_DIR="/tmp/hineni-crash-reports"

INSTALL_FIRST=false
if [ "${1:-}" = "--install" ]; then
  INSTALL_FIRST=true
  shift
fi

UDID="${1:-00008030-000570C626EA402E}"
shift || true

rm -f /tmp/hineni-usbmuxd.sock
python3 "$SCRIPT_DIR/usbmuxd-bridge.py" >/dev/null 2>&1 &
BRIDGE_PID=$!
trap 'kill "${SYSLOG_PID:-}" "$BRIDGE_PID" 2>/dev/null || true; rm -f /tmp/hineni-usbmuxd.sock' EXIT

for _ in $(seq 1 20); do
  if [ -S /tmp/hineni-usbmuxd.sock ]; then
    break
  fi
  sleep 0.25
done

export USBMUXD_SOCKET_ADDRESS="127.0.0.1:27015"
export PATH="$HOME/.local/bin:$PATH"

if ! idevice_id -l | grep -q "$UDID"; then
  echo "ERROR: Target iPhone ($UDID) is not connected over USB." >&2
  exit 2
fi

if [ "$INSTALL_FIRST" = true ]; then
  if ! command -v zip >/dev/null 2>&1; then
    mkdir -p "$HOME/.local/bin"
    cat > "$HOME/.local/bin/zip" <<'EOF'
#!/usr/bin/env python3
import os, stat, sys, zipfile
args = sys.argv[1:]
flags, pos = set(), []
for a in args:
    if a.startswith("-") and not pos:
        flags.update(a[1:])
    else:
        pos.append(a)
if len(pos) < 2:
    sys.exit(1)
comp = zipfile.ZIP_STORED if "0" in flags else zipfile.ZIP_DEFLATED
symlinks = "y" in flags
with zipfile.ZipFile(pos[0], "w", compression=comp) as zf:
    for src in pos[1:]:
        if os.path.islink(src) and symlinks:
            i = zipfile.ZipInfo(src); i.create_system = 3; i.external_attr = (stat.S_IFLNK | 0o777) << 16
            zf.writestr(i, os.readlink(src))
        elif os.path.isdir(src):
            for root, _, files in os.walk(src):
                for f in sorted(files):
                    full = os.path.join(root, f); rel = os.path.relpath(full, ".")
                    if os.path.islink(full) and symlinks:
                        i = zipfile.ZipInfo(rel); i.create_system = 3; i.external_attr = (stat.S_IFLNK | 0o777) << 16
                        zf.writestr(i, os.readlink(full))
                    else:
                        zf.write(full, rel)
        elif os.path.exists(src):
            zf.write(src, os.path.relpath(src, "."))
EOF
  chmod +x "$HOME/.local/bin/zip"
  fi
  if [ -z "${XTOOL_ANISETTE_URL:-}" ]; then
    for ani_url in https://new.ani.sidestore.io https://anisette.lillq.me https://mac-ani.jkcoxson.com; do
      if [ "$(curl -sS -o /dev/null -w '%{http_code}' --max-time 4 "$ani_url/v3/client_info" || echo 000)" = "200" ]; then
        export XTOOL_ANISETTE_URL="$ani_url"
        echo "Using anisette server: $XTOOL_ANISETTE_URL"
        break
      fi
    done
  fi
  xtool install --udid "$UDID" --usb "$DEFAULT_IPA"
fi

rm -rf "$CRASH_DIR" && mkdir -p "$CRASH_DIR"
timeout 12 idevicecrashreport -u "$UDID" -e "$CRASH_DIR" >/dev/null 2>&1 || true
find "$CRASH_DIR" -iname "*Hineni*" 2>/dev/null | head -n 10 || true

echo "=== Device Info ==="
echo "ProductVersion: $(ideviceinfo -u "$UDID" -k ProductVersion 2>/dev/null || echo unknown)"
echo "DeveloperModeStatus: $(ideviceinfo -u "$UDID" -q com.apple.security.mac.amfi -k DeveloperModeStatus 2>/dev/null || echo unknown)"

LOG_FILE="/tmp/hineni-selftest-syslog.log"
: > "$LOG_FILE"
idevicesyslog -u "$UDID" | grep --line-buffered -E "HINENI_SELFTEST|Hineni|ReportCrash" > "$LOG_FILE" &
SYSLOG_PID=$!

sleep 1
echo "=== Launch $BUNDLE_ID --self-test ==="
if ! timeout 25 xtool launch --usb --udid "$UDID" "$BUNDLE_ID" -- --self-test "$@"; then
  timeout 25 xtool launch --usb --udid "$UDID" "$FALLBACK_BUNDLE_ID" -- --self-test "$@" || true
fi

for _ in $(seq 1 40); do
  if grep -q "\[HINENI_SELFTEST\] SUMMARY" "$LOG_FILE"; then
    break
  fi
  sleep 0.5
done

sleep 1
kill "$SYSLOG_PID" 2>/dev/null || true
cat "$LOG_FILE"
