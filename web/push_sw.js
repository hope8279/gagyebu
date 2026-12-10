// 결제 알림을 받아서 화면에 띄우는 서비스 워커 (앱이 꺼져 있어도 동작).
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()));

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
