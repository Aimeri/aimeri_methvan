-- Only the server creates/removes entries. Clients render a local loop for
-- each relevant streamed vehicle, without networked particle duplication.
-- A global state snapshot contains network IDs, not player IDs, coordinates
-- or inventory data. It is written only on state transitions.
MethVanSmoke = {}
local config=Config.Smoke
local KEY='aimeri_methvan:smoke'
local records={}
local sequence=0
local dirty=true
local warning=false

local function publish()
    if not dirty then return end
    local snapshot={}
    for net, entry in pairs(records) do
        snapshot[#snapshot+1]={net=net,token=entry.token,phase=entry.expiresAt and 'linger' or 'active'}
    end
    table.sort(snapshot,function(a,b) return a.net<b.net end)
    local ok,err=pcall(function() GlobalState[KEY]=snapshot end)
    if ok then dirty=false;warning=false
    elseif not warning then
        warning=true
        print(('[aimeri_methvan] Smoke state replication failed: %s'):format(tostring(err)))
    end
end

local function valid(rental)
    return rental and rental.entity and rental.entity~=0 and rental.net and rental.net>0
        and DoesEntityExist(rental.entity) and NetworkGetNetworkIdFromEntity(rental.entity)==rental.net
        and GetEntityModel(rental.entity)==joaat(Config.Vehicle.Model)
end

function MethVanSmoke.start(rental)
    if not config.Enabled or not valid(rental) then return end
    local net=rental.net
    local existing=records[net]
    if existing and existing.rental==rental then
        if existing.expiresAt then existing.expiresAt=nil;dirty=true;publish() end
        return
    end
    sequence=sequence+1
    records[net]={rental=rental,token=sequence}
    dirty=true;publish()
end

function MethVanSmoke.clear(rental)
    if not rental or not rental.net then return end
    local entry=records[rental.net]
    if not entry or entry.rental~=rental then return end
    records[rental.net]=nil
    dirty=true;publish()
end

function MethVanSmoke.linger(rental)
    if not rental or not rental.net then return end
    local entry=records[rental.net]
    if not entry or entry.rental~=rental or entry.expiresAt then return end
    if not config.Enabled or not valid(rental) then MethVanSmoke.clear(rental);return end
    local seconds=math.random(config.LingerMinSeconds,config.LingerMaxSeconds)
    if seconds==0 then MethVanSmoke.clear(rental);return end
    entry.expiresAt=GetGameTimer()+seconds*1000
    dirty=true;publish()
end

function MethVanSmoke.tick(now)
    for net,entry in pairs(records) do
        if not valid(entry.rental) or (entry.expiresAt and now>=entry.expiresAt) then
            records[net]=nil;dirty=true
        end
    end
    publish()
end

function MethVanSmoke.shutdown()
    records={};dirty=true;publish()
end

-- Clear any stale snapshot from a prior resource instance at startup.
MethVanSmoke.shutdown()
