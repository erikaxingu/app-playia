const CACHE='playia-v30';
const ARCHIVOS=['tarjeta-2027-appia.png','./','index.html','manifest.json','logo-playia.png?v=1','icono-64.png?v=1','icono-180.png?v=1','icono-192.png?v=1','icono-512.png?v=1'];
self.addEventListener('install',e=>{e.waitUntil(caches.open(CACHE).then(c=>c.addAll(ARCHIVOS)).catch(()=>{}).then(()=>self.skipWaiting()))});
self.addEventListener('activate',e=>{e.waitUntil(caches.keys().then(ks=>Promise.all(ks.filter(k=>k!==CACHE).map(k=>caches.delete(k)))).then(()=>self.clients.claim()))});
self.addEventListener('fetch',e=>{if(e.request.method!=='GET')return;
  e.respondWith(fetch(e.request).then(r=>{const copia=r.clone();
    caches.open(CACHE).then(c=>c.put(e.request,copia)).catch(()=>{});return r})
    .catch(()=>caches.match(e.request)))});

// ===== Alertas de turno (push con la app cerrada) =====
self.addEventListener('push',e=>{
  let datos={};
  try{datos=e.data?e.data.json():{}}catch(x){datos={}}
  const titulo=datos.titulo||'¡Tu turno en PlayIA!';
  const cuerpo=datos.cuerpo||'Te toca jugar. Entra a tu sala.';
  const url=datos.url||'./';
  const tag=datos.tag||('playia-'+(datos.codigo||'sala')+'-'+(datos.juego||'turno'));
  e.waitUntil(self.registration.showNotification(titulo,{
    body:cuerpo,
    icon:'icono-192.png?v=1',
    badge:'icono-64.png?v=1',
    tag,
    renotify:true,
    vibrate:[140,70,140],
    data:{url,codigo:datos.codigo||null,juego:datos.juego||null}
  }));
});
self.addEventListener('notificationclick',e=>{
  e.notification.close();
  const datos=e.notification.data||{};
  const url=datos.url||'./';
  e.waitUntil((async()=>{
    const clientes=await self.clients.matchAll({type:'window',includeUncontrolled:true});
    for(const c of clientes){
      if(new URL(c.url).origin===self.location.origin){
        c.postMessage({tipo:'abrir-sala',codigo:datos.codigo,juego:datos.juego});
        return c.focus();
      }
    }
    return self.clients.openWindow(url);
  })());
});
self.addEventListener('pushsubscriptionchange',e=>{
  // Si el navegador renueva la suscripción, se re-suscribe con la misma
  // clave; la app vuelve a guardarla asociada a la jugadora al abrir la sala.
  const opciones=e.oldSubscription&&e.oldSubscription.options;
  if(!opciones)return;
  e.waitUntil(self.registration.pushManager.subscribe(opciones).catch(()=>{}));
});
