'use strict';
const {test}=require('node:test');
const assert=require('node:assert/strict');
const {createHash}=require('node:crypto');
const fs=require('node:fs');
const {join}=require('node:path');
const vm=require('node:vm');
const source=file=>fs.readFileSync(join(__dirname,'..','bin',file+'.cjs'),'utf8');
const sha=x=>createHash('sha256').update(x).digest('hex');
const pin=sha(JSON.stringify(['test',['local']]));
function load(js, loader) {
  const box={exports:{}};
  vm.runInNewContext(js,{module:box,require:loader,structuredClone,process:{env:{}}});
  return box.exports;
}
const scope=load(source('tokervpn-profile-multi').replace('__NODE_PIN__',pin),require);
function fixture(fail=''){
  const call=[];
  let running;
  const hook='/opt/app/tokervpn-ip-checks.cjs';
  const policy=c=>{
    const route=structuredClone(c.routing);
    route.rules.splice(1,0,{outboundTag:'block',ruleTag:'policy'});
    return {routing:route};
  };
  const loader=name=>{
    if(name===hook)return {withIpCheckPolicy:policy};
    if(name!=='node:child_process')return require(name);
    return {execFileSync:(path,args,opt)=>{
      assert.equal(path,'/usr/local/bin/rw-core');
      assert.equal(args[3],'unix-abstract:xtls-api-test');
      call.push(args[1]);
      if(args[1]==='lsrules'){
        if(fail==='order')return '{"rules":[]}';
        return JSON.stringify({rules:running.rules.map(r=>({tag:r.outboundTag,ruleTag:r.ruleTag}))});
      }
      assert.equal(args[1],'adrules');
      if(fail==='rpc')throw Error('rejected');
      running=JSON.parse(opt.input).routing;
      return '';
    }};
  };
  loader.cache={[hook]:{}};
  const peer=load(source('tokervpn-peer-update'),loader);
  const api={inboundTag:['REMNAWAVE_API_INBOUND'],outboundTag:'REMNAWAVE_API'};
  const r={inboundTag:['local'],outboundTag:'exit',port:'22',type:'field',network:'tcp',
    ruleTag:'monitor-ssh22-v1-'+sha('["local", null]').slice(0,20),ip:['192.0.2.1/32']};
  const filter={type:'field',outboundTag:'block',ruleTag:'repeated',ip:['192.0.2.4/32']};
  const q={internals:{metadata:{uuid:'test'},hashes:{emptyConfig:'old',inbounds:[{tag:'local',hash:'a'}]}},
    xrayConfig:{inbounds:[{tag:'local',protocol:'vless',settings:{clients:[]}}],
      outbounds:[{tag:'block',protocol:'blackhole'},{tag:'exit',protocol:'shadowsocks'}],
      routing:{domainStrategy:'AsIs',rules:[r,filter,{...filter,ip:['192.0.2.9/32']}]}}};
  const state={profileScopeActive:scope.capture(q),inboundsHashMap:new Map([['local',{hash64String:'a'}]]),
    xrayConfig:structuredClone(q.xrayConfig),emptyConfigHash:'old'};
  state.xrayConfig.inbounds.push({tag:'REMNAWAVE_API_INBOUND',protocol:'tunnel',listen:'@xtls-api-test'});
  state.xrayConfig.api={tag:'REMNAWAVE_API',services:['RoutingService']};
  state.xrayConfig.routing.rules.unshift(api);
  running=policy(state.xrayConfig).routing;
  q.internals.hashes.emptyConfig='new';
  q.xrayConfig.routing.rules[0].ip=['192.0.2.2/32'];
  return {state,q,peer,call,read:()=>running};
}
test('reload twice with policy, labels, predicates and ordering intact',()=>{
  const {state,q,peer,call,read}=fixture();
  const before=structuredClone(q);
  assert.ok(peer.updatePeers(state,q,scope));
  assert.deepEqual(q,before);
  assert.deepEqual(call,['lsrules','adrules','lsrules']);
  assert.equal(state.emptyConfigHash,'new');
  assert.equal(read().rules[1].ruleTag,'policy');
  assert.deepEqual(read().rules.map(r=>r.ip?.[0]),[undefined,undefined,'192.0.2.2/32','192.0.2.4/32','192.0.2.9/32']);
  assert.equal(read().rules[4].ruleTag,'repeated-local-4');
  assert.equal(state.xrayConfig.routing.rules[3].ruleTag,'repeated');
  q.internals.hashes.emptyConfig='back';
  q.xrayConfig.routing.rules[0].ip=['192.0.2.1/32'];
  assert.ok(peer.updatePeers(state,q,scope));
  assert.equal(read().rules[2].ip[0],'192.0.2.1/32');
});
test('native restart on changes outside an address list',()=>{
  for(const edit of [
    (c,m)=>m.forceRestart=true,(c,m)=>m.hashes.inbounds[0].hash='b',
    (c,m)=>m.metadata.uuid='other',c=>c.routing.rules.reverse(),
    c=>c.routing.rules[0].outboundTag='block',c=>c.routing.rules[0].port='23',
    c=>c.routing.rules[0].ruleTag+='a',c=>c.routing.rules[0].ip=[],
    c=>c.routing.rules[0].ip=['0.0.0.0/0'],c=>c.routing.rules[0].ip=['bad'],
    c=>c.routing.rules[0].extra=true,c=>c.routing.rules[1].ip=['192.0.2.5/32'],
    c=>c.outbounds[1].settings={},c=>c.dns={},c=>c.inbounds[0].port=8543,
  ]){
    const {state,q,peer,call}=fixture();edit(q.xrayConfig,q.internals);
    assert.equal(peer.updatePeers(state,q,scope),false,String(edit));
    assert.deepEqual(call,[]);
    assert.equal(state.emptyConfigHash,'old');
  }
});
test('failed or out-of-sync runtime never gets marked as current',()=>{
  for(const failure of ['order','rpc']){
    const {state,q,peer,call}=fixture(failure);
    const old=structuredClone(state);
    assert.equal(peer.updatePeers(state,q,scope),false);
    assert.deepEqual(state,old);
    if(failure==='order')assert.deepEqual(call,['lsrules']);
  }
});
