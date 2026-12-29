// Web sürümünde Android servisinin yerini tutar: GPS, kayıt, ses ve paylaşım tarayıcıdan.
// Arayüzle konuştuğu işlevler MainActivity.kt içindeki Bridge ile aynı.
(() => {
  const KEY = 'bf_live', GAP = 20000;
  let state = 0, meters = 0, banked = 0, since = 0, segments = [], last = null, here = null, denied = false, lastSeen = 0, lock = null, savedAt = 0, slept = document.hidden, laps = [], lastAt = 0, plan = [0, 0, 0], cue = -1, muted = false;

  const seconds = () => Math.floor((banked + (state === 1 ? Date.now() - since : 0)) / 1000);
  const dist = (a, b) => { // metre
    const r = Math.PI / 180, x = (b[1] - a[1]) * r * Math.cos((a[0] + b[0]) / 2 * r), y = (b[0] - a[0]) * r;
    return Math.hypot(x, y) * 6371008.8;
  };
  // Çift koş, tek yürü, sonuncusu bitiş; plan yoksa -1
  function phase() {
    const [run, walk, reps] = plan, s = seconds(), c = run + walk;
    return !reps ? -1 : s >= reps * c - walk ? 2 * reps - 1 : 2 * Math.floor(s / c) + (s % c >= run ? 1 : 0);
  }
  const spoken = s => [s >= 60 && `${Math.floor(s / 60)} dakika`, s % 60 > 0 && `${s % 60} saniye`].filter(Boolean).join(' ');
  function announce(text, low) {
    if (muted) return;
    window.chime?.(low); setTimeout(() => say(text), 700);
  }
  setInterval(() => {
    const n = phase();
    if (state !== 1 || document.hidden || n === cue) return;
    cue = n;
    if (n === 2 * plan[2] - 1) announce('Aralıklar bitti. Eline sağlık.');
    else if (n % 2) announce(`Yürü. ${spoken(plan[1])}.`, true);
    else announce(`Koş. ${spoken(plan[0])}.`);
  }, 500);
  // Sayfa kapanırsa koşu kaybolmasın
  function keep() {
    savedAt = Date.now();
    try { state ? localStorage.setItem(KEY, JSON.stringify({ meters, ms: banked + (state === 1 ? Date.now() - since : 0), segments, laps, plan })) : localStorage.removeItem(KEY); } catch (e) {}
  }
  try {
    const o = JSON.parse(localStorage.getItem(KEY));
    if (o) { state = 2; meters = o.meters; banked = o.ms; segments = o.segments; laps = o.laps || []; plan = o.plan || plan; cue = phase(); }
  } catch (e) {}

  async function awake(on) { // koşarken ekran kapanmasın
    try {
      if (on && !lock && !document.hidden) { lock = await navigator.wakeLock.request('screen'); lock.addEventListener('release', () => { lock = null; }); }
      if (!on && lock) { const l = lock; lock = null; await l.release(); }
    } catch (e) {}
  }
  function say(text) {
    try { const u = new SpeechSynthesisUtterance(text); u.lang = 'tr-TR'; speechSynthesis.speak(u); } catch (e) {}
  }
  // iPhone arka planda konum vermez: aradaki süreyi sayma, rotayı düz çizgiyle birleştirme
  function skipGap(now) {
    const was = slept; slept = false; // ekran açıkken GPS'in gecikmesi buna girmez
    if (!was || state !== 1 || !lastSeen || now - lastSeen < GAP) return;
    since += now - Math.max(lastSeen, since);
    last = null; segments.push([]);
    window.toast?.('Ekran kapalıyken kayıt durdu, devam ediyor');
  }
  function seen(g) {
    const now = Date.now(), p = [g.coords.latitude, g.coords.longitude];
    denied = false;
    skipGap(now); lastSeen = now;
    if (g.coords.accuracy > 25) { here ??= p; return; }
    here = p;
    if (state !== 1) return;
    const d = last ? dist(last, p) : 0;
    if (last && d < 4) return; // dururken titreyen konumu sayma
    const before = Math.floor(meters / 1000);
    const from = meters, at = (banked + now - since) / 1000;
    meters += d; last = p;
    while (d > 0 && meters >= 1000 * (laps.length + 1)) laps.push(Math.round((lastAt + (at - lastAt) * (1000 * (laps.length + 1) - from) / d) * 10) / 10);
    lastAt = at; segments.at(-1).push(p);
    const n = Math.floor(meters / 1000);
    if (n > before) {
      const pace = Math.floor(seconds() / (meters / 1000));
      announce(`${n} kilometre. Tempo ${Math.floor(pace / 60)} dakika ${pace % 60} saniye.`);
    }
    if (now - savedAt > 5000) keep();
  }
  let watch = null;
  function listen() {
    if (!navigator.geolocation) { denied = true; return; }
    if (watch !== null) navigator.geolocation.clearWatch(watch);
    watch = navigator.geolocation.watchPosition(seen, e => { if (e.code === 1) denied = true; }, { enableHighAccuracy: true, maximumAge: 0 });
  }
  listen();
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) { slept = true; keep(); return; }
    listen();
    if (state === 1) awake(true);
  });
  addEventListener('pagehide', keep);

  const file = (data, name) => {
    const bin = atob(data.split(',')[1]), a = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) a[i] = bin.charCodeAt(i);
    return new File([a], name, { type: 'image/png' });
  };
  function poll(seg, pt) {
    const n = segments.slice(seg).map((s, i) => i ? s : s.slice(pt));
    return JSON.stringify({ st: state, sec: seconds(), m: meters, si: seg, n, k: laps, p: plan, ...(here ? { here } : {}) });
  }
  window.BoyzNative = {
    web: true,
    get: k => localStorage.getItem(k) ?? 'null',
    put: (k, v) => localStorage.setItem(k, v),
    poll,
    mute(on) { muted = on; if (on) try { speechSynthesis.cancel(); } catch (e) {} },
    plan(run, walk, reps) { if (state === 0) plan = run > 0 && walk > 0 ? [run, walk, reps] : [0, 0, 0]; },
    toggle() {
      window.readySound?.();
      if (state === 1) { banked += Date.now() - since; state = 2; awake(false); keep(); return 'ok'; }
      if (denied) { listen(); return 'izin'; }
      if (state === 0) say(' '); // iPhone konuşmaya ilk kez dokunuşla izin verir
      segments.push([]); last = null; since = lastSeen = Date.now(); state = 1;
      awake(true); keep();
      return 'ok';
    },
    finish(seg, pt) {
      if (state === 1) { banked += Date.now() - since; state = 2; }
      const r = poll(seg, pt);
      state = meters = banked = 0; segments = []; laps = []; plan = [0, 0, 0]; cue = -1; last = null;
      awake(false); keep();
      return r;
    },
    savePng() { return false; },
    share(data, name) {
      const f = file(data, name);
      if (navigator.canShare?.({ files: [f] })) { navigator.share({ files: [f] }).catch(() => {}); return; }
      const a = document.createElement('a'), u = URL.createObjectURL(f);
      a.href = u; a.download = name; a.click(); setTimeout(() => URL.revokeObjectURL(u), 5000);
    },
  };
  if ('serviceWorker' in navigator && location.hostname !== 'localhost') navigator.serviceWorker.register('./sw.js').catch(() => {});
})();
