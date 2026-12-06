/* 美术盒子 WebUI
 * 兼容 KernelSU (ksu.exec) / APatch (kpatch.exec) / Magisk+WebUIX (ksu 兼容层)
 */

const MOD_ID = 'art_manager';
const APPLY = `/data/adb/modules/${MOD_ID}/apply.sh`;

/* ---------- 三管理器兼容桥接 ---------- */
function detectApi() {
  // KernelSU / SukiSU / ReSUki / WebUIX 注入 ksu 对象；APatch 注入 kpatch
  if (window.ksu && typeof window.ksu.exec === 'function') return 'ksu.exec';
  if (window.ksu && typeof window.ksu.execSync === 'function') return 'ksu.execSync';
  if (window.KSU && typeof window.KSU.exec === 'function') return 'KSU.exec';
  if (window.kernelsu && typeof window.kernelsu.exec === 'function') return 'kernelsu.exec';
  if (window.kpatch && typeof window.kpatch.exec === 'function') return 'kpatch.exec';
  if (window.kp && typeof window.kp.exec === 'function') return 'kp.exec';
  if (window.mmrl && typeof window.mmrl.exec === 'function') return 'mmrl.exec';
  return null;
}

function apiDiagnostics() {
  return ['ksu', 'KSU', 'kernelsu', 'kpatch', 'kp', 'mmrl']
    .map(n => {
      const v = window[n];
      if (v && typeof v === 'object') return n + '=' + Object.keys(v).slice(0, 4).join(',');
      return n + '=' + (typeof v);
    })
    .join(' ');
}

function execCmd(cmd) {
  return new Promise((resolve, reject) => {
    let done = false;
    const timer = setTimeout(() => {
      if (!done) { done = true; reject(new Error('命令超时(30s)')); }
    }, 30000);
    const fin = (r) => { if (!done) { done = true; clearTimeout(timer); resolve(r); } };
    const fail = (e) => { if (!done) { done = true; clearTimeout(timer); reject(e); } };
    // KernelSU / SukiSU / WebUIX: ksu.exec(cmd, options, callbackName)
    if (window.ksu && typeof window.ksu.exec === 'function') {
      try {
        const cb = '_am_cb_' + Date.now();
        window[cb] = (errno, stdout, stderr) => {
          delete window[cb];
          fin({ ok: String(errno) === '0', stdout: stdout || '', stderr: stderr || '' });
        };
        window.ksu.exec(cmd, '{}', cb);
        return;
      } catch (e) { /* 落到下一层 */ }
    }
    // KernelSU 新版: ksu.execSync
    if (window.ksu && typeof window.ksu.execSync === 'function') {
      try {
        const r = window.ksu.execSync(cmd, '{}');
        if (typeof r === 'string') { fin({ ok: true, stdout: r, stderr: '' }); return; }
        fin({ ok: String(r && r.errno) === '0', stdout: (r && r.stdout) || '', stderr: (r && r.stderr) || '' });
        return;
      } catch (e) { /* 落到下一层 */ }
    }
    // KernelSU 变体（大小写命名）与 ksu 相同的回调签名
    for (const nm of ['KSU', 'kernelsu']) {
      const b = window[nm];
      if (b && typeof b.exec === 'function') {
        try {
          const cb = '_am_cb_' + Date.now();
          window[cb] = (errno, stdout, stderr) => {
            delete window[cb];
            fin({ ok: String(errno) === '0', stdout: stdout || '', stderr: stderr || '' });
          };
          b.exec(cmd, '{}', cb);
          return;
        } catch (e) { /* 落到下一层 */ }
      }
    }
    // APatch: kpatch.exec -> Promise
    if (window.kpatch && typeof window.kpatch.exec === 'function') {
      window.kpatch.exec(cmd)
        .then(r => fin({ ok: !r || r.errno === 0 || r.errno === undefined, stdout: (r && r.stdout) || '', stderr: (r && r.stderr) || '' }))
        .catch(fail);
      return;
    }
    // APatch 旧版接口名
    if (window.kp && typeof window.kp.exec === 'function') {
      window.kp.exec(cmd)
        .then(r => fin({ ok: !r || r.errno === 0 || r.errno === undefined, stdout: (r && r.stdout) || '', stderr: (r && r.stderr) || '' }))
        .catch(fail);
      return;
    }
    fail(new Error('NO_API'));
  });
}

