'use strict';
// The deployment tool binds one copy to one node and its full inbound set.
const {createHash}=require('node:crypto');
const pin='__NODE_PIN__';
const digest=x=>createHash('sha256').update(JSON.stringify(x)).digest('hex');
const name=s=>typeof s==='string' && /^[A-Za-z0-9._-]+$/.test(s);
const allowed=new Set(['log','inbounds','dns','routing','outbounds','policy']);
function capture(req){
 try{
  const {internals:m,xrayConfig:c}=req;
  if(Object.keys(c).some(k=>!allowed.has(k))||!Array.isArray(c.inbounds)||!c.inbounds.length||
     !Array.isArray(c.outbounds)||!c.outbounds.length||!Array.isArray(c.routing?.rules)||
     Object.keys(c.routing).some(k=>!['domainStrategy','domainMatcher','rules'].includes(k)))return null;
  const tags=c.inbounds.map(i=>i.tag);
  if(!tags.every(name)||new Set(tags).size!==tags.length||digest([m.metadata?.uuid,tags.slice().sort()])!==pin)return null;
  const sources=new Set([...tags,'REMNAWAVE_INBOUND_API','REMNAWAVE_API']);
  for(const s of [c.dns,...(c.dns?.servers||[])]){
   if(s?.tag!==undefined){if(!name(s.tag))return null;sources.add(s.tag);}
  }
  // Delegate live membership to the original node only for tracked dynamic
  // accounts. Include static Shadowsocks credentials in the base comparison.
  const tracked=new Set();
  for(const x of m.hashes.inbounds){
   if(!tags.includes(x.tag)||tracked.has(x.tag)||!x.hash)return null;
   tracked.add(x.tag);
  }
  const inbounds=c.inbounds.map(i=>{
   if(!['vless','hysteria'].includes(i.protocol)||!tracked.has(i.tag)||!Array.isArray(i.settings?.clients))return i;
   return {...i,settings:{...i.settings,clients:[]}};
  });
  const used=new Set([c.outbounds[0].tag]), rules=[];
  for(const r of c.routing.rules){
   if(r.balancerTag!==undefined||!name(r.outboundTag))return null;
   const src=r.inboundTag;
   if(src!==undefined&&(!Array.isArray(src)||!src.every(name)))return null;
   if(src?.length&&!src.some(t=>sources.has(t)))continue;
   rules.push(r);used.add(r.outboundTag);
  }
  const all=new Set(),outbounds=[];
  for(const o of c.outbounds){
   if(!name(o.tag)||all.has(o.tag))return null;
   all.add(o.tag);
   if(!used.has(o.tag))continue;
   if(!['blackhole','freedom','shadowsocks','vless','hysteria'].includes(o.protocol)||
      o.proxySettings||o.streamSettings?.sockopt?.dialerProxy||o.settings?.balancerTag)return null;
   outbounds.push(o);
  }
  if(outbounds.length!==used.size)return null;
  return digest([{...c,inbounds,routing:{...c.routing,rules},outbounds},m.metadata,m.integrations]);
 }catch{return null;}
}
function unchanged(active,request){return typeof active==='string' && active===capture(request);}
module.exports={capture,unchanged};

module.exports.updatePeers = (state, req) =>
  require('./tokervpn-peer-update.cjs').updatePeers(state, req, module.exports);
