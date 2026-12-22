-- GlobalState.stopsticks[id] = { holder, carried, throwVel, len, pts = {x,y,z per joint}, hand = {x,y,z} }

local deployments = {}
local nextId = 0
local NODES = Shared.stickSegments + 1
local chainLength = Config.stringLength + Shared.stickLength

local function publish() GlobalState.stopsticks = deployments end

local function canUse(src)
    return not Config.permission or IsPlayerAceAllowed(src, Config.permission)
end

local function notify(src, msg)
    TriggerClientEvent('stopsticks:notify', src, msg)
end

-- A real number that isn't NaN or infinite (NaN slips through every < / > check)
local function finite(n)
    return type(n) == 'number' and n == n and n > -1e6 and n < 1e6
end

-- Each accepted event re-sends GlobalState to every player, so drop anything a player
-- sends faster than `ms` (per kind of event)
local lastEvent = {}
local function tooFast(src, kind, ms)
    local now, times = GetGameTimer(), lastEvent[src]
    if not times then times = {}; lastEvent[src] = times end
    if times[kind] and now - times[kind] < ms then return true end
    times[kind] = now
    return false
end

local function pedPos(src)
    local ped = GetPlayerPed(src)
    return ped ~= 0 and GetEntityCoords(ped) or nil
end

-- Points must be numbers near the sender, so nobody can teleport sticks
local function validPoints(src, pts, count)
    local me = pedPos(src)
    if not me or type(pts) ~= 'table' or #pts ~= count * 3 then return false end
    for i = 1, #pts, 3 do
        local x, y, z = pts[i], pts[i + 1], pts[i + 2]
        if not (finite(x) and finite(y) and finite(z)) then return false end
        if #(me - vector3(x, y, z)) > chainLength + 5.0 then return false end
    end
    return true
end

local function nearStick(src, dep, range)
    local me = pedPos(src)
    if not me then return false end
    for i = 1, #dep.pts, 3 do
        if #(me - vector3(dep.pts[i], dep.pts[i + 1], dep.pts[i + 2])) <= range then return true end
    end
    return false
end

local function holding(src)
    for _, d in pairs(deployments) do
        if d.holder == src then return true end
    end
    return false
end

local function nearestVehicle(src)
    local me = pedPos(src)
    if not me then return nil end
    local best, bestDist
    for _, veh in ipairs(GetAllVehicles()) do
        local d = #(GetEntityCoords(veh) - me)
        if d <= Shared.trunkDistance + 1.0 and (not bestDist or d < bestDist) then best, bestDist = veh, d end
    end
    return best
end

