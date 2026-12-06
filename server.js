'use strict';

const http = require('http');
const fs = require('fs');
const path = require('path');
const os = require('os');
const { spawn, execFile } = require('child_process');

const PORT = Number(process.env.PORT || 3456);
const HOST = process.env.HOST || '0.0.0.0';
const MACMON_BIN = process.env.MACMON_BIN || '/opt/homebrew/bin/macmon';
const GUI_APPS_BIN = path.join(__dirname, 'scripts', 'gui-apps');
const IDLE_SLEEP_MS = Number(process.env.IDLE_SLEEP_MS || 20000);
const UI_VERSION = String(Date.now());
const HISTORY_LIMIT = 60;
const PUBLIC_DIR = path.join(__dirname, 'public');

const iconCache = new Map();
const bundlePathById = new Map();

const state = {
  ready: false,
  macmonRunning: false,
  sleeping: false,
  lastError: null,
  lastClientSeenAt: 0,
  lastFrameSeenAt: 0,
  lastClientIp: null,
  host: {
    computerName: os.hostname(),
    chip: 'Apple Silicon',
    lanIp: getLanIp(),
    port: PORT
  },
  disk: {
    totalBytes: 0,
    usedBytes: 0,
    freeBytes: 0,
    usedPct: 0
  },
  apps: {
    totalProcs: 0,
    topBytes: 0,
    list: []
  },
  metrics: null,
  history: []
};

function getLanIp() {
  const ifaces = os.networkInterfaces();
  const preferred = ['en0', 'en1', 'en2'];
  for (const name of preferred) {
    const list = ifaces[name] || [];
    for (const item of list) {
      if (item.family === 'IPv4' && !item.internal) {
        return item.address;
      }
    }
  }
  for (const list of Object.values(ifaces)) {
    for (const item of list || []) {
      if (item.family === 'IPv4' && !item.internal) {
        return item.address;
      }
    }
  }
  return '127.0.0.1';
}

function runCmd(bin, args, cb) {
  execFile(bin, args, { timeout: 4000 }, (err, stdout) => {
    if (err) return cb(err, '');
    cb(null, String(stdout || '').trim());
  });
}

function refreshHostMeta() {
  state.host.lanIp = getLanIp();
  runCmd('/usr/sbin/sysctl', ['-n', 'machdep.cpu.brand_string'], (err, out) => {
    if (!err && out) state.host.chip = out;
  });
  runCmd('/usr/sbin/scutil', ['--get', 'ComputerName'], (err, out) => {
    if (!err && out) state.host.computerName = out;
  });
}

function refreshDiskSpace() {
  runCmd('/bin/df', ['-k', '/System/Volumes/Data'], (err, out) => {
    if (err || !out) {
      runCmd('/bin/df', ['-k', '/'], (err2, out2) => {
        if (!err2 && out2) parseDfOutput(out2);
      });
      return;
    }
    parseDfOutput(out);
  });
}

function parseDfOutput(out) {
  const lines = out.split(/\r?\n/).filter(Boolean);
  if (lines.length < 2) return;
  const parts = lines[lines.length - 1].trim().split(/\s+/);
  if (parts.length < 5) return;
  const totalKB = Number(parts[1]) || 0;
  const availKB = Number(parts[3]) || 0;
  if (totalKB <= 0) return;
  const usedKB = Math.max(0, totalKB - availKB);
  state.disk = {
    totalBytes: totalKB * 1024,
    usedBytes: usedKB * 1024,
    freeBytes: availKB * 1024,
    usedPct: Math.round((usedKB / totalKB) * 1000) / 10
  };
}

let appsRefreshing = false;

