local config = require 'config.client'
local sharedConfig = require 'config.shared'
local WEAPONS = exports.qbx_core:GetWeapons()
local allowRespawn = true
local respawnRetryTime = 30
local plyState = LocalPlayer.state

local function playDeadAnimation()
    local deadAnimDict = 'dead'
    local playerData = QBX.PlayerData
    local metadata = playerData and playerData.metadata
    local deadAnim = metadata and metadata.ishandcuffed and 'dead_f' or 'dead_a'

    local deadVehAnimDict = 'veh@low@front_ps@idle_duck'
    local deadVehAnim = 'sit'

    if cache.vehicle then
        if not IsEntityPlayingAnim(cache.ped, deadVehAnimDict, deadVehAnim, 3) then
            lib.playAnim(cache.ped, deadVehAnimDict, deadVehAnim, 8.0, 1.0, -1, 1, 0, false, false, false)
        end
    elseif not IsEntityPlayingAnim(cache.ped, deadAnimDict, deadAnim, 3) then
        lib.playAnim(cache.ped, deadAnimDict, deadAnim, 8.0, 1.0, -1, 1, 0, false, false, false)
    end
end

exports('PlayDeadAnimation', playDeadAnimation)

---put player in death animation and make invincible
function OnDeath(attacker, weapon)
    if not CharacterLoaded then return end
    SetDeathState(sharedConfig.deathState.DEAD)
    WaitForPlayerToStopMoving()

    CreateThread(function()
        while DeathState == sharedConfig.deathState.DEAD do
            DisableControls()
            SetCurrentPedWeapon(cache.ped, `WEAPON_UNARMED`, true)
            Wait(0)
        end
    end)

    lib.requestAnimDict('dead')
    lib.requestAnimDict('veh@low@front_ps@idle_duck')
    ResurrectPlayer()
    -- The player can be revived or log out during the waits above.
    if DeathState ~= sharedConfig.deathState.DEAD then return end
    plyState.invBusy = true
    playDeadAnimation()
    SetEntityInvincible(cache.ped, true)
    SetEntityHealth(cache.ped, GetEntityMaxHealth(cache.ped))
    -- Establish the downed pose before other resources handle the death.
    TriggerEvent('qbx_medical:client:onPlayerDied', attacker, weapon)
    TriggerServerEvent('qbx_medical:server:onPlayerDied', attacker, weapon)
    CheckForRespawn()
end

---@return boolean success
local function respawn()
    local success = lib.callback.await('qbx_medical:server:respawn')
    if not success then
        if DeathState == sharedConfig.deathState.DEAD then
            RespawnHoldTime = 5
            DeathTime = math.max(DeathTime, respawnRetryTime)
        end
        return false
    end
    if not CharacterLoaded then return true end
    if QBX.PlayerData.metadata.ishandcuffed then
        TriggerEvent('police:client:GetCuffed', -1)
    end
    TriggerEvent('police:client:DeEscort')
    plyState.invBusy = false
    return true
end

local respawnCheck = 0

---Allow player to respawn
function CheckForRespawn()
    respawnCheck += 1
    local check = respawnCheck
    RespawnHoldTime = 5
    while DeathState == sharedConfig.deathState.DEAD and respawnCheck == check do
        if IsControlPressed(0, 38) and RespawnHoldTime <= 1 and allowRespawn and respawn() then return end
        if IsControlPressed(0, 38) then
            RespawnHoldTime -= 1
        end
        if IsControlReleased(0, 38) then
            RespawnHoldTime = 5
        end
        if RespawnHoldTime <= 0 then
            RespawnHoldTime = 0
        end
        DeathTime -= 1
        if DeathTime <= 0 and allowRespawn and respawn() then return end
        Wait(1000)
    end
end

function AllowRespawn()
    allowRespawn = true
end

exports('AllowRespawn', AllowRespawn)

exports('DisableRespawn', function()
    allowRespawn = false
end)

