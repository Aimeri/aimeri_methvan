Config = {}

-- Original v1 location and economy. All amounts are fictional in-game items.
Config.Dealers = {
    {
        label = 'RV Dealer',
        model = 'a_f_y_rurmeth_01',
        coords = vector4(1979.48, 3047.35, 47.22, 201.36),
        pedZOffset = -1.0,
        scenario = 'WORLD_HUMAN_STAND_IMPATIENT',
        spawns = { vector4(1980.72, 3037.91, 47.06, 58.63) },
        -- Return near this point; the customer must also be near the dealer.
        returnCoords = vector3(1980.72, 3037.91, 47.06),
        maxRentals = 4, -- simultaneously active rentals for this dealer
    },
}

Config.Rental = {
    CurrencyItem = 'black_money',
    CurrencyLabel = 'Black Money',
    Fee = 500,
    RefundPercent = 50,
    DamageAffectsRefund = false, -- optional: minimum of body/engine condition
    ExpiryMinutes = 0,          -- 0 disables expiration; expiry forfeits refund
    DisconnectGraceSeconds = 60, -- reclaim after grace; no refund for abandonment
    BorrowCooldownSeconds = 3,
    DealerDistance = 3.5,
    ReturnDistance = 8.0,
    SpawnClearRadius = 5.0,
}

Config.Vehicle = {
    Model = 'journey',
    Label = 'Journey RV',
    Type = 'automobile', -- OneSync server setter vehicle type
    PlatePrefix = 'MV',  -- two uppercase alphanumeric characters, plus six digits
    LabSeat = 1,
    PassengerSeats = 5, -- used for empty vehicle check (-1 to 4)
    FuelMin = 80,
    FuelMax = 100,
    StationarySpeed = 0.8, -- meters/second
}

Config.Production = {
    DurationMs = 10000,
    Ingredients = {
        { name = 'acetone', label = 'Acetone', amount = 3 },
        { name = 'lithium', label = 'Lithium', amount = 1 },
    },
    Output = { name = 'meth', label = 'Meth', amount = 1 },
    Repeat = true, -- default menu mode (true = Repeat, false = One Cook); players may switch
    RequireStationary = true,
    Access = 'owner', -- owner | sameGang | sameJob; only owner may return
    -- Generic visual working animation, optional; disabled by default because
    -- certain seat/vehicle combinations do not support upper-body animations.
    Animation = {
        Enabled = false,
        Dictionary = 'anim@heists@prison_heiststation@cop_reactions',
        Clip = 'cop_b_idle',
        Flags = 49,
    },
}

-- Roof smoke is synchronized for every nearby player. A random linger
-- duration is selected by the server at the end of each cooking session.
Config.Smoke = {
    Enabled = true,
    Asset = 'core',
    Effect = 'ent_amb_smoke_general',
    Scale = 1.5,
    LingerMinSeconds = 30,
    LingerMaxSeconds = 60,
    RenderDistance = 150.0, -- meters; only for clients with the RV streamed in
    RoofOffset = { x = 0.0, y = -0.6, z = 0.12 }, -- z is above model roof
}

Config.Interaction = {
    TargetDistance = 2.5,
    VehicleDistance = 4.0,
    DealerSpawnDistance = 85.0,
    DealerDespawnDistance = 110.0,
    SeatEntryMs = 2500,
    OpenCommand = 'methvan', -- convenient when already in the correct seat; '' disables
    CancelKey = 'X',
}

-- Provider-specific integrations are separate from framework logic. Auto picks
-- an installed provider and falls back to native fuel / no keys with warning.
Config.Integrations = {
    Fuel = 'auto', -- auto | ox_fuel | ps-fuel | LegacyFuel | qb-fuel | native | none
    Keys = 'auto', -- auto | qbx_vehiclekeys | qb-vehiclekeys | legacy | none
    RequireKeys = false, -- true rejects rentals if no supported key provider works
    Experience = {
        Enabled = false,
        Event = '', -- local server event; handled by your experience resource
        Category = 'methvan',
        Amount = 1,
    },
    Dispatch = {
        Enabled = false,
        Event = '', -- local SERVER event; adapt payload in server/integrations.lua
        ChancePercent = 10,
        CooldownSeconds = 120,
    },
}

Config.Debug = false