async function sh(args) {
  const r = await execCmd(`sh ${APPLY} ${args}`);
  return r;
}

/* ---------- UI ---------- */
const $toast = document.getElementById('toast');
let toastTimer = null;
function toast(msg, isErr = false) {
  $toast.textContent = msg;
  $toast.className = 'toast show' + (isErr ? ' err' : '');
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { $toast.className = 'toast'; }, 4000);
}

const $loading = document.getElementById('loading');
function busy(on) { $loading.className = 'loading' + (on ? ' show' : ''); }

const CATS = [
  { key: 'zhiwen',  label: '指纹图标', emoji: '🔒' },
  { key: 'charge',  label: '充电动画', emoji: '⚡' },
  { key: 'boot',    label: '开机动画', emoji: '🎬' },
  { key: 'sound',   label: '充电音效', emoji: '🔊' },
];

// 指纹图标分类：样式(静态图标)与特效(识别光效)双选择，可同时生效
const SKIN_GROUPS = {
  zhiwen: [
    { label: '指纹样式（静态图标/AOD，选一个）', names: ['红魔指纹','iqoo指纹','oppo指纹','隐藏指纹'], kind: 'style' },
    { label: '指纹特效（识别光效，可与样式同时生效；需开启系统设置-锁屏-指纹识别效果）', names: ['星光指纹特效','IQOO指纹特效'], kind: 'effect' },
  ],
};

function showApiStatus() {
  const el = document.getElementById('rominfo');
  if (!el) return;
  const api = detectApi();
  if (api) {
    el.textContent = 'API: ' + api;
    el.style.color = '';
  } else {
    el.textContent = '⚠ 未检测到管理器 API（' + apiDiagnostics() + '）';
    el.style.color = '#e0a252';
  }
}

/* JS 接口可能晚于页面加载注入，轮询等待 */
let apiRetry = 0;
function bootRender() {
  render();
  if (!detectApi() && apiRetry < 8) {
    apiRetry++;
    setTimeout(bootRender, 2000);
  }
}

async function loadStatus() {
  const r = await sh('status');
  try { return JSON.parse(r.stdout); } catch (e) { return { rom: '', zhiwen: '', boot: '', charge: '', sound: '' }; }
}

function showRom(rom) {
  const el = document.getElementById('rominfo');
  if (!el) return;
  if (rom && rom !== 'unknown') {
    el.textContent = '当前系统: ' + rom;
  } else {
    el.textContent = '未识别到 MIUI/澎湃OS 版本标识';
  }
}

async function render() {
  busy(true);
  showApiStatus();
  const hasApi = !!detectApi();
  // 皮肤列表以内置预览数据兜底：即使 list 命令失败也显示缩略图卡片
  const previewNames = (key) => Object.keys(window.SKIN_PREVIEWS || {})
    .filter(k => k.startsWith(key + '/')).map(k => k.slice(key.length + 1));
  let status = { rom: '', zhiwen: '', zhiwen_style: '', zhiwen_effect: '', boot: '', charge: '', sound: '' };
  const lists = {};
  if (hasApi) {
    try {
      status = await loadStatus();
    } catch (e) { /* status 失败不阻塞渲染 */ }
    await Promise.all(CATS.map(async (cat) => {
      try {
        const r = await sh(`list ${cat.key}`);
        lists[cat.key] = (r.stdout || '').split('\n').map(s => s.trim()).filter(Boolean);
      } catch (e) {
        lists[cat.key] = null;
      }
    }));
  }
  if (hasApi && status.rom) showRom(status.rom);
  // 日志开关按钮状态同步
  const lb = document.getElementById('logBtn');
  if (lb && hasApi) lb.textContent = '日志: ' + (status.log === '1' ? '开' : '关');
  CATS.forEach((cat) => {
    let skins = lists[cat.key];
    if (skins === null || skins === undefined) skins = [];
    // 与内置预览合并，保证缩略图始终可见
    skins = [...new Set([...skins, ...previewNames(cat.key)])];
    const cur = status[cat.key] || '';
    const box = document.querySelector(`.skins[data-cat="${cat.key}"]`);
    box.innerHTML = '';
    if (!skins.length) {
      const d = document.createElement('div');
      d.className = 'skin empty';
      d.textContent = '暂无皮肤（把皮肤文件夹放入模块 assets/' + cat.key + '/ 目录）';
      box.appendChild(d);
    }
    // 指纹图标分类：样式/特效双选择分组展示
    const groups = SKIN_GROUPS[cat.key];
    const items = [];
    if (groups) {
      const rest = skins.filter(n => !groups.some(g => g.names.includes(n)));
      const seq = rest.length ? [{ label: '其他', names: rest, kind: null }, ...groups] : groups;
      seq.forEach(g => {
        const gs = g.names.filter(n => skins.includes(n));
        if (gs.length) { items.push({ type: 'label', text: g.label }); gs.forEach(n => items.push({ type: 'skin', name: n, kind: g.kind })); }
      });
    } else {
      skins.forEach(n => items.push({ type: 'skin', name: n, kind: null }));
    }
    items.forEach(item => {
      if (item.type === 'label') {
        const d = document.createElement('div');
        d.className = 'group-label';
        d.textContent = item.text;
        box.appendChild(d);
        return;
      }
      const name = item.name;
      const gcur = item.kind ? (status[item.kind === 'style' ? 'zhiwen_style' : 'zhiwen_effect'] || '') : cur;
      const d = document.createElement('div');
      d.className = 'skin' + (gcur === name ? ' active' : '');
      const prev = (window.SKIN_PREVIEWS || {})[cat.key + '/' + name];
      const thumb = prev
        ? `<img src="data:image/webp;base64,${prev}" draggable="false" alt="">`
        : `<span class="ph">${cat.emoji}</span>`;
      d.innerHTML = `<div class="thumb">${thumb}</div><div class="name">${escapeHtml(name)}</div>`;
      d.onclick = () => onSkinClick(cat.key, name, item.kind);
      box.appendChild(d);
    });
  });
  busy(false);
}

