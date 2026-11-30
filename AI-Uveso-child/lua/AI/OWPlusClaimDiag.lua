-- OWPlusClaimDiag.lua
--
-- Sess.106 (B19, richiesta utente 2026-11-30): DIAGNOSTICA TEMPORANEA dei claim degli avamposti. Nei log del 28-29/11 il builder
-- 'OWPlus Outpost Factory Claim' smette di partire dopo 7-10 avamposti online (nessun claim tra il minuto 15 e il 39 nel 28189615,
-- dopo il 19 nel 28192146) anche con economia, slot e trasporti disponibili. Il log non registra le altre condizioni del builder.
-- Solo LOG: non cambia nulla nella simulazione (nessun ordine, nessuno stato scritto fuori da questo modulo).
-- Ogni OWPLUS_CLAIM_DIAG_INTERVAL secondi, per ogni IA Overwhelm+, una riga [OWPlus-CLAIM-DIAG] con:
--   slot       totali / terra / navali, con flag di claim, liberi, avamposti online
--   plotoni    plotoni di claim vivi (builder 'OWPlus Outpost Factory Claim'), quanti hanno ancora lo slot InstanceCount
--              occupato (BuilderHandle), ingegneri vivi dentro, eta' del piu' vecchio
--   MAIN       ingegneri nel raggio di MAIN: totali, propri, inattivi, impegnati (OWPlusOutpostBusy), liberi per il claim
--              e il risultato REALE della condizione OWPlusHasFreeEngineerAtLocation
--   armata     ingegneri T1/T2/T3 contro il cap unita' (soglia OWPlus: MaxCapEngineers/3 = 0,05 del cap per tier)
--   magazzini  massa / energia in percentuale (soglia del builder: 10% / 20%)
--   trasporti  vivi (propri), vicini a MAIN (raggio 200, come la ricerca di OWPlusTransportUtils) e liberi tra questi
-- Ipotesi che questa riga deve confermare o escludere (Conoscenze_AI_54 §54.64): i piani di claim riusciti non fanno mai
-- PlatoonDisband e l'ingegnere e' protetto da OWPlusOutpostBusy, quindi lo slot InstanceCount (6) resta occupato per sempre
-- finche' l'ingegnere non muore (stesso schema di Conoscenze_AI_52/regola 38g).
-- Spegnere: OWPLUS_CLAIM_DIAG_ENABLED = false (il thread non viene avviato, overwhelmplusai.lua, OnCreateAI).

local categories = categories

OWPLUS_CLAIM_DIAG_ENABLED = true       -- true SOLO per la prova della prossima partita (indagine B19 aperta)
local OWPLUS_CLAIM_DIAG_INTERVAL = 30
local OWPLUS_CLAIM_BUILDER_NAME = 'OWPlus Outpost Factory Claim'
local OWPLUS_CLAIM_INSTANCE_COUNT = 6   -- OWPlus Outpost Factory.lua (solo per il testo del log)
local OWPLUS_ENGINEER_CAP_RATIO = 0.05  -- MaxCapEngineers / 3 (OWPlus Engineer Builders.lua, solo per il testo del log)

local ENG = categories.MOBILE * categories.ENGINEER - categories.COMMAND
local ENG_T1 = categories.MOBILE * categories.ENGINEER * categories.TECH1 - categories.COMMAND
local ENG_T2 = categories.MOBILE * categories.ENGINEER * categories.TECH2 - categories.COMMAND
local ENG_T3 = categories.MOBILE * categories.ENGINEER * categories.TECH3 - categories.COMMAND
local TRANSPORT = categories.MOBILE * categories.AIR * categories.TRANSPORTFOCUS

local function Fmt(x)
    return string.format('%.0f', x)
end

