-- AllFactionQuantumGate-child: unione delle liste BuildableCategory dei 4 Quantum Gate (B32, livello 1, sess.106).
--
-- Perche': FAF fonde i blueprint con 'Merge = true' PER CHIAVE (BlueprintMerged, lua/system/Blueprints.lua), anche
-- per gli elenchi: l'elemento n di una mod sostituisce l'elemento n dell'altra. Sui Quantum Gate intervengono due mod:
--   - Wyvern Battle Pack: { 'BUILTBYQUANTUMGATE <F>', 'TECH3 <F> MOBILE LAND', '<F> COMMAND' }       (3 voci)
--   - All Faction Quantum Gate: { 'BUILTBYQUANTUMGATE MOBILE LAND', '... MOBILE AIR', 'ENGINEER MOBILE LAND/AIR',
--                                 'FIELDENGINEER MOBILE LAND/AIR' }                                    (6 voci)
-- Quella caricata per seconda cancella le prime 3 voci dell'altra, e nessuna delle due dichiara l'ordine di caricamento.
-- Questo hook gira DOPO tutti i merge e porta ogni lista alla somma delle voci: non toglie mai nulla, aggiunge solo le
-- voci mancanti (confronto normalizzato: maiuscole, spazi e ordine delle parole non contano, perche' le voci di Battle
-- Pack non sono uniformi: 'COMMAND CYBRAN' ma 'AEON COMMAND', e uno spazio in coda in 'TECH3 CYBRAN MOBILE LAND ').
--
-- ROLLBACK: OWPlusQuantumGateUnionDisabled = true (qui sotto) -> nessuna modifica, restano le liste cosi' come le
-- lasciano le mod (con l'eventuale sovrascrittura). Il LOG scrive la lista di ogni gate prima e dopo.

local BaseModBlueprints = ModBlueprints

function ModBlueprints(all_bps)
    BaseModBlueprints(all_bps)

    -- Flag e funzioni d'appoggio DENTRO la funzione: questo file viene agganciato insieme a quelli delle altre mod.
    local OWPlusQuantumGateUnionDisabled = false

    if OWPlusQuantumGateUnionDisabled then
        LOG('[AllFactionQuantumGate-child] ModBlueprints: OWPlusQuantumGateUnionDisabled=true, liste dei gate lasciate come le producono le mod')
        return
    end

    -- Per ogni gate: voce di base del gioco, voci di Battle Pack (solo se Battle Pack e' presente).
    local OWPlusGateBase = {
        uab0304 = { 'BUILTBYQUANTUMGATE AEON',     { 'TECH3 AEON MOBILE LAND',     'AEON COMMAND' } },
        ueb0304 = { 'BUILTBYQUANTUMGATE UEF',      { 'TECH3 UEF MOBILE LAND',      'UEF COMMAND' } },
        urb0304 = { 'BUILTBYQUANTUMGATE CYBRAN',   { 'TECH3 CYBRAN MOBILE LAND',   'COMMAND CYBRAN' } },
        xsb0304 = { 'BUILTBYQUANTUMGATE SERAPHIM', { 'TECH3 SERAPHIM MOBILE LAND', 'COMMAND SERAPHIM' } },
    }
    -- Le 6 voci di All Faction Quantum Gate (uguali per i 4 gate).
    local OWPlusAllFactionEntries = {
        'BUILTBYQUANTUMGATE MOBILE LAND',
        'BUILTBYQUANTUMGATE MOBILE AIR',
        'ENGINEER MOBILE LAND',
        'ENGINEER MOBILE AIR',
        'FIELDENGINEER MOBILE LAND',
        'FIELDENGINEER MOBILE AIR',
    }
    -- Unita' di Battle Pack usate come segno di presenza della mod (basta una).
    local OWPlusBattlePackMarkers = { waa0305 = true, wea0305 = true, wel0207 = true }

    -- Forma normalizzata di una voce: minuscolo, parole separate da spazi, in ordine alfabetico.
    local function OWPlusNormalizeEntry(entry)
        local s = string.lower(tostring(entry))
        local words = {}
        local pos = 1
        while true do
            local a, b = string.find(s, '%S+', pos)
            if not a then
                break
            end
            table.insert(words, string.sub(s, a, b))
            pos = b + 1
        end
        table.sort(words)
        return table.concat(words, ' ')
    end

    local function OWPlusListToText(list)
        local parts = {}
        for i = 1, table.getn(list) do
            table.insert(parts, '[' .. i .. ']' .. tostring(list[i]))
        end
        return table.concat(parts, ' ')
    end

    -- Aggiunge in coda le voci mancanti. Ritorna quante ne ha aggiunte.
    local function OWPlusEnsureEntries(list, wanted)
        local present = {}
        for i = 1, table.getn(list) do
            present[OWPlusNormalizeEntry(list[i])] = true
        end
        local added = 0
        for i = 1, table.getn(wanted) do
            local key = OWPlusNormalizeEntry(wanted[i])
            if not present[key] then
                table.insert(list, wanted[i])
                present[key] = true
                added = added + 1
            end
        end
        return added
    end

    -- Ricerca per confronto in minuscolo: le chiavi di all_bps.Unit non sono garantite minuscole.
    local gates = {}
    local battlePackPresent = false
    for id, bp in pairs(all_bps.Unit) do
        local lowId = string.lower(id)
        if OWPlusGateBase[lowId] then
            gates[lowId] = bp
        end
        if OWPlusBattlePackMarkers[lowId] then
            battlePackPresent = true
        end
    end

    LOG('[AllFactionQuantumGate-child] ModBlueprints: OK, unione delle liste dei Quantum Gate (Battle Pack presente: ' .. tostring(battlePackPresent) .. ')')

    local found, changed, totalAdded = 0, 0, 0
    for gateId, data in pairs(OWPlusGateBase) do
        local bp = gates[gateId]
        if not bp then
            WARN('[AllFactionQuantumGate-child] ModBlueprints: gate ' .. gateId .. ' non trovato nei blueprint, saltato')
        else
            found = found + 1
            bp.Economy = bp.Economy or {}
            bp.Economy.BuildableCategory = bp.Economy.BuildableCategory or {}
            local list = bp.Economy.BuildableCategory
            local before = OWPlusListToText(list)

            local wanted = { data[1] }
            for i = 1, table.getn(OWPlusAllFactionEntries) do
                table.insert(wanted, OWPlusAllFactionEntries[i])
            end
            if battlePackPresent then
                for i = 1, table.getn(data[2]) do
                    table.insert(wanted, data[2][i])
                end
            end

            local added = OWPlusEnsureEntries(list, wanted)
            totalAdded = totalAdded + added
            if added > 0 then
                changed = changed + 1
                LOG('[AllFactionQuantumGate-child] ModBlueprints: ' .. gateId .. ' prima: ' .. before)
                LOG('[AllFactionQuantumGate-child] ModBlueprints: ' .. gateId .. ' dopo (' .. added .. ' voci aggiunte): ' .. OWPlusListToText(list))
            else
                LOG('[AllFactionQuantumGate-child] ModBlueprints: ' .. gateId .. ' gia completo, invariato: ' .. before)
            end
        end
    end

    LOG('[AllFactionQuantumGate-child] ModBlueprints: gate trovati ' .. found .. ' di 4, modificati ' .. changed .. ', voci aggiunte ' .. totalAdded)
end
