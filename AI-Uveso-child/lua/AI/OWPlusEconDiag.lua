-- OWPlusEconDiag.lua
--
-- Sess.106 (economia, richiesta utente 2026-11-30): DIAGNOSTICA TEMPORANEA che estende il log [OWPlus-ECON] (oggi solo magazzini,
-- ogni 15 s, thread di ExtractorUpgradeAI in hook/lua/platoon.lua) con cio' che manca per capire le tre curve misurate nei log del
-- 28-29/11 (Conoscenze_AI_54 §54.68): massa piena senza spendere (28189615 a 30,3-31 min, 28180431), buco di energia di 3 minuti dopo
-- i primi quattro T3->T4 (28192146, mantenimento del T4 750 energia/s contro 54 del T3) e il tetto delle unita' dell'IA.
-- Solo LOG: non cambia nulla nella simulazione (nessun ordine, nessuno stato scritto fuori da questo modulo). Non modifica il
-- log [OWPlus-ECON] esistente: scrive una riga [OWPlus-ECON2] a parte, con lo stesso istante di gioco (t=...s).
-- Ogni OWPLUS_ECON_DIAG_INTERVAL secondi, per ogni IA Overwhelm+:
--   unita'      unita' proprie contro il tetto dell'armata (GetArmyUnitCap: nel 28189615 era 3000 per l'IA)
--   massa/energia  reddito e richiesta al secondo (GetEconomyIncome/Requested x 10, come l'EcoManager di Uveso)
--   estrattori  per tier, con i T4 Jaggeds (categoria EXPERIMENTAL, nessun TECHn), quanti in potenziamento e in pausa
--   fabbriche   T1/T2/T3 (strutture)
--   paragon     HasParagon (PriorityManager di Uveso: porta il rapporto di potenziamento estrattori al massimo)
--   moltiplicatore  CheatMult/BuildMult correnti dell'IA
-- Spegnere: OWPLUS_ECON_DIAG_ENABLED = false (il thread non viene avviato, overwhelmplusai.lua, OnCreateAI).
--
-- Sess.107 (buco di energia a 7:00-8:00 del 28238846: richiesta 8.591/s contro reddito 1.106/s, il log non diceva chi consumava):
-- con il magazzino di energia sotto il 15% scrive anche una riga [OWPlus-ECON-USO] con le unita' in costruzione/potenziamento
-- (ingegneri, fabbriche, strutture) e, per le prime 5 per costo, il consumo di energia al secondo STIMATO (BuildCostEnergy /
-- BuildTime x GetBuildRate() del costruttore, bersaglio da GetFocusUnit()). Stima a pieno ritmo, non il consumo reale.
-- Spegnere solo questa parte: OWPLUS_ECON_USAGE_DIAG_ENABLED = false. Massimo OWPLUS_ECON_USAGE_MAX_LINES righe per IA.

local categories = categories

OWPLUS_ECON_DIAG_ENABLED = true       -- true SOLO per la prova della prossima partita (indagine economia aperta)
local OWPLUS_ECON_DIAG_INTERVAL = 15

OWPLUS_ECON_USAGE_DIAG_ENABLED = true   -- true SOLO finche' l'indagine sul buco di energia e' aperta (28238846, 7:00-8:00)
local OWPLUS_ECON_USAGE_THRESHOLD = 0.15
local OWPLUS_ECON_USAGE_MAX_LINES = 120

local EXTRACTOR = categories.STRUCTURE * categories.MASSEXTRACTION
local EXT_T1 = EXTRACTOR * categories.TECH1
local EXT_T2 = EXTRACTOR * categories.TECH2
local EXT_T3 = EXTRACTOR * categories.TECH3
local EXT_T4 = EXTRACTOR * categories.EXPERIMENTAL     -- i T4 Jaggeds (xx1402) non hanno nessuna categoria TECHn
local FAC_T1 = categories.STRUCTURE * categories.FACTORY * categories.TECH1
local FAC_T2 = categories.STRUCTURE * categories.FACTORY * categories.TECH2
local FAC_T3 = categories.STRUCTURE * categories.FACTORY * categories.TECH3
local USAGE_BUILDERS = categories.ENGINEER + categories.FACTORY + categories.STRUCTURE

local function Fmt(x)
    return string.format('%.0f', x)
end

-- Unita' proprie contro il tetto dell'armata. Il tetto FAF conta un COSTO pesato per unita' (GetArmyUnitCostTotal, lo stesso
-- valore che il JsonStats finale riporta come 'currentunits', non intero: 2557,05 nel 28189615), non il numero di unita': si
-- registrano entrambi, e il confronto col tetto va fatto con 'conto-tetto' (come fa FAF: GetArmyUnitCostTotal > GetArmyUnitCap - 10).
local function UnitText(aiBrain)
    local armyIndex = aiBrain:GetArmyIndex()
    local cap = GetArmyUnitCap(armyIndex)
    local cost = GetArmyUnitCostTotal(armyIndex)
    local own = aiBrain:GetCurrentUnits(categories.ALLUNITS)
    return 'unita=' .. Fmt(own) .. ' conto-tetto=' .. Fmt(cost) .. '/' .. Fmt(cap)
