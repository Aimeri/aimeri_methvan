'use strict';
const $ = id => document.getElementById(id);
const overlay=$('overlay'), content=$('content'), message=$('message'), hud=$('hud');
let data=null, busy=false, revision=0, frame=0, started=0, duration=1;
let sessionActive=false,labPlan=null,labControls=null;
function visible(node,show){
  node.hidden=!show;
  node.style.display=show?'block':'none';
}
// Stay transparent even if the client startup message arrives before JS loads.
visible(overlay,false);
visible(hud,false);
const format=n=>new Intl.NumberFormat('en-US').format(Number(n)||0);
const element=(tag,cls,text)=>{const e=document.createElement(tag);if(cls)e.className=cls;if(text!==undefined)e.textContent=String(text);return e;};
const append=(parent,...children)=>{parent.append(...children);return parent;};
function stat(label,value,sub){const s=append(element('div','stat'),element('div','label',label),element('div','value',value));if(sub)s.append(element('div','small',sub));return s;}
function detail(label,value){return append(element('div','detail'),element('span','',label),element('strong','',value));}
function panel(title,plate){const top=append(element('div','panel-top'),element('h2','',title));if(plate)top.append(element('span','plate',plate));return append(element('section','panel'),top);}
function button(label,action,enabled=true,secondary=false){const b=element('button','action'+(secondary?' secondary':''),label);b.type='button';b.disabled=busy||!enabled;b.dataset.action=action;b.dataset.enabled=String(enabled);b.addEventListener('click',()=>act(action));return b;}
function notice(text){return element('div','notice',text);}
function hero(title,subtitle,status,warning=false){return append(element('div','hero'),append(element('div',''),element('p','hero-title',title),element('p','sub',subtitle)),element('span','status'+(warning?' warn':''),status));}
function renderDealer(d){
  $('heading').textContent=d.label||'RV Rentals';
  content.append(hero(d.vehicle,'Rent an RV or return your current vehicle.',d.rental?'Rental active':d.canRent?'Available':'Unavailable',!d.rental&&!d.canRent));
  content.append(append(element('div','stats'),stat('Rental fee','$'+format(d.fee),d.currency),stat('Return refund','$'+format(d.baseRefund),d.damageRefund?'Up to '+d.refundPercent+'%':d.refundPercent+'% of fee'),stat('Your balance','$'+format(d.balance),d.currency)));
  if(d.rental){
    const r=d.rental,p=panel('Your rented RV',r.plate);
    p.append(detail('Current refund','$'+format(r.refund)),detail('Vehicle condition',format(r.condition)+'%'));
    const fill=element('div','');fill.style.width=Math.min(100,Math.max(0,r.condition))+'%';p.append(append(element('div','bar'),fill));
    content.append(p);
    if(!d.canReturn)content.append(notice('Park the RV at its original return area and exit before returning it.'));
    content.append(append(element('div','actions'),button('Return RV','return',d.canReturn)));
  } else {
    const p=panel('Rental availability');p.append(detail('Active rentals',format(d.active)+' / '+format(d.capacity)),detail('Spawn position',d.spawnAvailable?'Clear':'Blocked'));
    content.append(p);
    if(!d.canRent)content.append(notice(d.ownRentalPending?'Your previous rental is being processed.':d.balance<d.fee?'You do not have enough '+d.currency+'.':!d.spawnAvailable?'Please wait for the spawn area to clear.':'Rentals are currently unavailable.'));
    content.append(append(element('div','actions'),button('Rent RV','rent',d.canRent)));
  }
  if(d.pending||d.uncertain){
    const p=panel('Recovery credits');p.append(detail('Pending credits',format(d.pending)),detail('Staff review required',format(d.uncertain)));
    if(d.pending)p.append(append(element('div','actions'),button('Claim credits','claim',true,true)));
    content.append(p);
  }
}
function cookMax(d){
  const n=Number(d?.maxCooks);
  return Number.isFinite(n)?Math.min(2147483647,Math.max(0,Math.floor(n))):0;
}
function boundedCook(n,max){
  return max===0?0:Math.min(max,Math.max(1,Number.isFinite(n)?Math.trunc(n):1));
}
function preparePlan(d,reset=false){
  const max=cookMax(d);
  if(reset||!labPlan){
    labPlan={mode:d.repeatCycles===false?'single':'repeat',count:max,followMax:true};
  }else{
    labPlan.count=labPlan.followMax?max:boundedCook(labPlan.count,max);
  }
}
function selectedCooks(){
  const max=cookMax(data);
  if(!labPlan)return 0;
  return labPlan.mode==='single'?Math.min(1,max):boundedCook(labPlan.count,max);
}
function syncCookControls(writeValue=true){
  if(!labControls||!labPlan)return;
  const c=labControls,max=cookMax(data),single=labPlan.mode==='single',count=selectedCooks();
  const locked=busy||max===0||!data.canStart;
  c.input.min=max===0?'0':'1';c.input.max=String(max);
  if(writeValue)c.input.value=String(count);
  c.input.disabled=locked||single;
  c.minus.disabled=locked||single||count<=1;
  c.plus.disabled=locked||single||count>=max;
  c.max.disabled=locked||single;
  c.repeat.disabled=busy||data.active===true;
  c.single.disabled=busy||data.active===true;
  c.repeat.className='mode-option'+(!single?' selected':'');
  c.single.className='mode-option'+(single?' selected':'');
  c.repeat.setAttribute('aria-pressed',String(!single));c.single.setAttribute('aria-pressed',String(single));
  c.start.disabled=locked||count===0||(!single&&c.input.value==='');
  c.start.dataset.enabled=String(!locked&&count>0);
  c.start.textContent=count===1?'Start 1 cook':'Start '+format(count)+' cooks';
  c.available.textContent=format(max)+' available';
  c.output.textContent=format(count*(Number(data.output?.amount)||0))+' total output';
}
function setCookCount(value,followMax=false){
  if(!labPlan||labPlan.mode!=='repeat')return;
  labPlan.count=boundedCook(value,cookMax(data));labPlan.followMax=followMax;
  syncCookControls();
}
function renderLab(d){
  $('heading').textContent='Mobile Lab';
  preparePlan(d);
  content.append(hero(d.rental?.label||'Rented RV',d.rental?.plate||'',d.active?'Active':d.canStart?'Ready':'Not ready',!d.canStart&&!d.active));
  content.append(append(element('div','stats'),stat('Cycle length',format(d.duration/1000)+'s'),stat('Output per cook',format(d.output?.amount),d.output?.label),stat('Available cooks',format(cookMax(d)))));
  const p=panel('Required inventory per cook'), req=element('div','requirements');
  for(const item of d.requirements||[]){
    const enough=item.held>=item.amount;
    req.append(append(element('div','requirement'),element('span','',item.label||item.name),element('span','quantity'+(enough?'':' missing'),format(item.held)+' / '+format(item.amount))));
  }
  p.append(req);content.append(p);
  const setup=panel('Cooking plan'), modes=element('div','mode-toggle');
  const repeat=element('button','mode-option','Repeat'),single=element('button','mode-option','One Cook');
  repeat.type=single.type='button';
  repeat.addEventListener('click',()=>{labPlan.mode='repeat';syncCookControls();});
  single.addEventListener('click',()=>{labPlan.mode='single';syncCookControls();});
  modes.append(repeat,single);
  const input=element('input','cook-input');
  input.type='number';input.step='1';input.inputMode='numeric';input.id='cook-count';input.setAttribute('aria-label','Number of cooks');
  const minus=element('button','step-button','‹'),plus=element('button','step-button','›'),max=element('button','max-button','MAX');
  minus.type=plus.type=max.type='button';
  minus.setAttribute('aria-label','Decrease cooks by one');plus.setAttribute('aria-label','Increase cooks by one');max.setAttribute('aria-label','Set maximum cooks');
  minus.addEventListener('click',()=>setCookCount(selectedCooks()-1));
  plus.addEventListener('click',()=>setCookCount(selectedCooks()+1));
  max.addEventListener('click',()=>setCookCount(cookMax(data),true));
  input.addEventListener('input',()=>{
    if(input.value===''||!Number.isFinite(Number(input.value))){syncCookControls(false);return;}
    setCookCount(Number(input.value));
  });
  input.addEventListener('blur',()=>syncCookControls());
  input.addEventListener('keydown',e=>{
    if(e.key==='ArrowLeft'||e.key==='ArrowRight'){
      e.preventDefault();setCookCount(selectedCooks()+(e.key==='ArrowLeft'?-1:1));
    }
  });
  const available=element('span','cook-available'),output=element('span','cook-output');
  const caption=append(element('div','cook-caption'),element('label','','Number of cooks'),available);
  caption.children[0].htmlFor='cook-count';
  setup.append(modes,caption,append(element('div','count-controls'),minus,input,plus,max),output);
  content.append(setup);
  if(d.message)content.append(notice(d.message));
  else if(!d.canStart)content.append(notice(d.active?'Production is already active.':'Make sure you have inventory space and the lab is available.'));
  const start=button('Start production','start',d.canStart);
  content.append(append(element('div','actions'),start));
  labControls={repeat,single,minus,plus,max,input,available,output,start};
  syncCookControls();
}
function render(){if(!data)return;labControls=null;content.replaceChildren();if(data.mode==='dealer')renderDealer(data);else if(data.mode==='lab')renderLab(data);$('refresh').disabled=busy;}
function feedback(text,error=false){message.hidden=!text;message.textContent=text||'';message.className=error?'error':'';}
function setBusy(value){busy=value;for(const b of content.querySelectorAll('button[data-enabled]'))b.disabled=value||b.dataset.enabled!=='true';$('refresh').disabled=value;if(labControls)syncCookControls(false);}
async function post(endpoint,payload={}) {
  const r=await fetch('https://'+GetParentResourceName()+'/'+endpoint,{method:'POST',headers:{'Content-Type':'application/json; charset=UTF-8'},body:JSON.stringify(payload)});
  if(!r.ok)throw new Error('Request failed');return r.json();
}
async function act(action){
  if(busy||!data)return;
  const payload={action};
  if(action==='start'){
    if(!labPlan||!labControls||labControls.start.disabled||!data.canStart||selectedCooks()<1)return;
    payload.mode=labPlan.mode;payload.cooks=selectedCooks();
  }
  const version=revision;setBusy(true);feedback('');
  try{const result=await post('action',payload);if(version===revision&&result&&!result.ok)feedback(result.message||'Action failed.',true);}
  catch{if(version===revision)feedback('Unable to contact the game. Please try again.',true);}
  finally{if(version===revision)setBusy(false);}
}
function close(){revision++;visible(overlay,false);data=null;labPlan=null;labControls=null;busy=false;feedback('');post('close').catch(()=>{});}
$('close').addEventListener('click',close);$('refresh').addEventListener('click',()=>act('refresh'));
document.addEventListener('keydown',e=>{if(e.key==='Escape'&&!overlay.hidden){e.preventDefault();close();}});
function draw(now){const remaining=Math.max(0,duration-(now-started));$('hud-fill').style.width=(100*(1-remaining/duration))+'%';$('hud-time').textContent=remaining>0?(remaining/1000).toFixed(1)+'s remaining':'Awaiting server…';if(!hud.hidden&&remaining>0)frame=requestAnimationFrame(draw);}
function session(d){cancelAnimationFrame(frame);visible(hud,true);duration=Math.max(1,Number(d.duration)||1);started=performance.now();$('hud-count').textContent=d.limit?format(d.completed||0)+' / '+format(d.limit)+' cooks · '+format(d.total)+' produced':format(d.total)+' produced';if(d.key)$('stop-key').textContent=d.key;draw(started);}
window.addEventListener('message',({data:d})=>{
  if(!d||typeof d!=='object')return;
  if(d.action==='open'&&d.data&&(d.data.mode==='dealer'||d.data.mode==='lab')){revision++;busy=false;data=d.data;labPlan=null;labControls=null;feedback('');render();visible(overlay,true);}
  else if(d.action==='update'&&d.data&&!overlay.hidden){data=d.data;render();}
  else if(d.action==='close'){revision++;busy=false;visible(overlay,false);data=null;labPlan=null;labControls=null;feedback('');}
  else if(d.action==='sessionStart'){sessionActive=true;session(d);}
  else if(d.action==='sessionTick'&&sessionActive)session(d);
  else if(d.action==='sessionStop'){sessionActive=false;visible(hud,false);cancelAnimationFrame(frame);}
});
