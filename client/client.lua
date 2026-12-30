-- Each stop stick is a chain of points (reel, string, stick) simulated on every nearby client;
-- the props and rope are just drawn on top. A point's speed = x/y/z - prevX/Y/Z; invMass 0 = pinned.

local Tune = {
    reel = {
        model = `stopsticks_reel`,
        weapon = `WEAPON_STOPREEL`,
        exit = vec3(-0.195, 0.0, 0.0),  -- where the string leaves the reel model
        groundHeight = 0.023,
        leftHand = { offset = vec3(0.115, 0.010, 0.023), rotation = vec3(-64.7, -86.1, 178.0) },
        -- matches how the w_me_stopreel model was built
        pose = { right = vec3(0.0982, -0.9849, -0.1427), forward = vec3(0.1550, 0.1568, -0.9754), up = vec3(0.9830, 0.0736, 0.1680), offset = vec3(0.0430, -0.0029, -0.0039) },
    },
    stickHalfWidth = 0.2,     -- tire hit box, sideways
    stickHeight = 0.06,
    stickMaxBend = 8.0,       -- degrees per joint
    linkLength = 0.25,
    stickNodeMass = 1.2,
    stringNodeMass = 0.015,   -- keep tiny or the string kills the throw
    stiffness = 0.75,         -- 0 = limp, 1 = stiff cable
    frictionAlong = 0.02,
    frictionSide = 0.22,
    stickFrictionAlong = 0.15,
    stickFrictionSide = 0.5,
    iterations = 10,
    stringRadius = 0.005,
    stringDrag = 0.08,        -- calms the string while it hangs in the air; 0 = swings freely
    reeling = { fade = 0.45, animSpeed = 0.5, dict = 'random@mugging4', anim = 'struggle_loop_b_thief' },
    throw = { angle = 35.0, minRange = 2.0, compensation = 1.08, releaseDelay = 450, dict = 'anim@heists@narcotics@trash', anim = 'throw_b' },
    carry = {
        dict = 'stopsticks_hold', hold = 'carry', aim = 'ready',
        grip = vec3(0.115, 0.0, -0.008), -- inside the closed fingers, seen from the right hand bone
        strap = 0.10,  -- grip bar to the sleeve, matches the model
        hang = 0.9,    -- 0 = sticks straight out from the arm, higher = hangs down more
        splay = 8.0,   -- degrees each half opens
        swing = 10.0,  -- lower = swings behind the arm more
        stringSag = 0.3,     -- metres the string droops between the hands
        stringForward = 0.3, -- metres it bows out in front, so it doesn't run through the body
    },
    trunk = { doorIndex = 5, openThreshold = 0.5, dict = 'mini@repair', anim = 'fixing_a_ped', ms = 1800 },
    wheels = {
        { bone = 'wheel_lf', index = 0 }, { bone = 'wheel_rf', index = 1 },
        { bone = 'wheel_lm1', index = 2 }, { bone = 'wheel_rm1', index = 3 },
        { bone = 'wheel_lr', index = 4 }, { bone = 'wheel_rr', index = 5 },
        { bone = 'wheel_lm2', index = 45 }, { bone = 'wheel_lm3', index = 46 },
        { bone = 'wheel_rm2', index = 47 }, { bone = 'wheel_rm3', index = 48 },
    },
}

local HAND_BONE = 0xDEAD -- SKEL_R_Hand
local FOREARM_BONE = 28252 -- SKEL_R_Forearm
local LEFT_HAND = 18905 -- SKEL_L_Hand
local STEP = 1.0 / 60.0
local GRAVITY = 9.81 * STEP * STEP
local SEGS = 8 -- stopsticks_N models; the fold is built for exactly 8
local SEG_LEN = Shared.stickLength / SEGS
local STICK_W = 1.0 / Tune.stickNodeMass
local STRING_W = 1.0 / Tune.stringNodeMass
local REEL_FADE = math.exp(-STEP / Tune.reeling.fade)
local THROW_ANIM_MS = 1200
local DROPPED_REEL_INV_MASS = 0.5 -- a dropped reel is heavier than a cord link

local CONTROL_ATTACK, CONTROL_AIM = 24, 25
local CONTROL_SCROLL_DOWN, CONTROL_SCROLL_UP = 14, 15

local deployments = {}
local sims = {}
local me = GetPlayerServerId(PlayerId())

local pieceModels = {}
for i = 1, SEGS do pieceModels[i] = joaat('stopsticks_' .. i) end

local function stringType(sections)
    local t = RegisterRopeData(sections, Tune.stringRadius, 'rope', 'rope_n', 1.0, 1.0, 8.775, 0.97, 30.0, 0.25, 1.775, Config.stringColor)
    return t and t >= 0 and t or 3
end
-- 64 sections squeezed into a short string draw as flickering holes, so a short one gets 16
local longString, shortString = stringType(64), stringType(16)

---------------------------------------------------------------- chain build

