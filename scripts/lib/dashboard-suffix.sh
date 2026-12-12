OVERVIEW_HTML

node - "$app/dashboard.js" "$stage/dashboard.js" <<'PATCH'
const fs = require('node:fs');
const [source, target] = process.argv.slice(2);
let code = fs.readFileSync(source, 'utf8');
if (!code.includes('daily-overview-route')) {
  const route = /}\s*else if\s*\(\s*(\w+)\s*===\s*(['"])\/\2\s*\)\s*\{\s*res\.setHeader\(['"]Content-Type['"],\s*['"]text\/html; charset=utf-8['"]\);\s*res\.end\(html\);\s*}/;
  if (!route.test(code)) throw Error('The installed Airtel dashboard has an unfamiliar page route.');
  code = code.replace(route, (_, variable) => [
    '} else if (' + variable + " === '/' || " + variable + " === '/airtel') {",
    "    res.setHeader('Content-Type', 'text/html; charset=utf-8');",
    '    // daily-overview-route',
    "    if (" + variable + " === '/') {",
    '      try {',
    "        res.end(fs.readFileSync(path.join(__dirname, 'overview.html'), 'utf8'));",
    '        return;',
    '      } catch (error) {',
    "        if (error.code !== 'ENOENT') console.error('Overview page:', error.message);",
    '      }',
    '    }',
    '    res.end(html);',
    '  }'
  ].join('\n'));
}
if (!code.includes('daily-overview-comparison')) {
  const hook = '    hours: series(hours, hours24),';
  if (!code.includes(hook)) throw Error('The installed dashboard has an unfamiliar hourly history format.');
  code = code.replace(hook, [
    hook,
    '    // daily-overview-comparison',
    '    previousHours: series(hours, hours24.map(key => {',
    "      const start = Date.parse(key + ':00:00+05:30');",
    '      return ist(start - dayMs).slice(0, 13);',
    '    })),'
  ].join('\n'));
}
if (!code.includes('daily-overview-wifi-file')) {
  const hook = "  } else if (route === '/daily.csv') {";
  if (!code.includes(hook)) throw Error('The installed dashboard has an unfamiliar export route.');
  const prior = [
    "  } else if (route === '/wifi-level') {",
    '    // daily-overview-wifi'
  ].join('\n');
  const oldRoute = code.indexOf(prior);
  if (oldRoute >= 0) code = code.slice(0, oldRoute) + code.slice(code.indexOf(hook, oldRoute));
  code = code.replace(hook, [
    "  } else if (route === '/wifi-level') {",
    '    // daily-overview-wifi-file',
    "    res.setHeader('Content-Type', 'application/json');",
    '    readWifiLevel().then(level => res.end(JSON.stringify(level)));',
    hook
  ].join('\n'));
  const previousStart = code.indexOf('\nlet wifiQuery;');
  if (previousStart >= 0) {
    const previousEnd = code.indexOf('const server = http.createServer', previousStart);
    code = code.slice(0, previousStart) + '\n' + code.slice(previousEnd);
  }
  const serverHook = 'const server = http.createServer((req, res) => {';
  if (!code.includes(serverHook)) throw Error('The installed dashboard has an unfamiliar server.');
  code = code.replace(serverHook, () => String.raw`
let wifiQuery;

function readWifiLevel() {
  if (wifiQuery) return wifiQuery;
  const file = process.env.AIRTEL_WIFI_FILE || '/sdcard/Download/AirtelDashboard/wifi-level.txt';
  const token = require('node:crypto').randomBytes(16).toString('hex');
  wifiQuery = (async () => {
    const unavailable = { state:'unavailable' };
    const started = await new Promise(resolve => {
      require('node:child_process').execFile('am', [
        'broadcast', '-f', '0x20', '-a', 'local.airtel.dashboard.signal.READ_LEVEL',
        '-n', 'local.airtel.dashboard.signal/.WifiLevelReceiver', '--es', 'token', token
      ], { timeout:1200, maxBuffer:4096 }, error => resolve(!error));
    });
    if (!started) return unavailable;

    const deadline = Date.now() + 1300;
    while (Date.now() < deadline) {
      const reply = await fs.promises.readFile(file, 'utf8').catch(() => '');
      if (reply.startsWith(token + ' ') && reply.endsWith('\n')) {
        const level = reply.slice(token.length + 1).trim();
        if (level === 'disconnected') return { state:'disconnected' };
        const bars = /^(\d+)\/(\d+)$/.exec(level);
        return bars ? { state:'connected', level:+bars[1], maximum:+bars[2] } : unavailable;
      }
      await new Promise(resolve => setTimeout(resolve, 90));
    }
    return unavailable;
  })().finally(() => { wifiQuery = null; });
  return wifiQuery;
}

` + serverHook);
}
if (!code.includes('daily-overview-speed')) {
  const hook = "  } else if (route === '/daily.csv') {";
  const serverHook = 'const server = http.createServer((req, res) => {';
  const startHook = "  if (!process.argv.includes('--dashboard-only')) startCollector();";
  if (![hook, serverHook, startHook].every(line => code.includes(line))) {
    throw Error('The installed dashboard has an unfamiliar server layout.');
  }
  code = code.replace(hook, [
    "  } else if (route === '/api/speed') {",
    '    // daily-overview-speed',
    "    res.setHeader('Content-Type', 'application/json');",
    '    res.end(JSON.stringify(speedState()));',
    hook
  ].join('\n'));
  code = code.replace(startHook, [
    "  if (!process.argv.includes('--dashboard-only')) {",
    '    startCollector();',
    '    void maybeTestSpeed();',
    '    setInterval(maybeTestSpeed, 20_000).unref();',
    '  }'
  ].join('\n'));
  code = code.replace(serverHook, () => String.raw`
const speedPeriod = 15 * 60_000;
const speedHistoryPath = path.join(ROOT, 'speed-history.json');
const speedEndpoint = 'https://speed.cloudflare.com';
const speedAgent = new (require('node:https').Agent)({ keepAlive:true, maxSockets:3 });
let speedRunning = false;
let speedRows = [];
try {
  const saved = JSON.parse(fs.readFileSync(speedHistoryPath, 'utf8'));
  if (Array.isArray(saved)) speedRows = saved.filter(row => Number.isSafeInteger(row?.slot)).slice(-192);
} catch (error) {
  if (error.code !== 'ENOENT') console.error('Speed history:', error.message);
}

function speedState() {
  const slot = Math.floor(Date.now() / speedPeriod) * speedPeriod;
  const rows = new Map(speedRows.map(row => [row.slot, row]));
  const latest = speedRows.slice().reverse().find(row => row.download || row.upload);
  return {
    running:speedRunning, latest,
    rows:Array.from({length:96}, (_, index) => {
      const time = slot - (95 - index) * speedPeriod;
      return rows.get(time) || { slot:time };
    })
  };
}

function speedTransfer(direction, bytes, payload) {
  return new Promise((resolve, reject) => {
    const upload = direction === 'upload';
    const target = new URL(upload ? '/__up' : '/__down', speedEndpoint);
    target.searchParams.set('bytes', bytes);
    target.searchParams.set('sample', require('node:crypto').randomBytes(6).toString('hex'));
    const request = require('node:https').request(target, {
      agent:speedAgent, method:upload ? 'POST' : 'GET',
      signal:AbortSignal.timeout(8000),
      headers:upload ? {'Content-Type':'application/octet-stream','Content-Length':bytes} : {'Cache-Control':'no-store'}
    }, response => {
      let received = 0;
      response.on('data', chunk => { received += chunk.length; });
      response.on('error', reject);
      response.on('end', () => {
        if (response.statusCode !== 200 || (!upload && received !== bytes)) {
          reject(Error('Unexpected speed-test response (' + response.statusCode + ')'));
        } else resolve(bytes);
      });
    });
    request.on('error', reject);
    if (!upload) {
      request.end();
      return;
    }
    async function send() {
      const { once } = require('node:events');
      for (let remaining = bytes; remaining > 0; remaining -= payload.length) {
        if (!request.write(payload.subarray(0, remaining))) await once(request, 'drain');
      }
      request.end();
    }
    send().catch(error => request.destroy(error));
  });
}

async function measureSpeed(direction, budget, payload) {
  const warmBytes = 250_000;
  const parallel = 3;
  await Promise.all(Array.from({length:parallel}, () => speedTransfer(direction, warmBytes, payload)));
  let remaining = budget - warmBytes * parallel;
  let bytes = 1_000_000;
  let sample;
  while (remaining >= parallel) {
    bytes = Math.min(bytes, Math.floor(remaining / parallel));
    const start = performance.now();
    await Promise.all(Array.from({length:parallel}, () => speedTransfer(direction, bytes, payload)));
    const duration = performance.now() - start;
    const transferred = bytes * parallel;
    sample = { mbps:transferred * 8 / Math.max(duration, 1) / 1000, short:duration < 1250 };
    if (!sample.short) return sample;
    remaining -= transferred;
    if (remaining < transferred) break;
    bytes *= Math.min(8, Math.max(2, Math.ceil(1500 / Math.max(1, duration))));
  }
  return sample;
}

async function maybeTestSpeed() {
  const slot = Math.floor(Date.now() / speedPeriod) * speedPeriod;
  if (stopping || speedRunning || speedRows.at(-1)?.slot >= slot || !state().collectorReady) return;
  speedRunning = true;
  try {
    if ((await readWifiLevel()).state !== 'connected' || stopping ||
        Math.floor(Date.now() / speedPeriod) * speedPeriod !== slot) return;
    const payload = require('node:crypto').randomBytes(256 * 1024);
    const row = { slot, testedAt:Date.now() };
    for (const [direction, budget] of [['download', 64_000_000], ['upload', 32_000_000]]) {
      try { row[direction] = await measureSpeed(direction, budget, payload); }
      catch (error) { console.error('Speed test ' + direction + ':', error.message); }
    }
    speedRows = [...speedRows.filter(entry => entry.slot >= slot - 2 * dayMs), row].slice(-192);
    try {
      await fs.promises.writeFile(speedHistoryPath + '.tmp', JSON.stringify(speedRows), { mode:0o600 });
      await fs.promises.rename(speedHistoryPath + '.tmp', speedHistoryPath);
    } catch (error) { console.error('Speed history:', error.message); }
  } finally { speedRunning = false; }
}

` + serverHook);
}
if (!code.includes('daily-overview-manual-speed')) {
  const routeHook = "  } else if (route === '/daily.csv') {";
  const start = code.indexOf('async function maybeTestSpeed() {');
  const end = code.indexOf('const server = http.createServer', start);
  if (start < 0 || end < 0 || !code.includes(routeHook)) throw Error('The installed speed tester has an unfamiliar layout.');
  code = code.replace(routeHook, [
    "  } else if (route === '/api/speed/test') {",
    '    // daily-overview-manual-speed',
    "    res.setHeader('Content-Type', 'application/json');",
    "    if (req.method !== 'POST') {",
    "      res.setHeader('Allow', 'POST');",
    '      res.writeHead(405);',
    "      res.end(JSON.stringify({ outcome:'method' }));",
    "    } else if (req.headers['x-airtel-speed-test'] !== '1' ||",
    "        (req.headers.origin && req.headers.origin !== 'http://' + req.headers.host)) {",
    '      res.writeHead(403);',
    "      res.end(JSON.stringify({ outcome:'forbidden' }));",
    '    } else {',
    '      maybeTestSpeed(true).then(outcome => res.end(JSON.stringify({ outcome, ...speedState() })));',
    '    }',
    routeHook
  ].join('\n'));
  code = code.slice(0, start) + String.raw`
async function maybeTestSpeed(manual = false) {
  const slot = Math.floor(Date.now() / speedPeriod) * speedPeriod;
  if (stopping || speedRunning) return 'busy';
  if (!manual && (speedRows.at(-1)?.slot >= slot || !state().collectorReady)) return 'skipped';
  speedRunning = true;
  try {
    if ((await readWifiLevel()).state !== 'connected') return 'wifi';
    if (stopping || (!manual && Math.floor(Date.now() / speedPeriod) * speedPeriod !== slot)) return 'skipped';

    const payload = require('node:crypto').randomBytes(256 * 1024);
    const testedAt = Date.now();
    const activeSlot = Math.floor(testedAt / speedPeriod) * speedPeriod;
    const existing = speedRows.find(entry => entry.slot === activeSlot);
    const row = { ...existing, slot:activeSlot, testedAt };
    let measured = 0;
    for (const [direction, budget] of [['download', 64_000_000], ['upload', 32_000_000]]) {
      try {
        const result = await measureSpeed(direction, budget, payload);
        if (result) {
          row[direction] = { ...result, testedAt };
          measured++;
        }
      } catch (error) { console.error('Speed test ' + direction + ':', error.message); }
    }
    if (!measured && existing) return 'failed';
    for (const direction of ['download','upload']) {
      if (row[direction] && !row[direction].testedAt) {
        row[direction] = { ...row[direction], testedAt:existing.testedAt };
      }
    }
    speedRows = [...speedRows.filter(entry => entry.slot !== activeSlot && entry.slot >= activeSlot - 2 * dayMs), row]
      .sort((a, b) => a.slot - b.slot).slice(-192);
    try {
      await fs.promises.writeFile(speedHistoryPath + '.tmp', JSON.stringify(speedRows), { mode:0o600 });
      await fs.promises.rename(speedHistoryPath + '.tmp', speedHistoryPath);
    } catch (error) { console.error('Speed history:', error.message); }
    return measured === 2 ? 'complete' : measured === 1 ? 'partial' : 'failed';
  } catch (error) {
    console.error('Speed test:', error.message);
    return 'failed';
  } finally { speedRunning = false; }
}

` + code.slice(end);
}
fs.writeFileSync(target, code, { mode: 0o600 });
PATCH
node --check "$stage/dashboard.js"

dashboard_id() {
  curl --noproxy '*' -fsS --max-time 2 "$url/api" 2>/dev/null | node -e '
    try {
      const state = JSON.parse(require("node:fs").readFileSync(0, "utf8"));
      if (/^airtel-dashboard-v\d+$/.test(state.service)) console.log(state.service);
    } catch {}' || true
}

overview_is_live() {
  local page
  page=$(curl --noproxy '*' -fsS --max-time 2 "$url/" 2>/dev/null) || return 1
  [[ "$page" == *'data-dashboard="daily-overview-17"'* ]]
}

live=$(dashboard_id)
restart=0
if ! cmp -s "$app/dashboard.js" "$stage/dashboard.js"; then
  if [ -n "$live" ]; then
    echo 'Restarting the Airtel dashboard to add the browser overview…'
    node - "$app" <<'STOP'
const fs = require('node:fs');
const path = require('node:path');
const app = process.argv[2];
const pid = Number(fs.readFileSync(path.join(app, 'service.pid'), 'utf8').trim());
if (!Number.isSafeInteger(pid) || pid <= 1) throw Error('Could not verify the Airtel dashboard PID.');
const proc = '/proc/' + pid;
const cwd = fs.realpathSync(proc + '/cwd');
const args = fs.readFileSync(proc + '/cmdline', 'utf8').split('\0');
if (cwd !== app || !/^node(js)?$/.test(path.basename(args[0])) ||
    path.resolve(cwd, args[1] || '') !== path.join(app, 'dashboard.js')) {
  throw Error('Could not verify that the active process belongs to the Airtel dashboard.');
}
process.kill(pid, 'SIGTERM');
STOP
    for ((attempt=0; attempt<12; attempt++)); do
      [ -z "$(dashboard_id)" ] && break
      sleep 1
    done
    if [ -n "$(dashboard_id)" ]; then
      echo 'The current dashboard is still running. Its files have not been replaced.' >&2
      exit 1
    fi
  fi
  cp -p "$app/dashboard.js" "$stage/previous-dashboard.js"
  restart=1
fi

if [ -f "$app/overview.html" ]; then
  cp -p "$app/overview.html" "$stage/previous-overview.html"
fi
mv "$stage/overview.html" "$app/overview.html"
if [ "$restart" -eq 1 ]; then
  mv "$stage/dashboard.js" "$app/dashboard.js"
fi

start_dashboard() {
  nohup bash "$app/start.sh" </dev/null >> "$app/service.log" 2>&1 &
  dashboard_launcher=$!
}
dashboard_launcher=''
if [ "$restart" -eq 1 ] || [ -z "$live" ]; then
  start_dashboard
fi

for ((attempt=0; attempt<15; attempt++)); do
  if [ -n "$(dashboard_id)" ] && overview_is_live; then
    printf 'Daily dashboard ready: %s\n' "$url"
    if command -v termux-open-url >/dev/null; then termux-open-url "$url" 2>/dev/null || true; fi
    exit 0
  fi
  if [ -n "$dashboard_launcher" ] && ! kill -0 "$dashboard_launcher" 2>/dev/null; then break; fi
  sleep 1
done

# Preserve the previous setup if the upgraded page could not be verified.
if [ -f "$stage/previous-dashboard.js" ]; then
  mv "$stage/previous-dashboard.js" "$app/dashboard.js"
fi
if [ -f "$stage/previous-overview.html" ]; then
  mv "$stage/previous-overview.html" "$app/overview.html"
else
  rm -f -- "$app/overview.html"
fi
if [ -n "$live" ] && [ -z "$(dashboard_id)" ] &&
   { [ -z "$dashboard_launcher" ] || ! kill -0 "$dashboard_launcher" 2>/dev/null; }; then
  start_dashboard
fi
echo 'The browser overview could not be verified. Restored the previous dashboard files.' >&2
tail -n 15 "$app/service.log" >&2 || true
exit 1
