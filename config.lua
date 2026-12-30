Config = {
    permission = 'stopsticks.use', -- ACE needed to use stop sticks; false = everyone (job checks: server/integration.lua)
    inventory = false,        -- true = the folded sticks are an item; set up server/integration.lua first
    dropKey = 'G',            -- default key to drop the string (players can rebind it)
    stringLength = 30.0,      -- metres of pull string on the reel
    throwRange = 25.0,        -- metres, furthest throw
    pullPerScroll = 4.0,      -- m/s each scroll notch adds when reeling in
    maxPullSpeed = 16.0,      -- m/s, fastest reel-in
    stringColor = 0xFFFFFFFF, -- 0xAARRGGBB
    burstNpcVehicles = true,  -- NPC cars get their tires popped too
    rimSpeed = 120.0,         -- km/h; hit faster than this and the tire shreds to the rim
}

Shared = {
    stickLength = 3.586,
    stringMin = 0.6,          -- string length when fully reeled in
    interactDistance = 2.5,
    trunkDistance = 4.0,
    throwMaxSpeed = 25.0,     -- server rejects faster throws
    renderDistance = 120.0,
    syncInterval = 250,       -- ms between the holder's position updates
}