local function addNode(sim, x, y, z, invMass, radius)
    local n = { x = x, y = y, z = z, prevX = x, prevY = y, prevZ = z, invMass = invMass, radius = radius, ground = z - radius }
    sim.nodes[#sim.nodes + 1] = n
    return #sim.nodes
end

-- Lay the cord points from point `ai` to (bx, by, bz), zigzagging any slack
local function addRope(sim, ai, bx, by, bz, links, length)
    local a = sim.nodes[ai]
    local dx, dy = bx - a.x, by - a.y
    local d = math.sqrt(dx * dx + dy * dy) + 0.0001
    local seg = length / links
    local amp = math.sqrt(math.max(seg * seg - (d / links) ^ 2, 0.0)) * 0.5
    local px, py = -dy / d, dx / d
    local first = #sim.nodes + 1
    for k = 1, links - 1 do
        local t, s = k / links, (k % 2 == 0) and amp or -amp
        addNode(sim, a.x + dx * t + px * s, a.y + dy * t + py * s, a.z + (bz - a.z) * t, STRING_W, 0.01)
    end
    return first
end

local function buildSim(dep)
    local sim = { nodes = {}, constraints = {}, bends = {}, stringCons = {}, stick = {}, objs = {},
        correctFrames = 0, stepTime = 0.0, lastSync = 0, reelVel = 0.0, leftUntil = 0, carried = dep.carried, stringLen = dep.len or Config.stringLength }
    local pts, hand, stick = dep.pts, dep.hand, sim.stick
    local links = math.max(2, math.floor(Config.stringLength / Tune.linkLength + 0.5))

    local reel = addNode(sim, hand[1], hand[2], hand[3], 1.0, 0.01)
    local first = addRope(sim, reel, pts[1], pts[2], pts[3], links, sim.stringLen)
    for k = 0, SEGS do
        local i = addNode(sim, pts[k * 3 + 1], pts[k * 3 + 2], pts[k * 3 + 3], STICK_W, Tune.stickHeight)
        sim.nodes[i].stick = true
        stick[#stick + 1] = i
    end
    local last = reel
    for i = first, stick[1] do
        local c = { last, i, sim.stringLen / links }
        sim.constraints[#sim.constraints + 1] = c
        sim.stringCons[#sim.stringCons + 1] = c
        last = i
    end
    local minChord = 2 * SEG_LEN * math.cos(math.rad(Tune.stickMaxBend) / 2)
    for k = 1, SEGS do sim.constraints[#sim.constraints + 1] = { stick[k], stick[k + 1], SEG_LEN, stick = true } end
    for k = 1, SEGS - 1 do sim.bends[#sim.bends + 1] = { stick[k], stick[k + 2], minChord, k = 0.35 } end
    for i = 1, #sim.constraints - 1 do
        local c1, c2 = sim.constraints[i], sim.constraints[i + 1]
        if c1[2] == c2[1] and not (c1.stick and c2.stick) then
            sim.bends[#sim.bends + 1] = { c1[1], c2[2], 0, a = c1, b = c2 }
        end
    end
    for _, n in ipairs(sim.nodes) do
        local ok, g = GetGroundZFor_3dCoord(n.x, n.y, n.z + 1.5, false)
        if ok then n.ground = g; n.z = math.max(n.z, g + n.radius); n.prevZ = n.z end
    end
    sim.groundCursor = 1
    sim.lastDep = json.encode(dep)
    sim.still = 0 -- frames in a row with nothing moving
    return sim
end

---------------------------------------------------------------- physics

-- Move points a and b toward `rest` apart (the lighter one moves more)
-- mode: nil = exact length, 'min' = only push apart, 'max' = only pull together
local function keepDistance(a, b, rest, mode, k)
    local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
    local d = math.sqrt(dx * dx + dy * dy + dz * dz)
    if (mode == 'min' and d >= rest) or (mode == 'max' and d <= rest) then return end
    if d < 0.0001 then dx, dy, dz, d = 0.0001, 0.0, 0.0, 0.0001 end
    local wsum = a.invMass + b.invMass
    if wsum == 0 then return end
    local f = (d - rest) / (d * wsum) * (k or 1.0)
    a.x, a.y, a.z = a.x + dx * f * a.invMass, a.y + dy * f * a.invMass, a.z + dz * f * a.invMass
    b.x, b.y, b.z = b.x - dx * f * b.invMass, b.y - dy * f * b.invMass, b.z - dz * f * b.invMass
end

-- Advance the physics by one fixed step: move, apply friction, then fix distances and ground.
-- Returns how far the fastest point moved (squared)
local function step(sim)
    local nodes = sim.nodes
    local count = #nodes
    local moved = 0.0
    if sim.reelVel > 0.01 then
        sim.stringLen = math.max(Shared.stringMin, sim.stringLen - sim.reelVel * STEP)
        sim.reelVel = sim.reelVel * REEL_FADE
    elseif sim.freeSpool then
        local h, s = nodes[1], nodes[sim.stick[1]]
        local d = math.sqrt((s.x - h.x) ^ 2 + (s.y - h.y) ^ 2 + (s.z - h.z) ^ 2)
        sim.stringLen = math.min(Config.stringLength, math.max(sim.stringLen, d + 1.0))
    elseif sim.targetLen then -- someone else holds it: ease to their length instead of jumping
        local diff = sim.targetLen - sim.stringLen
        sim.stringLen = sim.stringLen + math.max(-2.0 * STEP, math.min(2.0 * STEP, diff))
    end
    local linkRest = sim.stringLen / #sim.stringCons
    for _, c in ipairs(sim.stringCons) do c[3] = linkRest end

    for i = 1, count do
        local n = nodes[i]
        if n.invMass > 0 then
            local vx, vy, vz = n.x - n.prevX, n.y - n.prevY, n.z - n.prevZ
            if not n.stick and not sim.freeSpool and n.z > n.ground + n.radius + 0.03 then
                local keep = 1.0 - Tune.stringDrag
                vx, vy, vz = vx * keep, vy * keep, vz * keep
            end
            moved = math.max(moved, vx * vx + vy * vy + vz * vz)
            if n.z <= n.ground + n.radius + 0.03 then
                local p, q = nodes[math.max(i - 1, 1)], nodes[math.min(i + 1, count)]
                local tx, ty = q.x - p.x, q.y - p.y
                local tl = math.sqrt(tx * tx + ty * ty)
                if tl > 0.0001 then
                    tx, ty = tx / tl, ty / tl
                    local along = vx * tx + vy * ty
                    local sx, sy = vx - tx * along, vy - ty * along
                    local fa = n.stick and Tune.stickFrictionAlong or Tune.frictionAlong
                    local fs = n.stick and Tune.stickFrictionSide or Tune.frictionSide
                    along = along * (1.0 - fa)
                    vx = tx * along + sx * (1.0 - fs)
                    vy = ty * along + sy * (1.0 - fs)
                end
                vz = math.max(vz, 0.0) * 0.3
            end
            n.prevX, n.prevY, n.prevZ = n.x, n.y, n.z
            n.x, n.y, n.z = n.x + vx, n.y + vy, n.z + vz - GRAVITY
        end
    end
    local constraints, bends, stiff = sim.constraints, sim.bends, Tune.stiffness
    for _ = 1, Tune.iterations do
        for i = 1, #constraints do local c = constraints[i]; keepDistance(nodes[c[1]], nodes[c[2]], c[3]) end
        for i = 1, #bends do
            local c = bends[i]
            local rest = c.a and math.min(c.a[3] + c.b[3], 4.0) * stiff or c[3]
            keepDistance(nodes[c[1]], nodes[c[2]], rest, 'min', c.k)
        end
        -- Tether: the light string stretches instead of dragging the stick, so cap the distance directly
        keepDistance(nodes[1], nodes[sim.stick[1]], sim.stringLen, 'max')
        for i = 1, count do
            local n = nodes[i]
            local floor = n.ground + n.radius
            -- Lift oz too, or the push-out becomes upward speed and rocks launch the stick
            if n.z < floor and n.invMass > 0 then n.z, n.prevZ = floor, math.max(n.prevZ, floor) end
        end
    end
    -- Ease toward the holder's last synced position. Never while reeling: that position is
    -- ~0.3 s old and the stick has moved metres since, so correcting would yank it backwards.
    -- Everyone gets the same reel taps, so copies stay close until it stops.
    if sim.correctFrames > 0 and sim.target and not sim.carried and sim.reelVel < 0.5 then
        sim.correctFrames = sim.correctFrames - 1
        local t, worst = sim.target, 0.0
        for j, idx in ipairs(sim.stick) do
            local n, o = nodes[idx], (j - 1) * 3
            worst = math.max(worst, (t[o + 1] - n.x) ^ 2 + (t[o + 2] - n.y) ^ 2)
        end
        if worst < 0.25 ^ 2 then
            sim.correctFrames = 0
        else
            for j, idx in ipairs(sim.stick) do
                local n, o = nodes[idx], (j - 1) * 3
                local dx, dy = (t[o + 1] - n.x) * 0.1, (t[o + 2] - n.y) * 0.1
                n.x, n.y, n.prevX, n.prevY = n.x + dx, n.y + dy, n.prevX + dx, n.prevY + dy
            end
        end
    end
    return moved
end

local function probe(n)
    local ok, g = GetGroundZFor_3dCoord(n.x, n.y, n.z + 1.0, false)
    if ok then n.ground = g end
end

-- Re-probe the ground under the stick every frame and a few cord points in turn
local function refreshGround(sim)
    local nodes = sim.nodes
    if not sim.carried then
        for _, idx in ipairs(sim.stick) do probe(nodes[idx]) end
    end
    for _ = 1, 8 do
        probe(nodes[sim.groundCursor])
        sim.groundCursor = sim.groundCursor % #nodes + 1
    end
end

local function stickPoints(sim)
    local pts = {}
    for _, idx in ipairs(sim.stick) do
        local n = sim.nodes[idx]
        pts[#pts + 1] = math.floor(n.x * 100 + 0.5) / 100
        pts[#pts + 1] = math.floor(n.y * 100 + 0.5) / 100
        pts[#pts + 1] = math.floor(n.z * 100 + 0.5) / 100
    end
    return pts
end

local function handPoint(sim)
    local n = sim.nodes[1]
    return { n.x, n.y, n.z }
end

---------------------------------------------------------------- carry / throw

local function norm(v)
    local l = #v
    return l > 0.0001 and v / l or vector3(0.0, 0.0, -1.0)
end

-- Where each stick joint sits while carried: folded in four, both folds hanging from the red strap.
-- Worked out from the arm bones, so every player sees the same without extra syncing
local function foldPose(sim, ped)
    local c, up = Tune.carry, vector3(0.0, 0.0, 1.0)
    local grip = GetPedBoneCoords(ped, HAND_BONE, c.grip.x, c.grip.y, c.grip.z)
    local arm = GetPedBoneCoords(ped, HAND_BONE, 0.0, 0.0, 0.0) - GetPedBoneCoords(ped, FOREARM_BONE, 0.0, 0.0, 0.0)
    local want = norm(norm(arm) - up * c.hang)
    sim.hang = sim.hang and norm(sim.hang + (want - sim.hang) * (1.0 - math.exp(-c.swing * GetFrameTime()))) or want
    local dir, f = sim.hang, GetEntityForwardVector(ped)
    local lean = math.sqrt(dir.x * dir.x + dir.y * dir.y) -- 0 = arm hangs down, 1 = arm straight out
    -- the way the sticks lean; towards the ped's back when the arm hangs, so they never spin round
    local bias = 0.6 * (1.0 - lean) ^ 2
    local flat = norm(vector3(dir.x - f.x * bias, dir.y - f.y * bias, 0.0))
    local most = math.min(1.0, lean / 0.6)
    local down = math.atan(-dir.z, lean * most) -- a hanging arm lets them drop straight down
    local open = math.rad(c.splay) * math.max(0.35, most)
    -- Fit between hand and road: slide the sections into each other, and only if that isn't enough lean outwards
    local room = grip.z - (GetEntityCoords(ped).z - 1.0) - 0.04
    down = math.min(down, math.asin(math.max(0.0, math.min(1.0, room / (c.strap + SEG_LEN)))))
    local len = 2 * SEG_LEN
    if down > 0.1 then len = math.max(SEG_LEN, math.min(len, room / math.sin(down) - c.strap)) end
    -- joints per half: hand, out, fold, back (then the hand again); the last section always ends at the hand
    local out = { [0] = 0.0, len - SEG_LEN, len, SEG_LEN }
    local pose = {}
    for k = 0, SEGS do
        local angle, reach = down + (k < 4 and -open or open), c.strap + out[k % 4]
        pose[k + 1] = grip + (flat * math.cos(angle) - up * math.sin(angle)) * reach
    end
    sim.flat = flat
    return pose
end

local function holdFolded(sim, ped)
    local pose = foldPose(sim, ped)
    for k, idx in ipairs(sim.stick) do
        local n, p = sim.nodes[idx], pose[k]
        n.invMass, n.x, n.y, n.z, n.prevX, n.prevY, n.prevZ = 0.0, p.x, p.y, p.z, p.x, p.y, p.z
    end
end

-- While carried the string is a plain curve between the hands: the physics can't keep such a
-- short, light string from stretching to the ground and swinging about
local function hangString(sim, ped)
    local c, last = Tune.carry, sim.stick[1]
    local a, b, f = sim.nodes[1], sim.nodes[last], GetEntityForwardVector(ped)
    for i = 2, last - 1 do
        local n, t = sim.nodes[i], (i - 1) / (last - 1)
        local bow = 4.0 * t * (1.0 - t)
        n.x = a.x + (b.x - a.x) * t + f.x * c.stringForward * bow
        n.y = a.y + (b.y - a.y) * t + f.y * c.stringForward * bow
        n.z = a.z + (b.z - a.z) * t - c.stringSag * bow
        n.prevX, n.prevY, n.prevZ = n.x, n.y, n.z
    end
    sim.reelVel, sim.stepTime = 0.0, 0.0
end

local function throwOrigin(ped)
    return GetPedBoneCoords(ped, HAND_BONE, 0.0, 0.0, 0.0) - vector3(0.0, 0.0, 0.05)
end

-- Throw velocity that lands the middle of the stick on `to`, at the fixed throw angle
local function aimVelocity(from, to)
    local t = Tune.throw
    local dx, dy = to.x - from.x, to.y - from.y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 0.01 then return { 0.0, 0.0, 0.0 } end
    local range = math.max(t.minRange, math.min(Config.throwRange, d))
    local a = math.rad(t.angle)
    local denom = 2 * math.cos(a) ^ 2 * (range * math.tan(a) - (to.z - from.z))
    local v = denom > 0.01 and math.sqrt(9.81 * range * range / denom) or Shared.throwMaxSpeed
    v = math.min(v * t.compensation, Shared.throwMaxSpeed)
    return { dx / d * v * math.cos(a), dy / d * v * math.cos(a), v * math.sin(a) }
end

-- Let go of the stick: lay it out straight along the throw and give it the throw speed
local function launch(sim, vel)
    local v = vel and vector3(vel[1], vel[2], vel[3]) or vector3(0.0, 0.0, 0.0)
    local dir = vel and (math.abs(vel[1]) + math.abs(vel[2]) > 0.001) and { vel[1], vel[2] } or nil
    local stick = sim.stick
    local first, fold = sim.nodes[stick[1]], sim.nodes[stick[3]] -- at the hand, and the far end of the fold
    local dx, dy = dir and dir[1] or fold.x - first.x, dir and dir[2] or fold.y - first.y
    local l = math.sqrt(dx * dx + dy * dy)
    if l > 0.0001 then
        dx, dy = dx / l, dy / l
        local cx, cy, cz = first.x, first.y, first.z
        for k, idx in ipairs(stick) do
            local n, along = sim.nodes[idx], (k - 1 - SEGS / 2) * SEG_LEN
            n.x, n.y, n.z = cx + dx * along, cy + dy * along, cz
        end
    end
    for _, idx in ipairs(stick) do
        local n = sim.nodes[idx]
        n.invMass = STICK_W
        n.prevX, n.prevY, n.prevZ = n.x - v.x * STEP, n.y - v.y * STEP, n.z - v.z * STEP
    end
    sim.carried, sim.hang = false, nil
    sim.freeSpool = GetGameTimer() + 2000
    sim.targetLen = nil
    -- the throwing arm is still swinging: keep the reel in the left hand until the anim ends
    sim.leftUntil = GetGameTimer() + THROW_ANIM_MS - Tune.throw.releaseDelay
end

---------------------------------------------------------------- render

-- Create the stick pieces, reel prop and rope if missing; false while models load
local function ensureVisuals(sim)
    if not sim.reel or not DoesEntityExist(sim.reel) then
        if HasModelLoaded(Tune.reel.model) then
            local n = sim.nodes[1]
            sim.reel = CreateObjectNoOffset(Tune.reel.model, n.x, n.y, n.z, false, false, false)
            SetEntityCollision(sim.reel, false, false)
        else
            RequestModel(Tune.reel.model)
        end
    end
    for _, m in ipairs(pieceModels) do
        if not HasModelLoaded(m) then RequestModel(m) return false end
    end
    RopeLoadTextures()
    for i, m in ipairs(pieceModels) do
        if not sim.objs[i] or not DoesEntityExist(sim.objs[i]) then
            local n = sim.nodes[sim.stick[i]]
            local obj = CreateObjectNoOffset(m, n.x, n.y, n.z, false, false, false)
            FreezeEntityPosition(obj, true)
            SetEntityCollision(obj, false, false)
            sim.objs[i] = obj
        end
    end
    local short = sim.stringLen < (sim.shortRope and 6.0 or 4.0) -- two limits, so it doesn't flip back and forth
    if short ~= sim.shortRope or not sim.rope or not DoesRopeExist(sim.rope) then
        if sim.rope and DoesRopeExist(sim.rope) then DeleteRope(sim.rope) end
        local n, len = sim.nodes[1], short and 6.0 or Config.stringLength
        sim.rope = AddRope(n.x, n.y, n.z, 0.0, 0.0, 0.0, len, short and shortString or longString, len, 0.5, 1.0, false, false, false, 1.0, false, 0)
        sim.shortRope = short
    end
    return true
end

-- Put a stick piece at point a, facing point b. `flat` (while carried) fixes which way it leans,
-- so a piece hanging straight down doesn't spin
local function placeAlong(obj, a, b, flat)
    local dx, dy, dz = b.x - a.x, b.y - a.y, b.z - a.z
    local len = math.sqrt(dx * dx + dy * dy + dz * dz)
    if len < 0.0001 then return end
    dx, dy, dz = dx / len, dy / len, dz / len
    SetEntityCoordsNoOffset(obj, a.x, a.y, a.z, false, false, false)
    if flat then
        SetEntityRotation(obj, math.deg(math.atan(dz, dx * flat.x + dy * flat.y)), 0.0, GetHeadingFromVector_2d(flat.x, flat.y), 2, false)
    else
        SetEntityRotation(obj, math.deg(math.asin(dz)), 0.0, GetHeadingFromVector_2d(dx, dy), 2, false)
    end
end

local function render(sim)
    local nodes = sim.nodes
    for i = 1, SEGS do placeAlong(sim.objs[i], nodes[sim.stick[i]], nodes[sim.stick[i + 1]], sim.carried and sim.flat) end
    local reel = sim.reel and DoesEntityExist(sim.reel) and sim.reel
    if reel then SetEntityVisible(reel, not sim.held or sim.reelInLeft, false) end
    if reel and not sim.held then
        local a, b = nodes[1], nodes[2]
        local dx, dy = b.x - a.x, b.y - a.y
        local l = math.sqrt(dx * dx + dy * dy)
        if l > 0.001 then dx, dy = dx / l, dy / l else dx, dy = 1.0, 0.0 end
        local e = -Tune.reel.exit.x
        SetEntityCoordsNoOffset(sim.reel, a.x - dx * e, a.y - dy * e, a.ground + Tune.reel.groundHeight, false, false, false)
        SetEntityRotation(sim.reel, 0.0, 0.0, math.deg(math.atan(-dy, -dx)), 2, false)
    end
    local rope, span = sim.rope, sim.stick[1] - 1
    local vc = GetRopeVertexCount(rope)
    for v = 0, vc >= 2 and vc - 1 or -1 do
        local t = v / (vc - 1) * span
        local i = math.floor(t)
        local f = t - i
        local p, q = nodes[1 + i], nodes[1 + math.min(i + 1, span)]
        PinRopeVertex(rope, v, p.x + (q.x - p.x) * f, p.y + (q.y - p.y) * f, p.z + (q.z - p.z) * f + 0.01)
    end
    RopeSetUpdatePinverts(rope)
end

local function destroy(sim)
    for _, key in ipairs({ 'stickZone', 'reelZone' }) do
        if sim[key] then exports.ox_target:removeZone(sim[key].id) end
    end
    if sim.reel and DoesEntityExist(sim.reel) then DeleteEntity(sim.reel) end
    for _, obj in pairs(sim.objs) do
        if DoesEntityExist(obj) then DeleteEntity(obj) end
    end
    if sim.rope and DoesRopeExist(sim.rope) then DeleteRope(sim.rope) end
end

---------------------------------------------------------------- tires

local lastWheel = {}

-- Did a wheel moving from -> to cross stick segment a-b? (checked every 12 cm)
local function sweepSegment(a, b, from, to)
    local ux, uy = b.x - a.x, b.y - a.y
    local len = math.sqrt(ux * ux + uy * uy)
    if len < 0.0001 then return false end
    ux, uy = ux / len, uy / len
    local delta = to - from
    local steps = math.min(32, math.max(1, math.ceil(#delta / 0.12)))
    for i = 0, steps do
        local p = from + delta * (i / steps)
        local px, py = p.x - a.x, p.y - a.y
        local t = px * ux + py * uy
        if t >= 0.0 and t <= len and math.abs(px * uy - py * ux) <= Tune.stickHalfWidth and math.abs(p.z - a.z) <= 1.0 then
            return true
        end
    end
    return false
end

local function checkVehicle(vehicle, segments)
    local now = GetGameTimer()
    local prev = lastWheel[vehicle]
    if not prev or now - prev.time > 150 then prev = { time = now } end
    prev.time = now
    lastWheel[vehicle] = prev
    local onRim = GetEntitySpeed(vehicle) * 3.6 >= Config.rimSpeed
    for _, wheel in ipairs(Tune.wheels) do
        local bone = GetEntityBoneIndexByName(vehicle, wheel.bone)
        if bone ~= -1 then
            local pos = GetWorldPositionOfEntityBone(vehicle, bone)
            local from = prev[wheel.index] or pos
            prev[wheel.index] = pos
            if not IsVehicleTyreBurst(vehicle, wheel.index, true) then
                for _, seg in ipairs(segments) do
                    if sweepSegment(seg[1], seg[2], from, pos) then
                        SetVehicleTyresCanBurst(vehicle, true)
                        SetVehicleTyreBurst(vehicle, wheel.index, onRim, 1000.0)
                        break
                    end
                end
            end
        end
    end
end

local npcCandidates = {}

CreateThread(function()
    while true do
        Wait(500)
        npcCandidates = {}
        if Config.burstNpcVehicles and next(sims) then
            for _, veh in ipairs(GetGamePool('CVehicle')) do
                local driver = GetPedInVehicleSeat(veh, -1)
                if (driver == 0 or not IsPedAPlayer(driver)) and NetworkHasControlOfEntity(veh) then
                    local pos = GetEntityCoords(veh)
                    for _, sim in pairs(sims) do
                        local n = sim.nodes[sim.stick[1]]
                        if #(pos - vector3(n.x, n.y, n.z)) < 30.0 then npcCandidates[#npcCandidates + 1] = veh break end
                    end
                end
            end
        end
        for veh in pairs(lastWheel) do
            if not DoesEntityExist(veh) then lastWheel[veh] = nil end
        end
    end
end)

---------------------------------------------------------------- sync

-- Server sent the deployment list: drop removed ones, correct changed ones
local function onDeployments(value)
    deployments = value or {}
    for id, sim in pairs(sims) do
        local dep = deployments[id]
        if not dep then
            destroy(sim)
            sims[id] = nil
        elseif dep.holder ~= me and json.encode(dep) ~= sim.lastDep then
            sim.still = 0
            -- GlobalState re-sends every deployment on any sync; skip unchanged ones or dropped reels get kicked
            sim.lastDep = json.encode(dep)
            sim.target, sim.correctFrames = dep.pts, 30
            sim.targetLen = dep.len
            if not dep.holder then
                local h = sim.nodes[1]
                h.invMass = DROPPED_REEL_INV_MASS
                h.x, h.y, h.z = dep.hand[1], dep.hand[2], math.max(dep.hand[3], h.ground + h.radius)
                h.prevX, h.prevY, h.prevZ = h.x, h.y, h.z
            end
        end
    end
end

AddStateBagChangeHandler('stopsticks', 'global', function(_, _, value) onDeployments(value) end)
CreateThread(function() onDeployments(GlobalState.stopsticks) end)

RegisterNetEvent('stopsticks:reel', function(id)
    local sim = sims[id]
    if sim then sim.reelVel = math.min(Config.maxPullSpeed, sim.reelVel + Config.pullPerScroll) end
end)

---------------------------------------------------------------- main loop

-- The cord's exit point on the reel weapon, in the weapon's own space
local function weaponExit()
    local p, e = Tune.reel.pose, Tune.reel.exit
    return p.right * e.x + p.forward * e.y + p.up * e.z + p.offset
end

local function holderPed(dep)
    local player = dep.holder and GetPlayerFromServerId(dep.holder) or -1
    return player ~= -1 and GetPlayerPed(player) or nil
end

-- Where the cord starts this frame (reel prop or weapon), or nil if nobody holds it
-- Weapons are right-hand only, so while carrying, the reel is a prop in the left hand
local function holderHand(sim, ped)
    local reel = sim.reel and DoesEntityExist(sim.reel) and sim.reel
    local wantLeft = ped and reel and (sim.carried or GetGameTimer() < sim.leftUntil)
    sim.reelInLeft = wantLeft and true or false
    if sim.reelPed and (not wantLeft or sim.reelPed ~= ped) then
        DetachEntity(reel, false, false)
        sim.reelPed = nil
    end
    if not ped then return nil end
    if wantLeft then
        if not sim.reelPed then
            local l = Tune.reel.leftHand
            AttachEntityToEntity(reel, ped, GetPedBoneIndex(ped, LEFT_HAND), l.offset.x, l.offset.y, l.offset.z,
                l.rotation.x, l.rotation.y, l.rotation.z, true, true, false, false, 2, true)
            sim.reelPed = ped
        end
        local e = Tune.reel.exit
        return GetOffsetFromEntityInWorldCoords(reel, e.x, e.y, e.z)
    end
    if GetSelectedPedWeapon(ped) == Tune.reel.weapon then
        local w = GetCurrentPedWeaponEntityIndex(ped)
        if w ~= 0 then
            local e = weaponExit()
            return GetOffsetFromEntityInWorldCoords(w, e.x, e.y, e.z)
        end
    end
    return GetPedBoneCoords(ped, sim.carried and LEFT_HAND or HAND_BONE, 0.0, 0.0, 0.0)
end

CreateThread(function()
    while true do
        local any = false
        local myPos = GetEntityCoords(PlayerPedId())
        local segments = {}
        for id, dep in pairs(deployments) do
            local near = #(myPos - vector3(dep.pts[1], dep.pts[2], dep.pts[3])) < Shared.renderDistance
            local sim = sims[id]
            if near and not sim then
                sim = buildSim(dep)
                sims[id] = sim
            elseif not near and sim then
                destroy(sim)
                sims[id], sim = nil, nil
            end
            if sim then
                any = true
                local ped = holderPed(dep)
                local carryNow = dep.carried and ped ~= nil
                if sim.carried and not carryNow then
                    if ped then holdFolded(sim, ped) end
                    launch(sim, not dep.carried and dep.throwVel or nil)
                end
                if carryNow and not sim.carried then sim.stringLen, sim.targetLen = dep.len or 1.6, nil end
                sim.carried = carryNow
                if carryNow then holdFolded(sim, ped) end
                if sim.freeSpool and GetGameTimer() > sim.freeSpool then sim.freeSpool = nil end

                local hand = holderHand(sim, ped)
                local h = sim.nodes[1]
                sim.held = hand ~= nil
                if hand then
                    h.invMass, h.x, h.y, h.z, h.prevX, h.prevY, h.prevZ = 0.0, hand.x, hand.y, hand.z, hand.x, hand.y, hand.z
                else
                    h.invMass = DROPPED_REEL_INV_MASS
                end
                -- A stick nobody holds that has stopped moving sleeps (no physics, no ground checks)
                -- until the server changes it or someone reels it in
                local asleep = not hand and not sim.carried and sim.still > 60
                    and sim.reelVel < 0.01 and sim.correctFrames == 0
                if sim.carried then
                    hangString(sim, ped)
                    refreshGround(sim)
                elseif not asleep then
                    local moved = 0.0
                    sim.stepTime = math.min(sim.stepTime + GetFrameTime(), STEP * 3)
                    while sim.stepTime >= STEP do
                        moved = math.max(moved, step(sim))
                        sim.stepTime = sim.stepTime - STEP
                    end
                    sim.still = moved < 0.0005 ^ 2 and sim.still + 1 or 0 -- under 3 cm/s
                    refreshGround(sim)
                end
                if ensureVisuals(sim) then render(sim) end

                if not sim.carried then
                    for k = 1, SEGS do segments[#segments + 1] = { sim.nodes[sim.stick[k]], sim.nodes[sim.stick[k + 1]] } end
                end
                if dep.holder == me and not sim.carried and GetGameTimer() - sim.lastSync > Shared.syncInterval then
                    sim.lastSync = GetGameTimer()
                    TriggerServerEvent('stopsticks:sync', id, stickPoints(sim), handPoint(sim), sim.stringLen)
                end
            end
        end
        if #segments > 0 then
            local ped = PlayerPedId()
            local veh = GetVehiclePedIsIn(ped, false)
            if veh ~= 0 and GetPedInVehicleSeat(veh, -1) == ped then checkVehicle(veh, segments) end
            for _, npc in ipairs(npcCandidates) do
                if npc ~= veh and DoesEntityExist(npc) then checkVehicle(npc, segments) end
            end
        end
        Wait(any and 0 or 500)
    end
end)

---------------------------------------------------------------- controls

local function myHeld()
    for id, dep in pairs(deployments) do
        if dep.holder == me then return id, dep end
    end
end

local function dropString(id)
    local sim = sims[id]
    if sim then TriggerServerEvent('stopsticks:drop', id, stickPoints(sim), handPoint(sim)) end
end

local function showHelp(text)
    BeginTextCommandDisplayHelp('STRING')
    AddTextComponentSubstringPlayerName(text)
    EndTextCommandDisplayHelp(0, false, false, -1)
end

local animUntil = 0 -- a one-off animation (throw, pickup, trunk) is playing until then

local function playAnim(dict, anim, ms)
    local ped = PlayerPedId()
    animUntil = GetGameTimer() + ms
    RequestAnimDict(dict)
    local t = GetGameTimer() + 1000
    while not HasAnimDictLoaded(dict) and GetGameTimer() < t do Wait(0) end
    animUntil = GetGameTimer() + ms
    TaskPlayAnim(ped, dict, anim, 8.0, -8.0, ms, 48, 0, false, false, false)
end

local holdClip, holdAt = nil, 0
-- Keep the arms in a carry pose (`clip`), or let go of it (nil)
local function updateHold(ped, clip)
    local dict, now = Tune.carry.dict, GetGameTimer()
    if not clip then
        if holdClip then StopAnimTask(ped, dict, holdClip, 3.0) end
        holdClip = nil
        return
    end
    if now < animUntil or IsPedRagdoll(ped) or IsEntityPlayingAnim(ped, dict, clip, 3) then return end
    if clip == holdClip and now - holdAt < 300 then return end
    if not HasAnimDictLoaded(dict) then RequestAnimDict(dict) return end
    TaskPlayAnim(ped, dict, clip, 4.0, -4.0, -1, 49, 0, false, false, false)
    holdClip, holdAt = clip, now
end

local function playPickup() playAnim('pickup_object', 'pickup_low', 1000) end

-- Ground point under the crosshair, clamped to the throw range
local function aimTarget(from)
    local cam, rot = GetGameplayCamCoord(), GetGameplayCamRot(2)
    local rx, rz = math.rad(rot.x), math.rad(rot.z)
    local dir = vector3(-math.sin(rz) * math.cos(rx), math.cos(rz) * math.cos(rx), math.sin(rx))
    local far = cam + dir * 80.0
    local ray = StartExpensiveSynchronousShapeTestLosProbe(cam.x, cam.y, cam.z, far.x, far.y, far.z, 1, PlayerPedId(), 7)
    local _, hit, pos = GetShapeTestResult(ray)
    local p = hit == 1 and pos or far
    local dx, dy = p.x - from.x, p.y - from.y
    local d = math.sqrt(dx * dx + dy * dy)
    if d < 0.01 then dx, dy, d = dir.x, dir.y, math.sqrt(dir.x * dir.x + dir.y * dir.y) + 0.0001 end
    local range = math.max(Tune.throw.minRange, math.min(Config.throwRange, d))
    local x, y = from.x + dx / d * range, from.y + dy / d * range
    local z = p.z
    if range ~= d or hit ~= 1 then
        local ok, g = GetGroundZFor_3dCoord(x, y, from.z + 5.0, false)
        z = ok and g or from.z - 0.9
    end
    return vector3(x, y, z)
end

local function drawAim(from, target, vel)
    local g = 9.81
    local tz = vel[3] * vel[3] + 2 * g * (from.z - target.z)
    local T = tz > 0 and (vel[3] + math.sqrt(tz)) / g or 1.0
    local last = from
    for i = 1, 24 do
        local t = T * i / 24
        local p = from + vector3(vel[1] * t, vel[2] * t, vel[3] * t - 0.5 * g * t * t)
        DrawLine(last.x, last.y, last.z, p.x, p.y, p.z, 255, 255, 255, 200)
        last = p
    end
    DrawMarker(25, target.x, target.y, target.z + 0.03, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.2, 1.2, 1.0, 255, 60, 60, 160, false, false, 2, false, nil, nil, false)
    local l = math.sqrt(vel[1] * vel[1] + vel[2] * vel[2]) + 0.0001
    local hx, hy = vel[1] / l * Shared.stickLength / 2, vel[2] / l * Shared.stickLength / 2
    DrawLine(target.x - hx, target.y - hy, target.z + 0.05, target.x + hx, target.y + hy, target.z + 0.05, 255, 60, 60, 255)
end

local throwing = false
local function throwSticks(id, target)
    if throwing then return end
    throwing = true
    playAnim(Tune.throw.dict, Tune.throw.anim, THROW_ANIM_MS)
    Wait(Tune.throw.releaseDelay)
    TriggerServerEvent('stopsticks:throw', id, aimVelocity(throwOrigin(PlayerPedId()), target))
    Wait(THROW_ANIM_MS - Tune.throw.releaseDelay) -- reel weapon only once the arm has finished
    throwing = false
end

local grip
local GRIP_BLOCKED = { 14, 15, 16, 17, 24, 25, 37, 140, 141, 142, 257, 261, 262, 263, 264 }
local lastScroll, lastFold = 0, 0

local function releaseGrip()
    if not grip then return end
    local ped, w = PlayerPedId(), Tune.reel.weapon
    updateHold(ped, nil)
    if grip.anim then StopAnimTask(ped, Tune.reeling.dict, Tune.reeling.anim, 2.0) end
    RemoveWeaponFromPed(ped, w)
    SetCurrentPedWeapon(ped, grip.prevWeapon ~= w and grip.prevWeapon or `WEAPON_UNARMED`, true)
    grip = nil
end

CreateThread(function()
    AddTextEntry('WEAPON_STOPREEL', 'Stop Stick Reel')
    while true do
        local held, dep = myHeld()
        local ped = PlayerPedId()
        local w = Tune.reel.weapon
        if held and not grip then
            grip = { prevWeapon = GetSelectedPedWeapon(ped) }
        elseif not held and grip then
            releaseGrip()
        end
        local want = (dep and dep.carried or throwing) and `WEAPON_UNARMED` or w
        if grip and want == w and not HasPedGotWeapon(ped, w, false) then
            GiveWeaponToPed(ped, w, 0, false, true)
        elseif grip and want ~= w and HasPedGotWeapon(ped, w, false) then
            RemoveWeaponFromPed(ped, w)
        end
        if grip then
            local sim = held and sims[held]
            local pulling = sim and not sim.carried and sim.reelVel > Tune.reeling.animSpeed
                and sim.stringLen > Shared.stringMin + 0.05 -- fully reeled in: nothing left to pull
            if pulling and not grip.anim and HasAnimDictLoaded(Tune.reeling.dict) then
                TaskPlayAnim(ped, Tune.reeling.dict, Tune.reeling.anim, 4.0, -4.0, -1, 49, 0, false, false, false)
                grip.anim = true
            elseif pulling and not grip.anim then
                RequestAnimDict(Tune.reeling.dict)
            elseif not pulling and grip.anim then
                StopAnimTask(ped, Tune.reeling.dict, Tune.reeling.anim, 2.0)
                grip.anim = false
            end
            for _, c in ipairs(GRIP_BLOCKED) do DisableControlAction(0, c, true) end
            local carrying = dep and dep.carried and not IsEntityDead(ped) and not IsPedInAnyVehicle(ped, false)
            updateHold(ped, carrying and (IsDisabledControlPressed(0, CONTROL_AIM) and Tune.carry.aim or Tune.carry.hold) or nil)
            if sim and not sim.carried and not IsPedInAnyVehicle(ped, false)
                and (IsDisabledControlJustPressed(0, CONTROL_SCROLL_DOWN) or IsDisabledControlJustPressed(0, CONTROL_SCROLL_UP))
                and GetGameTimer() - lastScroll >= 50 then
                lastScroll = GetGameTimer()
                TriggerServerEvent('stopsticks:reel', held)
            end
            -- Fully reeled in and the stick is at your feet: fold it back into your hand
            if sim and not sim.carried and sim.stringLen <= Shared.stringMin + 0.05 and GetGameTimer() - lastFold > 1000 then
                local n = sim.nodes[sim.stick[1]]
                if #(GetEntityCoords(ped) - vector3(n.x, n.y, n.z)) <= Shared.interactDistance then
                    lastFold = GetGameTimer()
                    playPickup()
                    TriggerServerEvent('stopsticks:pickup', held)
                end
            end
            if not IsPedInAnyVehicle(ped, false) then
                showHelp(dep.carried and 'Hold ~INPUT_AIM~ then ~INPUT_ATTACK~ to throw stop sticks~n~Store them in a police trunk with third eye'
                    or '~INPUT_WEAPON_WHEEL_NEXT~ Scroll to reel in   ~INPUT_DETONATE~ Drop string')
            end
            if IsEntityDead(ped) then
                dropString(held)
                releaseGrip()
                Wait(1000)
            elseif GetSelectedPedWeapon(ped) ~= want and not IsPedInAnyVehicle(ped, false) then
                SetCurrentPedWeapon(ped, want, true)
            elseif dep and dep.carried and not throwing then
                if IsDisabledControlPressed(0, CONTROL_AIM) then
                    local from = throwOrigin(ped)
                    local target = aimTarget(from)
                    ShowHudComponentThisFrame(14)
                    drawAim(from, target, aimVelocity(from, target))
                    if IsDisabledControlJustPressed(0, CONTROL_ATTACK) then
                        CreateThread(function() throwSticks(held, target) end)
                    end
                end
            end
        end
        Wait(grip and 0 or 250)
    end
end)

RegisterCommand('stopsticks_drop', function()
    if IsPedInAnyVehicle(PlayerPedId(), false) then return end
    local held, dep = myHeld()
    if held and not dep.carried then dropString(held) end
end, false)
RegisterKeyMapping('stopsticks_drop', 'Stop sticks: drop string', 'keyboard', Config.dropKey)

local function option(event, icon, label, id)
    return {{ name = event, icon = icon, label = label, distance = Shared.interactDistance,
              onSelect = function() playPickup(); TriggerServerEvent(event, id) end }}
end

local function trunkReady(veh)
    if GetVehicleClass(veh) ~= 18 or IsPedInAnyVehicle(PlayerPedId(), false) then return false end
    return GetVehicleDoorAngleRatio(veh, Tune.trunk.doorIndex) >= Tune.trunk.openThreshold
end

local trunkBusy = false
local function trunkAction(event, id)
    if trunkBusy then return end
    trunkBusy = true
    CreateThread(function()
        playAnim(Tune.trunk.dict, Tune.trunk.anim, Tune.trunk.ms)
        Wait(Tune.trunk.ms)
        TriggerServerEvent(event, id)
        trunkBusy = false
    end)
end

exports.ox_target:addGlobalVehicle({
    { name = 'stopsticks:take', icon = 'fa-solid fa-road-spikes', label = 'Grab stop sticks', distance = Shared.trunkDistance,
      canInteract = function(veh)
          return not trunkBusy and not myHeld() and Entity(veh).state.StopSticksAvailable ~= false and trunkReady(veh)
      end,
      onSelect = function() trunkAction('stopsticks:take') end },
    { name = 'stopsticks:store', icon = 'fa-solid fa-box', label = 'Store stop sticks', distance = Shared.trunkDistance,
      canInteract = function(veh)
          local held, dep = myHeld()
          return not trunkBusy and held ~= nil and dep.carried and trunkReady(veh)
      end,
      onSelect = function() trunkAction('stopsticks:store', (myHeld())) end },
})

-- Sphere zones: the props have no collision for the target raycast
local function setZone(sim, key, pos, radius, options)
    local z = sim[key]
    if pos and z and #(z.pos - pos) < 0.75 then return end
    if z then exports.ox_target:removeZone(z.id); sim[key] = nil end
    if pos then sim[key] = { pos = pos, id = exports.ox_target:addSphereZone({ coords = pos, radius = radius, options = options }) } end
end

CreateThread(function()
    while true do
        Wait(300)
        for id, sim in pairs(sims) do
            local dep = deployments[id]
            if dep then
                local free = not dep.holder
                local mid, reel = sim.nodes[sim.stick[math.floor(#sim.stick / 2) + 1]], sim.nodes[1]
                setZone(sim, 'stickZone', free and vector3(mid.x, mid.y, mid.z) or nil, Shared.stickLength / 2, option('stopsticks:pickup', 'fa-solid fa-hand', 'Pick up stop stick', id))
                setZone(sim, 'reelZone', free and vector3(reel.x, reel.y, reel.z) or nil, 0.6, option('stopsticks:grab', 'fa-solid fa-hand-holding', 'Pick up pull reel', id))
            end
        end
    end
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for _, sim in pairs(sims) do destroy(sim) end
    releaseGrip()
end)

RegisterNetEvent('stopsticks:notify', function(msg)
    BeginTextCommandThefeedPost('STRING')
    AddTextComponentSubstringPlayerName(msg)
    EndTextCommandThefeedPostTicker(false, false)
end)

exports('useItem', function() TriggerServerEvent('stopsticks:useItem') end)
