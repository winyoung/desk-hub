/* ES5-only script for 100% Android 6.0.1 / Chrome 44 WebView compatibility
 * Zero-leak edition: single-flight XHR guard, persistent DOM reuse, no URL cache bloat */
(function () {
  'use strict';

  var POLL_MS = 1500;
  var failCount = 0;
  var isDimmed = false;
  var pollTimer = null;
  var activeXhr = null;
  var coreBarNodes = null;
  var coreCount = 0;
  var appRowNodes = null;
  var knownUiVersion = null;

  function $(id) {
    return document.getElementById(id);
  }

  function pad2(n) {
    return n < 10 ? '0' + n : String(n);
  }

  function formatBytes(bytes, digits) {
    var d = typeof digits === 'number' ? digits : 1;
    var gb = bytes / (1024 * 1024 * 1024);
    return gb.toFixed(d) + ' GB';
  }

  function formatSpeed(bps) {
    if (!bps || bps < 0) return '0 KB/s';
    if (bps >= 1024 * 1024) {
      return (bps / (1024 * 1024)).toFixed(1) + ' MB/s';
    }
    return (bps / 1024).toFixed(0) + ' KB/s';
  }

  function formatUptime(sec) {
    if (!sec || sec < 60) return '刚启动';
    var days = Math.floor(sec / 86400);
    var hrs = Math.floor((sec % 86400) / 3600);
    var mins = Math.floor((sec % 3600) / 60);
    if (days > 0) return '运行 ' + days + '天 ' + hrs + '小时';
    if (hrs > 0) return '运行 ' + hrs + '小时 ' + mins + '分';
    return '运行 ' + mins + '分钟';
  }

  function tempLevel(c) {
    if (c >= 78) return 'hot';
    if (c >= 60) return 'warm';
    return 'cool';
  }

  function tempColor(c) {
    if (c >= 78) return '#FB7185';
    if (c >= 60) return '#F59E0B';
    return '#38BDF8';
  }

  function updateClock() {
    var now = new Date();
    var weeks = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
    $('clockTime').textContent =
      pad2(now.getHours()) + ':' + pad2(now.getMinutes()) + ':' + pad2(now.getSeconds());
    $('clockDate').textContent =
      (now.getMonth() + 1) + '月' + now.getDate() + '日 ' + weeks[now.getDay()];
  }

  function drawGauge(canvasId, pct, color) {
    var canvas = $(canvasId);
    if (!canvas || !canvas.getContext) return;
    var ctx = canvas.getContext('2d');
    var w = canvas.width;
    var h = canvas.height;
    var cx = w / 2;
    var cy = h / 2;
    var r = 56;
    var startAngle = -Math.PI / 2;
    var clamped = Math.max(0, Math.min(100, pct || 0));
    var endAngle = startAngle + (Math.PI * 2 * clamped) / 100;

    ctx.clearRect(0, 0, w, h);

    ctx.beginPath();
    ctx.arc(cx, cy, r, 0, Math.PI * 2, false);
    ctx.lineWidth = 11;
    ctx.strokeStyle = '#1B2538';
    ctx.stroke();

    if (clamped > 0.5) {
      ctx.beginPath();
      ctx.arc(cx, cy, r, startAngle, endAngle, false);
      ctx.lineWidth = 11;
      ctx.lineCap = 'round';
      ctx.strokeStyle = color;
      ctx.stroke();
    }
  }

  function formatMem(bytes) {
    if (!bytes || bytes <= 0) return '0 MB';
    var gb = bytes / (1024 * 1024 * 1024);
    if (gb >= 1.0) return gb.toFixed(2) + ' GB';
    return Math.round(bytes / (1024 * 1024)) + ' MB';
  }

  function appBarColor(bytes) {
    var mb = bytes / (1024 * 1024);
    if (mb >= 1500) return '#FB7185';
    if (mb >= 800) return '#F59E0B';
    if (mb >= 300) return '#38BDF8';
    return '#818CF8';
  }

  function initAppRows() {
    var cols = [$('appsCol0'), $('appsCol1'), $('appsCol2')];
    if (!cols[0] || !cols[1] || !cols[2]) return;
    cols[0].innerHTML = '';
    cols[1].innerHTML = '';
    cols[2].innerHTML = '';
    appRowNodes = [];

    var i;
    for (i = 0; i < 18; i++) {
      var row = document.createElement('div');
      var isLastInCol = (i % 6 === 5);
      row.className = isLastInCol ? 'app-row app-row-last' : 'app-row';

      var icon = document.createElement('img');
      icon.className = 'app-icon app-icon-empty';
      icon.width = 20;
      icon.height = 20;
      icon.alt = '';

      var name = document.createElement('span');
      name.className = 'app-name';
      name.textContent = '--';

      var barWrap = document.createElement('span');
      barWrap.className = 'app-bar-wrap';
      var barFill = document.createElement('div');
      barFill.className = 'app-bar-fill';
      barFill.style.width = '0%';
      barWrap.appendChild(barFill);

      var mem = document.createElement('span');
      mem.className = 'app-mem';
      mem.textContent = '--';

      var cpu = document.createElement('span');
      cpu.className = 'app-cpu';
      cpu.textContent = '--';

      row.appendChild(icon);
      row.appendChild(name);
      row.appendChild(barWrap);
      row.appendChild(mem);
      row.appendChild(cpu);

      cols[Math.floor(i / 6)].appendChild(row);

      appRowNodes.push({
        icon: icon,
        lastIconUrl: '',
        name: name,
        barFill: barFill,
        mem: mem,
        cpu: cpu
      });
    }
  }

  function renderTopApps(apps) {
    if (!appRowNodes) initAppRows();
    if (!appRowNodes || !apps) return;

    var list = apps.list || [];
    $('appsTopTotal').textContent = formatMem(apps.topBytes || 0);
    $('appsProcCount').textContent = (apps.totalApps || list.length) + ' 个应用';

    var maxBytes = list.length && list[0].memBytes > 0 ? list[0].memBytes : 1;
    var i;
    for (i = 0; i < 18; i++) {
      var node = appRowNodes[i];
      if (i < list.length) {
        var item = list[i];
        var pct = Math.max(4, Math.min(100, Math.round((item.memBytes / maxBytes) * 100)));
        if (item.iconUrl && node.lastIconUrl !== item.iconUrl) {
          node.icon.src = item.iconUrl;
          node.lastIconUrl = item.iconUrl;
        }
        node.icon.className = item.iconUrl ? 'app-icon' : 'app-icon app-icon-empty';
        node.name.textContent = item.name;
        node.barFill.style.width = pct + '%';
        node.barFill.style.backgroundColor = appBarColor(item.memBytes);
        node.mem.textContent = formatMem(item.memBytes);
        node.cpu.textContent = (item.cpuPct >= 10 ? Math.round(item.cpuPct) : item.cpuPct.toFixed(1)) + '%';
        node.cpu.className = item.cpuPct >= 20 ? 'app-cpu app-cpu-hot' : 'app-cpu';
      } else {
        node.icon.className = 'app-icon app-icon-empty';
        node.name.textContent = '';
        node.barFill.style.width = '0%';
        node.mem.textContent = '';
        node.cpu.textContent = '';
        node.cpu.className = 'app-cpu';
      }
    }
  }

  function renderCoreBars(eCores, pCores) {
    var container = $('coreBars');
    if (!container) return;
    var all = [];
    var i;
    for (i = 0; i < eCores.length; i++) {
      all.push({ id: eCores[i].id, pct: eCores[i].pct, type: 'e' });
    }
    for (i = 0; i < pCores.length; i++) {
      all.push({ id: pCores[i].id, pct: pCores[i].pct, type: 'p' });
    }
    if (!all.length) return;

    // Build DOM nodes ONCE and mutate in place (zero DOM leak in Chrome 44)
    if (!coreBarNodes || coreCount !== all.length) {
      container.innerHTML = '';
      coreBarNodes = [];
      coreCount = all.length;
      var colWidth = Math.floor(570 / all.length);
      for (i = 0; i < all.length; i++) {
        var col = document.createElement('div');
        col.className = 'core-col';
        col.style.width = colWidth + 'px';

        var pctLbl = document.createElement('div');
        pctLbl.className = 'core-pct-lbl';

        var track = document.createElement('div');
        track.className = 'core-track';

        var fill = document.createElement('div');
        fill.className = 'core-fill';
        track.appendChild(fill);

        var idLbl = document.createElement('div');
        idLbl.className = 'core-id-lbl';
        idLbl.textContent = all[i].id;

        col.appendChild(pctLbl);
        col.appendChild(track);
        col.appendChild(idLbl);
        container.appendChild(col);

        coreBarNodes.push({ pctLbl: pctLbl, fill: fill });
      }
    }

    for (i = 0; i < all.length; i++) {
      var c = all[i];
      var pct = Math.round(c.pct);
      var node = coreBarNodes[i];
      node.pctLbl.textContent = String(pct);
      node.fill.className = 'core-fill ' + (pct >= 85 ? 'core-fill-hot' : (c.type === 'e' ? 'core-fill-e' : 'core-fill-p'));
      node.fill.style.height = Math.max(3, pct) + '%';
    }
  }

  function renderFans(fans) {
    if (!fans || !fans.length) {
      $('fan0Rpm').textContent = '无风扇';
      $('fan1Rpm').textContent = '--';
      $('fan0Bar').style.width = '0%';
      $('fan1Bar').style.width = '0%';
      return;
    }
    var f0 = fans[0];
    $('fan0Rpm').textContent = f0.rpm + ' RPM';
    $('fan0Bar').style.width = f0.pct + '%';

    if (fans.length > 1) {
      var f1 = fans[1];
      $('fan1Rpm').textContent = f1.rpm + ' RPM';
      $('fan1Bar').style.width = f1.pct + '%';
    } else {
      $('fan1Rpm').textContent = '--';
      $('fan1Bar').style.width = '0%';
    }
  }

  function setTempClasses(badgeId, bigId, tempC) {
    var lv = tempLevel(tempC);
    $(badgeId).className = 'temp-pill temp-' + lv;
    $(bigId).className = 'stat-big temp-text-' + lv;
  }

  function renderData(payload) {
    if (payload.uiVersion) {
      if (knownUiVersion && knownUiVersion !== payload.uiVersion) {
        window.location.reload(true);
        return;
      }
      knownUiVersion = payload.uiVersion;
    }

    var host = payload.host || {};
    var disk = payload.disk || {};
    var m = payload.metrics;
    var maskMode = window.location.search.indexOf('mask=1') !== -1;

    $('hostName').textContent = maskMode ? 'MacBook Pro' : (host.computerName || 'Mac');
    $('chipBadge').textContent = host.chip || 'Apple Silicon';
    $('endpointText').textContent = 'http://' + (maskMode ? '192.168.1.100' : (host.lanIp || '127.0.0.1')) + ':' + (host.port || 3456);

    if (!m) return;

    $('statusDot').className = 'status-dot dot-ok';
    $('connLabel').className = 'badge-green';
    $('connLabel').textContent = '实时在线';
    $('uptimeText').textContent = formatUptime(m.uptimeSec);

    $('batteryIcon').textContent = m.battery.charging ? '⚡' : (m.battery.plugged ? '🔌' : '🔋');
    $('batteryText').textContent = m.battery.percent + '%';
    $('dcPowerText').textContent = m.power.dcInW > 0.2 ? ('输入 ' + m.power.dcInW.toFixed(1) + 'W') : ('功耗 ' + m.power.sysW.toFixed(1) + 'W');

    var cpuTemp = m.cpu.tempC;
    var cpuPct = Math.round(m.cpu.activePct);
    $('cpuTempBadge').textContent = cpuTemp.toFixed(1) + '°C';
    $('cpuTempBig').textContent = cpuTemp.toFixed(1) + '°C';
    setTempClasses('cpuTempBadge', 'cpuTempBig', cpuTemp);
    $('cpuPctVal').textContent = cpuPct + '%';
    $('cpuFreqText').textContent = (m.cpu.eFreqMhz / 1000).toFixed(2) + ' / ' + (m.cpu.pFreqMhz / 1000).toFixed(2) + ' GHz';
    $('cpuPowerText').textContent = m.cpu.powerW.toFixed(1) + ' W';
    drawGauge('cpuGauge', cpuPct, tempColor(cpuTemp));

    var gpuTemp = m.gpu.tempC;
    var gpuPct = Math.round(m.gpu.activePct);
    $('gpuTempBadge').textContent = gpuTemp.toFixed(1) + '°C';
    $('gpuTempBig').textContent = gpuTemp.toFixed(1) + '°C';
    setTempClasses('gpuTempBadge', 'gpuTempBig', gpuTemp);
    $('gpuPctVal').textContent = gpuPct + '%';
    $('gpuFreqText').textContent = m.gpu.freqMhz + ' MHz';
    $('gpuExtraText').textContent =
      (m.gpu.memInUseBytes / (1024 * 1024 * 1024)).toFixed(1) + ' GB · ' + m.gpu.powerW.toFixed(1) + ' W';
    drawGauge('gpuGauge', gpuPct, tempColor(gpuTemp));

    var memPct = Math.round(m.memory.usedPct);
    var memColor = m.memory.pressurePct >= 75 ? '#FB7185' : (m.memory.pressurePct >= 55 ? '#F59E0B' : '#A78BFA');
    $('memPctVal').textContent = memPct + '%';
    $('memPressureBadge').textContent = '压力 ' + m.memory.pressurePct + '%';
    $('memPressureBadge').className = m.memory.pressurePct >= 75 ? 'badge-red' : (m.memory.pressurePct >= 55 ? 'badge-amber' : 'badge-neutral');
    $('memUsedBig').textContent =
      (m.memory.usedBytes / (1024 * 1024 * 1024)).toFixed(1) + ' / ' +
      Math.round(m.memory.totalBytes / (1024 * 1024 * 1024)) + ' GB';
    $('swapText').textContent =
      (m.memory.swapUsedBytes / (1024 * 1024 * 1024)).toFixed(1) + ' / ' +
      (m.memory.swapTotalBytes / (1024 * 1024 * 1024)).toFixed(0) + ' GB';
    $('swapBar').style.width = Math.min(100, m.memory.swapPct) + '%';
    drawGauge('memGauge', memPct, memColor);

    $('sysPowerBadge').textContent = '整机 ' + m.power.sysW.toFixed(1) + 'W';
    $('chipPowerVal').textContent = m.power.chipW.toFixed(1) + 'W';
    $('dispPowerVal').textContent = m.power.displayW.toFixed(1) + 'W';
    $('ramPowerVal').textContent = m.power.ramW.toFixed(1) + 'W';
    renderFans(m.fans);

    $('netMiniDown').textContent = '↓ ' + formatSpeed(m.network.inBps);
    $('netMiniUp').textContent = '↑ ' + formatSpeed(m.network.outBps);
    renderTopApps(payload.apps);

    renderCoreBars(m.cpu.eCores || [], m.cpu.pCores || []);

    if (disk.totalBytes > 0) {
      $('diskPctBadge').textContent = disk.usedPct.toFixed(0) + '%';
      $('diskMainText').textContent = formatBytes(disk.usedBytes, 0);
      $('diskSubText').textContent = '可用 ' + formatBytes(disk.freeBytes, 0) + ' / 共 ' + formatBytes(disk.totalBytes, 0);
      $('diskBarFill').style.width = Math.min(100, disk.usedPct) + '%';
      $('diskBarFill').style.backgroundColor = disk.usedPct >= 88 ? '#FB7185' : (disk.usedPct >= 75 ? '#F59E0B' : '#38BDF8');
    }
  }

  function setOffline(offline) {
    if (offline) {
      $('statusDot').className = 'status-dot dot-err';
      $('connLabel').className = 'badge-red';
      $('connLabel').textContent = '重连中';
      $('offlineBanner').className = 'offline-banner';
    } else {
      $('offlineBanner').className = 'offline-banner hidden';
    }
  }

  function scheduleNext(delay) {
    if (pollTimer) {
      clearTimeout(pollTimer);
      pollTimer = null;
    }
    pollTimer = setTimeout(poll, delay);
  }

  function poll() {
    pollTimer = null;
    if (activeXhr) {
      try { activeXhr.abort(); } catch (e) {}
      activeXhr = null;
    }

    var xhr = new XMLHttpRequest();
    var finished = false;
    activeXhr = xhr;

    function done(ok, text) {
      if (finished) return;
      finished = true;
      xhr.onreadystatechange = null;
      xhr.ontimeout = null;
      xhr.onerror = null;
      activeXhr = null;

      if (ok) {
        try {
          var data = JSON.parse(text);
          failCount = 0;
          setOffline(false);
          renderData(data);
        } catch (e) {
          failCount++;
          if (failCount >= 3) setOffline(true);
        }
      } else {
        failCount++;
        if (failCount >= 3) setOffline(true);
      }
      scheduleNext(failCount >= 3 ? 3000 : POLL_MS);
    }

    // No random query string (prevents Chrome 44 URL cache bloat); server sends Cache-Control: no-store
    xhr.open('GET', '/api/metrics', true);
    xhr.timeout = 3000;
    xhr.onreadystatechange = function () {
      if (xhr.readyState !== 4) return;
      if (xhr.status === 200) done(true, xhr.responseText);
      else done(false, '');
    };
    xhr.ontimeout = function () { done(false, ''); };
    xhr.onerror = function () { done(false, ''); };

    try {
      xhr.send();
    } catch (e) {
      done(false, '');
    }
  }

  $('dimBtn').onclick = function () {
    isDimmed = !isDimmed;
    $('root').className = isDimmed ? 'viewport dimmed' : 'viewport';
    $('dimBtn').className = isDimmed ? 'ctrl-btn ctrl-btn-active' : 'ctrl-btn';
    $('dimBtn').textContent = isDimmed ? '恢复亮度' : '护眼模式';
  };

  $('reloadBtn').onclick = function () {
    window.location.reload(true);
  };

  updateClock();
  setInterval(updateClock, 1000);
  poll();
})();
