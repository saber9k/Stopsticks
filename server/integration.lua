-- Hook up your own framework, inventory and notifications here
Integration = {}

function Integration.canUse(src)
    return not Config.permission or IsPlayerAceAllowed(src, Config.permission)
end

function Integration.notify(src, msg)
    TriggerClientEvent('stopsticks:notify', src, msg)
end

-- Only used with `inventory = true` in config.lua. All three return true or false

function Integration.hasItem(src)
    -- return exports.ox_inventory:GetItemCount(src, 'stopsticks') > 0
    return false
end

function Integration.giveItem(src)
    -- return exports.ox_inventory:AddItem(src, 'stopsticks', 1)
    return false
end

function Integration.takeItem(src)
    -- return exports.ox_inventory:RemoveItem(src, 'stopsticks', 1)
    return false
end
