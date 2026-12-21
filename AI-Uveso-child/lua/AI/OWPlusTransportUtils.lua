-- OWPlusTransportUtils.lua
-- Fase 9-F30: logistica trasporto scritta a mano, sostituisce
-- AIAttackUtils.SendPlatoonWithTransportsNoCheck — quella funzione (motore,
-- nessun sorgente leggibile) confermato in sess.66 non usa mai un trasporto
-- anche quando ce n'e' uno completamente libero fermo a MAIN, senza errori ne'
-- un motivo verificabile. Qui ogni passo e' esplicito e diagnosticabile.
--
-- Pattern di comandi (IssueTransportLoad/IssueMove/IssueTransportUnload,
-- verifica tramite :IsIdleState()) ricalcato da /lua/AI/aiutilities.lua del
-- gioco base (funzione di caricamento truppe su trasporto), non inventato.

local categories = categories

local LOAD_TIMEOUT = 60
local FLY_TIMEOUT = 120
local UNLOAD_TIMEOUT = 40
local POLL_INTERVAL = 2
local ARRIVAL_DIST = 15

-- Sess.110 (E2-1, confronto M1 / M3 sui claim degli avamposti): costanti della prova.
local TRANSPORT_CAT = categories.MOBILE * categories.AIR * categories.TRANSPORTFOCUS
local M1_STALE = 300          -- s: un marchio di viaggio M1 piu' vecchio di cosi' appartiene a un viaggio morto
local ASSAULT_TRIP_STALE = 600 -- s: idem per il marchio di viaggio della navetta d'assalto (se il thread di rientro muore il marchio non si toglie piu')
local M3_TIMEOUT = 240        -- s: attesa massima del thread di M3 (M1 al massimo 60+120+40 = 220)
local M3_NEAR = 30            -- ingegnere entro 30 dalla destinazione = 'ok'; oltre = 'ok-lontano' (sbarco su un punto sicuro)
local M3_FAR_MAX = 200       -- oltre questa distanza = 'non-arrivato' (M3 sbarca al massimo a 164; piu' lontano e' un ingegnere staccato a forza)
local SUMMARY_EVERY = 10      -- una riga riassuntiva ogni 10 tentativi per armata
local TAG = '[OWPlus-TRASPORTO] '

