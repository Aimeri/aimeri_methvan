local PREFIX = 'aimeri_methvan:server:local:'
local I,V,P = Config.Interaction, Config.Vehicle, Config.Production
local dealers, vehicleTargets = {}, {}
local ownRental, screen, session, animation = nil,nil,nil,nil
local busy, stopping, epoch = false,false,0
local stopPending, loggedIn, syncing = false,false,false
local LAB_NAME, LAB_LABEL = 'aimeri_methvan_lab','Use Mobile Lab'

local function notify(message,kind)
    local success, result = pcall(AimeriBridge.Notify,message,kind or 'inform',5000,'Mobile Lab')
    if not success or result==false then lib.notify({title='Mobile Lab',description=tostring(message),type=kind or 'inform'}) end
end
local function request(name,...)
    local success,result=pcall(lib.callback.await,PREFIX..name,false,...)
    if not success or type(result)~='table' then
        if Config.Debug then print('[aimeri_methvan] '..name..': '..tostring(result)) end
        return {ok=false,message='The server did not respond. Please try again.'}
    end
    return result
end
local function status()
    local success,result=pcall(AimeriBridge.GetStatus)
    return success and result or nil
end
local function close()
    epoch=epoch+1
    screen=nil
    SetNuiFocus(false,false)
    SendNUIMessage({action='close'})
end
local function show(data,context)
    screen=context
    SetNuiFocus(true,true)
    SendNUIMessage({action='open',data=data})
end
local function clearAnimation()
    if animation then
        StopAnimTask(animation.ped,animation.dict,animation.clip,2.0)
        RemoveAnimDict(animation.dict)
        animation=nil
    end
end
local function endSession(id,message)
    if id and (not session or session.id~=id) then return end
    session=nil; stopPending=false
    clearAnimation()
    SendNUIMessage({action='sessionStop'})
    if message then notify(message) end
end
local function beginSession(data)
    if session and session.id==data.id then return end
    endSession()
    session={id=data.id,net=data.net,total=data.total or 0,completed=data.completed or 0,limit=data.limit}
    SendNUIMessage({action='sessionStart',duration=data.duration,total=session.total,completed=session.completed,limit=session.limit,key=I.CancelKey})
    if P.Animation.Enabled then
        local id=data.id
        CreateThread(function()
            local a=P.Animation
            RequestAnimDict(a.Dictionary)
            local timeout=GetGameTimer()+3000
            while not HasAnimDictLoaded(a.Dictionary) and GetGameTimer()<timeout do Wait(25) end
            if session and session.id==id and HasAnimDictLoaded(a.Dictionary) then
                local ped=PlayerPedId()
                TaskPlayAnim(ped,a.Dictionary,a.Clip,4.0,-4.0,-1,a.Flags or 49,0.0,false,false,false)
                animation={ped=ped,dict=a.Dictionary,clip=a.Clip}
            else RemoveAnimDict(a.Dictionary) end
        end)
    end
end
local function activeVehicle(net)
    if type(net)~='number' or not NetworkDoesNetworkIdExist(net) then return 0 end
    local entity=NetworkGetEntityFromNetworkId(net)
    return entity~=0 and DoesEntityExist(entity) and IsEntityAVehicle(entity) and entity or 0
end
local function work(fn)
    if busy or stopping or not loggedIn then return end
    busy=true
    CreateThread(function()
        local ok,err=xpcall(fn,debug.traceback)
        busy=false
        if not ok then
            print('[aimeri_methvan] '..tostring(err))
            notify('Unable to complete interaction.','error')
        end
    end)
end
local function openDealer(id)
    if session or screen then return end
    work(function()
        local token=epoch
        local result=request('dealer',id)
        if epoch~=token or not loggedIn then return end
        if result.ok then
            ownRental=result.rental or nil
            show(result,{kind='dealer',dealer=id})
        else notify(result.message,'error') end
    end)
