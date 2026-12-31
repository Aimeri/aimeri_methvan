-- Add shared_script '@aimeri_bridge/import.lua' to a dependent resource.
-- The proxy forwards calls to the bridge resource exports; use AimeriBridge.Function(...).
AimeriBridge = setmetatable({}, {
    __index = function(_, key)
        return function(...)
            local bridge = exports['aimeri_bridge']
            local fn = bridge[key]
            if not fn then error(('aimeri_bridge export "%s" is unavailable'):format(tostring(key)), 2) end
            -- Invoke the export with the exports proxy as its receiver.
            -- This preserves the same argument layout as:
            -- exports['aimeri_bridge']:ExportName(...)
            return fn(bridge, ...)
        end
    end
})
