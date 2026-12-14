// 결제 알림을 받아서 화면에 띄우는 서비스 워커 (앱이 꺼져 있어도 동작).
// 앱 파일도 기기에 저장해서 다음부터 빨리 열려요.
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

const CACHE = 'gagyebu-app-v1';

// 화면 엔진·글꼴(gstatic): 주소에 버전이 들어 있어서 한 번 받으면 바뀌지 않아요 → 저장본 먼저
async function cacheFirst(req) {
  const c = await caches.open(CACHE);
  const hit = await c.match(req);
  if (hit) return hit;
  const res = await fetch(req);
  if (res.ok || res.type === 'opaque') c.put(req, res.clone());
  return res;
}

// 앱 파일: 새 버전을 먼저 받아 보되, 2초 안에 안 오면 저장본으로 열어요
// (엔진과 앱 본체 버전이 어긋나지 않게 늘 새 것을 우선해요)
async function networkWithTimeout(e, ms) {
  const c = await caches.open(CACHE);
  const fresh = fetch(e.request).then((res) => {
    if (res.ok) c.put(e.request, res.clone());
    return res;
  });
  const hit = await c.match(e.request);
  if (!hit) return fresh;
  e.waitUntil(fresh.catch(() => {}));
  const timer = new Promise((r) => setTimeout(() => r(hit), ms));
  return Promise.race([fresh.catch(() => hit), timer]);
}

// 첫 화면(index.html 등): 새로 받아 보고, 안 되면 저장본
async function networkFirst(req) {
  const c = await caches.open(CACHE);
  try {
    const res = await fetch(req);
    if (res.ok) c.put(req, res.clone());
    return res;
  } catch (err) {
    const hit = await c.match(req);
    if (hit) return hit;
    throw err;
  }
}

self.addEventListener('fetch', (e) => {
  const req = e.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.hostname === 'www.gstatic.com' || url.hostname === 'fonts.gstatic.com') {
    e.respondWith(cacheFirst(req));
    return;
  }
  // 가계부 서버(Supabase) 등 다른 곳은 저장하지 않아요
  if (url.origin !== self.location.origin) return;
  const path = url.pathname;
  if (path.endsWith('/push_sw.js')) return;
  if (req.mode === 'navigate' || path.endsWith('/') || path.endsWith('index.html') ||
      path.endsWith('flutter_bootstrap.js') || path.endsWith('manifest.json') || path.endsWith('version.json')) {
    e.respondWith(networkFirst(req));
    return;
  }
  e.respondWith(networkWithTimeout(e, 2000));
});

self.addEventListener('push', (e) => {
  let d = {};
  try {
    d = e.data ? e.data.json() : {};
  } catch (_) {
    d = { body: e.data ? e.data.text() : '' };
  }
  e.waitUntil(
    self.registration.showNotification(d.title || '나의 가계부', {
      body: d.body || '',
      tag: d.tag,
      icon: 'icons/Icon-192.png',
      badge: 'icons/Icon-192.png',
      data: { url: self.registration.scope },
    }),
  );
});

// 알림을 누르면 앱을 열어요 (이미 열려 있으면 그 창으로).
self.addEventListener('notificationclick', (e) => {
  e.notification.close();
  const url = (e.notification.data && e.notification.data.url) || self.registration.scope;
  e.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((ws) => {
      for (const w of ws) if ('focus' in w) return w.focus();
      return self.clients.openWindow(url);
    }),
  );
});