-- Slot degli avamposti generati: totali, terra/navali, con flag di claim, liberi, online.
local function SlotText(aiBrain)
    local total, naval, claimedFlag, freeLand, freeNaval = 0, 0, 0, 0, 0
    local kinds = aiBrain.OWPlusOutpostKind
    local claimed = aiBrain.OWPlusOutpostClaimed
    if aiBrain.OWPlusSubBases then
        for slotKey, _ in aiBrain.OWPlusSubBases do
            if string.sub(slotKey, 1, 3) == 'OUT' then
                total = total + 1
                local isNaval = kinds and kinds[slotKey] == 'naval'
                if isNaval then
                    naval = naval + 1
                end
                if claimed and claimed[slotKey] then
                    claimedFlag = claimedFlag + 1
                elseif isNaval then
                    freeNaval = freeNaval + 1
                else
                    freeLand = freeLand + 1
                end
            end
        end
    end
    local online = 0
    if aiBrain.OWPlusOutpostLocationTypes then
        for _, v in aiBrain.OWPlusOutpostLocationTypes do
            if v == true then
                online = online + 1
            end
        end
    end
    return 'slot totali=' .. total .. ' (terra ' .. (total - naval) .. ', navali ' .. naval .. ') con flag claim=' .. claimedFlag
        .. ' liberi terra=' .. freeLand .. ' navali=' .. freeNaval .. ' online=' .. online
end

-- Plotoni di claim: vivi, con lo slot InstanceCount ancora occupato, ingegneri vivi, eta' del piu' vecchio.
-- aiBrain.OWPlusClaimDiagSeen: prima volta in cui il plotone e' stato visto (tabella ricostruita a ogni giro con i soli vivi;
-- usata solo per cercare per chiave, mai iterata).
local function ClaimPlatoonText(aiBrain, now)
    local seenOld = aiBrain.OWPlusClaimDiagSeen or {}
    local seenNew = {}
    local alive, withHandle, liveEngineers, oldest = 0, 0, 0, 0
    for _, p in aiBrain:GetPlatoonsList() or {} do
        if p.BuilderName == OWPLUS_CLAIM_BUILDER_NAME then
            alive = alive + 1
            if p.BuilderHandle ~= nil then
                withHandle = withHandle + 1
            end
            local first = seenOld[p] or now
            seenNew[p] = first
            if now - first > oldest then
                oldest = now - first
            end
            for _, u in p:GetPlatoonUnits() or {} do
                if u and not u.Dead then
                    liveEngineers = liveEngineers + 1
                end
            end
        end
    end
    aiBrain.OWPlusClaimDiagSeen = seenNew
    return 'plotoni di claim vivi=' .. alive .. ' con slot occupato=' .. withHandle .. '/' .. OWPLUS_CLAIM_INSTANCE_COUNT
        .. ' ingegneri vivi dentro=' .. liveEngineers .. ' piu vecchio da ' .. Fmt(oldest) .. 's'
end

-- Ingegneri nel raggio di MAIN come li vede 'OWPlusHasFreeEngineerAtLocation' + risultato reale della condizione.
local function MainEngineerText(aiBrain)
    local mgr = aiBrain.BuilderManagers and aiBrain.BuilderManagers['MAIN']
    if not mgr or not mgr.Position then
        return 'MAIN senza manager/posizione'
    end
    local radius = (mgr.EngineerManager and mgr.EngineerManager.Radius) or 100
    local total, own, idle, busy, free = 0, 0, 0, 0, 0
    for _, u in aiBrain:GetUnitsAroundPoint(ENG, mgr.Position, radius, 'Ally') or {} do
        if not u.Dead then
            total = total + 1
            if u:GetAIBrain() == aiBrain then
                own = own + 1
            end
            local isIdle = u:IsIdleState()
            if isIdle then
                idle = idle + 1
            end
            if u.OWPlusOutpostBusy then
                busy = busy + 1
            end
            if isIdle and not u.OWPlusOutpostBusy then
                free = free + 1
            end
        end
    end
    local cond = 'n/d'
    local ucbc = import('/lua/editor/UnitCountBuildConditions.lua')
    if ucbc.OWPlusHasFreeEngineerAtLocation then
        cond = tostring(ucbc.OWPlusHasFreeEngineerAtLocation(aiBrain, 'MAIN', ENG))
    end
    return 'MAIN raggio ' .. Fmt(radius) .. ': ingegneri=' .. total .. ' propri=' .. own .. ' inattivi=' .. idle
        .. ' impegnati=' .. busy .. ' liberi=' .. free .. ' condizione ingegnere libero=' .. cond
