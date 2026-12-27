'use strict';
// Accept only the synchronizer's exact SSH rule format. All contents come
// from a verified panel request. A mismatch falls back to native handling.
const {createHash}=require('node:crypto');
const digest=x=>createHash('sha256').update(JSON.stringify(x)).digest('hex');
const prefix='monitor-ssh22-v1-';
function expected(tag,route) {
 if(typeof tag!=='string'||!/^[a-zA-Z0-9._-]+$/.test(tag))return;
 if(route!=null && (typeof route!=='string'||!/^\d{1,5}$/.test(route)))return;
 // Match monitor/cascade_ssh.py and Python's default JSON separators.
 const text='['+JSON.stringify(tag)+', '+JSON.stringify(route??null)+']';
 return prefix+createHash('sha256').update(text).digest('hex').slice(0,20);
}
function addresses(list){
 const {isIPv4}=require('node:net');
 return Array.isArray(list)&&list.length>0&&list.length<=1024&&new Set(list).size===list.length&&list.every(v=>{
  if(typeof v!=='string')return false;
  const a=v.split('/');
  return a.length===2&&isIPv4(a[0])&&/^(?:[1-9]|[12][0-9]|3[012])$/.test(a[1]);
 });
}

function locate(routing) {
 if(!routing||Object.keys(routing).some(k=>!['rules','domainStrategy','domainMatcher'].includes(k))||
    !Array.isArray(routing.rules))return;
 const found=new Map();
 for(const r of routing.rules){
  if(typeof r.ruleTag!=='string'||!r.ruleTag.startsWith(prefix))continue;
  const keys=['inboundTag','ip','network','outboundTag','port','ruleTag','type'];
  if(Object.hasOwn(r,'vlessRoute'))keys.push('vlessRoute');
  if(found.has(r.ruleTag)||Object.keys(r).sort().join()!==keys.join()||
     r.type!=='field'||r.network!=='tcp'||r.port!=='22'||!r.outboundTag||
     !Array.isArray(r.inboundTag)||r.inboundTag.length!==1||
     r.ruleTag!==expected(r.inboundTag[0],r.vlessRoute)||!addresses(r.ip))return;
  found.set(r.ruleTag,r);
 }
 if(!found.size||new Set([...found.values()].map(v=>digest(v.ip))).size!==1)return;
 return found;
}
function planPeers(state,req,{capture,unchanged}){
 const {xrayConfig:live}=state;
 if(!live||!state.profileScopeActive||live.api?.tag!=='REMNAWAVE_API'||!live.api.services?.includes('RoutingService'))return;
 const control=live.inbounds.filter(i=>i.tag==='REMNAWAVE_API_INBOUND'&&i.protocol==='tunnel');
 if(control.length!==1||!/^@xtls-api-[a-zA-Z0-9_-]+$/.test(control[0].listen))return;
 const h=req.internals.hashes;
 if(!h.emptyConfig||h.emptyConfig===state.emptyConfigHash||req.internals.forceRestart||
   h.inbounds.length!==state.inboundsHashMap.size||h.inbounds.some(u=>state.inboundsHashMap.get(u.tag)?.hash64String!==u.hash))return;
 const active=capture(req);
 if(!active||active===state.profileScopeActive)return;
 const candidate=structuredClone(live.routing);
 const prior=structuredClone(req.xrayConfig.routing);
 const dest=locate(candidate), source=locate(prior);
 if(!source||!dest)return;
 const first=candidate.rules[0];
 if(first.outboundTag!=='REMNAWAVE_API'||first.inboundTag?.length!==1||first.inboundTag[0]!=='REMNAWAVE_API_INBOUND')return;
 if(source.size!==dest.size||!Array.from(dest.values()).some(r=>
    live.inbounds.some(i=>i.tag===r.inboundTag[0])))return;
 for(const tag of dest.keys()){
  const a=source.get(tag),b=dest.get(tag);
  if(!a||a.outboundTag!==b.outboundTag||digest({...a,ip:[]})!==digest({...b,ip:[]}))return;
  [a.ip,b.ip]=[b.ip,a.ip];
 }
 if(digest(candidate)===digest(live.routing))return;
 const previous={...req,xrayConfig:{...req.xrayConfig,routing:prior}};
 if(!unchanged(state.profileScopeActive,previous))return;
 return {candidate,active,server:'unix-abstract:'+control[0].listen.slice(1)};
}
// The startup parser permits recurring labels, but RoutingService rejects
// them on replacement. Preserve all predicates, actions and positions.
// Do not change the panel copy or names owned by the SSH synchronizer.
function reloadCopy(routing){
 const copy=structuredClone(routing);
 const taken=new Set(copy.rules.map(r=>r.ruleTag).filter(Boolean));
 const seen=new Set();
 for(const [index,r] of copy.rules.entries()){
  const label=r.ruleTag;
  if(!label)continue;
  if(!seen.has(label)){seen.add(label);continue;}
  if(typeof label!=='string'||label.startsWith(prefix))return;
  const unique=label+'-local-'+index;
  if(taken.has(unique))return;
  taken.add(unique);
  r.ruleTag=unique;
 }
 return copy;
}
function updatePeers(state,req,scope){
 try{
  const plan=planPeers(state,req,scope);
  if(!plan)return false;
  const {candidate,active,server}=plan;
  const hook='/opt/app/tokervpn-ip-checks.cjs';
  // The actual IP policy is injected when the node serves the config.
  // Never send an unfiltered replacement if a preload may be involved.
  const loaded=require.cache[hook];
  const options=(process.env.NODE_OPTIONS||'').trim();
  if(!loaded && ((options&&!/^--max-http-header-size=[0-9]+$/.test(options)) || require('node:fs').existsSync(hook)))return false;
  const apply=loaded ? require(hook).withIpCheckPolicy : x=>x;
  const old=apply(state.xrayConfig).routing;
  const applied=apply({...state.xrayConfig,routing:candidate}).routing;
  const safe=structuredClone(applied), before=locate(old), after=locate(safe);
  if(!before||!after||before.size!==after.size)return false;
  for(const k of before.keys())after.get(k).ip=before.get(k).ip;
  if(digest(safe)!==digest(old))return false;
  const reload=reloadCopy(applied);
  if(!reload)return false;
  const {execFileSync}=require('node:child_process');
  function rpc(op){
   const flags=['api',op,'-s',server,'-t','4'];
   const change=op==='adrules';
   if(change)flags.push('-append=false','stdin:');
   return execFileSync('/usr/local/bin/rw-core',flags,{
     encoding:'utf8',timeout:6500,stdio:['pipe','pipe','pipe'],maxBuffer:1048576,
     input:change?JSON.stringify({routing:reload}):undefined,
     env:{...process.env,GOMAXPROCS:'1',GOMEMLIMIT:'96MiB'}
   });
  }
  function matches(before){
   const list=JSON.parse(rpc('lsrules')).rules;
   const equal=rules=>Array.isArray(list)&&list.length===rules.length&&list.every((v,i)=>{
    const r=rules[i];
    return v.tag===r.outboundTag&&(v.ruleTag||'')===(r.ruleTag||'');
   });
   return equal(reload.rules)||(before&&equal(old.rules));
  }
  if(!matches(true))return false;
  rpc('adrules');
  if(!matches())return false;
  state.xrayConfig.routing=candidate;
  state.emptyConfigHash=req.internals.hashes.emptyConfig;
  state.profileScopeActive=active;
  return true;
 }catch{return false;}
}
module.exports.updatePeers=updatePeers;
module.exports.planPeers=planPeers;
module.exports.reloadCopy=reloadCopy;