function escapeHtml(s) {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');
}

async function onSkinClick(cat, name, kind) {
  if (!detectApi()) {
    toast('未检测到管理器 API，无法执行。请在管理器内打开 WebUI（外部浏览器没有 root 权限）', true);
    return;
  }
  busy(true);
  try {
    const sub = kind ? `${cat} ${kind}` : cat;
    const r = await sh(`${sub} set ${shellQuote(name)}`);
    const out = (r.stdout || r.stderr || '执行失败').trim();
    toast(out, !r.ok);
    await render();
  } catch (e) {
    toast('执行失败: ' + e.message + (String(e.message).includes('NO_API') ? '（' + apiDiagnostics() + '）' : ''), true);
    busy(false);
  }
}

/* v1.9.40 挂载状态: 打开即检测, 只显示红/绿一行, 细节进折叠日志 */
async function refreshMountStatus() {
  const st = document.getElementById('mntStatus');
  const lg = document.getElementById('mntLog');
  if (!st) return;
  try {
    const r = await sh('diag_mount');
    const txt = ((r && (r.stdout || '')) + (r && r.stderr ? '\n' + r.stderr : '')).trim();
    if (lg) lg.textContent = txt;
    const bad = /^\[!\]/m.test(txt);
    st.textContent = bad ? '❌ 挂载异常' : '✅ 挂载正常';
    st.className = 'mnt-status ' + (bad ? 'mnt-bad' : 'mnt-ok');
  } catch (e) {
    if (lg) lg.textContent = '检测失败: ' + (e && e.message ? e.message : e);
    st.textContent = '❌ 检测失败';
    st.className = 'mnt-status mnt-bad';
  }
}

async function doAction(cat, action) {
  busy(true);
  try {
    const r = await sh(`${cat} ${action}`);
    const out = (r.stdout || r.stderr || '执行失败').trim();
    toast(out, !r.ok);
    await render();
  } catch (e) {
    toast('执行失败: ' + e.message + (String(e.message).includes('NO_API') ? '（' + apiDiagnostics() + '）' : ''), true);
    busy(false);
  }
}

function shellQuote(s) { return `'${s.replace(/'/g, "'\\''")}'`; }

/* ---------- 自定义皮肤上传 ----------
 * 原理: WebUI 内用 canvas 处理图片 -> base64 分块写入设备
 * (/data/adb/art_manager/upload/) -> apply.sh custom 命令在设备上组装皮肤
 */
const UPDIR = '/data/adb/art_manager/upload';

function pickFiles(multiple, accept) {
  return new Promise((res) => {
    const i = document.createElement('input');
    i.type = 'file';
    i.multiple = multiple;
    i.accept = accept;
    i.onchange = () => res([...i.files]);
    i.click();
  });
}

