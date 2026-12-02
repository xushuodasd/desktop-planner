#!/usr/bin/env bash
set -euo pipefail

if [[ "$MAC_ARCH" = x64 ]]; then
  expected_arch=x86_64
else
  expected_arch=arm64
fi
[[ "$(uname -m)" = "$expected_arch" ]]

shopt -s nullglob
images=(dist/*-mac-"$MAC_ARCH".dmg)
[[ "${#images[@]}" -eq 1 ]]
image=${images[0]}
test_root=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/desktop-planner.XXXXXX")
mount_point="$test_root/mounted"
mkdir -p "$mount_point" "$test_root/Applications"
mounted=false
app_pid=
cleanup() {
  if [[ -n "$app_pid" ]]; then
    kill "$app_pid" 2>/dev/null || true
  fi
  if [[ "$mounted" = true ]]; then
    hdiutil detach "$mount_point" -quiet || true
  fi
}
trap cleanup EXIT

hdiutil verify "$image"
hdiutil attach "$image" -mountpoint "$mount_point" -readonly -nobrowse -quiet
mounted=true
apps=("$mount_point"/*.app)
[[ "${#apps[@]}" -eq 1 ]]
installed="$test_root/Applications/${apps[0]##*/}"
ditto "${apps[0]}" "$installed"
hdiutil detach "$mount_point" -quiet
mounted=false

info="$installed/Contents/Info.plist"
executable=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$info")
binary="$installed/Contents/MacOS/$executable"
[[ "$(lipo -archs "$binary")" = "$expected_arch" ]]

if [[ "${1:-}" = --distribution ]]; then
  codesign --verify --deep --strict --verbose=2 "$installed"
  xcrun stapler validate "$installed"
  syspolicy_check distribution "$installed"
  exit
fi

port=19222
open -n "$installed" --args --remote-debugging-port="$port"
page_list="http://127.0.0.1:$port/json/list"
for (( attempt = 0; attempt < 45; attempt++ )); do
  if curl -fsS "$page_list" > "$test_root/pages.json" 2>/dev/null &&
     grep -q '/index.html' "$test_root/pages.json"; then
    app_pid=$(lsof -t -iTCP:"$port" -sTCP:LISTEN | head -n 1)
    break
  fi
  sleep 1
done
if [[ -z "$app_pid" ]]; then
  tail -n 25 "$HOME/Documents/悬浮工作台/boot.log" 2>/dev/null || true
  tail -n 25 "${TMPDIR:-/tmp}/desktop-planner-early.log" 2>/dev/null || true
  echo 'Installed application failed to open the main window.' >&2
  exit 1
fi

node --input-type=module - "$test_root/pages.json" <<'NODE'
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const pages = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const panel = pages.find((page) => page.type === 'page' && new URL(page.url).pathname.endsWith('/index.html'));
assert(panel, 'main window is missing');
const socket = new WebSocket(panel.webSocketDebuggerUrl);
const timer = setTimeout(() => {
  console.error('The installed app did not respond to the renderer check');
  process.exit(1);
}, 10_000);
socket.addEventListener('open', () => socket.send(JSON.stringify({
  id: 1,
  method: 'Runtime.evaluate',
  params: {
    expression: '(async () => !!document.body && !!(await window.workboard.dataLoad()).settings)()',
    awaitPromise: true,
    returnByValue: true,
  },
})));
socket.addEventListener('message', ({ data }) => {
  const response = JSON.parse(data);
  if (response.id !== 1) return;
  clearTimeout(timer);
  socket.close();
  assert.equal(response.result?.result?.value, true, JSON.stringify(response));
  console.log('The installed app opened its panel and loaded local data.');
});
NODE

WORKBOARD_MCP_TEST_EXE="$binary" \
  WORKBOARD_MCP_TEST_ENTRY="$installed/Contents/Resources/app.asar/mcp-server.js" \
  node --test scripts/test/mcp.test.js
