#!/usr/bin/env bash
# Re-applies the Codex Desktop webview patches. Idempotent.
# Tracks: openai/codex#17394, #16857, #16849, #11877.
#
# Run after every `dpkg -i codex-desktop_*.deb` because the package overwrites
# /opt/codex-desktop/content/webview/.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WEBVIEW_DIR="/opt/codex-desktop/content/webview"
ASSETS_DIR="${WEBVIEW_DIR}/assets"

if [[ ! -d "$WEBVIEW_DIR" ]]; then
    echo "[x] $WEBVIEW_DIR not found; install codex-desktop first" >&2
    exit 1
fi

# ---------- D1: stable-metadata non-git workspace fix (openai/codex#17394) ----------
patched_stable_metadata=0
for target in "$ASSETS_DIR"/use-git-stable-metadata-*.js; do
    [[ -f "$target" ]] || continue
    if grep -q ').catch(()=>null):Promise.resolve(null)' "$target"; then
        echo "[=] stable-metadata already patched: $(basename "$target")"
        patched_stable_metadata=1
        continue
    fi
    [[ -f "${target}.bak" ]] || sudo cp "$target" "${target}.bak"
    sudo python3 - "$target" <<'PY'
import re, sys
path = sys.argv[1]
src = open(path).read()
# Capture the .request({...}) call regardless of minified var names, then
# splice in `.catch(()=>null)` and replace the rejection branch with a resolve.
needle = re.compile(
    r"(\.request\(\{method:`stable-metadata`,params:\{[^}]*\}\},signal:t\})"
    r"(\):Promise\.reject\(Error\(`Missing cwd`\)\))"
)
out, n = needle.subn(
    lambda m: m.group(1) + ".catch(()=>null)" + m.group(2).replace(
        "Promise.reject(Error(`Missing cwd`))", "Promise.resolve(null)"),
    src,
)
if n != 1:
    sys.stderr.write(f"[!] stable-metadata: expected 1 match, found {n} in {path} — skipping\n")
    sys.exit(0)
open(path, "w").write(out)
print(f"[+] stable-metadata patched: {path}")
PY
    patched_stable_metadata=1
done
[[ "$patched_stable_metadata" -eq 0 ]] && echo "[!] no use-git-stable-metadata-*.js found"

# ---------- D2: experimentalFeature/enablement/set retry-loop fix ----------
patched_expfeat=0
for target in "$ASSETS_DIR"/index-*.js; do
    [[ -f "$target" ]] || continue
    OLD='"set-experimental-feature-enablement-for-host":fT((e,t)=>e.sendRequest(`experimentalFeature/enablement/set`,t))'
    NEW='"set-experimental-feature-enablement-for-host":fT((e,t)=>e.sendRequest(`experimentalFeature/enablement/set`,t).catch(()=>null))'
    if grep -qF "$NEW" "$target"; then
        echo "[=] experimentalFeature already patched: $(basename "$target")"
        patched_expfeat=1
        continue
    fi
    if grep -qF "$OLD" "$target"; then
        [[ -f "${target}.bak" ]] || sudo cp "$target" "${target}.bak"
        sudo python3 - "$target" "$OLD" "$NEW" <<'PY'
import sys
path, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
src = open(path).read()
if old not in src:
    sys.exit(0)
open(path, "w").write(src.replace(old, new))
print(f"[+] experimentalFeature patched: {path}")
PY
        patched_expfeat=1
    fi
done
[[ "$patched_expfeat" -eq 0 ]] && echo "[!] no matching index-*.js with experimentalFeature pattern found"

# ---------- D3: animation CSS override (openai/codex#16857, #11877) ----------
sudo cp "${SCRIPT_DIR}/codex-anim-fix.css" "${WEBVIEW_DIR}/codex-anim-fix.css"
sudo chmod 644 "${WEBVIEW_DIR}/codex-anim-fix.css"
echo "[+] codex-anim-fix.css written"

# Inject into index.html if not already present
if [[ -f "${WEBVIEW_DIR}/index.html" ]]; then
    if ! grep -q "codex-anim-fix.css" "${WEBVIEW_DIR}/index.html"; then
        [[ -f "${WEBVIEW_DIR}/index.html.bak" ]] || sudo cp "${WEBVIEW_DIR}/index.html" "${WEBVIEW_DIR}/index.html.bak"
        sudo sed -i 's|<head>|<head>\n    <link rel="stylesheet" href="./codex-anim-fix.css">|' "${WEBVIEW_DIR}/index.html"
        echo "[+] codex-anim-fix.css injected into index.html"
    else
        echo "[=] index.html already injected"
    fi
fi

echo "[+] webview patches done"
