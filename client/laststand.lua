local config = require 'config.client'
local sharedConfig = require 'config.shared'

---blocks until ped is no longer moving
function WaitForPlayerToStopMoving()
    local timeOut = 1000
    while GetEntitySpeed(cache.ped) > 0.1 and IsPedRagdoll(cache.ped) and timeOut > 1 do
        timeOut -= 10 Wait(10)
    end
end

--- low level GTA resurrection
function ResurrectPlayer()
    local pos = GetEntityCoords(cache.ped)
    local heading = GetEntityHeading(cache.ped)

    NetworkResurrectLocalPlayer(pos.x, pos.y, pos.z + 0.5, heading, true, false)
    if cache.vehicle then
        SetPedIntoVehicle(cache.ped, cache.vehicle, cache.seat)
    end
end

---remove last stand mode from player.
function EndLastStand()
    -- Only get up after a real revive, never while transitioning to death.
    if DeathState == sharedConfig.deathState.ALIVE then
        TaskPlayAnim(cache.ped, LastStandDict, 'exit', 1.0, 8.0, -1, 1, -1, false, false, false)
    end
    LaststandTime = 0
    TriggerServerEvent('qbx_medical:server:onPlayerLaststandEnd')
end

---@type Killer?
DownedBy = nil

---count down last stand, if last stand is over, put player in death mode and log the killer.
local function countdownLastStand()
    if LaststandTime - 1 > 0 then
        LaststandTime -= 1
    else
        exports.qbx_core:Notify(locale('error.bled_out'), 'error')
        EndLastStand()
        LogKiller('playerKiller', 'logs.death_log_message', DownedBy)
        DeathTime = config.deathTime
        OnDeath()
    end
end

local startLastStandLock = false

---put player in last stand mode and notify EMS.
function StartLastStand(attacker, weapon)
    if startLastStandLock or not CharacterLoaded then return end
    startLastStandLock = true
    TriggerEvent('ox_inventory:disarm', cache.playerId, true)
    DownedBy = GetKiller(attacker, weapon)
    if attacker or weapon then
        LogKiller('playerDowned', 'logs.last_stand_log_message', DownedBy)
    end
    WaitForPlayerToStopMoving()
    -- Load before resurrection so streaming cannot leave the player standing.
    lib.requestAnimDict(LastStandDict)
    lib.requestAnimDict('dead')
    lib.requestAnimDict('veh@low@front_ps@idle_duck')
    TriggerServerEvent('InteractSound_SV:PlayOnSource', 'demo', 0.1)
    ResurrectPlayer()
    SetEntityHealth(cache.ped, 150)
    -- The player can log out during the waits above.
    if not CharacterLoaded then
        startLastStandLock = false
        return
    end
    LaststandTime = config.laststandReviveInterval
    SetDeathState(sharedConfig.deathState.LAST_STAND)
    PlayLastStandAnimation()
    TriggerEvent('qbx_medical:client:onPlayerLaststand', attacker, weapon)
    TriggerServerEvent('qbx_medical:server:onPlayerLaststand', attacker, weapon)
    CreateThread(function()
        while DeathState == sharedConfig.deathState.LAST_STAND do
            countdownLastStand()
            Wait(1000)
        end
    end)

    CreateThread(function()
        while DeathState == sharedConfig.deathState.LAST_STAND do
            DisableControls()
            PlayLastStandAnimation()
            Wait(0)
        end
        startLastStandLock = false
    end)
end

exports('StartLastStand', StartLastStand)
