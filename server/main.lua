local PREFIX = 'aimeri_methvan:server:local:'
local rentals, byNet, actorSessions, requests, lastRequest, lastBorrow = {}, {}, {}, {}, {}, {}
local spawnClaims, dealerClaims, usedPlates = {}, {}, {}
local credits, ledgerReady, creditLocks = {}, true, {}
local ledgerKey = 'aimeri_methvan:credits:v1'
local stopping = false
local R, V, P, I = Config.Rental, Config.Vehicle, Config.Production, Config.Interaction
local MAX_COOKS = 2147483647 -- bounded safe integer for client/server serialization

local function log(msg) print('[aimeri_methvan] ' .. tostring(msg)) end
local function fail(msg) return { ok = false, message = msg } end
local function ok(t) t = t or {}; t.ok = true; return t end
local function finite(v) return type(v)=='number' and v==v and v~=math.huge and v~=-math.huge end
local function integer(v, lo, hi) return finite(v) and v%1==0 and v>=lo and v<=hi end
local function clamp(v,lo,hi) return math.max(lo,math.min(hi,v)) end
local function dist(a,b) return #(vector3(a.x,a.y,a.z)-vector3(b.x,b.y,b.z)) end
local function itemName(v) return type(v)=='string' and v~='' end

-- Fail early on invalid economy settings rather than allowing impossible transactions.
assert(integer(R.Fee,0,100000000) and finite(R.RefundPercent) and R.RefundPercent>=0 and R.RefundPercent<=100, 'Invalid rental fee/refund')
assert(itemName(R.CurrencyItem) and integer(P.DurationMs,1000,3600000), 'Invalid currency or duration')
assert(integer(V.LabSeat,0,20) and integer(V.PassengerSeats,V.LabSeat+1,21), 'Invalid vehicle seat configuration')
assert(integer(V.FuelMin,0,100) and integer(V.FuelMax,V.FuelMin,100), 'Invalid fuel range')
assert(type(V.PlatePrefix)=='string' and V.PlatePrefix:match('^[A-Z0-9][A-Z0-9]$'), 'PlatePrefix requires two uppercase letters/digits')
assert(P.Access=='owner' or P.Access=='sameGang' or P.Access=='sameJob', 'Invalid Production.Access')
assert(type(P.Ingredients)=='table' and #P.Ingredients>0, 'Configure at least one inventory requirement')
assert(itemName(P.Output.name) and integer(P.Output.amount,1,1000000), 'Invalid production output')
local seenIngredients = {}
for _, entry in ipairs(P.Ingredients) do
    assert(itemName(entry.name) and integer(entry.amount,1,1000000) and not seenIngredients[entry.name]
        and entry.name~=P.Output.name,'Invalid or duplicate inventory requirement')
    seenIngredients[entry.name] = true
end
for _, d in ipairs(Config.Dealers) do
    assert(d.coords and d.returnCoords and type(d.spawns)=='table' and #d.spawns>0 and integer(d.maxRentals,1,1000), 'Invalid dealer configuration')
end
assert(#Config.Dealers>0,'At least one dealer is required')
assert(finite(R.ExpiryMinutes) and R.ExpiryMinutes>=0 and finite(R.DisconnectGraceSeconds) and R.DisconnectGraceSeconds>=0, 'Invalid rental expiration settings')
assert(finite(R.DealerDistance) and R.DealerDistance>0 and finite(R.ReturnDistance) and R.ReturnDistance>0 and finite(R.SpawnClearRadius) and R.SpawnClearRadius>0, 'Invalid rental distances')

local function currentId(src)
    if not src or not GetPlayerName(src) then return nil end
    local success, id = pcall(AimeriBridge.GetIdentifier, src)
    if success and type(id)=='string' and id~='' then return id end
end

local function notify(src, message, kind)
    if src and GetPlayerName(src) then
        local success, err = pcall(AimeriBridge.Notify, src, message, kind or 'inform', 5000, 'Mobile Lab')
        if not success then log(err) end
    end
end

local function statusReady()
    local success, status = pcall(AimeriBridge.GetStatus)
    return success and status and status.ready and (status.inventory=='ox_inventory' or status.inventory=='qb-inventory')
        and GetResourceState(status.inventory)=='started'
end

local function availablePed(src)
    local ped = GetPlayerPed(src)
    if not ped or ped==0 or not DoesEntityExist(ped) or GetEntityHealth(ped)<=0 then return nil end
    return ped
end

local function count(src, item)
    -- Bridge v1.0.7's qb-inventory GetItemCount can return only one stack.
    -- Aggregate via its player-data API for accurate display and validation.
    local status = AimeriBridge.GetStatus()
    if status and status.inventory=='qb-inventory' then
        local data = AimeriBridge.GetPlayerData(src)
        local total = 0
        for _, slot in pairs(data and data.items or {}) do
            if slot and slot.name==item then total=total+math.max(0, tonumber(slot.amount or slot.count) or 0) end
        end
        return total
    end
    local n = AimeriBridge.GetItemCount(src,item)
    assert(finite(n) and n>=0,'Inventory count unavailable for '..item)
    return n
end

-- Mutations have three outcomes. An exception (or missing result) is ambiguous:
-- don't blindly retry or mint compensation for a transaction we cannot verify.
local function mutation(fn, src, item, amount, slot)
    if amount==0 then return 'done' end
    local success, result = pcall(fn,src,item,amount,nil,slot)
    if success and result==true then return 'done' end
    if success and result==false then return 'rejected' end
    log(('UNCERTAIN inventory operation src=%s item=%s amount=%s result=%s'):format(src,item,amount,tostring(result)))
    return 'uncertain'
end

-- qb-inventory may split an item over multiple slots. Return only confirmed
-- debits so a partial failure can be recovered without guessing.
local function debitItems(src,cid,item,amount,stillAllowed,onDebit)
    if amount==0 then return 'done' end
    local function take(n,slot)
        if currentId(src)~=cid or not stillAllowed() then return 'rejected' end
        local result=mutation(AimeriBridge.RemoveItem,src,item,n,slot)
        if result=='done' then onDebit(n) end
        return result
    end
    local status=AimeriBridge.GetStatus()
    if status.inventory~='qb-inventory' then return take(amount) end
    local data=AimeriBridge.GetPlayerData(src)
    local remaining=amount
    for key,stack in pairs(data and data.items or {}) do
        if remaining<=0 then break end
        if stack and stack.name==item then
            local n=math.min(remaining,math.max(0,math.floor(tonumber(stack.amount or stack.count) or 0)))
            if n>0 then
                local slot=tonumber(stack.slot or key)
                if not slot then return 'rejected' end
                local result=take(n,slot)
                if result~='done' then return result end
                remaining=remaining-n
            end
        end
    end
    return remaining==0 and 'done' or 'rejected'
end

local function persist()
    local success, err = pcall(function() SetResourceKvp(ledgerKey,json.encode(credits)) end)
    if not success then ledgerReady=false; log('Credit ledger unavailable: '..tostring(err)) end
    return success
end

do
    local success, encoded = pcall(GetResourceKvpString,ledgerKey)
    if not success then ledgerReady=false; log('Credit ledger unavailable: '..tostring(encoded))
    elseif encoded and encoded~='' then
        local decoded, result = pcall(json.decode,encoded)
        if decoded and type(result)=='table' then
            credits=result
            for _, entries in pairs(credits) do
                if type(entries)~='table' then ledgerReady=false; break end
                for _, entry in ipairs(entries) do
                    if type(entry)~='table' or not itemName(entry.item) or not integer(entry.amount,1,100000000)
                        or (entry.state~='pending' and entry.state~='paying' and entry.state~='uncertain') then
                        ledgerReady=false; break
                    end
                    if entry.state=='paying' then entry.state='uncertain' end
                end
            end
            if ledgerReady then persist() else log('Credit ledger requires manual repair; rentals disabled.') end
        else ledgerReady=false; log('Credit ledger could not be decoded; rentals disabled.') end
    end
end

local function payEntry(cid, entries, index, src)
    local entry = entries[index]
    if not ledgerReady or not entry or entry.state~='pending' or currentId(src)~=cid then return false end
    if creditLocks[cid] then return false end
    creditLocks[cid]=true
    local can, allowed = pcall(AimeriBridge.CanCarryItem,src,entry.item,entry.amount)
    if not can or allowed~=true or currentId(src)~=cid or entry.state~='pending' then creditLocks[cid]=nil; return false end
    entry.state='paying'
    if not persist() then entry.state='uncertain'; creditLocks[cid]=nil; return false end
    local result=mutation(AimeriBridge.AddItem,src,entry.item,entry.amount)
    if result=='done' then
        for i,v in ipairs(entries) do if v==entry then table.remove(entries,i); break end end
        if #entries==0 then credits[cid]=nil end
        persist()
        creditLocks[cid]=nil
        return true
    end
    entry.state=result=='rejected' and 'pending' or 'uncertain'
    persist()
    creditLocks[cid]=nil
    if entry.state=='uncertain' then log(('Manual reconciliation required: %s %s x%s'):format(cid,entry.item,entry.amount)) end
    return false
end

-- Persist known owed items before calling the inventory. Pending credits are
-- recoverable at a dealer. A crash during payout leaves an uncertain entry
-- for staff review rather than allowing a second automatic payout.
local function credit(cid, src, item, amount, reason)
    if amount<=0 then return true end
    if not ledgerReady then log(('UNRECORDED credit %s %s x%s (%s); manual reconciliation required'):format(cid,item,amount,reason)); return false end
    local entries=credits[cid] or {}
    credits[cid]=entries
    entries[#entries+1]={item=item,amount=amount,state='pending',reason=reason}
    log(('Credit recorded: %s %s x%s (%s)'):format(cid,item,amount,reason))
    if not ledgerReady or not persist() then return false end
    return payEntry(cid,entries,#entries,src)
end

local function creditSummary(cid)
    local pending, uncertain=0,0
    for _, entry in ipairs(credits[cid] or {}) do
        if entry.state=='pending' then pending=pending+1 else uncertain=uncertain+1 end
    end
    return pending,uncertain
end

local function dealerAt(src,id)
    if not integer(id,1,#Config.Dealers) then return nil end
    local ped=availablePed(src)
    local d=Config.Dealers[id]
    if not ped or GetVehiclePedIsIn(ped,false)~=0 or dist(GetEntityCoords(ped),d.coords)>R.DealerDistance then return nil end
    return d
end

local function validVehicle(r)
    return r and not r.pending and r.entity and r.entity~=0 and DoesEntityExist(r.entity)
        and NetworkGetNetworkIdFromEntity(r.entity)==r.net and byNet[r.net]==r
        and GetEntityModel(r.entity)==joaat(V.Model)
end

local function authorized(src,cid,r)
    if not validVehicle(r) or GetPlayerRoutingBucket(src)~=GetEntityRoutingBucket(r.entity) then return false end
    if cid==r.cid and src==r.src then return true end
    if P.Access=='owner' or currentId(r.src)~=r.cid then return false end
    local getter=P.Access=='sameGang' and AimeriBridge.GetGang or AimeriBridge.GetJob
    local a,b=getter(src),getter(r.src)
    local name=a and a.name
    return type(name)=='string' and name~='' and name~='none' and name~='unemployed' and b and b.name==name
end

local function resolve(src,cid,net)
    if not integer(net,1,2147483647) then return nil end
    local r=byNet[net]
    if not authorized(src,cid,r) then return nil end
    return r
end

local function playerAtLab(src,cid,r)
    local ped=availablePed(src)
    if not ped or not authorized(src,cid,r) then return false,'That rental is no longer accessible.' end
    if GetVehiclePedIsIn(ped,false)~=r.entity or GetPedInVehicleSeat(r.entity,V.LabSeat)~=ped then
        return false,'You must remain in the configured lab seat.'
    end
    if P.RequireStationary and GetEntitySpeed(r.entity)>V.StationarySpeed then return false,'Park the RV before continuing.' end
    if GetVehicleEngineHealth(r.entity)<=0 then return false,'The RV is no longer operational.' end
    local data=AimeriBridge.GetPlayerData(src)
    if not data or (data.metadata and (data.metadata.isdead or data.metadata.inlaststand)) then return false,'Your character is unable to work.' end
    return true
end

local function condition(r)
    if not validVehicle(r) then return 0 end
    return math.floor(clamp(math.min(GetVehicleBodyHealth(r.entity),GetVehicleEngineHealth(r.entity))/10,0,100))
end

local function refundFor(r)
    local rate=R.RefundPercent/100
    if R.DamageAffectsRefund then rate=rate*condition(r)/100 end
    return math.floor(r.paid*rate)
end

local function rentalSummary(r)
    if not validVehicle(r) then return nil end
    return {net=r.net,plate=r.plate,label=V.Label,dealer=r.dealer,paid=r.paid,refund=refundFor(r),condition=condition(r)}
end

local function stopSession(r,message)
    local session=r and r.session
    if not session then return end
    local wasActive=session.active
    session.active=false
    if actorSessions[session.src]==r then actorSessions[session.src]=nil end
    if not r.processing then r.session=nil end
    if wasActive then MethVanSmoke.linger(r) end
    if wasActive and currentId(session.src)==session.cid then
        TriggerClientEvent('aimeri_methvan:client:productionStopped',session.src,message or 'Production stopped.',session.id)
    end
end

local function forget(r,reason)
    stopSession(r,reason)
    MethVanSmoke.clear(r)
    if r.net and byNet[r.net]==r then byNet[r.net]=nil end
    if rentals[r.cid]==r then rentals[r.cid]=nil end
    if currentId(r.src)==r.cid then TriggerClientEvent('aimeri_methvan:client:rentalChanged',r.src,false) end
end

local function removeVehicle(r)
    if not r.entity or r.entity==0 or not DoesEntityExist(r.entity) then return true end
    if r.net and NetworkGetNetworkIdFromEntity(r.entity)~=r.net then return true end
    if currentId(r.src)==r.cid then MethVanIntegrations.removeKeys(r.src,r.entity,r.plate,r.keys) end
    DeleteEntity(r.entity)
    local deadline=GetGameTimer()+3000
    while DoesEntityExist(r.entity) and GetGameTimer()<deadline do Wait(50) end
    if DoesEntityExist(r.entity) then
        if currentId(r.src)==r.cid then MethVanIntegrations.giveKeys(r.src,r.entity,r.plate,r.keys) end
        return false
    end
    return true
end

local function countDealer(id)
    local n=0
    for _, r in pairs(rentals) do if r.dealer==id then n=n+1 end end
    return n
end

local function occupied(pos,bucket)
    for _, veh in ipairs(GetAllVehicles()) do
        if DoesEntityExist(veh) and GetEntityRoutingBucket(veh)==bucket and dist(GetEntityCoords(veh),pos)<R.SpawnClearRadius then return true end
    end
    for _, id in ipairs(GetPlayers()) do
        local src=tonumber(id)
        local ped=GetPlayerPed(src)
        if ped and ped~=0 and GetPlayerRoutingBucket(src)==bucket and dist(GetEntityCoords(ped),pos)<R.SpawnClearRadius then return true end
    end
    -- Nearby reservations also protect overlapping spawn points at other dealers.
    for _, claim in pairs(spawnClaims) do
        if claim.bucket==bucket and dist(claim.pos,pos)<R.SpawnClearRadius*2 then return true end
    end
    return false
end

local function uniquePlate()
    local active={}
    for _, veh in ipairs(GetAllVehicles()) do
        if DoesEntityExist(veh) then
            local text=GetVehicleNumberPlateText(veh)
            if type(text)=='string' then active[text:gsub('%s+','')]=true end
        end
    end
    for _=1,100 do
        local plate=V.PlatePrefix..('%06d'):format(math.random(0,999999))
        if not usedPlates[plate] and not active[plate] then usedPlates[plate]=true; return plate end
    end
    error('No unique plate available')
end

local function dealerData(src,cid,id)
    local d=dealerAt(src,id)
    if not d then return fail('Approach the rental dealer on foot.') end
    local r=rentals[cid]
    local pending,uncertain=creditSummary(cid)
    local available=0
    for _, pos in ipairs(d.spawns) do if not occupied(pos,GetPlayerRoutingBucket(src)) then available=available+1 end end
    local summary=rentalSummary(r)
    local canReturn=summary and r.dealer==id and r.src==src and not r.processing and not r.returning
        and dist(GetEntityCoords(r.entity),d.returnCoords)<=R.ReturnDistance and GetEntitySpeed(r.entity)<=V.StationarySpeed or false
    local balance=count(src,R.CurrencyItem)
    return ok({ mode='dealer', dealer=id, label=d.label, vehicle=V.Label, fee=R.Fee,
        currency=R.CurrencyLabel,balance=balance,baseRefund=math.floor(R.Fee*R.RefundPercent/100),
        refundPercent=R.RefundPercent,damageRefund=R.DamageAffectsRefund,active=countDealer(id),capacity=d.maxRentals,
        rental=summary, pending=pending, uncertain=uncertain,
        canRent=ledgerReady and not r and countDealer(id)<d.maxRentals and available>0 and balance>=R.Fee,
        canReturn=canReturn, spawnAvailable=available>0, ownRentalPending=r and not summary or false })
end

local function rent(src,cid,id)
    local d=dealerAt(src,id)
    if not d then return fail('Approach the dealer on foot.') end
    if not ledgerReady then return fail('The rental ledger is unavailable. Contact staff.') end
    if rentals[cid] then return fail('You already have an RV rental.') end
    if lastBorrow[cid] and GetGameTimer()-lastBorrow[cid]<R.BorrowCooldownSeconds*1000 then return fail('Please wait before renting again.') end
    if countDealer(id)>=d.maxRentals or dealerClaims[id] then return fail('The dealer is busy or has no available rentals.') end
    if count(src,R.CurrencyItem)<R.Fee then return fail('You do not have enough '..R.CurrencyLabel..'.') end
    -- Recheck after inventory export: another same-character request may have yielded.
    if rentals[cid] or countDealer(id)>=d.maxRentals or dealerClaims[id] then return fail('The rental is no longer available.') end
    local bucket=GetPlayerRoutingBucket(src)
    local spawn
    for _, pos in ipairs(d.spawns) do if not occupied(pos,bucket) then spawn=pos; break end end
    if not spawn then return fail('All nearby RV spawn positions are blocked.') end
    local r={cid=cid,src=src,dealer=id,paid=0,pending=true,bucket=bucket,created=GetGameTimer()}
    rentals[cid]=r; dealerClaims[id]=r; spawnClaims[r]={pos=spawn,bucket=bucket}
    local charged=0
    local success,result=xpcall(function()
        if stopping or currentId(src)~=cid or not dealerAt(src,id) or GetPlayerRoutingBucket(src)~=bucket then
            return fail('Rental cancelled; your character or location changed.')
        end
        local debit=debitItems(src,cid,R.CurrencyItem,R.Fee,function()
            return not stopping and not r.cancelled and dealerAt(src,id)~=nil and GetPlayerRoutingBucket(src)==bucket
        end,function(n) charged=charged+n end)
        if debit~='done' then return fail(debit=='uncertain' and 'Payment status uncertain; contact staff.' or 'Payment failed.') end
        r.paid=charged
        if stopping or currentId(src)~=cid or r.cancelled then return fail('Rental cancelled.') end
        spawnClaims[r]=nil
        if occupied(spawn,bucket) then return fail('The RV spawn is now blocked.') end
        spawnClaims[r]={pos=spawn,bucket=bucket}
        r.plate=uniquePlate()
        r.keys=MethVanIntegrations.keysProvider()
        r.fuelProvider=MethVanIntegrations.fuelProvider()
        r.fuel=math.random(V.FuelMin,V.FuelMax)
        r.entity=CreateVehicleServerSetter(joaat(V.Model),V.Type,spawn.x,spawn.y,spawn.z,spawn.w)
        if not r.entity or r.entity==0 then return fail('The RV could not be created.') end
        SetEntityRoutingBucket(r.entity,bucket)
        SetEntityOrphanMode(r.entity,2)
        local deadline=GetGameTimer()+8000
        repeat
            if stopping or currentId(src)~=cid or r.cancelled then return fail('Rental cancelled.') end
            if DoesEntityExist(r.entity) then
                r.net=NetworkGetNetworkIdFromEntity(r.entity)
                if r.net and r.net~=0 and NetworkGetEntityOwner(r.entity)~=-1 then break end
            end
            Wait(100)
        until GetGameTimer()>=deadline
        if not DoesEntityExist(r.entity) or not r.net or r.net==0 then return fail('The RV did not network correctly.') end
        SetVehicleNumberPlateText(r.entity,r.plate)
        -- The owner-side initialization is cosmetic only, never proof of ownership.
        local state=Entity(r.entity).state
        state:set('aimeriMethvan',true,true)
        state:set('aimeriMethvanInit',{plate=r.plate,fuel=r.fuel,provider=r.fuelProvider},true)
        if r.fuelProvider=='ox_fuel' then state:set('fuel',r.fuel,true) end
        deadline=GetGameTimer()+6000
        repeat
            if stopping or currentId(src)~=cid or r.cancelled or not DoesEntityExist(r.entity) then return fail('Rental cancelled.') end
            local plate=GetVehicleNumberPlateText(r.entity)
            if type(plate)=='string' and plate:gsub('%s+','')==r.plate then break end
            Wait(100)
        until GetGameTimer()>=deadline
        if tostring(GetVehicleNumberPlateText(r.entity)):gsub('%s+','')~=r.plate then return fail('RV initialization failed.') end
        local keyed,keyError=MethVanIntegrations.giveKeys(src,r.entity,r.plate,r.keys)
        if not keyed then
            log(keyError or 'No keys provider')
            if Config.Integrations.RequireKeys then return fail('The keys provider could not issue keys.') end
        end
        if stopping or currentId(src)~=cid or r.cancelled then return fail('Rental cancelled.') end
        r.pending=false; byNet[r.net]=r; lastBorrow[cid]=GetGameTimer()
        TriggerClientEvent('aimeri_methvan:client:rentalChanged',src,rentalSummary(r))
        return ok({rental=rentalSummary(r),fuel=r.fuel,fuelProvider=r.fuelProvider,keysWarning=not keyed})
    end,debug.traceback)
    spawnClaims[r]=nil; dealerClaims[id]=nil
    if success and result and result.ok then return result end
    if not success then log(result); result=fail('Unable to complete rental.') end
    -- Never issue a full rental refund while the failed vehicle still exists.
    local removed, gone=pcall(removeVehicle,r)
    if removed and gone then
        forget(r,'Rental cancelled.')
        if charged>0 then
            local paid=credit(cid,src,R.CurrencyItem,charged,'Failed rental')
            result.message=result.message..(paid and ' Payment refunded.' or ' Refund recorded; contact the dealer.')
        end
    else
        -- Keep this rental blocked and retry deletion in the maintenance loop.
        r.pending=true; r.failed=true; r.refundOnDelete=charged
        log(('Failed spawn requires cleanup: %s %s'):format(cid,tostring(r.entity)))
        result.message=result.message..' Vehicle cleanup pending; contact staff if this persists.'
    end
    return result
end

local function returnRental(src,cid,id)
    local d=dealerAt(src,id)
    local r=rentals[cid]
    if not d or not validVehicle(r) or r.src~=src or r.dealer~=id then return fail('Return your rented RV to its original dealer.') end
    if r.processing or r.returning or r.session then return fail('Stop production before returning the RV.') end
    if GetEntityRoutingBucket(r.entity)~=GetPlayerRoutingBucket(src) or dist(GetEntityCoords(r.entity),d.returnCoords)>R.ReturnDistance
        or GetEntitySpeed(r.entity)>V.StationarySpeed then return fail('Park the RV in the return area.') end
    for seat=-1,V.PassengerSeats-1 do if GetPedInVehicleSeat(r.entity,seat)~=0 then return fail('Everyone must exit the RV first.') end end
    -- Also catch occupants of a custom vehicle with more seats than configured.
    for _, pid in ipairs(GetPlayers()) do
        local ped=GetPlayerPed(tonumber(pid))
        if ped and ped~=0 and GetVehiclePedIsIn(ped,false)==r.entity then return fail('Everyone must exit the RV first.') end
    end
    local refund=refundFor(r)
    r.returning=true
    local success,gone=pcall(removeVehicle,r)
    if not success or not gone then r.returning=false; return fail('Could not remove the RV. No refund has been issued.') end
    forget(r,'RV returned.')
    local paid=credit(cid,src,R.CurrencyItem,refund,'Vehicle return')
    return ok({refund=refund,paid=paid,message=paid and ('RV returned. Refund: '..refund..' '..R.CurrencyLabel..'.') or 'RV returned. Refund recorded; use Claim Credits at the dealer.'})
end

local function claimCredits(src,cid,id)
    if not dealerAt(src,id) then return fail('Approach the dealer.') end
    if not ledgerReady then return fail('Credit ledger is unavailable. Contact staff.') end
    if creditLocks[cid] then return fail('A credit is currently being processed.') end
    local entries=credits[cid] or {}
    local total=0
    for n=#entries,1,-1 do
        if currentId(src)~=cid or not dealerAt(src,id) then break end
        if payEntry(cid,entries,n,src) then total=total+1 end
    end
    local pending,uncertain=creditSummary(cid)
    return ok({claimed=total,pending=pending,uncertain=uncertain,message=('%d credit(s) collected. %d pending; %d require staff review.'):format(total,pending,uncertain)})
end

local function inventoryReport(src)
    local requirements,maxCooks={},MAX_COOKS
    for _, entry in ipairs(P.Ingredients) do
        local held=count(src,entry.name)
        assert(finite(held) and held>=0,'Inventory count unavailable for '..entry.name)
        requirements[#requirements+1]={name=entry.name,label=entry.label or entry.name,amount=entry.amount,held=held}
        maxCooks=math.min(maxCooks,math.floor(held/entry.amount))
    end
    return requirements,maxCooks>0,maxCooks
end

local function labData(src,cid,net)
    local r=resolve(src,cid,net)
    if not r then return fail('This RV is not assigned to you.') end
    local allowed,reason=playerAtLab(src,cid,r)
    if not allowed then return fail(reason) end
    local requirements,ready,maxCooks=inventoryReport(src)
    local session=r.session
    return ok({mode='lab',rental=rentalSummary(r),requirements=requirements,output={label=P.Output.label or P.Output.name,amount=P.Output.amount},
        duration=P.DurationMs,repeatCycles=P.Repeat~=false,maxCooks=maxCooks,canStart=ledgerReady and ready and not session and not r.processing and not r.returning
            and not actorSessions[src] and AimeriBridge.CanCarryItem(src,P.Output.name,P.Output.amount)==true,
        active=session~=nil,produced=session and session.total or 0,
        message=not ready and 'You do not have the required items.' or nil})
end

local function prepareSeat(src,cid,net)
    local r=resolve(src,cid,net)
    local ped=availablePed(src)
    if not r or not ped then return fail('This RV is not available to you.') end
    if r.returning or (r.session and r.session.src~=src) then return fail('The lab is busy.') end
    if dist(GetEntityCoords(ped),GetEntityCoords(r.entity))>I.VehicleDistance or GetEntitySpeed(r.entity)>V.StationarySpeed then return fail('Approach the parked RV.') end
    local inVehicle=GetVehiclePedIsIn(ped,false)
    if inVehicle~=0 and inVehicle~=r.entity then return fail('Exit your current vehicle first.') end
    local seated=GetPedInVehicleSeat(r.entity,V.LabSeat)
    if seated~=0 and seated~=ped then return fail('The lab seat is occupied.') end
    return ok({net=r.net,seat=V.LabSeat,alreadySeated=seated==ped})
end

local sessionSequence=0
local function startProduction(src,cid,net,mode,requested)
    if not ledgerReady then return fail('The inventory recovery ledger is unavailable.') end
    local r=resolve(src,cid,net)
    if not r then return fail('This RV is not assigned to you.') end
    if actorSessions[src] or r.session or r.processing or r.returning then return fail('A production session is already active.') end
    local allowed,reason=playerAtLab(src,cid,r)
    if not allowed then return fail(reason) end
    if (mode~='repeat' and mode~='single') or not integer(requested,1,MAX_COOKS)
        or (mode=='single' and requested~=1) then return fail('Select a valid number of cooks and mode.') end
    -- The requested count is just a cap. Never accept client inventory counts,
    -- ingredient quantities, output amounts, or timing.
    local _,ready,maxCooks=inventoryReport(src)
    if not ready or requested>maxCooks then
        return {ok=false,refresh=true,message=maxCooks==0 and 'You do not have the required items.'
            or ('Your inventory now supports only %d cook(s). Adjust your selection.'):format(maxCooks)}
    end
    if AimeriBridge.CanCarryItem(src,P.Output.name,P.Output.amount)~=true then
        return {ok=false,refresh=true,message='Not enough inventory space for the output.'}
    end
    if currentId(src)~=cid or actorSessions[src] or r.session or r.processing or r.returning or byNet[net]~=r then return fail('The lab is no longer available.') end
    sessionSequence=sessionSequence+1
    local s={id=sessionSequence,src=src,cid=cid,active=true,nextAt=GetGameTimer()+P.DurationMs,
        total=0,completed=0,limit=requested}
    r.session=s; actorSessions[src]=r
    MethVanSmoke.start(r)
    return ok({id=s.id,net=r.net,duration=P.DurationMs,total=0,completed=0,limit=s.limit})
end

local function stopProduction(src,cid)
    local r=actorSessions[src]
    if r and r.session and r.session.cid==cid then stopSession(r,'Production stopped.'); return ok() end
    return ok()
end

-- Remove individual inventory stacks for common qb-inventory implementations.
-- Each confirmed debit is tracked for compensating credit on a failed batch.
local function removeRequired(src,cid,entry,debited,session)
    return debitItems(src,cid,entry.name,entry.amount,function() return session.active end,function(n)
        debited[#debited+1]={item=entry.name,amount=n}
    end)
end

local function cycle(r,s)
    local src,cid=s.src,s.cid
    if s.completed>=s.limit then return false,'Selected cook limit reached.' end
    local debited={}
    local outputStatus='not attempted'
    local function compensate()
        local all=true
        for _, entry in ipairs(debited) do
            if not credit(cid,src,entry.item,entry.amount,'Incomplete production batch') then all=false end
        end
        return all
    end
    local success,result,reason=xpcall(function()
        if currentId(src)~=cid or not s.active then return false,'Production cancelled.' end
        local allowed,message=playerAtLab(src,cid,r)
        if not allowed then return false,message end
        local _,ready=inventoryReport(src)
        if not ready then return false,'Not enough required items for another batch.' end
        if AimeriBridge.CanCarryItem(src,P.Output.name,P.Output.amount)~=true then return false,'Not enough inventory space.' end
        for _,entry in ipairs(P.Ingredients) do
            local removed=removeRequired(src,cid,entry,debited,s)
            if removed~='done' then return false,removed=='uncertain' and 'Inventory debit uncertain. Contact staff.' or 'Required items could not be removed.' end
        end
        if not s.active or currentId(src)~=cid then return false,'Production cancelled.' end
        local valid,message2=playerAtLab(src,cid,r)
        if not valid then return false,message2 end
        -- Only configured inventory quantities are used; the client cannot signal completion.
        outputStatus='uncertain'
        outputStatus=mutation(AimeriBridge.AddItem,src,P.Output.name,P.Output.amount)
        if outputStatus~='done' then return false,outputStatus=='uncertain' and 'Output status uncertain. Contact staff.' or 'Output could not be delivered.' end
        return true
    end,debug.traceback)
    if not success then log(result); reason='Production failed. Contact staff if your inventory changed.'; result=false end
    if not result then
        -- Once payout is uncertain, automatic compensation could duplicate items.
        if outputStatus~='uncertain' and outputStatus~='done' then
            if not compensate() then reason=(reason or 'Batch failed.')..' Recovery credits recorded; visit the dealer.' end
        else
            log(('UNCERTAIN batch for %s plate=%s; inspect inventory history before manual compensation.'):format(cid,r.plate))
        end
        return false,reason
    end
    s.total=s.total+P.Output.amount
    s.completed=s.completed+1
    local integrated,err=pcall(MethVanIntegrations.cycle,src,cid,r)
    if not integrated then log(err) end
    if s.active and s.completed<s.limit and currentId(src)==cid then
        TriggerClientEvent('aimeri_methvan:client:productionTick',src,s.id,s.total,P.DurationMs,s.completed,s.limit)
    end
    return true
end

-- Local callbacks avoid the bridge's cross-resource callback/function-ref and
-- ownership issues. All framework and inventory operations still use the bridge.
local function register(name,handler)
    lib.callback.register(PREFIX..name,function(src,...)
        if stopping or not statusReady() then return fail('The mobile lab is not ready. Try again shortly.') end
        if requests[src] then return fail('Another request is in progress.') end
        local now=GetGameTimer()
        if name~='stop' and lastRequest[src] and now-lastRequest[src]<200 then return fail('Please wait briefly.') end
        lastRequest[src]=now
        local token={}; requests[src]=token
        local success,result=xpcall(function(...)
            local cid=currentId(src)
            if not cid or requests[src]~=token then return fail('Your character is not ready.') end
            return handler(src,cid,...)
        end,debug.traceback,...)
        if requests[src]==token then requests[src]=nil end
        if not success then log(name..': '..tostring(result)); return fail('Server request failed. Contact staff.') end
        return result
    end)
end

register('dealer',dealerData)
register('rent',rent)
register('return',returnRental)
register('claim',claimCredits)
register('seat',prepareSeat)
register('lab',labData)
register('start',startProduction)
register('stop',stopProduction)
register('sync',function(src,cid)
    local r=rentals[cid]
    if r and validVehicle(r) and not r.processing and not r.returning
        and (r.src==src or currentId(r.src)~=cid) and GetPlayerRoutingBucket(src)==GetEntityRoutingBucket(r.entity) then
        if r.src~=src or r.disconnectedAt then
            r.src=src; r.disconnectedAt=nil
            MethVanIntegrations.giveKeys(src,r.entity,r.plate,r.keys)
        end
        local session=r.session
        return ok({rental=rentalSummary(r),session=session and session.src==src and session.active and
            {id=session.id,net=r.net,duration=math.max(0,session.nextAt-GetGameTimer()),total=session.total,completed=session.completed,limit=session.limit} or nil})
    end
    return ok({rental=false})
end)

-- One server-scheduled production batch at a time per RV. The client only
-- renders progress and requests start/stop. No completion/reward net event.
CreateThread(function()
    while not stopping do
        Wait(500)
        local now=GetGameTimer()
        for _,r in pairs(rentals) do
            local s=r.session
            if s and not r.processing then
                local checked,allowed,reason=pcall(function()
                    if currentId(s.src)~=s.cid or not s.active then return false,'Production cancelled.' end
                    return playerAtLab(s.src,s.cid,r)
                end)
                if not checked or not allowed then stopSession(r,checked and reason or 'Production validation failed.')
                elseif now>=s.nextAt then
                    r.processing=true
                    CreateThread(function()
                        local success,done,msg=xpcall(cycle,debug.traceback,r,s)
                        if not success then log(done); done=false; msg='Production failed. Contact staff.' end
                        r.processing=false
                        if not done or not s.active or s.completed>=s.limit then
                            stopSession(r,msg or (done and ('Production complete: %d/%d cook(s).'):format(s.completed,s.limit) or 'Production stopped.'))
                        elseif r.session==s then s.nextAt=GetGameTimer()+P.DurationMs end
                    end)
                end
            end
        end
        MethVanSmoke.tick(now)
    end
end)

-- Maintenance owns all abandoned/deleted vehicles and handles reconnection grace.
CreateThread(function()
    while not stopping do
        Wait(3000)
        local now=GetGameTimer()
        for _,r in pairs(rentals) do
            if not r.processing and not r.returning and not r.maintenance then
                if r.failed then
                    r.maintenance=true
                    CreateThread(function()
                        local success,gone=pcall(removeVehicle,r)
                        if success and gone then
                            forget(r,'Failed rental cleaned up.')
                            if r.refundOnDelete and r.refundOnDelete>0 then credit(r.cid,r.src,R.CurrencyItem,r.refundOnDelete,'Failed rental cleanup') end
                        else r.maintenance=false end
                    end)
                elseif not r.pending then
                    local same=currentId(r.src)==r.cid
                    if not same then r.disconnectedAt=r.disconnectedAt or now else r.disconnectedAt=nil end
                    local expired=R.ExpiryMinutes>0 and now-r.created>=R.ExpiryMinutes*60000
                    local abandoned=r.disconnectedAt and now-r.disconnectedAt>=R.DisconnectGraceSeconds*1000
                    if not validVehicle(r) then forget(r,'The RV is no longer available.')
                    elseif expired or abandoned then
                        r.maintenance=true; r.returning=true
                        stopSession(r,'Rental expired or abandoned.')
                        CreateThread(function()
                            local success,gone=pcall(removeVehicle,r)
                            if success and gone then
                                forget(r,'Rental ended.')
                                if same and currentId(r.src)==r.cid then notify(r.src,'Rental expired. No return refund is due.','inform') end
                            else r.maintenance=false; r.returning=false end
                        end)
                    end
                end
            end
        end
    end
end)

local function playerLeft(src)
    requests[src]=nil; lastRequest[src]=nil
    local r=actorSessions[src]
    if r then stopSession(r,'Player disconnected.') end
    for _, rental in pairs(rentals) do
        if rental.src==src then
            if rental.pending then rental.cancelled=true end
            rental.disconnectedAt=GetGameTimer()
            stopSession(rental,'Rental owner disconnected.')
        end
    end
end
AddEventHandler('playerDropped',function() playerLeft(source) end)
AddEventHandler('aimeri_bridge:server:playerUnloaded',function(src) playerLeft(tonumber(src)) end)

AddEventHandler('onResourceStop',function(name)
    if name~=GetCurrentResourceName() then return end
    stopping=true
    MethVanSmoke.shutdown()
    for _,r in pairs(rentals) do
        if r.session then r.session.active=false end
        if r.entity and DoesEntityExist(r.entity) then
            if currentId(r.src)==r.cid then MethVanIntegrations.removeKeys(r.src,r.entity,r.plate,r.keys) end
            pcall(DeleteEntity,r.entity)
        end
    end
    if ledgerReady then persist() end
end)
log('v2.0.3 initialized. Local callback transport and server-controlled rental/production active.')
