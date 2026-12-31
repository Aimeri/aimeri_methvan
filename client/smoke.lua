-- Locally render smoke for every replicated active/lingering RV within
-- viewing distance, independent of the player's ownership or menu state.
local config=Config.Smoke
if not config.Enabled then return end

local KEY='aimeri_methvan:smoke'
local handles={}
local retries={}
local assetRequested=false
local nextAssetRequest=0
local stopping=false

local function remove(net)
    local entry=handles[net]
    if entry then
        if DoesParticleFxLoopedExist(entry.handle) then StopParticleFxLooped(entry.handle,false) end
        handles[net]=nil
    end
end

local function releaseAsset()
    if assetRequested then RemoveNamedPtfxAsset(config.Asset) end
    assetRequested=false
    nextAssetRequest=0
end

local function stopAll()
    for net in pairs(handles) do remove(net) end
    retries={}
    releaseAsset()
end

local function entityFor(net)
    if type(net)~='number' or net~=math.floor(net) or net<=0 or not NetworkDoesNetworkIdExist(net) then return nil end
    local entity=NetworkGetEntityFromNetworkId(net)
    if entity==0 or not DoesEntityExist(entity) or not IsEntityAVehicle(entity)
        or GetEntityModel(entity)~=joaat(Config.Vehicle.Model) then return nil end
    -- Ignore another vehicle if this net ID was recently recycled; the tag is
    -- only used to decide whether to render, not to authorize gameplay.
    if Entity(entity).state.aimeriMethvan~=true then return nil end
    return entity
end

local function loadAsset(now)
    if HasNamedPtfxAssetLoaded(config.Asset) then return true end
    -- Nonblocking requests, throttled if a configured dictionary is invalid.
    if now>=nextAssetRequest then
        RequestNamedPtfxAsset(config.Asset)
        assetRequested=true
        nextAssetRequest=now+2000
    end
    return false
end

local function attach(net,token,entity,now)
    local retry=retries[net]
    if retry and retry.token==token and now<retry.at then return end
    local _,max=GetModelDimensions(GetEntityModel(entity))
    local roofZ=max.z+config.RoofOffset.z
    UseParticleFxAsset(config.Asset)
    local handle=StartParticleFxLoopedOnEntity(config.Effect,entity,
        config.RoofOffset.x,config.RoofOffset.y,roofZ,
        0.0,0.0,0.0,config.Scale,false,false,false)
    if type(handle)=='number' and handle~=0 then
        handles[net]={handle=handle,entity=entity,token=token}
        retries[net]=nil
    else
        retries[net]={token=token,at=now+3000}
        if Config.Debug then print('[aimeri_methvan] Smoke effect unavailable: '..config.Asset..' / '..config.Effect) end
    end
end

CreateThread(function()
    while not stopping do
        local snapshot=GlobalState[KEY]
        local ped=PlayerPedId()
        local nearby={}
        if type(snapshot)=='table' and ped~=0 and DoesEntityExist(ped) then
            local pos=GetEntityCoords(ped)
            for _,record in pairs(snapshot) do
                if type(record)=='table' and type(record.token)=='number'
                    and (record.phase=='active' or record.phase=='linger') then
                    local entity=entityFor(record.net)
                    if entity and #(pos-GetEntityCoords(entity))<=config.RenderDistance then
                        nearby[record.net]={entity=entity,token=record.token}
                    end
                end
            end
        end
        for net, running in pairs(handles) do
            local wanted=nearby[net]
            if not wanted or wanted.token~=running.token or wanted.entity~=running.entity
                or not DoesParticleFxLoopedExist(running.handle) then
                remove(net)
            end
        end
        for net in pairs(retries) do if not nearby[net] then retries[net]=nil end end
        if next(nearby) then
            local now=GetGameTimer()
            if loadAsset(now) then
                for net,wanted in pairs(nearby) do
                    if not handles[net] then attach(net,wanted.token,wanted.entity,now) end
                end
            end
        else
            releaseAsset()
        end
        -- No game-pool scan, networked particle events or per-frame loops.
        Wait(500)
    end
end)

AddEventHandler('onResourceStop',function(name)
    if name~=GetCurrentResourceName() then return end
    stopping=true;stopAll()
end)
