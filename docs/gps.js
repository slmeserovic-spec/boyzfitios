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
  function announce(text) {
    if (muted) return;
    window.chime?.(); setTimeout(() => say(text), 700);
  }
  setInterval(() => {
    const n = phase();
    if (state !== 1 || (document.hidden && !card) || n === cue) return;
    cue = n;
    if (!muted) window.chime?.(n % 2 === 1 && n !== 2 * plan[2] - 1); // yalnızca ses: koşuda tiz, yürüyüşte pes
  }, 500);
  // Sayfa kapanırsa koşu kaybolmasın
  function keep() {
    savedAt = Date.now();
    try { state ? localStorage.setItem(KEY, JSON.stringify({ meters, ms: banked + (state === 1 ? Date.now() - since : 0), segments, laps, plan, run: state === 1, at: Date.now() })) : localStorage.removeItem(KEY); } catch (e) {}
  }
  try {
    const o = JSON.parse(localStorage.getItem(KEY));
    if (o) {
      state = 2; meters = o.meters; banked = o.ms; segments = o.segments; laps = o.laps || []; plan = o.plan || plan;
      // iPhone kilitliyken sayfayı kapatmışsa koşu sürüyordu: aradaki süreyi de say
      if (o.run && Date.now() - o.at < 3 * 3600e3) { state = 1; since = lastSeen = o.at; last = segments.at(-1)?.at(-1) || null; lastAt = o.ms / 1000; slept = true; }
      cue = phase();
    }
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
  // iPhone kilitliyken konum vermez: süre saatten sayılır, mesafe iki konum arasındaki düz çizgidir
  const FAST = 7; // m/sn; bundan hızlısı koşu değildir
  function bridge(now, p) {
    const was = slept; slept = false; // ekran açıkken GPS'in gecikmesi buna girmez
    const away = (now - lastSeen) / 1000;
    if (!was || state !== 1 || !lastSeen || away * 1000 < GAP) return;
    if (last && dist(last, p) / away > FAST) { last = null; segments.push([]); }
    window.toast?.(`Ekran kapalıyken ${Math.floor(away / 60)} dk ${Math.floor(away % 60)} sn sayıldı, mesafe yaklaşık`);
  }
  function seen(g) {
    const now = Date.now(), p = [g.coords.latitude, g.coords.longitude];
    denied = false;
    if (g.coords.accuracy > 25) { here ??= p; if (!slept) lastSeen = now; return; } // dönüşte iyi konumu bekle
    bridge(now, p); lastSeen = now;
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
  // Kilit ekranı: iPhone web sayfasına canlı bildirim vermez, ama ses çalan sayfanın kartını gösterir.
  // Sessiz bir ses çalıp kartın başlığına süre, km, tempo ve kaloriyi yazar.
  // Bu ses başka uygulamadaki müziği keser; o yüzden ancak kullanıcı açarsa çalar.
  let silent = null, card = false, yielded = false; // yielded: kullanıcı şarkı açtı, bu koşuda geri alma
  const mix = on => { try { navigator.audioSession.type = on ? 'ambient' : 'playback'; } catch (e) {} };
  mix(true);
  function silence() {
    const n = 8000 * 30, b = new DataView(new ArrayBuffer(44 + n)), w = (at, t) => [...t].forEach((c, i) => b.setUint8(at + i, c.charCodeAt(0)));
    w(0, 'RIFF'); b.setUint32(4, 36 + n, true); w(8, 'WAVEfmt '); b.setUint32(16, 16, true); b.setUint16(20, 1, true); b.setUint16(22, 1, true);
    b.setUint32(24, 8000, true); b.setUint32(28, 8000, true); b.setUint16(32, 1, true); b.setUint16(34, 8, true); w(36, 'data'); b.setUint32(40, n, true);
    new Uint8Array(b.buffer, 44).fill(128);
    const a = new Audio(URL.createObjectURL(new Blob([b.buffer], { type: 'audio/wav' })));
    a.loop = true;
    a.addEventListener('pause', () => { if (card && state === 1) { yielded = true; mix(true); navigator.mediaSession.metadata = null; } });
    return a;
  }
  function showCard() {
    if (!('mediaSession' in navigator)) return;
    if (!card || state !== 1 || yielded) {
      mix(true);
      if (silent && !silent.paused) silent.pause();
      navigator.mediaSession.metadata = null;
      return;
    }
    mix(false);
    silent ??= silence();
    if (silent.paused) silent.play().catch(() => {});
    for (const k of ['play', 'pause']) try { navigator.mediaSession.setActionHandler(k, () => silent.play().catch(() => {})); } catch (e) {}
    drawCard();
  }
  function drawCard() {
    if (!card || yielded || state !== 1 || !('mediaSession' in navigator)) return;
    const s = seconds(), old = Date.now() - lastSeen > GAP, at = old ? Math.floor((banked + lastSeen - since) / 1000) : s; // konum gelmiyorsa son ölçüm
    navigator.mediaSession.metadata = new MediaMetadata({
      title: `${clock(s)}   ${km(meters)} km`,
      artist: `${old ? 'Son ölçüm: ' : ''}Tempo ${pace(at, meters)} /km   ${kcal({ ...live, sec: at, m: meters, km: laps })} kcal`,
      album: 'BoyzFit', artwork: [{ src: './ikon-512.png', sizes: '512x512', type: 'image/png' }] });
  }
  setInterval(drawCard, 1000);
  document.addEventListener('pointerup', () => { if (state === 1 && card && !yielded && (!silent || silent.paused)) showCard(); });
  let watch = null;
  function listen() {
    if (!navigator.geolocation) { denied = true; return; }
    if (watch !== null) navigator.geolocation.clearWatch(watch);
    watch = navigator.geolocation.watchPosition(seen, e => { if (e.code === 1) denied = true; }, { enableHighAccuracy: true, maximumAge: 0 });
  }
  listen();
  if (state === 1) awake(true);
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
  // iPhone tarayıcı deposunu silebilir ya da son yazılanı kaçırabilir: her kaydın bir eşi IndexedDB'de durur
  const KEEP = ['bf_prefs', 'bf_runs'];
  const db = new Promise((ok, no) => {
    const q = indexedDB.open('boyzfit', 1);
    q.onupgradeneeded = () => q.result.createObjectStore('kayit');
    q.onsuccess = () => ok(q.result); q.onerror = () => no(q.error);
  });
  db.catch(() => {});
  const spare = (k, v, at) => db.then(d => { d.transaction('kayit', 'readwrite').objectStore('kayit').put({ v, at }, k); }).catch(() => {});
  function put(k, v) {
    const at = Date.now();
    spare(k, v, at);
    try { localStorage.setItem(k, v); localStorage.setItem(k + '_at', at); return true; } catch (e) { return false; }
  }
  // Açılışta: yedek daha yeniyse onu geri koy, yedek yoksa oluştur
  db.then(d => Promise.all(KEEP.map(k => new Promise(ok => {
    const q = d.transaction('kayit').objectStore('kayit').get(k);
    q.onerror = () => ok(false);
    q.onsuccess = () => {
      const here = localStorage.getItem(k), at = +localStorage.getItem(k + '_at') || 0, b = q.result;
      if (b && (here === null || b.at > at)) { try { localStorage.setItem(k, b.v); localStorage.setItem(k + '_at', b.at); ok(b.v !== here); } catch (e) { ok(false); } return; }
      if (here !== null && (!b || b.at < at)) spare(k, here, at || 1);
      ok(false);
    };
  })))).then(r => { if (r.includes(true)) { keep(); location.reload(); } }).catch(() => {});
  navigator.storage?.persist?.().catch(() => {});

  window.BoyzNative = {
    web: true,
    get: k => localStorage.getItem(k) ?? 'null',
    put,
    poll,
    card(on) { card = on; yielded = false; showCard(); },
    mute(on) { muted = on; if (on) try { speechSynthesis.cancel(); } catch (e) {} },
    plan(run, walk, reps) { if (state === 0) plan = run > 0 && walk > 0 ? [run, walk, reps] : [0, 0, 0]; },
    toggle() {
      window.readySound?.();
      if (state === 1) { banked += Date.now() - since; state = 2; awake(false); keep(); showCard(); return 'ok'; }
      if (denied) { listen(); return 'izin'; }
      if (state === 0) say(' '); // iPhone konuşmaya ilk kez dokunuşla izin verir
      segments.push([]); last = null; since = lastSeen = Date.now(); state = 1;
      awake(true); keep(); showCard();
      return 'ok';
    },
    finish(seg, pt) {
      if (state === 1) { banked += Date.now() - since; state = 2; }
      const r = poll(seg, pt);
      yielded = false; state = meters = banked = 0; segments = []; laps = []; plan = [0, 0, 0]; cue = -1; last = null;
      awake(false); keep(); showCard();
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
