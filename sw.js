self.addEventListener("install",event=>{self.skipWaiting();});
self.addEventListener("activate",event=>{event.waitUntil(self.clients.claim());});

self.addEventListener("push",event=>{
 let payload={};
 try{
  const incoming=event.data?event.data.json():{};
  payload=typeof incoming.data==="string"?JSON.parse(incoming.data):incoming;
 }catch(_error){payload={title:"ShopLink Nigeria",body:"You have a new ShopLink update.",url:"/notifications.html"};}
 const title=payload.title||"ShopLink Nigeria";
 const options={
  body:payload.body||"You have a new ShopLink update.",
  icon:"/assets/shoplink-logo.svg",
  badge:"/assets/shoplink-logo.svg",
  tag:payload.tag||"shoplink-update",
  renotify:false,
  data:{url:payload.url||"/notifications.html"}
 };
 event.waitUntil(self.registration.showNotification(title,options));
});

self.addEventListener("notificationclick",event=>{
 event.notification.close();
 const requested=event.notification.data&&event.notification.data.url?event.notification.data.url:"/notifications.html";
 let target="/notifications.html";
 try{const parsed=new URL(requested,self.location.origin);if(parsed.origin===self.location.origin)target=parsed.href;}catch(_error){}
 event.waitUntil((async()=>{
  const windows=await self.clients.matchAll({type:"window",includeUncontrolled:true});
  for(const client of windows){if(new URL(client.url).origin===self.location.origin){await client.navigate(target);return client.focus();}}
  if(self.clients.openWindow)return self.clients.openWindow(target);
 })());
});
