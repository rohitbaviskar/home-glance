#!/usr/bin/env bash
# Airtel Nokia G-2425G-A dashboard for Termux on Android.
# Collector source: https://github.com/abgoyal/airtel_gpon_usage_monitor
set -Eeuo pipefail
umask 077

defaults=0
case "${1:-}" in
  '') configure=0 ;;
  --configure) configure=1 ;;
  --prepare-defaults) configure=0; defaults=1 ;;
  -h|--help)
    printf 'Usage: bash %s [--configure | --prepare-defaults]\nUse --configure to replace saved settings. The Home Glance installer handles unattended setup.\n' "${0##*/}"
    exit 0 ;;
  *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
esac
if [ "$#" -gt 1 ]; then
  echo 'Specify only one setup option.' >&2
  exit 2
fi
if [ -z "${PREFIX:-}" ] || ! command -v pkg >/dev/null; then
  echo 'Open Termux on Android to run this installer.' >&2
  exit 1
fi

trap 'printf "\nSetup stopped at line %s (exit %s). Fix the error above and rerun the installer.\n" "$LINENO" "$?" >&2' ERR
APP="$HOME/airtel-dashboard"
mkdir -p "$APP"
APP=$(cd "$APP" && pwd -P)
chmod 700 "$APP"
REPO="$APP/collector"
URL='http://127.0.0.1:8787'

packages=()
command -v git >/dev/null || packages+=(git)
command -v node >/dev/null || packages+=(nodejs-lts)
command -v npm >/dev/null || packages+=(npm)
command -v curl >/dev/null || packages+=(curl)
if [ "${#packages[@]}" -gt 0 ]; then
  if [ "$defaults" -eq 1 ]; then
    echo '[1/5] Installing missing Termux packages...'
    pkg install -y -o Dpkg::Options::=--force-confold "${packages[@]}"
  else
    echo '[1/5] Updating Termux packages before installing missing dependencies...'
    pkg upgrade
    pkg install -y "${packages[@]}"
  fi
else
  echo '[1/5] Required packages already installed.'
fi
for tool in git node npm curl; do
  if ! command -v "$tool" >/dev/null; then
    printf 'Required command missing after package check: %s\n' "$tool" >&2
    exit 1
  fi
done

if ! node -e 'require("node:fs"); require("node:child_process")' </dev/null; then
  echo 'Node.js could not start. Run pkg upgrade in Termux to update Node.js and its libraries together.' >&2
  echo 'Once node --version prints a version, rerun this installer.' >&2
  exit 1
fi

dashboard_status() {
  curl --noproxy '*' -fsS --max-time 2 "$URL/api" 2>/dev/null |
    node -e '
      const fs = require("node:fs");
      try {
        const s = JSON.parse(fs.readFileSync(0, "utf8"));
        if (!["airtel-dashboard-v2", "airtel-dashboard-v3", "airtel-dashboard-v4", "airtel-dashboard-v5", "airtel-dashboard-v6", "airtel-dashboard-v7", "airtel-dashboard-v8"].includes(s.service)) process.exit(1);
        console.log([s.service, s.collectorReady ? "ready" : "waiting", s.childState || "starting"].join("\t"));
      } catch { process.exit(1); }' || true
}
open_dashboard() {
  termux-open-url "$URL" 2>/dev/null || true
}

running=$(dashboard_status)
IFS=$'\t' read -r service ready detail <<< "$running"
if [ "$service" = airtel-dashboard-v8 ] && [ "$configure" -eq 0 ]; then
  printf 'Dashboard is running at %s\nCollector: %s\n' "$URL" "$detail"
  if [ "$defaults" -eq 1 ]; then exit 0; fi
  open_dashboard
  if [ "$ready" != ready ]; then
    echo 'Waiting for fresh usage readings. Rerun with --configure to change router settings.' >&2
    exit 1
  fi
  exit 0
fi