function refreshTopApps(force) {
  if (appsRefreshing) return;
  // Skip spawning gui-apps/ps if no dashboard or open popover polled /api/metrics in last 15s
  if (!force && state.apps.list.length > 0 && Date.now() - state.lastClientSeenAt > 15000) {
    return;
  }
  appsRefreshing = true;
  const utf8Env = Object.assign({}, process.env, { LANG: 'en_US.UTF-8', LC_ALL: 'en_US.UTF-8' });
  execFile(GUI_APPS_BIN, ['list'], { timeout: 3000, env: utf8Env }, (err, guiOut) => {
    if (err || !guiOut) {
      appsRefreshing = false;
      return;
    }
    let guiApps = [];
    try {
      guiApps = JSON.parse(String(guiOut));
    } catch (e) {
      appsRefreshing = false;
      return;
    }
    if (!Array.isArray(guiApps) || !guiApps.length) {
      appsRefreshing = false;
      return;
    }

    // Index running GUI apps by bundlePath and pid
    const byBundle = new Map();
    const byPid = new Map();
    for (let i = 0; i < guiApps.length; i++) {
      const a = guiApps[i];
      if (!a || !a.bundlePath) continue;
      if (bundlePathById.size > 200) bundlePathById.clear();
      bundlePathById.set(a.id, a.bundlePath);
      const rec = {
        id: a.id,
        name: a.name,
        bundlePath: a.bundlePath,
        prefix: a.bundlePath + '/',
        pid: Number(a.pid) || 0,
        rssKB: 0,
        cpu: 0,
        procs: 0
      };
      byBundle.set(a.bundlePath, rec);
      if (rec.pid > 0) byPid.set(rec.pid, rec);
    }

    const appList = Array.from(byBundle.values());
    execFile('/bin/ps', ['-axo', 'pid=,rss=,pcpu=,comm='], { timeout: 3500, maxBuffer: 8 * 1024 * 1024, env: utf8Env }, (psErr, stdout) => {
      appsRefreshing = false;
      if (psErr || !stdout) return;
      let totalProcs = 0;
      const lines = String(stdout).split(/\r?\n/);
      for (let i = 0; i < lines.length; i++) {
        const m = lines[i].trim().match(/^(\d+)\s+(\d+)\s+([\d.]+)\s+(.+)$/);
        if (!m) continue;
        const pid = Number(m[1]) || 0;
        const rssKB = Number(m[2]) || 0;
        const cpu = Number(m[3]) || 0;
        const cmd = m[4].trim();
        totalProcs += 1;

        let target = byPid.get(pid);
        if (!target) {
          for (let j = 0; j < appList.length; j++) {
            if (cmd.indexOf(appList[j].prefix) === 0 || cmd === appList[j].bundlePath) {
              target = appList[j];
              break;
            }
          }
        }
        if (target) {
          target.rssKB += rssKB;
          target.cpu += cpu;
          target.procs += 1;
        }
      }

      const sorted = appList
        .filter((x) => x.rssKB > 0)
        .sort((a, b) => b.rssKB - a.rssKB);

      let topBytes = 0;
      const list = sorted.map((item, idx) => {
        const memBytes = item.rssKB * 1024;
        if (idx < 18) topBytes += memBytes;
        return {
          id: item.id,
          pid: item.pid,
          name: item.name,
          bundlePath: item.bundlePath,
          iconUrl: '/api/app-icon?id=' + encodeURIComponent(item.id),
          memBytes,
          cpuPct: Math.round(item.cpu * 10) / 10,
          procs: item.procs
        };
      });

      state.apps = {
        totalApps: appList.length,
        totalProcs,
        topBytes,
        list
      };
    });
  });
}

function round1(n) {
  const v = Number(n);
  if (!Number.isFinite(v)) return 0;
  return Math.round(v * 10) / 10;
}

function clampPct(ratio) {
  const v = Number(ratio);
  if (!Number.isFinite(v)) return 0;
  return Math.max(0, Math.min(100, Math.round(v * 1000) / 10));
}