function loadImg(file) {
  return new Promise((res, rej) => {
    const u = URL.createObjectURL(file);
    const im = new Image();
    im.onload = () => { URL.revokeObjectURL(u); res(im); };
    im.onerror = () => { URL.revokeObjectURL(u); rej(new Error('图片读取失败')); };
    im.src = u;
  });
}

// 等比缩放画到 w×h 画布（bg 为空则透明底），返回 PNG 字节
function drawScaled(img, w, h, bg) {
  const c = document.createElement('canvas');
  c.width = w; c.height = h;
  const ctx = c.getContext('2d');
  if (bg) { ctx.fillStyle = bg; ctx.fillRect(0, 0, w, h); }
  const r = Math.min(w / img.width, h / img.height);
  const dw = Math.max(1, Math.round(img.width * r));
  const dh = Math.max(1, Math.round(img.height * r));
  ctx.drawImage(img, Math.floor((w - dw) / 2), Math.floor((h - dh) / 2), dw, dh);
  return new Promise((res) => c.toBlob(
    (b) => b.arrayBuffer().then((ab) => res(new Uint8Array(ab))), 'image/png'
  ));
}

function u8ToB64(u8) {
  let s = '';
  const CH = 0x8000;
  for (let i = 0; i < u8.length; i += CH) {
    s += String.fromCharCode.apply(null, u8.subarray(i, Math.min(i + CH, u8.length)));
  }
  return btoa(s);
}

// 分块写入设备（单条命令 ≤90KB，避免 Android 命令行长度限制）
async function uploadB64(u8, name, onProg) {
  const path = `${UPDIR}/${name}`;
  await execCmd(`rm -f '${path}'`);
  const b64 = u8ToB64(u8);
  const CH = 90000;
  for (let i = 0; i < b64.length; i += CH) {
    await execCmd(`printf '%s' '${b64.slice(i, i + CH)}' >> '${path}'`);
    if (onProg) onProg(Math.min(100, Math.round(((i + CH) * 100) / b64.length)));
  }
}

async function guardApi() {
  if (!detectApi()) {
    toast('未检测到管理器 API，请在管理器内打开 WebUI', true);
    return false;
  }
  return true;
}

function pad4(n) { return String(n).padStart(4, '0'); }

// 自定义指纹样式: 1 张图替换红魔模板的 finger_image_* 槽位
async function customStyle() {
  toast('请选择图片（建议方形透明底 PNG/JPG）', false);
  const picked = pickFiles(false, 'image/*'); // 必须同步触发，保持 WebView 用户手势
  if (!(await guardApi())) return;
  try {
    const files = await picked;
    if (!files.length) return;
    if (files[0].size === 0) { toast('文件为空', true); return; }
    const im = await loadImg(files[0]);
    toast('处理图片...', false);
    const png = await drawScaled(im, 256, 256, null);
    await uploadB64(png, 'style.b64', (p) => toast('上传中 ' + p + '%', false));
    toast('构建自定义皮肤...', false);
    const r = await sh('custom style');
    toast((r.stdout || r.stderr || '执行失败').trim(), !r.ok);
    await render();
  } catch (e) { toast('失败: ' + e.message + '（请选择 PNG/JPG/WebP 图片）', true); }
}

// 自定义指纹特效: N 张帧图循环填充星光模板的 26 帧序列
async function customEffect() {
  toast('请按播放顺序选择帧图（≤26 张，PNG/JPG）', false);
  const picked = pickFiles(true, 'image/*'); // 必须同步触发
  if (!(await guardApi())) return;
  try {
    const files = await picked;
    if (!files.length) return;
    if (files.some(f => f.size === 0)) { toast('存在空文件', true); return; }
    if (files.length > 26) { toast('帧数超过 26 张上限，请分批删除多余的帧图后重新选择', true); return; }
    const im0 = await loadImg(files[0]);
    const cap = 360;
    const r0 = Math.min(1, cap / Math.max(im0.width, im0.height));
    const w = Math.max(2, Math.round(im0.width * r0 / 2) * 2);
    const h = Math.max(2, Math.round(im0.height * r0 / 2) * 2);
    const use = files;
    for (let i = 0; i < use.length; i++) {
      const im = await loadImg(use[i]);
      const png = await drawScaled(im, w, h, null);
      await uploadB64(png, `effect_${pad4(i)}.b64`, (p) => toast(`上传第 ${i + 1}/${use.length} 帧 ${p}%`, false));
    }
    toast('构建自定义特效...', false);
    const r = await sh('custom effect');
    toast((r.stdout || r.stderr || '执行失败').trim(), !r.ok);
    await render();
  } catch (e) { toast('失败: ' + e.message + '（请选择 PNG/JPG/WebP 图片）', true); }
}