stage=$(mktemp -d "$APP/setup.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
cat > "$stage/processes.js" <<'PROCESSES'
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const [app, home, mode] = process.argv.slice(2);
const procRoot = ['android', 'linux'].includes(process.platform) ? '/proc' : null;

function processInfo(pid) {
  const dir = path.join(procRoot, String(pid));
  const cwd = fs.readlinkSync(path.join(dir, 'cwd'));
  const [executable, ...args] = fs.readFileSync(path.join(dir, 'cmdline'), 'utf8').split('\0');
  return { cwd, executable, args };
}

if (mode === 'stop') {
  try {
    const pid = Number(fs.readFileSync(path.join(app, 'service.pid'), 'utf8'));
    if (!procRoot || !Number.isSafeInteger(pid) || pid <= 1) throw Error('invalid service PID');
    const { cwd, executable, args } = processInfo(pid);
    if (cwd !== app || !/^node(js)?$/.test(path.basename(executable)) ||
        path.resolve(cwd, args[0] || '') !== path.join(app, 'dashboard.js')) {
      throw Error('PID does not belong to this dashboard');
    }
    process.kill(pid, 'SIGTERM');
  } catch (error) {
    console.error('Could not stop the verified dashboard: ' + error.message);
    process.exit(1);
  }
}

if (mode === 'check' && procRoot) {
  let entries;
  try {
    entries = fs.readdirSync(procRoot);
  } catch (error) {
    if (!['EACCES', 'EPERM', 'ENOENT'].includes(error.code)) throw error;
    console.error('Android did not allow the check for an old collector. If you started one in another Termux session, stop it there.');
    process.exit(0);
  }

  const standalone = path.join(home, 'airtel_gpon_usage_monitor', 'index.js');
  const managed = path.join(app, 'collector', 'collector-runtime.js');
  for (const entry of entries) {
    if (!/^\d+$/.test(entry)) continue;
    try {
      const { cwd, executable, args } = processInfo(entry);
      if (!/^node(js)?$/.test(path.basename(executable))) continue;
      const script = args.find(arg => /(?:^|\/)(index\.js|collector-runtime\.js)$/.test(arg));
      if (!script) continue;
      const file = fs.realpathSync(path.resolve(cwd, script));
      if (file === managed) continue;
      const dir = path.dirname(file);
      const git = args => execFileSync('git', ['-C', dir, ...args], {
        encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'], timeout: 2000
      }).trim();
      const fromCollectorRepo = () => git(['rev-parse', '--show-toplevel']) === dir &&
        /^(https:\/\/github\.com\/|git@github\.com:|ssh:\/\/git@github\.com\/)abgoyal\/airtel_gpon_usage_monitor(?:\.git)?\/?$/.test(
          git(['remote', 'get-url', 'origin'])
        );
      if (file === standalone || fromCollectorRepo()) {
        console.error('The standalone Airtel collector is running (PID ' + entry + '). Stop it in its Termux session, then rerun.');
        process.exit(10);
      }
    } catch {
      // The process may have exited or may belong to a different Android app.
    }
  }
}
PROCESSES
if node "$stage/processes.js" "$APP" "$(cd "$HOME" && pwd -P)" check; then
  :
elif [ "$?" -eq 10 ]; then
  exit 1
else
  echo 'Could not check for an old Airtel collector. See the error above.' >&2
  exit 1
fi

printf '\n[2/5] Preparing the original GitHub collector...\n'
checkout=$(git -C "$REPO" rev-parse --show-toplevel 2>/dev/null) || checkout=''
if [ "$checkout" != "$REPO" ]; then
  if [ -e "$REPO" ] || [ -L "$REPO" ]; then
    mv "$REPO" "$APP/collector-incomplete-$(date +%s)-$$"
  fi
  # The runtime patch is tested against this version of the original collector.
  git init -q "$stage/collector"
  git -C "$stage/collector" remote add origin https://github.com/abgoyal/airtel_gpon_usage_monitor.git
  git -C "$stage/collector" fetch --depth 1 origin 510d3c3854955331849e76454026dda698950ff9
  git -C "$stage/collector" checkout -q --detach FETCH_HEAD
  mv "$stage/collector" "$REPO"
fi
cd "$REPO"
git show HEAD:index.js > "$stage/collector-runtime.js"
if ! node -e 'for (const m of ["axios","tough-cookie","axios-cookiejar-support","node-jsencrypt"]) require(m)' >/dev/null 2>&1; then
  if [ -f package-lock.json ]; then
    npm ci --omit=dev --no-audit --no-fund
  else
    npm install --omit=dev --no-audit --no-fund
  fi
fi

printf '\n[3/5] Router configuration\n'
if [ "$defaults" -eq 1 ] && [ ! -s "$APP/router-config.json" ]; then
  echo 'Using the Airtel Nokia G-2425G-A default router settings.'
  # Use the gigabit port ceiling for counter handling until a plan speed is configured.
  export ROUTER_URL=192.168.1.1 ROUTER_USER=admin ROUTER_PASSWORD=admin ROUTER_SPEED=1000
  configure=1
elif [ "$configure" -eq 1 ] || [ ! -s "$APP/router-config.json" ]; then
  echo 'Enter the same login you use on the router settings page. Check the router label or ask Airtel if you do not have it.'
  read -r -p 'Router address [192.168.1.1]: ' ROUTER_URL
  read -r -p 'Router admin username [admin]: ' ROUTER_USER
  IFS= read -r -s -p 'Router admin password: ' ROUTER_PASSWORD
  printf '\n'
  read -r -p 'Broadband speed in Mbps [200]: ' ROUTER_SPEED
  export ROUTER_URL="${ROUTER_URL:-192.168.1.1}" ROUTER_USER="${ROUTER_USER:-admin}" ROUTER_PASSWORD ROUTER_SPEED="${ROUTER_SPEED:-200}"
  configure=1
else
  echo 'Using saved router settings. Use --configure to replace them.'
fi
node - "$APP/router-config.json" "$stage/router-config.json" "$configure" <<'CONFIG'
const fs = require('node:fs');
const [savedFile, output, configure] = process.argv.slice(2);
const positive = value => Number.isFinite(Number(value)) && Number(value) > 0;
let saved;
try {
  if (fs.existsSync(savedFile)) saved = JSON.parse(fs.readFileSync(savedFile, 'utf8'));
} catch (error) {
  if (configure !== '1') throw Error('Saved settings are invalid. Rerun with --configure.');
}
const settings = configure === '1' ? process.env : saved || {};
const { ROUTER_USER, ROUTER_PASSWORD, ROUTER_SPEED } = settings;
let address = String(settings.ROUTER_URL || '').trim();
if (address && !/^https?:\/\//i.test(address)) address = 'http://' + address;
let router;
try { router = new URL(address); } catch { throw Error('Enter the address shown on your router or in your Wi-Fi settings.'); }
if (!['http:', 'https:'].includes(router.protocol) || router.username || router.password ||
    router.pathname !== '/' || router.search || router.hash) throw Error('Enter only the router IP address or origin.');
if (typeof ROUTER_USER !== 'string' || !ROUTER_USER.trim() ||
    typeof ROUTER_PASSWORD !== 'string' || !ROUTER_PASSWORD || !positive(ROUTER_SPEED)) {
  throw Error('Enter a router admin username, password and positive broadband speed. To replace saved settings, use --configure.');
}
const oldSpeed = saved && [saved.LEGACY_SPEED, saved.ROUTER_SPEED].find(positive);
fs.writeFileSync(output, JSON.stringify({
  ROUTER_URL: router.origin, ROUTER_USER: ROUTER_USER.trim(), ROUTER_PASSWORD,
  ROUTER_SPEED: Number(ROUTER_SPEED), LEGACY_SPEED: Number(oldSpeed) || 200
}, null, 2), { mode: 0o600 });
CONFIG
unset ROUTER_URL ROUTER_USER ROUTER_PASSWORD ROUTER_SPEED

cat > "$stage/router-session.js" <<'ROUTER_SESSION'
const ROUTER_CONNECTION_FAILED = Symbol('router connection failed');
const LOGIN_REQUIRED = Symbol('router login required');
const COUNTERS_MISSING = Symbol('router counters missing');
const STATISTICS_REQUEST_FAILED = Symbol('statistics request failed');
const loginFields = ['pubkey', 'nonce', 'token'];
const connectionErrorCodes = new Set([
  'ECONNABORTED', 'ETIMEDOUT', 'ECONNREFUSED', 'ECONNRESET', 'EHOSTUNREACH',
  'ENETUNREACH', 'EHOSTDOWN', 'ENETDOWN', 'EPIPE', 'EAI_AGAIN'
]);
const routerHeaders = {
  'User-Agent': 'Mozilla/5.0 (X11; Linux x86_64; rv:132.0) Gecko/20100101 Firefox/132.0',
  'Accept-Language': 'en-US,en;q=0.5'
};
let lastConnectionError = null;

function delay(ms) {
  return new Promise(resolve => setTimeout(resolve, ms));
}

function reportConnectionError(error) {
  if (!connectionErrorCodes.has(error.code)) {
    lastConnectionError = null;
    return false;
  }
  if (lastConnectionError !== error.message) {
    console.error('Router request failed. Retrying:', error.message);
    lastConnectionError = error.message;
  }
  return true;
}

function loginChallenge(page) {
  const challenge = {};
  if (typeof page !== 'string') return challenge;

  // Read the login page's quoted JavaScript values without executing its scripts.
  const assignment = /\bFIELD\s*=\s*(?:"((?:\\[\s\S]|[^"\\])*)"|'((?:\\[\s\S]|[^'\\])*)')/;
  const escapes = { n: '\n', r: '\r', '\\': '\\', '"': '"', "'": "'" };
  for (const field of loginFields) {
    const match = new RegExp(assignment.source.replace('FIELD', field)).exec(page);
    if (!match) continue;
    challenge[field] = (match[1] ?? match[2])
      .replace(/\\(?:\r\n?|\n)/g, '')
      .replace(/\\([nr\\'"])/g, (_, character) => escapes[character]);
  }
  return challenge;
}

function readCounters(page) {
  if (typeof page !== 'string') return null;
  const counter = /\bFIELD\b['"]?\s*:\s*['"]?(\d+)(?=['"\s,;}\]<]|$)/g;
  const totals = [];
  for (const field of ['EthernetBytesSent', 'EthernetBytesReceived']) {
    const pattern = new RegExp(counter.source.replace('FIELD', field), 'g');
    const values = Array.from(page.matchAll(pattern), match => Number(match[1]));
    const total = values.reduce((sum, value) => sum + value, 0);
    if (!values.length || !Number.isSafeInteger(total)) return null;
    totals.push(total);
  }
  return totals;
}

