MethVanClientIntegrations = {}
function MethVanClientIntegrations.setFuel(vehicle, amount, provider)
    if not DoesEntityExist(vehicle) or provider == 'none' then return end
    SetVehicleFuelLevel(vehicle, amount + 0.0)
    if provider == 'native' or provider == 'ox_fuel' then return end
    if GetResourceState(provider) ~= 'started' then
        print(('[aimeri_methvan] Fuel provider %s missing; native fuel applied.'):format(provider))
        return
    end
    local ok, err = pcall(function()
        local proxy = exports[provider]
        return proxy.SetFuel(proxy, vehicle, amount)
    end)
    if not ok then print(('[aimeri_methvan] Fuel export error: %s'):format(tostring(err))) end
end

-- Bridge v1.0.7 exposes AddEntityTarget but no removal export.
-- Remove only our option names/labels using the matching target provider.
function MethVanClientIntegrations.removeTarget(entity, names, labels, provider)
    if not provider or GetResourceState(provider) ~= 'started' then return end
    pcall(function()
        if provider == 'ox_target' then exports.ox_target:removeLocalEntity(entity, names)
        elseif provider == 'qb-target' then exports['qb-target']:RemoveTargetEntity(entity, labels) end
    end)
end