end

-- Ingegneri dell'armata per tier contro il cap unita', e magazzini.
local function ArmyEconomyText(aiBrain)
    local cap = GetArmyUnitCap(aiBrain:GetArmyIndex())
    local t1 = aiBrain:GetCurrentUnits(ENG_T1)
    local t2 = aiBrain:GetCurrentUnits(ENG_T2)
    local t3 = aiBrain:GetCurrentUnits(ENG_T3)
    return 'armata ingegneri T1/T2/T3=' .. t1 .. '/' .. t2 .. '/' .. t3 .. ' cap unita=' .. cap
        .. ' soglia per tier=' .. Fmt(cap * OWPLUS_ENGINEER_CAP_RATIO)
        .. ' | magazzini massa=' .. Fmt(aiBrain:GetEconomyStoredRatio('MASS') * 100) .. '% energia='
        .. Fmt(aiBrain:GetEconomyStoredRatio('ENERGY') * 100) .. '%'
end

-- Stesso test di 'libero' di OWPlusTransportUtils.OWPlusFindIdleTransport (copiato: e' una funzione locale).
local function IsTransportFree(t)
    return not t.Dead
        and not t:IsUnitState('Moving')
        and not t:IsUnitState('Attached')
        and not t:IsUnitState('Busy')
        and not t:IsUnitState('WaitingForTransport')
        and not t:IsUnitState('TransportLoading')
        and not t:IsUnitState('TransportUnloading')
        and not t:IsUnitState('Ferrying')
end

local function TransportText(aiBrain)
    local own = 0
    for _, t in aiBrain:GetListOfUnits(TRANSPORT, false) or {} do
        if not t.Dead then
            own = own + 1
        end
    end
    local near, nearFree = 0, 0
    local mgr = aiBrain.BuilderManagers and aiBrain.BuilderManagers['MAIN']
    if mgr and mgr.Position then
        for _, t in aiBrain:GetUnitsAroundPoint(TRANSPORT, mgr.Position, 200, 'Ally') or {} do
            if not t.Dead then
                near = near + 1
                if IsTransportFree(t) then
                    nearFree = nearFree + 1
                end
            end
        end
    end
    return 'trasporti propri vivi=' .. own .. ' entro 200 da MAIN=' .. near .. ' liberi=' .. nearFree
end

function OWPlusClaimDiagReport(aiBrain)
    local now = GetGameTimeSeconds()
    LOG('[OWPlus-CLAIM-DIAG] [' .. tostring(aiBrain.Nickname) .. '] t=' .. Fmt(now) .. ' | ' .. SlotText(aiBrain)
        .. ' | ' .. ClaimPlatoonText(aiBrain, now)
        .. ' | ' .. MainEngineerText(aiBrain)
        .. ' | ' .. ArmyEconomyText(aiBrain)
        .. ' | ' .. TransportText(aiBrain))
end

function OWPlusClaimDiagThread(aiBrain)
    WaitSeconds(30)
    LOG('[OWPlus-CLAIM-DIAG] [' .. tostring(aiBrain.Nickname) .. '] OWPlusClaimDiagThread: OK, avviato (ogni ' .. OWPLUS_CLAIM_DIAG_INTERVAL .. ' s)')
    while aiBrain and not aiBrain:IsDefeated() do
        local ok, err = pcall(OWPlusClaimDiagReport, aiBrain)
        if not ok then
            WARN('[OWPlus-CLAIM-DIAG] [' .. tostring(aiBrain.Nickname) .. '] errore nel rapporto: ' .. tostring(err))
        end
        WaitSeconds(OWPLUS_CLAIM_DIAG_INTERVAL)
    end
end