RegisterNetEvent('stopsticks:take', function()
    local src = source
    if tooFast(src, 'action', 250) then return end
    if not canUse(src) then return notify(src, 'You are not allowed to use stop sticks.') end
    if holding(src) then return notify(src, 'You are already holding stop sticks.') end
    local ped = GetPlayerPed(src)
    if GetVehiclePedIsIn(ped, false) ~= 0 then return end
    local veh = nearestVehicle(src)
    if not veh then return notify(src, 'No vehicle nearby.') end
    if Entity(veh).state.StopSticksAvailable == false then return notify(src, "This vehicle's stop sticks are already out.") end
    Entity(veh).state:set('StopSticksAvailable', false, true)
    local pos = GetEntityCoords(ped)
    local h = math.rad(GetEntityHeading(ped))
    local fx, fy = -math.sin(h), math.cos(h)
    local pts, seg = {}, Shared.stickLength / Shared.stickSegments
    for i = 0, NODES - 1 do
        pts[#pts + 1] = pos.x + fx * (0.5 + i * seg * 0.1)
        pts[#pts + 1] = pos.y + fy * (0.5 + i * seg * 0.1)
        pts[#pts + 1] = pos.z
    end
    nextId = nextId + 1
    deployments[tostring(nextId)] = { holder = src, carried = true, len = 1.0, pts = pts, hand = { pos.x, pos.y, pos.z } }
    publish()
end)

RegisterNetEvent('stopsticks:sync', function(id, pts, hand, len)
    local src, dep = source, deployments[id]
    if not dep or dep.holder ~= src or dep.carried then return end
    if tooFast(src, 'sync', Shared.syncInterval / 2) then return end
    if not validPoints(src, pts, NODES) or not validPoints(src, hand, 1) then return end
    dep.pts, dep.hand = pts, hand
    if finite(len) then dep.len = math.max(Shared.stringMin, math.min(Config.stringLength, len)) end
    publish()
end)

RegisterNetEvent('stopsticks:drop', function(id, pts, hand)
    local src, dep = source, deployments[id]
    if tooFast(src, 'action', 250) then return end
    if not dep or dep.holder ~= src or dep.carried then return end
    if validPoints(src, pts, NODES) and validPoints(src, hand, 1) then
        dep.pts, dep.hand = pts, hand
    end
    dep.holder = nil
    publish()
end)

RegisterNetEvent('stopsticks:grab', function(id)
    local src, dep = source, deployments[id]
    if tooFast(src, 'action', 250) then return end
    if not dep or dep.holder or not canUse(src) then return end
    local me = pedPos(src)
    if not me or #(me - vector3(dep.hand[1], dep.hand[2], dep.hand[3])) > Shared.interactDistance + 1.5 then return end
    if holding(src) then return end
    dep.holder = src
    publish()
end)

RegisterNetEvent('stopsticks:throw', function(id, vel)
    local src, dep = source, deployments[id]
    if tooFast(src, 'action', 250) then return end
    if not dep or dep.holder ~= src or not dep.carried or type(vel) ~= 'table' then return end
    local x, y, z = vel[1], vel[2], vel[3]
    if not (finite(x) and finite(y) and finite(z)) or math.sqrt(x * x + y * y + z * z) > Shared.throwMaxSpeed + 0.5 then return end
    dep.carried, dep.throwVel = false, { x, y, z }
    publish()
end)

RegisterNetEvent('stopsticks:pickup', function(id)
    local src, dep = source, deployments[id]
    if tooFast(src, 'action', 250) then return end
    -- also the holder folding their own reeled-in stick
    if not dep or dep.carried or (dep.holder and dep.holder ~= src) or not canUse(src) then return end
    if not nearStick(src, dep, Shared.interactDistance + 2.0) then return end
    if dep.holder ~= src and holding(src) then return end
    local pos = pedPos(src)
    dep.holder, dep.carried, dep.len, dep.throwVel, dep.hand = src, true, 1.0, nil, { pos.x, pos.y, pos.z }
    publish()
end)

RegisterNetEvent('stopsticks:reel', function(id)
    local src, dep = source, deployments[id]
    if not dep or dep.holder ~= src or dep.carried or tooFast(src, 'reel', 50) then return end
    local at = vector3(dep.pts[1], dep.pts[2], dep.pts[3])
    for _, player in ipairs(GetPlayers()) do
        local pos = pedPos(player)
        if pos and #(pos - at) < Shared.renderDistance + 50.0 then TriggerClientEvent('stopsticks:reel', player, id) end
    end
end)

RegisterNetEvent('stopsticks:store', function(id)
    local src, dep = source, deployments[id]
    if tooFast(src, 'action', 250) then return end
    if not dep or dep.holder ~= src or not dep.carried then return end
    local veh = nearestVehicle(src)
    if not veh then return notify(src, 'No vehicle nearby.') end
    Entity(veh).state:set('StopSticksAvailable', true, true)
    deployments[id] = nil
    publish()
end)

AddEventHandler('playerDropped', function()
    local src, changed = source, false
    lastEvent[src] = nil
    for _, dep in pairs(deployments) do
        if dep.holder == src then dep.holder, changed = nil, true end
    end
    if changed then publish() end
end)

AddEventHandler('onResourceStart', function(res)
    if res ~= GetCurrentResourceName() then return end
    publish()
    for _, veh in ipairs(GetAllVehicles()) do
        if Entity(veh).state.StopSticksAvailable == false then Entity(veh).state:set('StopSticksAvailable', nil, true) end
    end
end)
