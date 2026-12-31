-- Defaults are also applied to an older, customized config.lua.
-- Smoke is a visual effect only and does not influence production or rewards.
local S = type(Config.Smoke)=='table' and Config.Smoke or {}
local function number(value, default, min, max)
    if type(value)~='number' or value~=value or value==math.huge or value==-math.huge then return default end
    return math.max(min,math.min(max,value))
end
local function str(value, default)
    return type(value)=='string' and value~='' and value or default
end
local offset = type(S.RoofOffset)=='table' and S.RoofOffset or {}
local lingerMin = math.floor(number(S.LingerMinSeconds,30,0,3600))
local lingerMax = math.floor(number(S.LingerMaxSeconds,60,0,3600))
Config.Smoke = {
    Enabled = S.Enabled~=false,
    Asset = str(S.Asset,'core'),
    Effect = str(S.Effect,'ent_amb_smoke_general'),
    Scale = number(S.Scale,1.35,0.1,5.0),
    LingerMinSeconds = math.min(lingerMin,lingerMax),
    LingerMaxSeconds = math.max(lingerMin,lingerMax),
    RenderDistance = number(S.RenderDistance,150.0,10.0,300.0),
    RoofOffset = {
        x = number(offset.x,0.0,-10.0,10.0),
        y = number(offset.y,-0.6,-10.0,10.0),
        z = number(offset.z,0.12,-5.0,5.0),
    },
}
