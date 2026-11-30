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

local categories = categories

OWPLUS_ECON_DIAG_ENABLED = true       -- true SOLO per la prova della prossima partita (indagine economia aperta)
local OWPLUS_ECON_DIAG_INTERVAL = 15

local EXTRACTOR = categories.STRUCTURE * categories.MASSEXTRACTION
local EXT_T1 = EXTRACTOR * categories.TECH1
local EXT_T2 = EXTRACTOR * categories.TECH2
local EXT_T3 = EXTRACTOR * categories.TECH3
local EXT_T4 = EXTRACTOR * categories.EXPERIMENTAL     -- i T4 Jaggeds (xx1402) non hanno nessuna categoria TECHn
local FAC_T1 = categories.STRUCTURE * categories.FACTORY * categories.TECH1
local FAC_T2 = categories.STRUCTURE * categories.FACTORY * categories.TECH2
local FAC_T3 = categories.STRUCTURE * categories.FACTORY * categories.TECH3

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

function OWPlusEconDiagReport(aiBrain)
    local now = GetGameTimeSeconds()
    LOG('[OWPlus-ECON2] ' .. tostring(aiBrain.Name) .. ' [' .. tostring(aiBrain.Nickname) .. '] t=' .. Fmt(now) .. 's | ' .. UnitText(aiBrain)
        .. ' | ' .. EconomyText(aiBrain)
        .. ' | ' .. ExtractorText(aiBrain)
        .. ' | ' .. FactoryText(aiBrain)
        .. ' | ' .. ParagonText(aiBrain))
end

function OWPlusEconDiagThread(aiBrain)
    WaitSeconds(OWPLUS_ECON_DIAG_INTERVAL)
    LOG('[OWPlus-ECON2] ' .. tostring(aiBrain.Name) .. ' OWPlusEconDiagThread: OK, avviato (ogni ' .. OWPLUS_ECON_DIAG_INTERVAL .. ' s)')
    while aiBrain and not aiBrain:IsDefeated() do
        local ok, err = pcall(OWPlusEconDiagReport, aiBrain)
        if not ok then
            WARN('[OWPlus-ECON2] ' .. tostring(aiBrain.Name) .. ' errore nel rapporto: ' .. tostring(err))
        end
        WaitSeconds(OWPLUS_ECON_DIAG_INTERVAL)
    end
end