---@param playerId number
---@return string
local function getPlayerLabel(playerId)
    return ('%s (%d)'):format(GetPlayerName(playerId), GetPlayerServerId(playerId))
end

---@class Killer
---@field name string
---@field weaponLabel string
---@field weaponName string

---Returns names rather than handles, as the attacker may be gone by the time the player bleeds out.
---@param attacker? number entity that dealt the damage, a vehicle counts as its driver
---@param weapon? number weapon hash
---@return Killer
function GetKiller(attacker, weapon)
    if attacker and IsEntityAVehicle(attacker) then
        attacker = GetPedInVehicleSeat(attacker, -1)
    end

    local playerId = attacker and NetworkGetPlayerIndexFromPed(attacker) or -1
    local weaponItem = WEAPONS[weapon]

    return {
        name = playerId ~= -1 and getPlayerLabel(playerId) or locale('info.self_death'),
        weaponLabel = weaponItem and weaponItem.label or locale('info.wep_unknown'),
        weaponName = weaponItem and weaponItem.name or locale('info.wep_unknown'),
    }
end

---Sends the log without waiting, so the player does not stay in the previous state for the round trip.
---@param event string
---@param message string locale key
---@param killer Killer
function LogKiller(event, message, killer)
    lib.callback('qbx_medical:server:log', false, function() end, event, locale(message, killer.name, getPlayerLabel(cache.playerId), killer.weaponLabel, killer.weaponName))
end

---@param attacker? number entity that dealt the damage
---@param weapon? number weapon hash
exports('KillPlayer', function(attacker, weapon)
    if (attacker or weapon) and DeathState ~= sharedConfig.deathState.DEAD then
        LogKiller('logDeath', 'logs.death_log_message', GetKiller(attacker, weapon))
    end
    if DeathTime <= 0 then DeathTime = config.deathTime end
    OnDeath(attacker, weapon)
end)

---@type { attacker: number, weapon: number, isLethal: boolean }?
local pendingHit

---when player is killed by another player, set last stand mode, or if already in last stand mode, set player to dead mode.
---@param event string
---@param data table
AddEventHandler('gameEventTriggered', function(event, data)
    if event ~= 'CEventNetworkEntityDamage' then return end
    if not plyState.isLoggedIn then return end
    local victim, attacker, isLethal, weapon = data[1], data[2], data[6] == 1, data[7]
    if not IsEntityAPed(victim) or NetworkGetPlayerIndexFromPed(victim) ~= cache.playerId or not IsEntityDead(cache.ped) then return end

    local hit = { attacker = attacker, weapon = weapon, isLethal = isLethal }
    if pendingHit then
        if isLethal and not pendingHit.isLethal then pendingHit = hit end
        return
    end

    -- Hits of one frame are all reported after the ped died, so the first is not always the lethal one.
    pendingHit = hit
    Wait(0)
    attacker, weapon = pendingHit.attacker, pendingHit.weapon
    pendingHit = nil
    if not IsEntityDead(cache.ped) then return end

    if DeathState == sharedConfig.deathState.ALIVE then
        StartLastStand(attacker, weapon)
    elseif DeathState == sharedConfig.deathState.LAST_STAND then
        EndLastStand()
        LogKiller('logDeath', 'logs.death_log_message', GetKiller(attacker, weapon))
        DeathTime = config.deathTime
        OnDeath(attacker, weapon)
    end
end)

function DisableControls()
    DisableAllControlActions(0)
    EnableControlAction(0, 1, true)
    EnableControlAction(0, 2, true)
    EnableControlAction(0, 245, true)
    EnableControlAction(0, 38, true)
    EnableControlAction(0, 0, true)
    EnableControlAction(0, 322, true)
    EnableControlAction(0, 288, true)
    EnableControlAction(0, 213, true)
    EnableControlAction(0, 249, true)
    EnableControlAction(0, 46, true)
    EnableControlAction(0, 47, true)
end
