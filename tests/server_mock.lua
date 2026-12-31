-- Standalone Lua 5.4 harness. Run from the resource directory: lua tests/server_mock.lua
local clock=10000
local jobs, callbacks, handlers, events={}, {}, {}, {}
local function vec(x,y,z,w)
    return setmetatable({x=x,y=y,z=z,w=w},{
        __sub=function(a,b) return vec(a.x-b.x,a.y-b.y,a.z-b.z) end,
        __len=function(v) return math.sqrt(v.x*v.x+v.y*v.y+v.z*v.z) end
    })
end
vector3,vector4=vec,vec
dofile('config.lua')
dofile('shared/smoke_config.lua')
GlobalState={}
local smokeKey='aimeri_methvan:smoke'
local function smokeFor(net)
    for _,entry in pairs(GlobalState[smokeKey] or {}) do if entry.net==net then return entry end end
end
local dealer=Config.Dealers[1]
local current={[1]='char1',[2]='char2'}
local inventories={[1]={black_money=2000,acetone=40,lithium=40,meth=0},[2]={black_money=2000,acetone=40,lithium=40,meth=0}}
local ents={[1]={pos=dealer.coords,health=100},[2]={pos=dealer.coords,health=100}}
local nextEntity=100
local carry=true
local failRemove,failAdd,failSpawn
local mutations=0
local state={}
function GetGameTimer() return clock end
function CreateThread(fn) jobs[#jobs+1]={co=coroutine.create(fn),at=clock} end
function Wait(ms) local _,main=coroutine.running(); if main then clock=clock+ms else coroutine.yield(ms) end end
local function advance(ms)
    local endAt=clock+ms
    while true do
        local best,bestIndex
        for i,j in ipairs(jobs) do if j.at<=endAt and (not best or j.at<best.at) then best,bestIndex=j,i end end
        if not best then break end
        clock=math.max(clock,best.at)
        local ok,delay=coroutine.resume(best.co); assert(ok,delay)
        if coroutine.status(best.co)=='dead' then table.remove(jobs,bestIndex)
        else best.at=clock+math.max(1,delay or 1) end
    end
    clock=math.max(clock,endAt)
end
function AddEventHandler(n,fn) handlers[n]=fn end
function TriggerClientEvent(n,src,...) events[#events+1]={n,src,...} end
function GetResourceState() return 'started' end
function GetCurrentResourceName() return 'aimeri_methvan' end
function GetPlayerName(s) return current[s] end
function GetPlayerPed(s) return current[s] and s or 0 end
function GetPlayers() local r={} for s in pairs(current) do r[#r+1]=tostring(s) end return r end
function DoesEntityExist(e) return ents[e]~=nil end
function GetEntityCoords(e) return assert(ents[e]).pos end
function GetEntityHealth(e) return ents[e].health or 100 end
function GetEntitySpeed(e) return ents[e].speed or 0 end
function GetEntityModel(e) return ents[e].model end
function GetPlayerRoutingBucket(s) return ents[s].bucket or 0 end
function GetEntityRoutingBucket(e) return ents[e].bucket or 0 end
function SetEntityRoutingBucket(e,b) ents[e].bucket=b end
function SetEntityOrphanMode() end
function GetVehiclePedIsIn(p) return ents[p].veh or 0 end
function GetPedInVehicleSeat(e,seat) return ents[e].seats[seat] or 0 end
function GetVehicleEngineHealth(e) return ents[e].engine or 1000 end
function GetVehicleBodyHealth(e) return ents[e].body or 1000 end
function GetVehicleNumberPlateText(e) return ents[e].plate end
function SetVehicleNumberPlateText(e,p) ents[e].plate=p end
function GetAllVehicles() local list={} for e,v in pairs(ents) do if v.seats then list[#list+1]=e end end return list end
function NetworkGetNetworkIdFromEntity(e) return e end
function NetworkGetEntityOwner(e) return 1 end
function joaat(s) return s end
function CreateVehicleServerSetter(model,kind,x,y,z,w)
    if failSpawn then return 0 end
    nextEntity=nextEntity+1
    ents[nextEntity]={model=model,pos=vec(x,y,z),seats={},plate='DEFAULT'}
    return nextEntity
end
function DeleteEntity(e) ents[e]=nil end
function Entity(e) return {state={set=function(_,k,v) state[e]=state[e] or {};state[e][k]=v end}} end
function GetResourceKvpString() return nil end
function SetResourceKvp() end
json={encode=function() return '{}' end}
lib={callback={register=function(name,fn) assert(not callbacks[name]); callbacks[name]=fn end}}
AimeriBridge={
    GetStatus=function() return {ready=true,inventory='ox_inventory'} end,
    GetIdentifier=function(s) return current[s] end,
    GetPlayerData=function() return {metadata={}} end,
    GetItemCount=function(s,item) return inventories[s][item] or 0 end,
    CanCarryItem=function() return carry end,
    RemoveItem=function(s,item,amount)
        if failRemove==item then return false end
        local inv=inventories[s]
        if (inv[item] or 0)<amount then return false end
        inv[item]=inv[item]-amount;mutations=mutations+1;return true
    end,
    AddItem=function(s,item,amount)
        if failAdd==item then return false end
        local inv=inventories[s];inv[item]=(inv[item] or 0)+amount;mutations=mutations+1;return true
    end,
    Notify=function() end,
    GetGang=function() return {name='group'} end,
    GetJob=function() return {name='job'} end
}
MethVanIntegrations={keysProvider=function() return 'none' end,fuelProvider=function() return 'native' end,
    giveKeys=function() return true end,removeKeys=function() end,cycle=function() end}
dofile('server/smoke.lua')
dofile('server/main.lua')
advance(1)
local cases=0
local function check(name,value) assert(value,name);cases=cases+1;print('PASS: '..name) end
local function call(n,src,...) advance(250); return assert(callbacks['aimeri_methvan:server:local:'..n])(src,...) end
local function sit(src,e,seat)
    if ents[src].veh and ents[ents[src].veh] then for k,v in pairs(ents[ents[src].veh].seats) do if v==src then ents[ents[src].veh].seats[k]=nil end end end
    ents[src].veh=e
    if e then ents[e].seats[seat]=src;ents[src].pos=ents[e].pos else ents[src].pos=dealer.coords end
end
check('nine local callback registrations',(function() local n=0;for _ in pairs(callbacks) do n=n+1 end;return n==9 end)())
check('dealer preview',call('dealer',1,1).canRent)
check('smoke registry starts empty',next(GlobalState[smokeKey])==nil)
check('invalid dealer rejected',not call('rent',1,{id=1}).ok)
ents[1].pos=vec(0,0,0)
check('remote purchase rejected',not call('rent',1,1).ok)
ents[1].pos=dealer.coords
ents[90]={pos=dealer.spawns[1],seats={},model='other',plate='X'}
check('blocked spawn no charge',not call('rent',1,1).ok and inventories[1].black_money==2000)
ents[90]=nil
failSpawn=true
check('failed spawn refund',not call('rent',1,1).ok and inventories[1].black_money==2000)
failSpawn=false
local rental=call('rent',1,1,0,100000)
check('server-controlled rental fee',rental.ok and inventories[1].black_money==1500)
local net=rental.rental.net
check('duplicate rental denied',not call('rent',1,1).ok)
check('unrelated player denied',not call('seat',2,net).ok)
check('unseated production denied',not call('start',1,net,'repeat',5).ok)
ents[1].pos=ents[net].pos
check('lab seat available',call('seat',1,net).ok)
sit(1,net,0)
check('wrong seat rejected',not call('start',1,net,'repeat',5).ok)
sit(1,net,Config.Vehicle.LabSeat)
local preview=call('lab',1,net)
check('lab preview',preview.canStart)
local max=math.min(math.floor(inventories[1].acetone/Config.Production.Ingredients[1].amount),math.floor(inventories[1].lithium/Config.Production.Ingredients[2].amount))
check('server calculates max from inventory',preview.maxCooks==max and preview.repeatCycles)
check('unknown mode rejected',not call('start',1,net,'forever',1).ok)
check('missing count rejected',not call('start',1,net,'repeat').ok)
check('zero count rejected',not call('start',1,net,'repeat',0).ok)
check('negative count rejected',not call('start',1,net,'repeat',-1).ok)
check('fractional count rejected',not call('start',1,net,'repeat',1.5).ok)
check('string count rejected',not call('start',1,net,'repeat','2').ok)
check('table count rejected',not call('start',1,net,'repeat',{}).ok)
check('beyond maximum rejected',not call('start',1,net,'repeat',max+1).ok)
check('single mode rejects extra cooks',not call('start',1,net,'single',2).ok)
check('invalid requests have not debited inventory',inventories[1].meth==0 and inventories[1].acetone==40)
check('no smoke from rejected requests',smokeFor(net)==nil)
local started=call('start',1,net,'repeat',5)
check('production starts',started.ok and started.limit==5 and started.completed==0)
check('authorized session publishes active smoke',smokeFor(net) and smokeFor(net).phase=='active')
local smokeToken=smokeFor(net).token
check('duplicate production denied',not call('start',1,net,'repeat',5).ok)
advance(3000)
check('no early payout',inventories[1].meth==0)
ents[net].speed=10;advance(600);ents[net].speed=0
check('moving cancels',inventories[1].meth==0 and call('lab',1,net).canStart)
check('cancelled session leaves smoke lingering',smokeFor(net) and smokeFor(net).phase=='linger')
check('production restarts',call('start',1,net,'repeat',5).ok)
check('restarting during linger reuses the effect',smokeFor(net).phase=='active' and smokeFor(net).token==smokeToken)
advance(Config.Production.DurationMs+600)
check('exactly one timed batch',inventories[1].meth==1 and inventories[1].acetone==37 and inventories[1].lithium==39)
check('repeat cycles keep continuous active smoke',smokeFor(net).phase=='active' and smokeFor(net).token==smokeToken)
check('stop request',call('stop',1).ok)
check('manual stop begins linger',smokeFor(net).phase=='linger')
advance(12000)
check('no post-stop payout',inventories[1].meth==1)
check('production resumes',call('start',1,net,'repeat',5).ok)
failAdd='meth';advance(Config.Production.DurationMs+600);failAdd=nil
check('failed payout restores confirmed inputs',inventories[1].meth==1 and inventories[1].acetone==37 and inventories[1].lithium==39)
check('production restarts after rollback',call('start',1,net,'repeat',5).ok)
failRemove='lithium';advance(Config.Production.DurationMs+600);failRemove=nil
check('failed second debit restores first',inventories[1].meth==1 and inventories[1].acetone==37 and inventories[1].lithium==39)
carry=false
check('full inventory prevents production',not call('start',1,net,'repeat',5).ok)
carry=true

-- Repeat exactly twice, then stop automatically with unused inventory.
local before=inventories[1].meth
local repeatPlan=call('start',1,net,'repeat',2)
check('two-cook selection accepted',repeatPlan.ok and repeatPlan.limit==2)
advance(Config.Production.DurationMs+600)
local sync=call('sync',1)
check('progress reflects one completed cook',sync.session and sync.session.completed==1 and sync.session.limit==2)
advance(Config.Production.DurationMs+1500)
check('repeat stops after two cooks',inventories[1].meth==before+2 and call('lab',1,net).canStart)
check('normal completion begins linger',smokeFor(net).phase=='linger')
advance(Config.Production.DurationMs*2)
check('no extra payout after selected count',inventories[1].meth==before+2)
check('lingering smoke lasts at least 20 seconds',smokeFor(net) and smokeFor(net).phase=='linger')
advance(61000)
check('lingering smoke clears within configured maximum',smokeFor(net)==nil)

local singlePlan=call('start',1,net,'single',1)
check('single mode accepted',singlePlan.ok and singlePlan.limit==1)
check('new session after expiry publishes new token',smokeFor(net).phase=='active' and smokeFor(net).token~=smokeToken)
advance(Config.Production.DurationMs*2+1200)
check('single mode completes exactly once',inventories[1].meth==before+3 and call('lab',1,net).canStart)
check('one cook mode lingers after completion',smokeFor(net).phase=='linger')

-- Change the inventory after preview/start to mimic trading or other resource use.
local saved= inventories[1].acetone
local oldMax=call('lab',1,net).maxCooks
inventories[1].acetone=0
local unavailable=call('lab',1,net)
check('zero materials disables cook and sets maximum zero',unavailable.maxCooks==0 and not unavailable.canStart)
local stale=call('start',1,net,'repeat',oldMax)
check('stale max rejected with refresh',not stale.ok and stale.refresh)
inventories[1].acetone=saved
check('repeat plan starts with enough materials',call('start',1,net,'repeat',2).ok)
inventories[1].acetone=Config.Production.Ingredients[1].amount
advance(Config.Production.DurationMs*2+1300)
check('inventory loss stops after last affordable cook',inventories[1].meth==before+4 and not call('lab',1,net).active)
check('failed next cycle leaves smoke lingering',smokeFor(net).phase=='linger')
inventories[1].acetone=saved

sit(1,nil)
ents[net].pos=vec(0,0,0)
check('remote return rejected',not call('return',1,1).ok)
ents[net].pos=dealer.returnCoords
sit(2,net,0)
check('occupied return rejected',not call('return',1,1).ok)
sit(2,nil)
carry=false
local ret=call('return',1,1)
check('return deletes before refund and records credit',ret.ok and not ret.paid and not DoesEntityExist(net) and inventories[1].black_money==1500)
check('return clears smoke immediately',smokeFor(net)==nil)
carry=true
check('pending refund claimed',call('claim',1,1).claimed==1 and inventories[1].black_money==1750)
check('duplicate refund impossible',not call('return',1,1).ok and call('claim',1,1).claimed==0 and inventories[1].black_money==1750)
-- Validate smoke module cleanup with an entity removed outside the rental flow.
local lost=CreateVehicleServerSetter(joaat(Config.Vehicle.Model),'automobile',0,0,0,0)
local direct={entity=lost,net=lost}
MethVanSmoke.start(direct)
check('smoke module tracks a valid vehicle',smokeFor(lost)~=nil)
DeleteEntity(lost);MethVanSmoke.tick(GetGameTimer())
check('externally removed RV clears smoke',smokeFor(lost)==nil)
local final=CreateVehicleServerSetter(joaat(Config.Vehicle.Model),'automobile',0,0,0,0)
MethVanSmoke.start({entity=final,net=final})
handlers.onResourceStop(GetCurrentResourceName())
check('resource stop clears global smoke state',next(GlobalState[smokeKey])==nil)
print(('All %d mock checks passed.'):format(cases))