end
local function openLab(net)
    if session or screen then return end
    work(function()
        local token=epoch
        local permit=request('seat',net)
        if not permit.ok then notify(permit.message,'error'); return end
        if epoch~=token or not loggedIn then return end
        local veh=activeVehicle(net)
        if veh==0 then notify('The RV is no longer nearby.','error'); return end
        if not permit.alreadySeated then
            local success,complete=pcall(AimeriBridge.Progress,{
                duration=I.SeatEntryMs,label='Getting into the back seat...',canCancel=true,
                disable={move=true,car=true,combat=true,disableMovement=true,disableCarMovement=true,disableCombat=true}
            })
            if not success or not complete or epoch~=token or not loggedIn then return end
            permit=request('seat',net)
            if not permit.ok then notify(permit.message,'error'); return end
            veh=activeVehicle(net)
            if veh==0 or (not permit.alreadySeated and not IsVehicleSeatFree(veh,permit.seat)) then notify('The lab seat is unavailable.','error'); return end
            if not permit.alreadySeated then TaskWarpPedIntoVehicle(PlayerPedId(),veh,permit.seat) end
        end
        local deadline=GetGameTimer()+2000
        while GetPedInVehicleSeat(veh,V.LabSeat)~=PlayerPedId() and GetGameTimer()<deadline do Wait(50) end
        if GetPedInVehicleSeat(veh,V.LabSeat)~=PlayerPedId() then notify('Unable to enter the lab seat.','error'); return end
        Wait(350)
        if epoch~=token or not loggedIn then return end
        local result=request('lab',net)
        if not result.ok then
            Wait(400)
            if epoch~=token or not loggedIn then return end
            result=request('lab',net)
        end
        if epoch~=token or not loggedIn then return end
        if result.ok then show(result,{kind='lab',net=net}) else notify(result.message,'error') end
    end)
end

RegisterNUICallback('close',function(_,cb) close(); cb({ok=true}) end)
RegisterNUICallback('action',function(data,cb)
    local action=type(data)=='table' and data.action
    local context=screen
    if not context or busy or not loggedIn then cb({ok=false,message='Please wait.'}); return end
    if (context.kind=='dealer' and action~='rent' and action~='return' and action~='claim' and action~='refresh')
        or (context.kind=='lab' and action~='start' and action~='refresh') then
        cb({ok=false,message='Invalid action.'}); return
    end
    busy=true
    CreateThread(function()
        local token=epoch
        local ok,err=xpcall(function()
            local result
            if context.kind=='dealer' then
                result=request(action=='refresh' and 'dealer' or action,context.dealer)
                if result.ok and action=='rent' then
                    ownRental=result.rental
                    if result.keysWarning then notify('RV rented, but the keys provider is unavailable.','warning')
                    else notify('RV rented. Your vehicle is ready.','success') end
                elseif result.ok and action=='return' then
                    ownRental=nil; notify(result.message,'success')
                elseif result.ok and action=='claim' then notify(result.message,'inform') end
                if epoch==token and screen==context and result.ok then
                    if action~='refresh' then Wait(250); result=request('dealer',context.dealer) end
                    if result.ok then ownRental=result.rental or nil; SendNUIMessage({action='update',data=result}) end
                end
            elseif action=='refresh' then
                result=request('lab',context.net)
                if result.ok and epoch==token and screen==context then SendNUIMessage({action='update',data=result}) end
            else
                result=request('start',context.net,data.mode,data.cooks)
                if result.ok and loggedIn then
                    if epoch==token and screen==context then close() end
                    beginSession(result)
                elseif result.refresh and epoch==token and screen==context then
                    -- Inventory may have changed since the menu opened. Refresh the
                    -- server snapshot and preserve the player's bounded selection.
                    Wait(250)
                    if epoch==token and screen==context then
                        local preview=request('lab',context.net)
                        if preview.ok and epoch==token and screen==context then SendNUIMessage({action='update',data=preview}) end
                    end
                end
            end
            cb({ok=result.ok,message=result.message})
        end,debug.traceback)
        if not ok then
            print('[aimeri_methvan] '..tostring(err))
            cb({ok=false,message='Interaction failed. Please try again.'})
        end
        busy=false
    end)
end)

local function removeDealer(id)
    local entry=dealers[id]
    if not entry then return end
    if entry.provider then MethVanClientIntegrations.removeTarget(entry.ped,{entry.name},{entry.label},entry.provider) end
    if DoesEntityExist(entry.ped) then DeleteEntity(entry.ped) end
    dealers[id]=nil