end

-- Reddito e richiesta al secondo (il motore li restituisce per tick: x 10, come l'EcoManager di Uveso).
local function EconomyText(aiBrain)
    return 'massa reddito=' .. Fmt(aiBrain:GetEconomyIncome('MASS') * 10) .. '/s richiesta=' .. Fmt(aiBrain:GetEconomyRequested('MASS') * 10)
        .. '/s | energia reddito=' .. Fmt(aiBrain:GetEconomyIncome('ENERGY') * 10) .. '/s richiesta=' .. Fmt(aiBrain:GetEconomyRequested('ENERGY') * 10) .. '/s'
end

-- Estrattori di massa per tier, in potenziamento e in pausa.
local function ExtractorText(aiBrain)
    local t1, t2, t3, t4, other, upgrading, paused = 0, 0, 0, 0, 0, 0, 0
    local list = aiBrain:GetListOfUnits(EXTRACTOR, false) or {}
    for _, u in list do
        if u and not u.Dead then
            if EntityCategoryContains(EXT_T4, u) then
                t4 = t4 + 1
            elseif EntityCategoryContains(EXT_T3, u) then
                t3 = t3 + 1
            elseif EntityCategoryContains(EXT_T2, u) then
                t2 = t2 + 1
            elseif EntityCategoryContains(EXT_T1, u) then
                t1 = t1 + 1
            else
                other = other + 1
            end
            if u:IsUnitState('Upgrading') then
                upgrading = upgrading + 1
            end
            if u:IsPaused() then
                paused = paused + 1
            end
        end
    end
    return 'estrattori T1/T2/T3/T4=' .. t1 .. '/' .. t2 .. '/' .. t3 .. '/' .. t4 .. ' altri=' .. other
        .. ' in potenziamento=' .. upgrading .. ' in pausa=' .. paused
end

local function FactoryText(aiBrain)
    return 'fabbriche T1/T2/T3=' .. aiBrain:GetCurrentUnits(FAC_T1) .. '/' .. aiBrain:GetCurrentUnits(FAC_T2) .. '/' .. aiBrain:GetCurrentUnits(FAC_T3)
end

local function ParagonText(aiBrain)
    local hasParagon = aiBrain.PriorityManager and aiBrain.PriorityManager.HasParagon
    return 'paragon=' .. tostring(hasParagon == true) .. ' moltiplicatore=' .. tostring(aiBrain.CheatMult) .. '/' .. tostring(aiBrain.BuildMult)
end

-- Consumo di energia al secondo che 'builder' causa lavorando su 'target', a pieno ritmo.
local function UsageEnergyPerSecond(builder, target)
    local bp = target:GetBlueprint()
    local eco = bp and bp.Economy
    if eco and eco.BuildTime and eco.BuildTime > 0 and eco.BuildCostEnergy then
        return eco.BuildCostEnergy / eco.BuildTime * builder:GetBuildRate()
    end
    return 0
end

local function UsageBuilderKind(u)
    if EntityCategoryContains(categories.ENGINEER, u) then return 'ingegneri' end
    if EntityCategoryContains(categories.FACTORY, u) then return 'fabbriche' end
    return 'strutture'
end

-- Riga [OWPlus-ECON-USO], oppure nil se l'energia non e' sotto la soglia o le righe sono finite.
local function UsageLine(aiBrain)
    local ratio = aiBrain:GetEconomyStoredRatio('ENERGY')
    if ratio >= OWPLUS_ECON_USAGE_THRESHOLD then
        return nil
    end
    aiBrain.OWPlusEconUsageLines = (aiBrain.OWPlusEconUsageLines or 0) + 1
    if aiBrain.OWPlusEconUsageLines > OWPLUS_ECON_USAGE_MAX_LINES then
        return nil
    end
    local groups, kinds, total, active = {}, { ingegneri = 0, fabbriche = 0, strutture = 0 }, 0, 0
    -- Sess.115: chi e' in pausa (EcoManager di Uveso sotto il 50% di energia) resta 'Building' ma non consuma: conteggio a parte, fuori dalla stima e dai bersagli
    local paused, pausedTotal = 0, 0
    for _, u in aiBrain:GetListOfUnits(USAGE_BUILDERS, false) or {} do
        if u and not u.Dead and (u:IsUnitState('Building') or u:IsUnitState('Upgrading')) and u:IsPaused() then
            paused = paused + 1
            local target = u:GetFocusUnit()
            if target and not target.Dead then
                local ok, value = pcall(UsageEnergyPerSecond, u, target)
                if ok and value then
                    pausedTotal = pausedTotal + value
                end
            end
        elseif u and not u.Dead and (u:IsUnitState('Building') or u:IsUnitState('Upgrading')) then
            active = active + 1
            local kind = UsageBuilderKind(u)
            kinds[kind] = kinds[kind] + 1
            local key, perSec = 'senza-bersaglio(' .. tostring(u.UnitId) .. ')', 0
            local target = u:GetFocusUnit()
            if target and not target.Dead then
                key = tostring(target.UnitId)
                local ok, value = pcall(UsageEnergyPerSecond, u, target)
                if ok and value then
                    perSec = value
                end
            end
            local g = groups[key]
            if not g then
                g = { n = 0, e = 0 }
                groups[key] = g
            end
            g.n = g.n + 1
            g.e = g.e + perSec
            total = total + perSec
        end
    end
    local top = {}
    for key, g in groups do
        table.insert(top, { key = key, n = g.n, e = g.e })
    end
    table.sort(top, function(a, b) return a.e > b.e end)
    local parts = ''
    for i = 1, 5 do
        if top[i] then
            parts = parts .. (i > 1 and ', ' or '') .. top[i].key .. ' x' .. top[i].n .. '=' .. Fmt(top[i].e) .. '/s'
        end
    end
    return '[OWPlus-ECON-USO] ' .. tostring(aiBrain.Name) .. ' [' .. tostring(aiBrain.Nickname) .. '] t=' .. Fmt(GetGameTimeSeconds())
        .. 's | energia magazzino=' .. Fmt(ratio * 100) .. '% richiesta=' .. Fmt(aiBrain:GetEconomyRequested('ENERGY') * 10)
        .. '/s stimato=' .. Fmt(total) .. '/s | costruttori attivi=' .. active .. ' (ingegneri=' .. kinds.ingegneri .. ' fabbriche=' .. kinds.fabbriche
        .. ' strutture=' .. kinds.strutture .. ') | primi 5 bersagli: ' .. parts .. ' | in pausa: ' .. paused .. ' costruttori (non consumano, a pieno ritmo sarebbero ' .. Fmt(pausedTotal) .. '/s)'
end

function OWPlusEconDiagReport(aiBrain)
    local now = GetGameTimeSeconds()
    LOG('[OWPlus-ECON2] ' .. tostring(aiBrain.Name) .. ' [' .. tostring(aiBrain.Nickname) .. '] t=' .. Fmt(now) .. 's | ' .. UnitText(aiBrain)
        .. ' | ' .. EconomyText(aiBrain)
        .. ' | ' .. ExtractorText(aiBrain)
        .. ' | ' .. FactoryText(aiBrain)
        .. ' | ' .. ParagonText(aiBrain))
    if OWPLUS_ECON_USAGE_DIAG_ENABLED then
        local ok, line = pcall(UsageLine, aiBrain)
        if ok then
            if line then
                LOG(line)
            end
        elseif not aiBrain.OWPlusEconUsageWarned then
            aiBrain.OWPlusEconUsageWarned = true
            WARN('[OWPlus-ECON-USO] ' .. tostring(aiBrain.Name) .. ' errore nel rapporto d\'uso (segnalato una volta): ' .. tostring(line))
        end
    end
end

function OWPlusEconDiagThread(aiBrain)
    WaitSeconds(OWPLUS_ECON_DIAG_INTERVAL)
    LOG('[OWPlus-ECON2] ' .. tostring(aiBrain.Name) .. ' OWPlusEconDiagThread: OK, avviato (ogni ' .. OWPLUS_ECON_DIAG_INTERVAL .. ' s) | uso energia con magazzino sotto il ' .. Fmt(OWPLUS_ECON_USAGE_THRESHOLD * 100) .. '%=' .. tostring(OWPLUS_ECON_USAGE_DIAG_ENABLED))
    while aiBrain and not aiBrain:IsDefeated() do
        local ok, err = pcall(OWPlusEconDiagReport, aiBrain)
        if not ok then
            WARN('[OWPlus-ECON2] ' .. tostring(aiBrain.Name) .. ' errore nel rapporto: ' .. tostring(err))
        end
        WaitSeconds(OWPLUS_ECON_DIAG_INTERVAL)
    end
end
