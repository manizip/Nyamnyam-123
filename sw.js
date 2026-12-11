// 냠냠 알러지 노트 — 홈 화면 앱용 서비스 워커
// 항상 인터넷에서 새 파일을 먼저 받아오고, 끊겼을 때만 저장해 둔 화면을 보여줘요.
const CACHE = 'nyamnyam-v1';
const SHELL = ['./', './index.html', './config.js', './foods.js', './manifest.json', './icon-192.png', './icon-512.png', './icon.svg'];
self.addEventListener('install', e => { e.waitUntil(caches.open(CACHE).then(c => c.addAll(SHELL)).catch(() => {})); self.skipWaiting(); });
self.addEventListener('activate', e => { e.waitUntil(caches.keys().then(ks => Promise.all(ks.filter(k => k !== CACHE).map(k => caches.delete(k))))); self.clients.claim(); });
self.addEventListener('fetch', e => {
  const u = new URL(e.request.url);
  if (e.request.method !== 'GET' || u.origin !== location.origin) return;
  e.respondWith(fetch(e.request).then(r => { const c = r.clone(); caches.open(CACHE).then(x => x.put(e.request, c)); return r; })
    .catch(() => caches.match(e.request).then(m => m || caches.match('./index.html'))));
});