end
local function spawnDealer(id,d)
    local model=joaat(d.model)
    if not IsModelInCdimage(model) or not IsModelValid(model) or not IsModelAPed(model) then return end
    RequestModel(model)
    local timeout=GetGameTimer()+3000
    while not HasModelLoaded(model) and GetGameTimer()<timeout and not stopping do Wait(50) end
    if not HasModelLoaded(model) or stopping or not loggedIn then SetModelAsNoLongerNeeded(model); return end
    local c=d.coords
    local ped=CreatePed(4,model,c.x,c.y,c.z+(d.pedZOffset or 0),c.w,false,false)
    SetModelAsNoLongerNeeded(model)
    if ped==0 or not DoesEntityExist(ped) then return end
    SetEntityAsMissionEntity(ped,true,true)
    SetEntityInvincible(ped,true)
    SetBlockingOfNonTemporaryEvents(ped,true)
    FreezeEntityPosition(ped,true)
    if d.scenario and d.scenario~='' then TaskStartScenarioInPlace(ped,d.scenario,0,true) end
    dealers[id]={ped=ped,name='aimeri_methvan_dealer_'..id,label=d.label or 'RV Rentals'}
end
local function targetDealer(id,entry,provider)
    if entry.provider==provider then return end
    if entry.provider then MethVanClientIntegrations.removeTarget(entry.ped,{entry.name},{entry.label},entry.provider); entry.provider=nil end
    if not provider or provider=='none' then return end
    local ok,added=pcall(AimeriBridge.AddEntityTarget,entry.ped,{{
        name=entry.name,label=entry.label,icon='fa-solid fa-key',distance=I.TargetDistance,
        canInteract=function() return loggedIn and not busy and not screen and not session end,
        onSelect=function() openDealer(id) end
    }},I.TargetDistance)
    if ok and added then entry.provider=provider end
end
local function removeVehicleTarget(veh)
    local entry=vehicleTargets[veh]
    if not entry then return end
    MethVanClientIntegrations.removeTarget(veh,{LAB_NAME},{LAB_LABEL},entry.provider)
    vehicleTargets[veh]=nil
end

-- A single low-frequency streaming loop manages nearby peds, initialization,
-- and local targets. Server rental records, not these presentation flags,
-- determine whether the player may enter or start a production session.
CreateThread(function()
    while not stopping do
        local st=status()
        local provider=st and st.ready and st.target or nil
        if loggedIn and st and st.ready then
            local pos=GetEntityCoords(PlayerPedId())
            local nearDealer=false
            for id,d in ipairs(Config.Dealers) do
                local distance=#(pos-vector3(d.coords.x,d.coords.y,d.coords.z))
                if distance<160.0 then nearDealer=true end
                local entry=dealers[id]
                if entry and (distance>I.DealerDespawnDistance or not DoesEntityExist(entry.ped)) then removeDealer(id); entry=nil end
                if not entry and distance<I.DealerSpawnDistance then spawnDealer(id,d); entry=dealers[id] end
                if entry then targetDealer(id,entry,provider) end
            end
            local seen={}
            local vehicles=(nearDealer or ownRental or P.Access~='owner') and GetGamePool('CVehicle') or {}
            for _,veh in ipairs(vehicles) do
                if DoesEntityExist(veh) and GetEntityModel(veh)==joaat(V.Model) and #(pos-GetEntityCoords(veh))<65.0 then
                    local state=Entity(veh).state
                    if state.aimeriMethvan==true then
                        local init=state.aimeriMethvanInit
                        if type(init)=='table' and NetworkHasControlOfEntity(veh) and type(init.plate)=='string'
                            and init.plate:match('^[A-Z0-9]+$') and #init.plate==8
                            and type(init.fuel)=='number' and init.fuel>=0 and init.fuel<=100 then
                            SetVehicleNumberPlateText(veh,init.plate)
                            MethVanClientIntegrations.setFuel(veh,init.fuel,init.provider)
                            state:set('aimeriMethvanInit',nil,true)
                        end
                        local net=NetworkGetNetworkIdFromEntity(veh)
                        if net~=0 and (P.Access~='owner' or (ownRental and ownRental.net==net)) then
                            seen[veh]=true
                            local old=vehicleTargets[veh]
                            if old and (old.net~=net or old.provider~=provider) then removeVehicleTarget(veh); old=nil end
                            if not old and provider and provider~='none' then
                                local targetNet=net
                                local ok,added=pcall(AimeriBridge.AddEntityTarget,veh,{{
                                    name=LAB_NAME,label=LAB_LABEL,icon='fa-solid fa-flask',distance=I.TargetDistance,
                                    canInteract=function() return loggedIn and not busy and not screen and not session end,
                                    onSelect=function() openLab(targetNet) end
                                }},I.TargetDistance)
                                if ok and added then vehicleTargets[veh]={net=net,provider=provider} end
                            end
                        end
                    end
                end
            end
            for veh in pairs(vehicleTargets) do if not seen[veh] then removeVehicleTarget(veh) end end
        else
            for id in pairs(dealers) do removeDealer(id) end
            for veh in pairs(vehicleTargets) do removeVehicleTarget(veh) end
        end
        Wait(loggedIn and 750 or 2000)
    end
end)