function requestOptions(extra = {}) {
  return { jar: cookieJar, withCredentials: true, responseType: 'text', headers: routerHeaders, ...extra };
}

async function login() {
  try {
    cookieJar.removeAllCookiesSync();
    cookieJar.setCookieSync('lang=eng; Path=/', baseUrl);
    const { data } = await axios.get(baseUrl + '/', requestOptions());
    const challenge = loginChallenge(data);
    const missing = loginFields.filter(field => !challenge[field]?.trim());
    if (missing.length) {
      lastConnectionError = null;
      console.error('Router login page missing expected fields:', missing.join(', '));
      return false;
    }
    const body = encodePostData(username, password, challenge.nonce, challenge.token, challenge.pubkey);
    await axios.post(baseUrl + '/login.cgi', body, requestOptions({
      headers: {
        ...routerHeaders,
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
        'X-Requested-With': 'XMLHttpRequest',
        Origin: baseUrl,
        Referer: baseUrl + '/'
      }
    }));
    return true;
  } catch (error) {
    if (reportConnectionError(error)) return ROUTER_CONNECTION_FAILED;
    console.error('Router login request failed:', error.message);
    return false;
  }
}

async function fetchStats() {
  const request = () => axios.get(baseUrl + '/statistics.cgi', requestOptions({ timeout: 20000 }));
  try {
    const response = await request().catch(async error => {
      if (error.code !== 'ECONNABORTED' && error.code !== 'ETIMEDOUT') throw error;
      console.warn('Router statistics request timed out. Retrying the current session.');
      await delay(2000);
      return request();
    });

    const counts = readCounters(response.data);
    if (counts) return counts;
    const challenge = loginChallenge(response.data);
    return loginFields.every(field => challenge[field]) ? LOGIN_REQUIRED : COUNTERS_MISSING;
  } catch (error) {
    if ([401, 403].includes(error.response?.status)) return LOGIN_REQUIRED;
    if (reportConnectionError(error)) return ROUTER_CONNECTION_FAILED;
    console.error('Router statistics request failed:', error.message);
    return STATISTICS_REQUEST_FAILED;
  }
}

