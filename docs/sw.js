// İnternet yokken de açılsın. Harita parçaları saklanmaz.
const C = 'boyzfit-1798564609391', FILES = ["./font0.woff2","./font1.woff2","./font2.woff2","./font3.woff2","./font4.woff2","./font5.woff2","./font6.woff2","./font7.woff2","./font8.woff2","./font9.woff2","./fonts.css","./gps.js","./ikon-180.png","./ikon-512.png","./ikon.svg","./index.html","./leaflet.css","./leaflet.js","./logo.svg","./manifest.webmanifest","./"];
self.addEventListener('install', e => e.waitUntil(caches.open(C).then(c => c.addAll(FILES)).then(() => self.skipWaiting())));
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(k => Promise.all(k.filter(x => x.startsWith('boyzfit-') && x !== C).map(x => caches.delete(x)))).then(() => self.clients.claim())));
self.addEventListener('fetch', e => {
  if (e.request.method !== 'GET' || new URL(e.request.url).origin !== location.origin) return;
  e.respondWith(fetch(e.request).then(r => { if (r.ok) { const k = r.clone(); caches.open(C).then(c => c.put(e.request, k)); } return r; }).catch(() => caches.match(e.request, { ignoreSearch: true })));
});