-- Un trasporto e' libero se non e' morto e non sta facendo niente (stesso test usato da OWPlusClaimDiag.lua, copiato li').
-- Sess.111 (E2-3): il marchio OWPlusAssaultTrip (ora di partenza di una navetta d'assalto) vale finche' non e' piu' vecchio di ASSAULT_TRIP_STALE:
-- la navetta e il claim M1 lo usano per escludersi a vicenda. Esportata, come OWPlusTransportStateFree e OWPlusIsWater.
function OWPlusAssaultTripActive(t)
    return t.OWPlusAssaultTrip ~= nil and (GetGameTimeSeconds() - t.OWPlusAssaultTrip) < ASSAULT_TRIP_STALE
end

-- Sess.111 (E2-3): esportata (non piu' local), la usa anche OWPlusAssaultTransport.lua.
function OWPlusTransportStateFree(t)
    return not t.Dead
        and not t:IsUnitState('Moving')
        and not t:IsUnitState('Attached')
        and not t:IsUnitState('Busy')
        and not t:IsUnitState('WaitingForTransport')
        and not t:IsUnitState('TransportLoading')
        and not t:IsUnitState('TransportUnloading')
        and not t:IsUnitState('Ferrying')
end

-- Cerca un trasporto libero vicino a una posizione. "Libero" = non morto e non
-- gia' impegnato in un movimento/carico/scarico/traghetto proprio.
-- Sess.110: salta i trasporti presi da M3 (InUse/Assigning di FAF); quelli marcati da un viaggio M1 restano
-- selezionabili come prima (nessuna prenotazione tra due claim M1: e' una leva di E2-2, non di questa prova).
-- Sess.111 (E2-3): salta anche i trasporti d'assalto (OWPlusAssaultOwner = costruiti dalla fabbrica di un avamposto, OWPlusAssaultTrip =
-- in viaggio con un plotone): la prenotazione vale nei due sensi, la navetta d'assalto salta a sua volta i marchi dei claim.
local function OWPlusFindIdleTransport(aiBrain, nearPos, radius)
    local candidates = aiBrain:GetUnitsAroundPoint(categories.MOBILE * categories.AIR * categories.TRANSPORTFOCUS, nearPos, radius or 200, 'Ally') or {}
    for _, t in candidates do
        if OWPlusTransportStateFree(t) and not t.Assigning and (not t.InUse or t.OWPlusM1Trip)
            and not t.OWPlusAssaultOwner and not OWPlusAssaultTripActive(t) then
            return t
        end
    end
    return nil
end

-- Sess.110: fine di un viaggio M1. Toglie i marchi messi alla scelta del trasporto e restituisce (esito, motivo).
local function OWPlusM1Finish(transport, ok, reason)
    if transport then
        transport.OWPlusM1Trip = nil
        transport.InUse = nil
    end
    return ok, reason
end

-- Fase 9-F30: trasporta 'unit' fino a 'destinationPos' usando un trasporto
-- libero cercato vicino a 'searchPos'. Ritorna true se l'unita' e' arrivata a
-- destinazione via trasporto, false se qualcosa e' fallito — chi chiama deve
-- ricadere sul cammino a piedi.
-- Sess.110: come secondo valore restituisce il motivo ('ok', 'nessun-trasporto', 'carico-fallito', 'volo-morto',
-- 'volo-lento', 'scarico-fallito', 'ingegnere-morto'); durante il viaggio il trasporto porta due marchi
-- (OWPlusM1Trip = ora di inizio, InUse = true) cosi' M3 e lo sweep del suo pool non lo toccano.
function OWPlusTransportUnit(aiBrain, unit, searchPos, destinationPos)
    if not unit or unit.Dead then
        return false, 'ingegnere-morto'
    end

    -- 1. Trova un trasporto libero
    local transport = OWPlusFindIdleTransport(aiBrain, searchPos, 200)
    if not transport then
        LOG("[OWPlus] Trasporto: nessun trasporto libero trovato vicino alla posizione di ricerca")
        return false, 'nessun-trasporto'
    end
    LOG('[OWPlus] Trasporto: OK, trovato trasporto libero (' .. tostring(transport.UnitId) .. '), avvio carico')
    transport.OWPlusM1Trip = GetGameTimeSeconds()
    transport.InUse = true

    -- 2. Carica l'unita' sul trasporto
    IssueClearCommands({ unit })
    IssueClearCommands({ transport })
    IssueTransportLoad({ unit }, transport)

    local waited = 0
    while waited < LOAD_TIMEOUT and not unit.Dead and not transport.Dead and not unit:IsIdleState() do
        WaitSeconds(POLL_INTERVAL)
        waited = waited + POLL_INTERVAL
    end
    if unit.Dead or transport.Dead or not unit:IsUnitState('Attached') then
        LOG("[OWPlus] Trasporto: carico fallito o troppo lento, timeout " .. LOAD_TIMEOUT .. "s")
        return OWPlusM1Finish(transport, false, 'carico-fallito')
    end
    LOG("[OWPlus] Trasporto: OK, unita caricata, avvio volo verso destinazione")

    -- 3. Vola verso destinazione
    IssueClearCommands({ transport })
    IssueMove({ transport }, destinationPos)

    waited = 0
    while waited < FLY_TIMEOUT and not unit.Dead and not transport.Dead do
        local pos = transport:GetPosition()
        if pos and VDist2(pos[1], pos[3], destinationPos[1], destinationPos[3]) < ARRIVAL_DIST then
            break
        end
        WaitSeconds(POLL_INTERVAL)
        waited = waited + POLL_INTERVAL
    end
    if unit.Dead or transport.Dead then
        LOG("[OWPlus] Trasporto: unita o trasporto morto durante il volo")
        return OWPlusM1Finish(transport, false, 'volo-morto')
    end
    local finalPos = transport:GetPosition()
    if not finalPos or VDist2(finalPos[1], finalPos[3], destinationPos[1], destinationPos[3]) >= ARRIVAL_DIST then
        LOG("[OWPlus] Trasporto: volo troppo lento, non arrivato entro " .. FLY_TIMEOUT .. "s")
        return OWPlusM1Finish(transport, false, 'volo-lento')
    end
    LOG("[OWPlus] Trasporto: OK, arrivato a destinazione, avvio scarico")

    -- 4. Scarica l'unita' a destinazione
    IssueTransportUnload({ transport }, destinationPos)

    waited = 0
    while waited < UNLOAD_TIMEOUT and not unit.Dead and unit:IsUnitState('Attached') do
        WaitSeconds(POLL_INTERVAL)
        waited = waited + POLL_INTERVAL
    end
    if unit.Dead or unit:IsUnitState('Attached') then
        LOG("[OWPlus] Trasporto: scarico fallito o troppo lento, timeout " .. UNLOAD_TIMEOUT .. "s")
        return OWPlusM1Finish(transport, false, 'scarico-fallito')
    end

    LOG("[OWPlus] Trasporto: OK, unita scaricata con successo a destinazione")
    return OWPlusM1Finish(transport, true, 'ok')
end

-- ============================================================================
-- Sess.110 (E2-1): confronto M1 (OWPlusTransportUnit, sopra) contro M3 (Transportutilities.SendPlatoonWithTransports
-- di FAF) sui claim degli avamposti. Ogni claim usa a turno uno dei due; una riga '[OWPlus-TRASPORTO]' per tentativo
-- e un riepilogo ogni 10 per armata. Rollback: OWPlusFactoryTargets.OWPlusTransportTrialDisabled = true (solo M1).
-- Fatti letti in Transportutilities.lua (lua.nx2): M3 prende i trasporti SOLO dal suo aiBrain.TransportPool (che
-- nessuno crea: lo creiamo qui), lavora su un plotone (qui quello del claim, un solo ingegnere), rifiuta un
-- sbarco in acqua per i plotoni di terra e una destinazione con minaccia nemica superiore a quella del plotone
-- (sbarca su un punto sicuro fino a 164 unita' di distanza, oppure rinuncia), e blocca il thread finche' non ha finito.
-- ============================================================================

local M3Module = nil
local M3ImportTried = false

-- Importa Transportutilities una sola volta. pcall solo attorno all'import (non cede): MAI attorno a M3, che cede.
local function OWPlusGetM3()
    if not M3ImportTried then
        M3ImportTried = true
        local okImport, mod = pcall(import, '/lua/ai/transportutilities.lua')
        if okImport and mod and mod.SendPlatoonWithTransports and mod.CreateTransportPool and mod.AssignTransportToPool then
            M3Module = mod
            LOG(TAG .. 'import di transportutilities.lua riuscito: M3 disponibile')
        else
            LOG(TAG .. 'import di transportutilities.lua fallito (' .. tostring(mod) .. '): solo M1')
        end
    end
    return M3Module
end

-- Sess.111 (E2-3): esportata (non piu' local), la usa anche OWPlusAssaultTransport.lua.
function OWPlusIsWater(pos)
    return GetTerrainHeight(pos[1], pos[3]) < GetSurfaceHeight(pos[1], pos[3]) - 1
end

-- Conta trasporti vivi, liberi (stesso test dello stato), liberi entro 200 da MAIN (il raggio in cui M1 cerca) e presenti nel pool di M3.
-- ReturnTransportsToPool manda i trasporti alla base attiva piu' vicina (FindClosestBuilderManagerPosition conta anche gli OUT#),
-- non per forza a MAIN: i liberi vicini a MAIN possono essere meno dei liberi totali.
local function OWPlusTransportCounts(aiBrain, mainPos)
    local alive, free, freeMain, inPool = 0, 0, 0, 0
    for _, t in aiBrain:GetListOfUnits(TRANSPORT_CAT, false) or {} do
        if not t.Dead then
            alive = alive + 1
            if OWPlusTransportStateFree(t) then
                free = free + 1
            end
        end
    end
    if mainPos then
        for _, t in aiBrain:GetUnitsAroundPoint(TRANSPORT_CAT, mainPos, 200, 'Ally') or {} do
            if not t.Dead and OWPlusTransportStateFree(t) then
                freeMain = freeMain + 1
            end
        end
    end
    if aiBrain.TransportPool and aiBrain:PlatoonExists(aiBrain.TransportPool) then
        inPool = table.getn(aiBrain.TransportPool:GetPlatoonUnits())
    end
    return alive, free, freeMain, inPool
end

-- Crea il pool di M3 se manca e vi porta i trasporti inattivi (alla creazione e quando il pool non ne ha di liberi).
-- Non usa CheckTransportPool di FAF: quello scioglie plotoni altrui e scarica sul posto un trasporto fermo con un
-- ingegnere a bordo; qui si saltano i trasporti con carico, in uso (InUse/Assigning) o marcati da un viaggio M1.
local function OWPlusEnsureTransportPool(aiBrain, TU)
    local now = GetGameTimeSeconds()
    local created = false
    if not aiBrain.TransportPool or not aiBrain:PlatoonExists(aiBrain.TransportPool) then
        TU.CreateTransportPool(aiBrain)
        created = true
    end
    local pool = aiBrain.TransportPool
    -- FAF avvia da solo CheckTransportPool alla fine di ogni ReturnTransportsToPool (Transportutilities.lua:897-898) se il campo
    -- CheckTransportPoolThread e' vuoto: quella funzione prende ogni trasporto inattivo ignorando InUse e i nostri marchi e scarica
    -- sul posto un ingegnere a bordo. Un valore permanente nel campo la tiene spenta (nessun altro codice lo legge o lo uccide): lo
    -- sweep resta solo quello qui sotto, che rispetta carico, InUse, Assigning e marchi M1.
    aiBrain.CheckTransportPoolThread = true

    -- marchi di viaggi M1 morti (thread ucciso a meta' viaggio): senza questa pulizia M3 vedrebbe il trasporto InUse per sempre
    local stale = 0
    for _, t in aiBrain:GetListOfUnits(TRANSPORT_CAT, false) or {} do
        if not t.Dead and t.OWPlusM1Trip and (now - t.OWPlusM1Trip) > M1_STALE then
            t.OWPlusM1Trip = nil
            t.InUse = nil
            stale = stale + 1
        end
    end

    local poolFree = 0
    for _, t in pool:GetPlatoonUnits() do
        if not t.Dead and not t.InUse and not t.Assigning then
            poolFree = poolFree + 1
        end
    end

    local moved = 0
    if created or poolFree == 0 then
        for _, t in aiBrain:GetListOfUnits(TRANSPORT_CAT - categories.uea0203, true, true) or {} do
            if not t.Dead and t.PlatoonHandle ~= pool and not t.InUse and not t.Assigning and not t.OWPlusM1Trip
                and table.getn(t:GetCargo()) == 0 then
                ForkThread(TU.AssignTransportToPool, t, aiBrain)
                moved = moved + 1
            end
        end
        if moved > 0 then
            WaitTicks(2)
        end
    end
    if created or moved > 0 or stale > 0 then
        LOG(TAG .. tostring(aiBrain.Nickname) .. ' pool M3: creato=' .. tostring(created) .. ' trasporti portati nel pool=' .. moved
            .. ' marchi M1 scaduti=' .. stale .. ' liberi nel pool prima=' .. poolFree)
    end
end

-- Esegue M3 per il claim: ritorna (esito, motivo). M3 gira in un thread GLOBALE (non legato al plotone): un errore
-- uccide solo quel thread, e se M3 toglie l'ingegnere al plotone (carico fallito) e il plotone muore con il suo thread,
-- la guardia libera il claim che altrimenti resterebbe segnato come preso. Il thread del claim aspetta con timeout.
local function OWPlusRunM3(aiBrain, TU, platoon, eng, targetPos, targetLocType)
    -- M3 usa platoon.BuilderName in concatenazioni di stringa (es. 'FailLoad ' .. BuilderName, riga 1590): un nil li romperebbe.
    -- FAF lo imposta alla formazione (PlatoonFormManager.lua:180); qui un valore di riserva, senza altri effetti.
    platoon.BuilderName = platoon.BuilderName or 'OWPlus Outpost Factory Claim'
    OWPlusEnsureTransportPool(aiBrain, TU)
    aiBrain.TransportRequested = nil
    local state = { done = false, result = false, collected = false }
    ForkThread(function()
        state.result = TU.SendPlatoonWithTransports(aiBrain, platoon, targetPos, 1, false)
        state.done = true
        WaitSeconds(POLL_INTERVAL + 2)
        if not state.collected then
            if eng then
                eng.OWPlusOutpostBusy = nil
            end
            if targetLocType and aiBrain.OWPlusOutpostClaimed then
                aiBrain.OWPlusOutpostClaimed[targetLocType] = nil
            end
            LOG(TAG .. tostring(aiBrain.Nickname) .. ' guardia M3: il thread del claim non ha raccolto l\'esito (M3 ' .. (state.result and 'concluso' or 'fallito')
                .. '), liberato il claim ' .. tostring(targetLocType))
        end
    end)

    local waited = 0
    while not state.done and waited < M3_TIMEOUT and not eng.Dead do
        WaitSeconds(POLL_INTERVAL)
        waited = waited + POLL_INTERVAL
    end
    state.collected = true

    if eng.Dead then
        return false, 'ingegnere-morto'
    end
    if not state.done then
        return false, 'timeout-M3'
    end
    local attached = eng:IsUnitState('Attached')
    local inPlatoon = false
    if aiBrain:PlatoonExists(platoon) then
        for _, u in platoon:GetPlatoonUnits() do
            if u == eng then
                inPlatoon = true
            end
        end
    end
    if state.result and not attached then
        -- M3 stacca a forza un ingegnere ancora a bordo, nel punto in cui si trova il trasporto (righe 1218-1227) e ritorna true:
        -- un successo vale solo se l'ingegnere e' ancora nel plotone del claim ed entro M3_FAR_MAX dalla destinazione
        -- (decisione 9-F33 dell'utente: avamposti solo via trasporto, niente completamento a piedi da lontano).
        local pos = eng:GetPosition()
        local d = nil
        if pos then
            d = VDist2(pos[1], pos[3], targetPos[1], targetPos[3])
        end
        if inPlatoon and d and d <= M3_FAR_MAX then
            if d > M3_NEAR then
                return true, 'ok-lontano'
            end
            return true, 'ok'
        end
        if inPlatoon then
            return false, 'non-arrivato'
        end
        return false, 'carico-fallito'
    end
    if attached then
        return false, 'ancora-a-bordo'
    end
    if aiBrain.TransportRequested then
        return false, 'nessun-trasporto'
    end
    if not inPlatoon then
        return false, 'carico-fallito'
    end
    return false, 'rifiutato'
end

local function OWPlusBucketText(name, s)
    if not s.tent then
        return name .. ' tentativi=0'
    end
    local txt = name .. ' tentativi=' .. s.tent .. ' ok=' .. s.ok
    if s.ok > 0 then
        txt = txt .. ' tempo medio=' .. math.floor(s.tempo / s.ok) .. 's'
    end
    local motivi = ''
    for k, v in s.motivi do
        motivi = motivi .. ' ' .. k .. '=' .. v
    end
    return txt .. ' [' .. motivi .. ' ]'
end

-- Una riga per tentativo + contatori per armata + riepilogo ogni SUMMARY_EVERY tentativi.
local function OWPlusTransportRecord(aiBrain, bucket, label, targetLocType, ok, reason, secs, dist, note, mainPos)
    local st = aiBrain.OWPlusTransportStats
    if not st then
        st = { n = 0, M1 = {}, M3 = {}, M1x = {} }
        aiBrain.OWPlusTransportStats = st
    end
    local s = st[bucket]
    if not s.tent then
        s.tent = 0
        s.ok = 0
        s.tempo = 0
        s.motivi = {}
    end
    s.tent = s.tent + 1
    if ok then
        s.ok = s.ok + 1
        s.tempo = s.tempo + secs
    end
    s.motivi[reason] = (s.motivi[reason] or 0) + 1
    st.n = st.n + 1

    local alive, free, freeMain, inPool = OWPlusTransportCounts(aiBrain, mainPos)
    LOG(TAG .. tostring(aiBrain.Nickname) .. ' ' .. label .. ' ' .. tostring(targetLocType) .. ': ' .. (ok and 'OK' or 'FALLITO') .. ' ' .. reason
        .. ' durata=' .. math.floor(secs) .. 's distanza=' .. (dist and math.floor(dist) or 'n/d') .. ' t=' .. math.floor(GetGameTimeSeconds())
        .. 's trasporti vivi=' .. alive .. ' liberi=' .. free .. ' liberi entro 200 da MAIN=' .. freeMain .. ' nel pool M3=' .. inPool .. (note and (' (M1 forzato: ' .. note .. ')') or ''))

    if math.floor(st.n / SUMMARY_EVERY) * SUMMARY_EVERY == st.n then
        LOG(TAG .. tostring(aiBrain.Nickname) .. ' riepilogo dopo ' .. st.n .. ' tentativi: ' .. OWPlusBucketText('M1', st.M1)
            .. ' | ' .. OWPlusBucketText('M3', st.M3) .. ' | ' .. OWPlusBucketText('M1 forzato', st.M1x))
    end
end

-- Trasporta l'ingegnere del claim fino all'avamposto con M1 o M3, a turno (alternati nella stessa partita:
-- stessa mappa, stessa economia, stessa flotta). Ritorna true se l'ingegnere e' a terra all'avamposto.
function OWPlusClaimTransport(aiBrain, platoon, eng, mainPos, targetPos, targetLocType)
    local FT = import('/mods/AI-Uveso-child/lua/AI/OWPlusFactoryTargets.lua')
    local TU = nil
    local note = nil
    if FT.OWPlusTransportTrialDisabled then
        note = 'flag spento'
    elseif not targetPos then
        note = 'senza destinazione'
    else
        TU = OWPlusGetM3()
        if not TU then
            note = 'M3 non disponibile'
        elseif OWPlusIsWater(targetPos) then
            TU = nil
            note = 'destinazione in acqua'
        end
    end

    local useM3 = false
    if TU then
        useM3 = (aiBrain.OWPlusTransportNextM3 == true)
        aiBrain.OWPlusTransportNextM3 = not useM3
    end
    local label = useM3 and 'M3' or 'M1'
    local bucket = note and 'M1x' or label
    LOG(TAG .. tostring(aiBrain.Nickname) .. ' ' .. label .. ' ' .. tostring(targetLocType) .. ': avvio' .. (note and (' (M1 forzato: ' .. note .. ')') or ''))

    local t0 = GetGameTimeSeconds()
    local ok, reason
    if useM3 then
        ok, reason = OWPlusRunM3(aiBrain, TU, platoon, eng, targetPos, targetLocType)
    else
        ok, reason = OWPlusTransportUnit(aiBrain, eng, mainPos, targetPos)
    end
    reason = reason or (ok and 'ok' or 'fallito')

    local dist = nil
    if eng and not eng.Dead and targetPos then
        local pos = eng:GetPosition()
        if pos then
            dist = VDist2(pos[1], pos[3], targetPos[1], targetPos[3])
        end
    end
    OWPlusTransportRecord(aiBrain, bucket, label, targetLocType, ok, reason, GetGameTimeSeconds() - t0, dist, note, mainPos)
    return ok == true
end