function normalizeMacmonSample(raw) {
  const mem = raw.memory || {};
  const ramTotal = Number(mem.ram_total) || 1;
  const ramUsage = Number(mem.ram_usage) || 0;
  const swapTotal = Number(mem.swap_total) || 0;
  const swapUsage = Number(mem.swap_usage) || 0;
  const temp = raw.temp || {};

  const eCores = Array.isArray(raw.ecpu_cores)
    ? raw.ecpu_cores.map((c, idx) => ({
        id: 'E' + idx,
        pct: clampPct(c.active_ratio),
        freqMhz: Math.round(Number(c.freq_mhz) || 0)
      }))
    : [];

  const pCores = Array.isArray(raw.pcpu_cores)
    ? raw.pcpu_cores.map((c, idx) => ({
        id: 'P' + idx,
        pct: clampPct(c.active_ratio),
        freqMhz: Math.round(Number(c.freq_mhz) || 0)
      }))
    : [];

  const fans = Array.isArray(raw.fans)
    ? raw.fans.map((f, idx) => {
        const rpm = Math.round(Number(f.rpm) || 0);
        const maxRpm = Math.round(Number(f.max_rpm) || 6000);
        return {
          name: f.name || ('fan' + idx),
          rpm,
          maxRpm,
          pct: maxRpm > 0 ? Math.min(100, Math.round((rpm / maxRpm) * 100)) : 0
        };
      })
    : [];

  const cpuActivePct = clampPct(raw.cpu_active_ratio);
  const cpuScaledPct = clampPct(raw.cpu_usage_pct);
  const gpuActivePct = clampPct(raw.gpu_active_ratio);
  const gpuScaledPct = clampPct(raw.gpu_scaled_ratio);

  const metrics = {
    ts: Date.now(),
    uptimeSec: Math.round(Number(raw.uptime) || 0),
    cpu: {
      activePct: cpuActivePct,
      scaledPct: cpuScaledPct,
      tempC: round1(temp.cpu_temp_avg),
      powerW: round1(raw.cpu_power),
      eFreqMhz: Math.round(Number(raw.ecpu_freq_mhz) || 0),
      pFreqMhz: Math.round(Number(raw.pcpu_freq_mhz) || 0),
      eActivePct: clampPct(raw.ecpu_active_ratio),
      pActivePct: clampPct(raw.pcpu_active_ratio),
      eCores,
      pCores
    },
    gpu: {
      activePct: gpuActivePct,
      scaledPct: gpuScaledPct,
      tempC: round1(temp.gpu_temp_avg),
      freqMhz: Math.round(Number(raw.gpu_freq_mhz) || 0),
      powerW: round1(raw.gpu_power),
      memInUseBytes: Number(raw.gpu_mem_in_use) || 0,
      memAllocBytes: Number(raw.gpu_mem_alloc) || 0
    },
    memory: {
      totalBytes: ramTotal,
      usedBytes: ramUsage,
      usedPct: round1((ramUsage / ramTotal) * 100),
      pressurePct: Math.round(Number(mem.pressure_percent) || 0),
      pressureLevel: Number(mem.pressure_level) || 0,
      swapTotalBytes: swapTotal,
      swapUsedBytes: swapUsage,
      swapPct: swapTotal > 0 ? round1((swapUsage / swapTotal) * 100) : 0
    },
    power: {
      sysW: round1(raw.sys_power),
      chipW: round1(raw.chip_power),
      cpuW: round1(raw.cpu_power),
      gpuW: round1(raw.gpu_power),
      displayW: round1(raw.display_power),
      ramW: round1(raw.ram_power),
      dcInW: round1(raw.dc_in_power)
    },
    fans,
    network: {
      inBps: Math.max(0, Number(raw.net_in) || 0),
      outBps: Math.max(0, Number(raw.net_out) || 0)
    },
    diskIo: {
      readBps: Math.max(0, Number(raw.disk_read) || 0),
      writeBps: Math.max(0, Number(raw.disk_write) || 0)
    },
    battery: {
      percent: Math.round(Number(raw.battery_percent) || 0),
      plugged: Boolean(raw.battery_plugged),
      charging: Boolean(raw.battery_charging)
    }
  };

  state.metrics = metrics;
  state.ready = true;
  state.lastError = null;

  state.history.push({
    ts: metrics.ts,
    cpuTemp: metrics.cpu.tempC,
    gpuTemp: metrics.gpu.tempC,
    cpuPct: metrics.cpu.activePct,
    gpuPct: metrics.gpu.activePct,
    netIn: metrics.network.inBps,
    netOut: metrics.network.outBps,
    sysW: metrics.power.sysW
  });
  if (state.history.length > HISTORY_LIMIT) {
    state.history.shift();
  }
}

let macmonProc = null;
let restartTimer = null;
let intentionalStop = false;