RegisterNetEvent('aimeri_methvan:client:rentalChanged',function(rental) ownRental=rental or nil end)
RegisterNetEvent('aimeri_methvan:client:productionTick',function(id,total,duration,completed,limit)
    if session and session.id==id then
        session.total=total; session.completed=completed; session.limit=limit
        SendNUIMessage({action='sessionTick',duration=duration,total=total,completed=completed,limit=limit})
    end
end)
RegisterNetEvent('aimeri_methvan:client:productionStopped',function(message,id) endSession(id,message) end)
RegisterCommand('+aimeri_methvan_stop',function()
    if not session or stopPending then return end
    stopPending=true
    local id=session.id
    CreateThread(function()
        local result=request('stop')
        stopPending=false
        if session and session.id==id then
            if result.ok then endSession(id,'Production stopped.') else notify(result.message,'error') end
        end
    end)
end,false)
RegisterCommand('-aimeri_methvan_stop',function() end,false)
RegisterKeyMapping('+aimeri_methvan_stop','Stop mobile lab production','keyboard',I.CancelKey)
if I.OpenCommand~='' then
    RegisterCommand(I.OpenCommand,function()
        local ped=PlayerPedId()
        local veh=GetVehiclePedIsIn(ped,false)
        if veh~=0 and NetworkGetEntityIsNetworked(veh) and GetPedInVehicleSeat(veh,V.LabSeat)==ped then
            openLab(NetworkGetNetworkIdFromEntity(veh))
        else notify('Sit in the rented RV lab seat first.','error') end
    end,false)
end

local function sync()
    if syncing or stopping then return end
    syncing=true
    CreateThread(function()
        for _=1,8 do
            if stopping then syncing=false; return end
            local st=status()
            local ok,isLogged=pcall(AimeriBridge.IsLoggedIn)
            if st and st.ready and ok and isLogged then
                loggedIn=true
                local result=request('sync')
                if result.ok then
                    if not loggedIn then syncing=false; return end
                    ownRental=result.rental or nil
                    if result.session then beginSession(result.session) end
                    syncing=false
                    return
                end
            end
            Wait(1500)
        end
        syncing=false
    end)
end
AddEventHandler('aimeri_bridge:client:ready',sync)
AddEventHandler('aimeri_bridge:client:playerLoaded',sync)
AddEventHandler('aimeri_bridge:client:playerUnloaded',function()
    loggedIn=false; ownRental=nil; close(); endSession()
end)
AddEventHandler('onClientResourceStart',function(name)
    if name==GetCurrentResourceName() then
        -- Clear only this resource's NUI and focus before attempting player sync.
        close()
        endSession()
        sync()
    end
end)
AddEventHandler('onResourceStop',function(name)
    if name~=GetCurrentResourceName() then return end
    stopping=true; close(); endSession()
    for id in pairs(dealers) do removeDealer(id) end
    for veh in pairs(vehicleTargets) do removeVehicleTarget(veh) end
end)
