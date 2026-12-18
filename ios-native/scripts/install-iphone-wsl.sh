#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_IPA="$SCRIPT_DIR/../xtool/Hineni.ipa"

UDID="${1:-}"
IPA_PATH="${2:-$DEFAULT_IPA}"

if [ ! -f "$IPA_PATH" ]; then
  echo "Error: IPA not found at $IPA_PATH" >&2
  exit 1
fi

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
  export PATH="$HOME/.local/bin:$PATH"
fi

rm -f /tmp/hineni-usbmuxd.sock
python3 "$SCRIPT_DIR/usbmuxd-bridge.py" &
BRIDGE_PID=$!
trap 'kill "$BRIDGE_PID" 2>/dev/null || true; rm -f /tmp/hineni-usbmuxd.sock' EXIT

for _ in $(seq 1 20); do
  if [ -S /tmp/hineni-usbmuxd.sock ]; then
    break
  fi
  sleep 0.25
done

export USBMUXD_SOCKET_ADDRESS="127.0.0.1:27015"
if [ -z "${XTOOL_ANISETTE_URL:-}" ]; then
  for ani_url in https://new.ani.sidestore.io https://anisette.lillq.me https://mac-ani.jkcoxson.com; do
    if [ "$(curl -sS -o /dev/null -w '%{http_code}' --max-time 4 "$ani_url/v3/client_info" || echo 000)" = "200" ]; then
      export XTOOL_ANISETTE_URL="$ani_url"
      break
    fi
  done
fi
if [ -n "$UDID" ]; then
  xtool install --udid "$UDID" --usb "$IPA_PATH"
else
  xtool install --usb "$IPA_PATH"
fi
