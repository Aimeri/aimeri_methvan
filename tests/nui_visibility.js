// Regression checks for the NUI message lifecycle, with a minimal DOM mock.
// Run from the resource directory: node tests/nui_visibility.js
'use strict';
const assert=require('node:assert/strict');
const vm=require('node:vm');
const fs=require('node:fs');
const html=fs.readFileSync('web/index.html','utf8');
const css=fs.readFileSync('web/style.css','utf8');
assert.match(html,/id="overlay" hidden style="display:none"/);
assert.match(html,/id="hud" hidden style="display:none"/);
assert.match(css,/:root\{color-scheme:normal;/);
assert.match(css,/html,body\{[^}]*background-color:transparent!important/);
assert.match(css,/#overlay\{[^}]*display:none;[^}]*background:transparent/);
assert.doesNotMatch(css,/#overlay\{[^}]*inset:0/);

class Node {
  constructor(){this.hidden=false;this.style={};this.children=[];this.dataset={};this.events={};}
  append(...children){this.children.push(...children);}
  replaceChildren(...children){this.children=children;}
  addEventListener(n,fn){this.events[n]=fn;}
  querySelectorAll(){return [];}
  setAttribute(name,value){this[name]=value;}
}
const nodes=new Map();
const docEvents={},winEvents={};
let lastPost=null,lastPayload=null;
const document={
  getElementById(id){if(!nodes.has(id))nodes.set(id,new Node());return nodes.get(id);},
  createElement(){return new Node();},
  addEventListener(n,fn){docEvents[n]=fn;}
};
const context={document,window:{addEventListener(n,fn){winEvents[n]=fn;}},Intl,Number,Math,
    performance:{now:()=>1000},requestAnimationFrame:()=>1,cancelAnimationFrame:()=>{},
    GetParentResourceName:()=> 'aimeri_methvan',fetch:async(url,options)=>{lastPost=url;lastPayload=JSON.parse(options.body);return {ok:true,json:async()=>({ok:true})};}};
vm.runInNewContext(fs.readFileSync('web/app.js','utf8'),context);
const overlay=document.getElementById('overlay'),hud=document.getElementById('hud');
const send=data=>winEvents.message({data});
const off=n=>{assert.equal(n.hidden,true);assert.equal(n.style.display,'none');};
const on=n=>{assert.equal(n.hidden,false);assert.equal(n.style.display,'block');};
const dealer={mode:'dealer',vehicle:'RV',balance:500,fee:500,currency:'Cash',canRent:true,active:0,capacity:4,spawnAvailable:true,baseRefund:250,refundPercent:50};
const lab={mode:'lab',rental:{label:'RV',plate:'TEST'},duration:10000,maxCooks:8,repeatCycles:true,requirements:[],output:{label:'Output',amount:1},canStart:true};
off(overlay);off(hud);
send({action:'update',data:dealer});off(overlay);off(hud);
send({action:'sessionTick',duration:10000,total:1});off(hud);
send({action:'open',data:{mode:'unknown'}});off(overlay);
send({action:'open',data:dealer});on(overlay);off(hud);
docEvents.keydown({key:'Escape',preventDefault(){}});
off(overlay);off(hud);assert.equal(lastPost,'https://aimeri_methvan/close');
send({action:'update',data:dealer});off(overlay);
send({action:'open',data:lab});on(overlay);
// Locate dynamically generated menu controls by text or ID.
const all=(root)=>[root,...root.children.flatMap(all)];
const pick=(fn)=>all(document.getElementById('content')).find(fn);
const byText=text=>pick(n=>n.textContent===text);
const input=pick(n=>n.id==='cook-count');
assert.equal(input.value,'8');
const minus=byText('‹'),plus=byText('›'),max=byText('MAX');
minus.events.click();assert.equal(input.value,'7');
plus.events.click();assert.equal(input.value,'8');
input.value='3';input.events.input();assert.equal(input.value,'3');
input.value='999';input.events.input();assert.equal(input.value,'8');
input.value='-10';input.events.input();assert.equal(input.value,'1');
max.events.click();assert.equal(input.value,'8');
byText('One Cook').events.click();assert.equal(input.value,'1');assert.equal(input.disabled,true);
byText('Repeat').events.click();assert.equal(input.value,'8');assert.equal(input.disabled,false);
send({action:'update',data:{...lab,maxCooks:4}});
const freshInput=pick(n=>n.id==='cook-count');assert.equal(freshInput.value,'4');
freshInput.value='2';freshInput.events.input();
byText('Start 2 cooks').events.click();assert.equal(lastPayload.mode,'repeat');assert.equal(lastPayload.cooks,2);
send({action:'close'});off(overlay);
send({action:'open',data:{...lab,maxCooks:0,canStart:false}});assert.equal(pick(n=>n.id==='cook-count').value,'0');assert.equal(byText('Start 0 cooks').disabled,true);
send({action:'close'});off(overlay);
send({action:'sessionStart',duration:10000,total:0,key:'X'});on(hud);off(overlay);
send({action:'sessionTick',duration:10000,total:1});on(hud);
send({action:'sessionStop'});off(hud);
send({action:'sessionTick',duration:10000,total:2});off(hud);off(overlay);
send({action:'open',data:dealer});on(overlay);
document.getElementById('close').events.click();off(overlay);off(hud);
console.log('PASS: NUI visibility, default maximum, +/- controls, bounded manual input, MAX, One Cook/Repeat, refresh, zero cooks, and selected request.');