// 校验 MP4: ftyp 容器头 + moov 媒体盒存在（首尾各 2MB 范围内），拦截截断/损坏/改名文件
function hasTag(u8, tag) {
  const t = tag.charCodeAt(0), c0 = tag.charCodeAt(1), c2 = tag.charCodeAt(2), c3 = tag.charCodeAt(3);
  for (let i = 0; i <= u8.length - 4; i++) {
    if (u8[i] === t && u8[i + 1] === c0 && u8[i + 2] === c2 && u8[i + 3] === c3) return true;
  }
  return false;
}
async function isMp4(f) {
  const head = new Uint8Array(await f.slice(0, 12).arrayBuffer());
  if (head.length < 12) return false;
  const tag = String.fromCharCode(head[4], head[5], head[6], head[7]);
  if (tag !== 'ftyp') return false;
  const front = new Uint8Array(await f.slice(0, Math.min(f.size, 2 * 1024 * 1024)).arrayBuffer());
  if (hasTag(front, 'moov')) return true;
  const back = new Uint8Array(await f.slice(Math.max(0, f.size - 2 * 1024 * 1024)).arrayBuffer());
  return hasTag(back, 'moov');
}

// 自定义充电动画: 替换猫羽雫 overlay 内置 mp4（H.264/H.265 均可，播放能力取决于设备解码器）
async function customCharge() {
  toast('请选择竖屏 MP4 视频（H.264/H.265 均可，≤40MB）', false);
  const picked = pickFiles(false, 'video/mp4,video/*'); // 必须同步触发
  if (!(await guardApi())) return;
  try {
    const files = await picked;
    if (!files.length) return;
    const f = files[0];
    if (f.size > 40 * 1024 * 1024) { toast('视频超过 40MB，上传会很慢，请压缩后再试', true); return; }
    if (f.size < 1024) { toast('文件为空或过小', true); return; }
    if (!(await isMp4(f))) { toast('不是有效的 MP4 视频（需标准 MP4 容器且完整，H.264/H.265 编码均可）', true); return; }
    toast('读取视频...', false);
    const u8 = new Uint8Array(await f.arrayBuffer());
    await uploadB64(u8, 'charge.b64', (p) => toast('上传中 ' + p + '%', false));
    toast('构建自定义动画...', false);
    const r = await sh('custom charge');
    toast((r.stdout || r.stderr || '执行失败').trim(), !r.ok);
    await render();
  } catch (e) { toast('失败: ' + e.message, true); }
}

// 自定义开机动画: N 张帧图组装 bootanimation.zip（第一张图的尺寸=动画分辨率，30fps）
// v1.9.42 自定义音效: 5 类独立上传, 复用 uploadB64 + apply.sh sound upload
const SOUND_TYPES = {
  charging: '充电音',
  disconnect: '断开音',
  lock: '锁屏音',
  lowbattery: '低电量音',
  boot: '开机音',
};

async function uploadSound(type) {
  const label = SOUND_TYPES[type];
  if (!label) return;
  toast(`请选择${label}文件（OGG / MP3 / M4A，≤512KB）`, false);
  const picked = pickFiles(false, 'audio/*'); // 必须同步触发，保持 WebView 用户手势
  if (!(await guardApi())) return;
  try {
    const files = await picked;
    if (!files.length) return;
    const f = files[0];
    if (f.size === 0) { toast('文件为空', true); return; }
    if (f.size > 524288) { toast('文件超过 512KB，请先压缩', true); return; }
    const u8 = new Uint8Array(await f.arrayBuffer());
    await uploadB64(u8, `sound_${type}.b64`, (p) => toast('上传中 ' + p + '%', false));
    toast('替换音效...', false);
    const r = await sh(`sound upload ${type} sound_${type}.b64`);
    toast((r.stdout || r.stderr || '执行失败').trim(), !r.ok);
    await render();
  } catch (e) { toast('失败: ' + e.message, true); }
}