function startMacmon() {
  if (macmonProc) return;
  intentionalStop = false;
  state.sleeping = false;
  try {
    macmonProc = spawn(MACMON_BIN, ['pipe', '-i', '1000'], {
      stdio: ['ignore', 'pipe', 'pipe']
    });
  } catch (err) {
    state.lastError = 'Failed to spawn macmon: ' + err.message;
    scheduleRestart();
    return;
  }

  state.macmonRunning = true;
  let buffer = '';

  macmonProc.stdout.on('data', (chunk) => {
    buffer += chunk.toString('utf8');
    let idx;
    while ((idx = buffer.indexOf('\n')) !== -1) {
      const line = buffer.slice(0, idx).trim();
      buffer = buffer.slice(idx + 1);
      if (!line || line[0] !== '{') continue;
      try {
        const parsed = JSON.parse(line);
        normalizeMacmonSample(parsed);
      } catch (e) {
        // Ignore malformed partial JSON lines
      }
    }
  });

  macmonProc.stderr.on('data', (chunk) => {
    const msg = chunk.toString('utf8').trim();
    if (msg) state.lastError = msg;
  });

  macmonProc.on('close', (code) => {
    state.macmonRunning = false;
    macmonProc = null;
    if (intentionalStop) {
      intentionalStop = false;
      return;
    }
    if (code !== 0) {
      state.lastError = 'macmon exited with code ' + code;
    }
    scheduleRestart();
  });

  macmonProc.on('error', (err) => {
    state.macmonRunning = false;
    state.lastError = err.message;
    macmonProc = null;
    if (!intentionalStop) scheduleRestart();
  });
}

function stopMacmonForSleep() {
  if (restartTimer) {
    clearTimeout(restartTimer);
    restartTimer = null;
  }
  state.sleeping = true;
  if (!macmonProc) return;
  intentionalStop = true;
  try {
    macmonProc.kill('SIGTERM');
  } catch (e) {}
}

function wakeMacmonIfNeeded() {
  if (!macmonProc) {
    startMacmon();
  }
}

function scheduleRestart() {
  if (restartTimer || state.sleeping) return;
  restartTimer = setTimeout(() => {
    restartTimer = null;
    if (!state.sleeping) startMacmon();
  }, 2500);
}

// Keep macmon continuously active so Mac menu bar always stays live (only ~0.5% CPU)
// Auto-sleep is disabled by default; set AUTO_SLEEP=1 to re-enable if desired.
const AUTO_SLEEP = process.env.AUTO_SLEEP === '1';
setInterval(() => {
  if (!AUTO_SLEEP) {
    if (!state.macmonRunning) startMacmon();
    return;
  }
  if (!state.macmonRunning) return;
  const lastSeen = state.lastClientSeenAt || 0;
  if (lastSeen > 0 && Date.now() - lastSeen > IDLE_SLEEP_MS) {
    stopMacmonForSleep();
  }
}, 5000);

function normalizeIp(remoteAddr) {
  if (!remoteAddr) return '';
  return String(remoteAddr).replace(/^::ffff:/, '');
}

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png'
};

function sendJson(res, status, data) {
  const body = JSON.stringify(data);
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store, no-cache, must-revalidate',
    'Access-Control-Allow-Origin': '*'
  });
  res.end(body);
}

function serveStatic(res, relPath) {
  const safePath = path.normalize(relPath).replace(/^(\.\.[/\\])+/, '');
  const fullPath = path.join(PUBLIC_DIR, safePath);
  if (!fullPath.startsWith(PUBLIC_DIR)) {
    res.writeHead(403);
    res.end('Forbidden');
    return;
  }
  fs.readFile(fullPath, (err, content) => {
    if (err) {
      res.writeHead(404);
      res.end('Not Found');
      return;
    }
    const ext = path.extname(fullPath);
    res.writeHead(200, {
      'Content-Type': MIME_TYPES[ext] || 'application/octet-stream',
      'Cache-Control': 'no-store, no-cache, must-revalidate'
    });
    res.end(content);
  });
}

