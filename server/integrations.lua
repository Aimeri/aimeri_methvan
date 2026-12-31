MethVanIntegrations = {}

local function started(resource)
    return GetResourceState(resource) == 'started'
end

local function choose(config, choices, fallback)
    if config ~= 'auto' then return config end
    for _, resource in ipairs(choices) do
        if started(resource) then return resource end
    end
    return fallback
end

function MethVanIntegrations.fuelProvider()
    return choose(Config.Integrations.Fuel, { 'ox_fuel', 'ps-fuel', 'LegacyFuel', 'qb-fuel' }, 'native')
end

function MethVanIntegrations.keysProvider()
    return choose(Config.Integrations.Keys, { 'qbx_vehiclekeys', 'qb-vehiclekeys' }, 'none')
end

function MethVanIntegrations.giveKeys(src, vehicle, plate, provider)
    if provider == 'none' then return false, 'No keys provider configured.' end
    if provider == 'legacy' then
        TriggerClientEvent('vehiclekeys:client:SetOwner', src, plate)
        return true
    end
    if not started(provider) then return false, provider .. ' is not started.' end
    local ok, result = pcall(function()
        if provider == 'qbx_vehiclekeys' then
            return exports.qbx_vehiclekeys:GiveKeys(src, vehicle, true)
        elseif provider == 'qb-vehiclekeys' then
            return exports['qb-vehiclekeys']:GiveKeys(src, plate)
        end
        return false
    end)
    if ok and result ~= false then return true end
    -- Older qb-vehiclekeys releases supported the legacy client event.
    -- Use it explicitly via Keys='legacy' for those installations.
    return false, ('%s key grant failed: %s'):format(provider, tostring(result))
end

function MethVanIntegrations.removeKeys(src, vehicle, plate, provider)
    if not src or not provider or not started(provider) then return end
    pcall(function()
        if provider == 'qbx_vehiclekeys' then exports.qbx_vehiclekeys:RemoveKeys(src, vehicle, true)
        elseif provider == 'qb-vehiclekeys' then exports['qb-vehiclekeys']:RemoveKeys(src, plate) end
    end)
end

function MethVanIntegrations.cycle(src, cid, rental)
    -- Server-local extension points; do not register these as network events.
    local xp = Config.Integrations.Experience
    if xp.Enabled and type(xp.Event) == 'string' and xp.Event ~= '' then
        TriggerEvent(xp.Event, src, cid, xp.Category, xp.Amount)
    end
    local dispatch = Config.Integrations.Dispatch
    local now = GetGameTimer()
    if dispatch.Enabled and type(dispatch.Event) == 'string' and dispatch.Event ~= ''
        and now >= (rental.nextDispatch or 0)
        and math.random(100) <= dispatch.ChancePercent then
        rental.nextDispatch = now + dispatch.CooldownSeconds * 1000
        TriggerEvent(dispatch.Event, src, GetEntityCoords(rental.entity), rental.plate)
    end
end
