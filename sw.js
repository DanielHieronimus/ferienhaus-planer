// Ferienhaus-Planer: App-Hülle offline verfügbar halten. Kartendaten und Suchen kommen immer frisch aus dem Netz.
const CACHE='ferienhaus-v6';
const SHELL=['./','index.html','manifest.webmanifest','icon-192.png','icon-512.png','apple-touch-icon.png','logo.svg',
  'https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.min.js','https://cdnjs.cloudflare.com/ajax/libs/leaflet/1.9.4/leaflet.min.css'];
self.addEventListener('install',e=>{e.waitUntil(caches.open(CACHE).then(c=>c.addAll(SHELL)).then(()=>self.skipWaiting()))});
self.addEventListener('activate',e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!==CACHE).map(k=>caches.delete(k)))).then(()=>self.clients.claim()))});
self.addEventListener('fetch',e=>{const u=new URL(e.request.url);
  if(e.request.method!=='GET')return;
  const shell=u.origin===location.origin||u.hostname==='cdnjs.cloudflare.com'||u.hostname==='cdn.jsdelivr.net';
  if(!shell)return; // APIs und Kacheln nicht anfassen
  // erst Netz (neueste Version), bei Funkloch aus dem Speicher
  e.respondWith(fetch(e.request).then(r=>{const cp=r.clone();caches.open(CACHE).then(c=>c.put(e.request,cp));return r}).catch(()=>caches.match(e.request,{ignoreSearch:true})))});

// Push-Benachrichtigungen (neue Aufgabe, Aufgabe erledigt)
self.addEventListener('push',e=>{let d={};try{d=e.data.json()}catch{d={title:'Ferienhaus-Planer',body:e.data?e.data.text():''}}
  e.waitUntil(self.registration.showNotification(d.title||'Ferienhaus-Planer',{body:d.body||'',icon:'icon-192.png',badge:'icon-192.png',data:{url:d.url||'./'},tag:d.url||undefined,renotify:true}))});
self.addEventListener('notificationclick',e=>{e.notification.close();const url=e.notification.data?.url||'./';
  e.waitUntil(clients.matchAll({type:'window',includeUncontrolled:true}).then(cs=>{const c=cs[0];if(c){c.focus();return c.navigate(url).catch(()=>{})}return clients.openWindow(url)}))});