const server = http.createServer((req, res) => {
  const urlPath = (req.url || '/').split('?')[0];
  const clientIp = normalizeIp(req.socket && req.socket.remoteAddress);

  if (urlPath === '/api/health' || urlPath === '/api/status') {
    const now = Date.now();
    const clientActive = state.lastClientSeenAt > 0 && (now - state.lastClientSeenAt) < 10000;
    const frameActive = state.lastFrameSeenAt > 0 && (now - state.lastFrameSeenAt) < 10000;
    const m = state.metrics;
    return sendJson(res, 200, {
      ok: true,
      ready: state.ready,
      pid: process.pid,
      macmonRunning: state.macmonRunning,
      sleeping: state.sleeping,
      clientActive,
      frameActive,
      lastClientIp: state.lastClientIp,
      lastClientAgeSec: state.lastClientSeenAt ? Math.round((now - state.lastClientSeenAt) / 1000) : null,
      host: state.host,
      summary: m
        ? {
            cpuTempC: m.cpu.tempC,
            gpuTempC: m.gpu.tempC,
            cpuPct: m.cpu.activePct,
            memPct: m.memory.usedPct,
            sysW: m.power.sysW,
            fan0Rpm: m.fans && m.fans[0] ? m.fans[0].rpm : 0,
            netInBps: m.network ? m.network.inBps : 0,
            netOutBps: m.network ? m.network.outBps : 0
          }
        : null,
      serverTime: now
    });
  }

  if (urlPath === '/api/metrics') {
    const now = Date.now();
    state.lastClientSeenAt = now;
    if (clientIp && clientIp !== '127.0.0.1' && clientIp !== '::1') {
      state.lastFrameSeenAt = now;
      state.lastClientIp = clientIp;
    }
    wakeMacmonIfNeeded();
    return sendJson(res, 200, {
      ready: state.ready,
      uiVersion: UI_VERSION,
      serverTime: now,
      lastError: state.lastError,
      host: state.host,
      disk: state.disk,
      apps: state.apps,
      metrics: state.metrics,
      history: state.history
    });
  }

  if (urlPath === '/api/app-icon') {
    const queryStr = (req.url || '').split('?')[1] || '';
    const match = queryStr.match(/(?:^|&)id=([^&]+)/);
    const id = match ? decodeURIComponent(match[1]) : '';
    if (!id) {
      res.writeHead(404);
      return res.end();
    }
    const cached = iconCache.get(id);
    if (cached) {
      res.writeHead(200, {
        'Content-Type': 'image/png',
        'Cache-Control': 'public, max-age=86400'
      });
      return res.end(cached);
    }
    const bundlePath = bundlePathById.get(id);
    if (!bundlePath) {
      res.writeHead(404);
      return res.end();
    }
    execFile(GUI_APPS_BIN, ['icon', bundlePath], { encoding: 'buffer', maxBuffer: 2 * 1024 * 1024, timeout: 3000 }, (err, buf) => {
      if (err || !buf || !buf.length) {
        res.writeHead(404);
        return res.end();
      }
      iconCache.set(id, buf);
      res.writeHead(200, {
        'Content-Type': 'image/png',
        'Cache-Control': 'public, max-age=86400'
      });
      res.end(buf);
    });
    return;
  }

  if (urlPath === '/' || urlPath === '/index.html') {
    return serveStatic(res, 'index.html');
  }

  return serveStatic(res, urlPath.replace(/^\/+/, ''));
});

refreshHostMeta();
refreshDiskSpace();
refreshTopApps(true);
setInterval(() => refreshTopApps(false), 4000);
setInterval(refreshDiskSpace, 15000);
setInterval(refreshHostMeta, 60000);
// Start macmon briefly on boot so first request is warm; auto-sleeps if idle > 20s
state.lastClientSeenAt = Date.now();
startMacmon();

server.listen(PORT, HOST, () => {
  console.log('[desk-hub] listening on http://' + state.host.lanIp + ':' + PORT);
  console.log('[desk-hub] local preview: http://127.0.0.1:' + PORT);
});

function shutdown() {
  intentionalStop = true;
  if (macmonProc) {
    try { macmonProc.kill('SIGTERM'); } catch (e) {}
  }
  server.close(() => process.exit(0));
  setTimeout(() => process.exit(0), 1000);
}

process.on('SIGINT', shutdown);
process.on('SIGTERM', shutdown);
