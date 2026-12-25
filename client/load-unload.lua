local config = require 'config.client'
local sharedConfig = require 'config.shared'
local plyState = LocalPlayer.state

CharacterLoaded = plyState.isLoggedIn

-- Some multicharacter resources never trigger QBCore:Client:OnPlayerLoaded on this client.
AddStateBagChangeHandler('isLoggedIn', ('player:%s'):format(cache.serverId), function(_, _, value)
    if not value then return end
    CharacterLoaded = true
    if DeathState == sharedConfig.deathState.ALIVE then
        DeathState = plyState[DEATH_STATE_STATE_BAG] or DeathState
    end
end)

---Initialize health and armor settings on the player's ped
---@param ped number
---@param playerId number
---@param playerMetadata any
local function initHealthAndArmor(ped, playerId, playerMetadata)
    SetEntityMaxHealth(ped, 200)
    SetEntityHealth(ped, playerMetadata.health)
    SetPlayerHealthRechargeMultiplier(playerId, 0.0)
    SetPlayerHealthRechargeLimit(playerId, 0.0)
    SetPedArmour(ped, playerMetadata.armor)
end

---starts death or last stand based off of player's metadata
---@param metadata any
local function initDeathAndLastStand(metadata)
    if not CharacterLoaded then return end
    if metadata.isdead then
        DeathTime = config.deathTime
        OnDeath()
    elseif metadata.inlaststand then
        StartLastStand()
    end
end

---initialize settings from player object
local function onPlayerLoaded()
    pcall(function() exports.spawnmanager:setAutoSpawn(false) end)
    CreateThread(function()
        Wait(1000)
        local metadata = QBX.PlayerData.metadata
        if not metadata then return end
        initHealthAndArmor(cache.ped, cache.playerId, metadata)
        initDeathAndLastStand(metadata)
    end)
end

AddEventHandler('QBCore:Client:OnPlayerLoaded', function()
    CharacterLoaded = true
    onPlayerLoaded()
end)

---stops everything tied to the character, so nothing carries over to the next one.
RegisterNetEvent('QBCore:Client:OnPlayerUnload', function()
    CharacterLoaded = false

    if DeathState ~= sharedConfig.deathState.ALIVE then
        -- Only set locally, as the server would save a replicated change as a revive.
        plyState:set(DEATH_STATE_STATE_BAG, sharedConfig.deathState.ALIVE, false)
        DeathState = sharedConfig.deathState.ALIVE
        ClearPedTasks(cache.ped)
        SetEntityInvincible(cache.ped, false)
        plyState.invBusy = false
    end

    DeathTime = 0
    LaststandTime = 0
    ClearAilments()
end)

AddEventHandler('onResourceStart', function(resourceName)
    if cache.resource ~= resourceName then return end
    onPlayerLoaded()
end)
