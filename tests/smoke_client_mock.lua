-- Lightweight local-rendering tests. Run: lua5.4 tests/smoke_client_mock.lua
local clock=0
local thread,stopHandler
local started,stopped,requested,released=0,0,0,0
local nextHandle=100
local loaded=false
local stream=true
local effectWorks=true
local entities={[1]={x=0,y=0,z=0},[25]={x=10,y=0,z=0}}
local running={}
local expectedOffset
local function vec(x,y,z)
    return setmetatable({x=x,y=y,z=z},{
        __sub=function(a,b) return vec(a.x-b.x,a.y-b.y,a.z-b.z) end,
        __len=function(v) return math.sqrt(v.x*v.x+v.y*v.y+v.z*v.z) end
    })
end
vector3=vec
vector4=function(x,y,z,w) local v=vec(x,y,z);v.w=w;return v end
function joaat(s) return s end
dofile('config.lua')
dofile('shared/smoke_config.lua')
GlobalState={['aimeri_methvan:smoke']={}}
function CreateThread(fn) thread=coroutine.create(fn) end
function Wait(ms) coroutine.yield(ms) end
function GetGameTimer() return clock end
function PlayerPedId() return 1 end
function DoesEntityExist(entity) return entities[entity]~=nil end
function GetEntityCoords(e) local v=entities[e];return vec(v.x,v.y,v.z) end
function IsEntityAVehicle(e) return e==25 end
function GetEntityModel(e) return 'journey' end
function NetworkDoesNetworkIdExist(n) return n==25 and stream and entities[n]~=nil end
function NetworkGetEntityFromNetworkId(n) return n end
function Entity(e) return {state={aimeriMethvan=true}} end
function HasNamedPtfxAssetLoaded(asset) return loaded end
function RequestNamedPtfxAsset(asset) assert(asset==Config.Smoke.Asset);requested=requested+1 end
function RemoveNamedPtfxAsset(asset) released=released+1;loaded=false end
function UseParticleFxAsset(a) assert(loaded and a==Config.Smoke.Asset) end
function GetModelDimensions(model) return vec(-1,-3,-1),vec(1,3,1.5) end
function StartParticleFxLoopedOnEntity(effect,entity,x,y,z,rx,ry,rz,scale)
    assert(effect==Config.Smoke.Effect and entity==25 and scale==Config.Smoke.Scale)
    assert(math.abs(z-(1.5+Config.Smoke.RoofOffset.z))<0.0001)
    assert(x==Config.Smoke.RoofOffset.x and y==Config.Smoke.RoofOffset.y)
    if not effectWorks then return 0 end
    started=started+1;nextHandle=nextHandle+1;running[nextHandle]=true;return nextHandle
end
function DoesParticleFxLoopedExist(handle) return running[handle]==true end
function StopParticleFxLooped(handle,p) assert(running[handle]);running[handle]=nil;stopped=stopped+1 end
function AddEventHandler(n,fn) if n=='onResourceStop' then stopHandler=fn end end
function GetCurrentResourceName() return 'aimeri_methvan' end
local count=0
local function check(label,value) assert(value,label);count=count+1;print('PASS: '..label) end
local function step()
    clock=clock+500
    local ok,result=coroutine.resume(thread);assert(ok,result)
end
local function snapshot(token,phase) GlobalState['aimeri_methvan:smoke']={{net=25,token=token,phase=phase}} end
dofile('client/smoke.lua')
step();check('idle does not load asset or spawn smoke',requested==0 and started==0)
snapshot(1,'active');step();check('nearby active RV requests dictionary without blocking',requested==1 and started==0)
loaded=true;step();check('one local effect attaches above vehicle roof',started==1 and stopped==0)
step();step();check('same active record never duplicates effect',started==1)
snapshot(1,'linger');step();check('linger transition is continuous',started==1 and stopped==0)
snapshot(1,'active');step();check('resume during linger is continuous',started==1 and stopped==0)
entities[1].x=1000;step();check('moving out of range stops local effect and releases asset',stopped==1 and released==1)
entities[1].x=0;step();loaded=true;step()
check('moving back into range restores active smoke',started==2 and stopped==1)
stream=false;step();check('stream-out removes effect',stopped==2)
stream=true;step();loaded=true;step()
check('stream-in restores existing server phase',started==3)
snapshot(2,'active');step();check('recycled token cleanly replaces old effect',started==4 and stopped==3)
GlobalState['aimeri_methvan:smoke']={};step();check('server expiry removes smoke',stopped==4 and next(running)==nil)
snapshot(3,'linger');step();loaded=true;step()
check('late viewer sees lingering smoke',started==5)
effectWorks=false
snapshot(4,'active');step();check('failed particle creation removes old effect',stopped==5 and started==5)
effectWorks=true;step();check('failed creation obeys retry delay',started==5)
for _=1,6 do step() end
check('failed particle is retried when available',started==6)
stopHandler('some_other_resource');check('other resource stop does not clear effect',stopped==5)
stopHandler('aimeri_methvan');check('resource stop destroys effects',stopped==6 and next(running)==nil)
print(('All %d client smoke checks passed.'):format(count))