async function readStats() {
  while (true) {
    const loginResult = await login();
    let connectionFailed = loginResult === ROUTER_CONNECTION_FAILED;
    let receivedStatistics = false;
    let missingCounters = false;

    while (loginResult === true) {
      const result = await fetchStats();
      if (result === COUNTERS_MISSING && !missingCounters) {
        missingCounters = true;
        console.warn('Router statistics page has no counters. Retrying the current session.');
        await delay(2000);
        continue;
      }
      if (!Array.isArray(result)) {
        connectionFailed = result === ROUTER_CONNECTION_FAILED;
        if (result === LOGIN_REQUIRED) console.warn('Router requires a new login.');
        if (result === COUNTERS_MISSING) console.warn('Router statistics page still has no counters.');
        break;
      }

      receivedStatistics = true;
      missingCounters = false;
      lastConnectionError = null;
      const processed = processStats([new Date().toISOString(), ...result]);
      if (processed) logToFile(log_fn, processed);
      await delay(POLL_MS);
    }

    const retryDelay = receivedStatistics || connectionFailed ? 1000 : 60000;
    await delay(retryDelay);
  }
}
ROUTER_SESSION

node - "$stage/collector-runtime.js" "$stage/router-session.js" <<'PATCH'
const fs = require('node:fs');
const file = process.argv[2];
let source = fs.readFileSync(file, 'utf8');
const routerSession = fs.readFileSync(process.argv[3], 'utf8');
const replacements = [
  [/^async function login\(\) \{[\s\S]*?(?=^function objectToTabSeparatedString\()/m, ''],
  [/^async function readStats\(\) \{[\s\S]*?(?=^let previousLog = )/m, ''],
  [/^async function extractValuesFromPage\([^)]*\) \{[\s\S]*?(?=^function processStats\()/m, routerSession + '\n'],
  [/const sjcl = require\("sjcl"\);/, 'const { createCipheriv, randomBytes } = require("node:crypto");'],
  [/\/\/ SJCL warning suppression\nsjcl\.beware\[\s*"CBC mode is dangerous[^"\n]*"\s*\]\(\);\n/, ''],
  [/      var aeskey = sjcl\.random\.randomWords\(4, 0\);\n      var iv = sjcl\.random\.randomWords\(4, 0\);\n      var pt = sjcl\.codec\.utf8String\.toBits\(plaintext\);\n      var aes = new sjcl\.cipher\.aes\(aeskey\);\n      var ct = sjcl\.mode\.cbc\.encrypt\(aes, pt, iv\);/, [
    '      // Match the router firmware: AES-128-CBC with PKCS#7 padding.',
    '      const aeskey = randomBytes(16);',
    '      const iv = randomBytes(16);',
    '      const cipher = createCipheriv("aes-128-cbc", aeskey, iv);',
    '      const ct = Buffer.concat([cipher.update(plaintext, "utf8"), cipher.final()]);'
  ].join('\n')],
  [/      var base64 = sjcl\.codec\.base64;\n      var aesinfo = base64\.fromBits\(aeskey\) \+ " " \+ base64\.fromBits\(iv\);/,
    '      const aesinfo = aeskey.toString("base64") + " " + iv.toString("base64");'],
  [/ct: sjcl\.codec\.base64url\.fromBits\(ct\),/, 'ct: ct.toString("base64url"),'],
  [/  const base64 = sjcl\.codec\.base64;\n  const dec_key = base64\.fromBits\(sjcl\.random\.randomWords\(4, 0\)\);\n  const dec_iv = base64\.fromBits\(sjcl\.random\.randomWords\(4, 0\)\);/, [
    '  const dec_key = randomBytes(16).toString("base64");',
    '  const dec_iv = randomBytes(16).toString("base64");'
  ].join('\n')],
  [/const baseUrl\s*=\s*"[^"\n]+";/, 'const baseUrl = process.env.ROUTER_URL;'],
  [/const username\s*=\s*"[^"\n]+";/, 'const username = process.env.ROUTER_USER;'],
  [/const password\s*=\s*"[^"\n]+";/, 'const password = process.env.ROUTER_PASSWORD;'],
  [/const MAX_RATE_BPS\s*=\s*\(200 \* 1e6\) \/ 8;/, 'const MAX_RATE_BPS = Number(process.env.ROUTER_SPEED) * 1e6 / 8;'],
  [/const axios = require\("axios"\);/, 'const axios = require("axios");\naxios.defaults.timeout = 8000;'],
  [/    fs\.appendFileSync\(filename, line, "utf8"\);/, [
    '    fs.appendFileSync(filename, line.slice(0, -1) + "\\tdashboardSpeedMbps: " + process.env.ROUTER_SPEED + "\\n", "utf8");',
    '    if (process.connected) process.send({ type: "sample", t: Date.parse(data.timestampISO) }, () => {});'
  ].join('\n')]
];
for (const [pattern, replacement] of replacements) {
  if (!pattern.test(source)) throw Error('Upstream collector changed. Could not apply: ' + pattern);
  source = source.replace(pattern, () => replacement);
}
const prefix = [
  'if (process.send) process.on("disconnect", () => process.exit(0));',
  'const maxGapSeconds = Math.min(45, 0.9 * (2 ** 32 * 8) / (Number(process.env.ROUTER_SPEED) * 1e6));',
  'const POLL_MS = Math.min(15000, Math.max(1000, Math.floor(maxGapSeconds * 500)));'
].join('\n');
fs.writeFileSync(file, prefix + '\n' + source);
PATCH
node --check "$stage/collector-runtime.js"

printf '\n[4/5] Installing the local web dashboard...\n'
cat > "$stage/dashboard.js" <<'DASH'
'use strict';
const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const { spawn } = require('node:child_process');

const ROOT = __dirname;
const log = path.join(ROOT, 'collector', 'airtel_stats.log');
const config = JSON.parse(fs.readFileSync(path.join(ROOT, 'router-config.json'), 'utf8'));
const speed = Number(config.ROUTER_SPEED) || 200;
const legacySpeed = Number(config.LEGACY_SPEED) || speed;
const hourMs = 3600000;
const dayMs = 24 * hourMs;
const istOffset = 19800000;
const retryMs = 60000;
const maxGapFor = mbps => Math.min(45, 0.9 * (2 ** 32 * 8) / (mbps * 1e6));
const gb = mib => mib * 1048576 / 1e9;
const ist = timestamp => new Date(timestamp + istOffset).toISOString();

let offset = 0, fileId = '', carry = '', busy = false;
let latest = null, first = null, gaps = 0, valid = 0, tx = 0, rx = 0;
let child = null, childState = 'not started', lastChildSample = null;
let restartTimer = null, stopping = false;
const days = new Map();
const hours = new Map();

function add(map, key, txMib, rxMib) {
  const totals = map.get(key) || [0, 0];
  totals[0] += txMib;
  totals[1] += rxMib;
  map.set(key, totals);
}

function addInterval(end, duration, txMib, rxMib) {
  // Counters give only the total over the interval. Split it by time at IST hour boundaries.
  let start = end - duration;
  while (start < end) {
    const nextHour = (Math.floor((start + istOffset) / hourMs) + 1) * hourMs - istOffset;
    const stop = Math.min(end, nextHour);
    const fraction = (stop - start) / duration;
    const local = ist(start);
    add(days, local.slice(0, 10), txMib * fraction, rxMib * fraction);
    add(hours, local.slice(0, 13), txMib * fraction, rxMib * fraction);
    start = stop;
  }
}

function parse(line) {
  const fields = Object.create(null);
  for (const field of line.split('\t')) {
    const separator = field.indexOf(': ');
    if (separator >= 0) fields[field.slice(0, separator)] = field.slice(separator + 2);
  }
  const t = Date.parse(fields.timestampISO);
  if (!Number.isFinite(t) || (latest && t <= latest.t)) return;

  const number = key => fields[key]?.trim() ? Number(fields[key]) : NaN;
  const secs = number('deltaSeconds');
  const a = number('deltaTxMB');
  const b = number('deltaRxMB');
  const sampleSpeed = fields.dashboardSpeedMbps === undefined ? legacySpeed : number('dashboardSpeedMbps');
  const limit = sampleSpeed * 1e6 / 8 * secs * 1.1;
  const good = Number.isFinite(sampleSpeed) && sampleSpeed > 0 && secs > 0 &&
    secs <= maxGapFor(sampleSpeed) && Number.isFinite(a) && Number.isFinite(b) &&
    a >= 0 && b >= 0 && a * 1048576 <= limit && b * 1048576 <= limit;
  const mbps = (rate, delta) => (Number.isFinite(rate) ? rate : delta * 8 / secs) * 1048576 / 1e6;

  if (first === null) first = t;
  latest = {
    t, good,
    txMbps: good ? mbps(number('sentRateMbps'), a) : null,
    rxMbps: good ? mbps(number('rxRateMbps'), b) : null
  };
  if (!good) {
    if (valid || secs > 0) gaps++;
    return;
  }

  valid++;
  tx += a;
  rx += b;
  addInterval(t, Math.max(1, Math.round(secs * 1000)), a, b);
  const cutoff = ist(t - 3 * dayMs).slice(0, 13);
  for (const key of hours.keys()) if (key < cutoff) hours.delete(key);
}

async function refresh() {
  if (busy) return;
  busy = true;
  try {
    const st = await fs.promises.stat(log);
    const id = st.dev + ':' + st.ino;
    if (id !== fileId || st.size < offset) {
      fileId = id;
      offset = 0;
      carry = '';
      latest = first = null;
      gaps = valid = tx = rx = 0;
      days.clear();
      hours.clear();
    }
    if (st.size <= offset) return;
    const stream = fs.createReadStream(log, { start: offset, end: st.size - 1, encoding: 'utf8' });
    let partial = carry;
    for await (const chunk of stream) {
      const lines = (partial + chunk).split('\n');
      partial = lines.pop();
      for (const line of lines) parse(line);
    }
    carry = partial;
    offset = st.size;
  } catch (error) {
    if (error.code !== 'ENOENT') console.error('Log reader:', error.message);
  } finally {
    busy = false;
  }
}

function sum(map, prefix) {
  let a = 0, b = 0;
  for (const [key, value] of map) {
    if (key.startsWith(prefix)) {
      a += value[0];
      b += value[1];
    }
  }
  return [gb(a), gb(b)];
}

function series(map, keys) {
  return keys.map(key => {
    const value = map.get(key);
    return { key, tx: value ? gb(value[0]) : null, rx: value ? gb(value[1]) : null };
  });
}

function state(now = Date.now()) {
  const today = ist(now).slice(0, 10);
  const days30 = Array.from({ length: 30 }, (_, i) => ist(now - (29 - i) * dayMs).slice(0, 10));
  const hours24 = Array.from({ length: 24 }, (_, i) => ist(now - (23 - i) * hourMs).slice(0, 13));
  const stale = !latest || now - latest.t > 45000;
  const collectorReady = childState === 'receiving' && !stale && latest.good && lastChildSample === latest.t;
  return {
    service: 'airtel-dashboard-v8',
    today: sum(days, today),
    month: sum(days, today.slice(0, 7)),
    year: sum(days, today.slice(0, 4)),
    lifetime: [gb(tx), gb(rx)],
    first, latest, gaps, valid, childState, stale, collectorReady,
    days: series(days, days30),
    hours: series(hours, hours24),
    maxGap: maxGapFor(speed)
  };
}

function startCollector() {
  if (stopping) return;
  childState = 'connecting';
  lastChildSample = null;
  const worker = spawn(process.execPath, ['collector-runtime.js'], {
    cwd: path.join(ROOT, 'collector'),
    env: {
      ...process.env,
      ROUTER_URL: config.ROUTER_URL,
      ROUTER_USER: config.ROUTER_USER,
      ROUTER_PASSWORD: config.ROUTER_PASSWORD,
      ROUTER_SPEED: String(speed)
    },
    stdio: ['ignore', 'ignore', 'pipe', 'ipc']
  });
  child = worker;
  worker.on('message', message => {
    if (message?.type !== 'sample' || !Number.isFinite(message.t)) return;
    lastChildSample = message.t;
    childState = 'receiving';
    void refresh();
  });
  const stderr = require('node:readline').createInterface({ input: worker.stderr });
  stderr.on('line', line => {
    if (line.startsWith('Router request failed. Retrying:')) {
      childState = 'router connection interrupted, retrying';
    } else if (line.startsWith('Router login page missing expected fields:')) {
      childState = 'router login page is missing information';
    } else if (line.startsWith('Router login request failed:')) {
      childState = 'router login request failed';
    } else if (line === 'Router requires a new login.') {
      childState = 'router requested a new login';
    } else if (line === 'Router statistics page still has no counters.') {
      childState = 'router statistics page has no usage counters';
    } else if (line.startsWith('Router statistics request failed:')) {
      childState = 'router statistics request failed';
    } else if (/Error writing to file/.test(line)) {
      childState = 'could not save readings';
    }
    console.error(line);
  });
  worker.on('error', error => console.error('Collector:', error.message));
  worker.once('close', (code, signal) => {
    stderr.close();
    child = null;
    lastChildSample = null;
    if (!stopping) {
      childState = 'stopped, retrying in 60 seconds';
      console.error('Collector stopped (' + (signal || code) + '), retrying in 60 seconds.');
      restartTimer = setTimeout(startCollector, retryMs);
    }
  });
}

const html=`<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Airtel usage</title><style>
:root{color-scheme:light dark;--bg:#f5f5f3;--fg:#232323;--card:#fff;--line:#ddd;--tx:#b66b38;--rx:#367b84} @media(prefers-color-scheme:dark){:root{--bg:#171819;--fg:#eee;--card:#232527;--line:#444;--tx:#e49a60;--rx:#79b9c1}} *{box-sizing:border-box} body{margin:0;background:var(--bg);color:var(--fg);font:15px system-ui,sans-serif}main{max-width:1040px;margin:auto;padding:22px 14px 44px}h1{font-size:27px;margin:4px 0}h2{font-size:17px;margin:0 0 14px}.muted{opacity:.72;font-size:13px}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(145px,1fr));gap:10px;margin:20px 0}.card{background:var(--card);border:1px solid var(--line);border-radius:10px;padding:15px}.value{font-size:26px;letter-spacing:-1px;font-weight:650;margin:8px 0}.chart{margin:12px 0}.bars{display:flex;gap:4px;align-items:flex-end;height:155px;border-bottom:1px solid var(--line);padding-top:10px}.bar{flex:1;min-width:0;display:flex;flex-direction:column;justify-content:flex-end;height:100%}.bar span{display:block;min-width:0}.tx{background:var(--tx)}.rx{background:var(--rx)}.axis{display:flex;justify-content:space-between;margin-top:6px}.legend{display:flex;gap:16px;font-size:13px;margin-top:12px}.dot{display:inline-block;width:10px;height:10px;margin-right:5px}.warn{border-left:3px solid var(--tx);padding-left:10px}a{color:inherit}button{font:inherit;cursor:pointer}.head{display:flex;align-items:center;justify-content:space-between;gap:10px;flex-wrap:wrap}
</style></head><body><main><div class="head"><div><div class="muted">NOKIA G-2425G-A / LOCAL MONITOR</div><h1>Broadband usage</h1></div><a href="/daily.csv">Export daily CSV</a></div><p id="status" class="muted" aria-live="polite">Waiting for readings...</p><div class="grid" id="kpis"></div><div class="card"><h2>Current transfer rate</h2><div id="rate" class="value">—</div><div class="muted">Last valid interval average; not a speed test.</div></div><div class="card chart"><h2>Last 24 hours</h2><div class="bars" id="hours"></div><div class="axis muted" id="houraxis"></div></div><div class="card chart"><h2>Last 30 days</h2><div class="bars" id="days"></div><div class="axis muted" id="dayaxis"></div><div class="legend"><span><i class="dot tx"></i>Router TX</span><span><i class="dot rx"></i>Router RX</span><span>Blank = no valid reading</span></div></div><p class="muted warn" id="quality"></p><p class="muted">Usage is estimated from the upstream project's Ethernet counters; direction and WAN-only scope must be verified on your firmware. GB = 1 billion bytes. Calendar periods in IST; totals cover the usage in the collector history.</p></main><script>
const fmt=n=>n.toLocaleString('en-IN',{maximumFractionDigits:2});
function chart(id,axis,rows){const el=document.getElementById(id);el.replaceChildren();const max=Math.max(0.001,...rows.map(r=>(r.tx||0)+(r.rx||0)));for(const r of rows){const col=document.createElement('div');col.className='bar';col.title=r.key+' : '+(r.tx===null?'No valid sample':fmt(r.tx+r.rx)+' GB');for(const k of ['tx','rx']){const seg=document.createElement('span');seg.className=k;seg.style.height=(100*(r[k]||0)/max)+'%';col.append(seg);}el.append(col);}document.getElementById(axis).textContent=rows[0].key.replace('T',' ')+(id==='hours'?':00':'')+' — '+rows.at(-1).key.replace('T',' ')+(id==='hours'?':00':'')+' | max '+fmt(max)+' GB';}
async function load(){try{const res=await fetch('/api',{cache:'no-store'});if(!res.ok)throw Error();const s=await res.json();document.getElementById('status').textContent=(s.collectorReady?'Recording router usage':'Waiting for fresh usage')+' · Collector '+s.childState+(s.latest?' · '+new Date(s.latest.t).toLocaleString('en-IN',{timeZone:'Asia/Kolkata'}):'');const kpis=document.getElementById('kpis');kpis.replaceChildren();for(const [label,v] of [['Today',s.today],['This month',s.month],['This year',s.year],['Recorded lifetime',s.lifetime]]){const card=document.createElement('div');card.className='card';const a=document.createElement('div');a.className='muted';a.textContent=label;const b=document.createElement('div');b.className='value';b.textContent=s.valid?fmt(v[0]+v[1])+' GB':'—';const c=document.createElement('div');c.className='muted';c.textContent='TX '+fmt(v[0])+' / RX '+fmt(v[1])+' GB';card.append(a,b,c);kpis.append(card);}document.getElementById('rate').textContent=(!s.stale&&s.latest.good)?'TX '+fmt(s.latest.txMbps)+' / RX '+fmt(s.latest.rxMbps)+' Mbps':'—';chart('hours','houraxis',s.hours);chart('days','dayaxis',s.days);document.getElementById('quality').textContent='Valid intervals: '+s.valid+' · Excluded or uncertain intervals: '+s.gaps+'. Long gaps, implausible transfers and restart baselines are excluded. Usage across hour boundaries is estimated by time.';}catch{document.getElementById('status').textContent='Dashboard connection lost. Retrying...';}}
load();setInterval(load,15000);</script></body></html>`;

const server = http.createServer((req, res) => {
  const route = req.url.split('?')[0];
  res.setHeader('Cache-Control', 'no-store');
  res.setHeader('X-Content-Type-Options', 'nosniff');
  if (route === '/api') {
    res.setHeader('Content-Type', 'application/json');
    res.end(JSON.stringify(state()));
  } else if (route === '/daily.csv') {
    res.setHeader('Content-Type', 'text/csv');
    res.setHeader('Content-Disposition', 'attachment; filename="airtel-daily.csv"');
    const rows = [...days].sort().map(([key, [a, b]]) => [key, gb(a), gb(b), gb(a + b)].join(','));
    res.end('date_IST,router_tx_GB,router_rx_GB,total_GB\n' + rows.join('\n'));
  } else if (route === '/') {
    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    res.end(html);
  } else {
    res.writeHead(404);
    res.end('Not found');
  }
});

server.on('error', error => {
  console.error(error.message);
  // A different instance already owns the port. Its launcher remains responsible for it.
  process.exit(error.code === 'EADDRINUSE' ? 98 : 1);
});
server.listen(8787, '127.0.0.1', () => {
  fs.writeFileSync(path.join(ROOT, 'service.pid'), String(process.pid), { mode: 0o600 });
  console.log('Dashboard: http://127.0.0.1:8787 (v8)');
  if (!process.argv.includes('--dashboard-only')) startCollector();
});
void refresh();
const refreshTimer = setInterval(refresh, 5000);
for (const signal of ['SIGINT', 'SIGTERM']) {
  process.on(signal, () => {
    stopping = true;
    clearTimeout(restartTimer);
    clearInterval(refreshTimer);
    if (child) child.kill();
    server.close(() => process.exit(0));
  });
}
DASH
node --check "$stage/dashboard.js"
cat > "$stage/start.sh" <<'START'
#!/usr/bin/env bash
set -e
umask 077
cd "$(dirname "$0")"
termux-wake-lock || true
while true; do
  status=0
  node dashboard.js || status=$?
  case "$status" in
    0|98) exit "$status" ;;
  esac
  printf 'Dashboard stopped (exit %s). Restarting in 5 seconds.\n' "$status" >&2
  sleep 5
done
START
chmod 700 "$stage/start.sh"

if [ -n "$service" ]; then
  echo 'Stopping the previous dashboard before applying the update...'
  if ! node "$stage/processes.js" "$APP" "$HOME" stop; then
    echo 'Stop the existing dashboard from the Termux session it is running in, then rerun.' >&2
    exit 1
  fi
  end=$((SECONDS + 10))
  while [ -n "$(dashboard_status)" ] && [ "$SECONDS" -lt "$end" ]; do
    sleep 1
  done
  if [ -n "$(dashboard_status)" ]; then
    echo 'The previous dashboard is still running. Stop it and rerun.' >&2
    exit 1
  fi
fi

if [ ! -s "$REPO/airtel_stats.log" ] && [ -s "$HOME/airtel_gpon_usage_monitor/airtel_stats.log" ]; then
  cp "$HOME/airtel_gpon_usage_monitor/airtel_stats.log" "$REPO/airtel_stats.log"
  echo 'Imported existing standalone collector history.'
fi
mv "$stage/collector-runtime.js" "$REPO/collector-runtime.js"
mv "$stage/router-config.json" "$stage/dashboard.js" "$stage/start.sh" "$APP/"

# Termux:Boot runs this script after reboot if its matching add-on was opened once.
mkdir -p "$HOME/.termux/boot"
{
  printf '#!%s/bin/bash\n' "$PREFIX"
  printf 'umask 077\n'
  printf 'cd "$HOME/airtel-dashboard" || exit 1\n'
  printf 'exec nohup bash start.sh >> "$HOME/airtel-dashboard/service.log" 2>&1\n'
} > "$stage/boot"
chmod 700 "$stage/boot"
mv "$stage/boot" "$HOME/.termux/boot/airtel-dashboard"

if [ "$defaults" -eq 1 ]; then
  echo '[5/5] Collector ready. Starting with the Home Glance dashboard.'
  exit 0
fi

printf '\n[5/5] Starting the dashboard and checking router readings...\n'
nohup bash "$APP/start.sh" >> "$APP/service.log" 2>&1 </dev/null &
pid=$!
running=''
end=$((SECONDS + 20))
while [ "$SECONDS" -lt "$end" ] && kill -0 "$pid" 2>/dev/null; do
  running=$(dashboard_status)
  if [[ "$running" == airtel-dashboard-v8$'\t'* ]]; then
    break
  fi
  sleep 1
done
if [[ "$running" != airtel-dashboard-v8$'\t'* ]] || ! kill -0 "$pid" 2>/dev/null; then
  echo 'Dashboard failed to start. Recent service output:' >&2
  tail -n 20 "$APP/service.log" >&2 || true
  exit 1
fi

printf 'Dashboard webpage: %s\nWaiting for fresh usage data from the router...\n' "$URL"
end=$((SECONDS + 90))
while [ "$SECONDS" -lt "$end" ] && kill -0 "$pid" 2>/dev/null; do
  running=$(dashboard_status)
  if [ -n "$running" ]; then
    IFS=$'\t' read -r service ready detail <<< "$running"
    if [ "$service" = airtel-dashboard-v8 ] && [ "$ready" = ready ]; then
      echo 'Fresh router usage readings confirmed.'
      open_dashboard
      exit 0
    fi
    case "$detail" in
      'router login request failed'|'router login page is missing information'|'could not save readings'|'stopped, retrying in 60 seconds') break ;;
    esac
  fi
  sleep 1
done
if ! kill -0 "$pid" 2>/dev/null; then
  echo 'Dashboard stopped. Recent service output:' >&2
  tail -n 20 "$APP/service.log" >&2 || true
else
  printf 'The webpage is running, but fresh usage readings are unavailable. Collector: %s\n' "${detail:-unknown}" >&2
  printf 'See %s/service.log for details. Rerun with --configure to change the router settings.\n' "$APP" >&2
  open_dashboard
fi
exit 1