async function customBoot() {
  toast('请按播放顺序选择帧图（≤120 张，第一张决定分辨率）', false);
  const picked = pickFiles(true, 'image/*'); // 必须同步触发
  if (!(await guardApi())) return;
  try {
    const files = await picked;
    if (!files.length) return;
    if (files.some(f => f.size === 0)) { toast('存在空文件', true); return; }
    if (files.length > 120) { toast('帧数过多(上限120帧)', true); return; }
    const im0 = await loadImg(files[0]);
    const cap = 1080;
    const r0 = Math.min(1, cap / Math.max(im0.width, im0.height));
    const w = Math.max(2, Math.round(im0.width * r0 / 2) * 2);
    const h = Math.max(2, Math.round(im0.height * r0 / 2) * 2);
    for (let i = 0; i < files.length; i++) {
      const im = await loadImg(files[i]);
      const png = await drawScaled(im, w, h, '#000000');
      await uploadB64(png, `boot_${pad4(i + 1)}.b64`, (p) => toast(`上传第 ${i + 1}/${files.length} 帧 ${p}%`, false));
    }
    toast('构建自定义开机动画...', false);
    const r = await sh(`custom boot ${w} ${h} 30`);
    toast((r.stdout || r.stderr || '执行失败').trim(), !r.ok);
    await render();
  } catch (e) { toast('失败: ' + e.message + '（请选择 PNG/JPG/WebP 图片）', true); }
}

bootRender();

// ===== 主题切换: 跟随系统(默认)/浅色/深色, localStorage 记忆 =====
const THEME_LABELS = { auto: '跟随系统', light: '浅色', dark: '深色' };
function applyTheme(t) {
  document.documentElement.setAttribute('data-theme', t);
  const btn = document.getElementById('themeBtn');
  if (btn) btn.textContent = THEME_LABELS[t] || THEME_LABELS.auto;
}
(function initTheme() {
  let t = 'auto';
  try { t = localStorage.getItem('am_theme') || 'auto'; } catch (e) { /* 无痕模式 */ }
  applyTheme(['auto','light','dark'].includes(t) ? t : 'auto');
  const btn = document.getElementById('themeBtn');
  if (btn) btn.onclick = () => {
    const order = ['auto', 'light', 'dark'];
    const cur = document.documentElement.getAttribute('data-theme') || 'auto';
    const next = order[(order.indexOf(cur) + 1) % 3];
    try { localStorage.setItem('am_theme', next); } catch (e) { /* 忽略 */ }
    applyTheme(next);
  };
  // 挂载状态: 打开即检测(只显示红/绿), 日志默认收起且不持久化
  refreshMountStatus();
  const lt = document.getElementById('logToggle');
  if (lt) lt.onclick = () => {
    const w = document.getElementById('mntLogWrap');
    if (w) w.hidden = !w.hidden;
  };
  const lc = document.getElementById('logCopy');
  if (lc) lc.onclick = async () => {
    const t = (document.getElementById('mntLog') || {}).textContent || '';
    try {
      await navigator.clipboard.writeText(t);
      toast('日志已复制');
    } catch (e) {
      const ta = document.createElement('textarea');
      ta.value = t;
      ta.style.position = 'fixed';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      try { document.execCommand('copy'); toast('日志已复制'); }
      catch (e2) { toast('复制失败，请手动选择文本', true); }
      ta.remove();
    }
  };
  // 日志开关
  const lb = document.getElementById('logBtn');
  if (lb) lb.onclick = async () => {
    if (!detectApi()) { toast('未检测到管理器 API，无法修改日志开关', true); return; }
    const next = lb.textContent.includes('开') ? 'off' : 'on';
    busy(true);
    try {
      const r = await sh('logctl ' + next);
      const out = (r.stdout || '执行失败').trim();
      toast(out, !r.ok);
      if (r.ok) lb.textContent = '日志: ' + (next === 'on' ? '开' : '关');
    } catch (e) {
      toast('执行失败: ' + e.message, true);
    }
    busy(false);
  };
  // 底部外链：有 root API 时用 am start 唤起系统浏览器；无 API（外部浏览器预览）时走默认跳转
  document.querySelectorAll('.site-link').forEach((a) => {
    a.addEventListener('click', (e) => {
      if (!detectApi()) return;
      e.preventDefault();
      const url = a.href;
      execCmd(`am start --user 0 -a android.intent.action.VIEW -d '${url}'`)
        .then((r) => { if (!r.ok) window.open(url, '_blank'); })
        .catch(() => window.open(url, '_blank'));
    });
  });
})();
