-- Il bilancio: quali lavori si fermano quando mancano massa o energia, quali ripartono, chi può cominciarne uno.
-- Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Memoria = import('/mods/AI-Ultimate/lua/memoria.lua')
local Pressione = import('/mods/AI-Ultimate/lua/pressione.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_GIRO = 5
local GIRI_REALE = 4
local BLOCCO = 50
local BLOCCO_ESTRATTORI = 100
local OGNI_RIGA = 300
local NEGATA_VALE = 50

local PASSO = 0.2 * DURATA_GIRO / 10 -- quote: 0,2 punti al secondo
local SFUMATURA = math.pow(0.5, GIRI_REALE * DURATA_GIRO / 10 / 60)
local DIFESA_QUASI_FINITA = 10 -- secondi che le mancano
local RISERVA_DIFESE = 5000 -- di massa, una decina di torrette T2
local SCORTA_COMANDANTE = 4000 -- di energia: finché non ci sono magazzini il riferimento non cambia
local RISERVA_SENZA_SCUDI = 1000 -- di energia, al minimo
local QUOTA_SENZA_SCUDI = 0.05 -- del magazzino
local SFUMATURA_CONSUMO = math.pow(0.5, DURATA_GIRO / 10 / 20)

local TASTO = 'RULEUTC_ShieldToggle'
local STATI = { 'Enhancing', 'Upgrading', 'Building', 'Repairing' }
local UNITA = categories.STRUCTURE + categories.ENGINEER + categories.COMMAND + categories.SUBCOMMANDER
    + categories.MOBILE * categories.FACTORY - categories.WALL

local VOCI = {
    Speciali = true, Energia = true, PotenziaEconomia = true, PotenziaMilitare = true, Estrattori = true,
    Crescita = true, Difese = true, Fabbriche = true, Ingegneri = true, AereiDifesa = true, Aerei = true,
    Unita = true, Scudi = true, Riparazioni = true,
}
local LATI = { economia = true, militare = true }
-- chi non aspetta un lavoro prenotato
local ANCHE_PRENOTATA = { Estrattori = true, Difese = true, AereiDifesa = true, Ingegneri = true }
local PRENOTATA_VALE = 15 -- tick

local VOCE_DI_CLASSE = {
    Economia = 'Crescita', Difese = 'Difese', Contraerea = 'Difese', Fabbriche = 'Fabbriche', Radar = 'Fabbriche',
    Altro = 'Fabbriche', Ingegneri = 'Ingegneri', Comandante = 'Ingegneri', Terra = 'Unita', Mare = 'Unita',
}

local function Morta(u) return u:BeenDestroyed() or u.Dead end

local function Scudo(u)
    local c = u:GetBlueprint().CategoriesHash
    return c.STRUCTURE and c.SHIELD and not (c.FACTORY or c.ENERGYPRODUCTION or c.EXPERIMENTAL)
        and u:GetFractionComplete() >= 1 and u:TestToggleCaps(TASTO)
end

-- anche spento: se l'abbiamo spento noi va riacceso, e la sua riserva serve
local function HaScudo(brain)
    local scudi = brain:GetListOfUnits(categories.STRUCTURE * categories.SHIELD, false)
    for i = 1, table.getn(scudi) do
        if not Morta(scudi[i]) and Scudo(scudi[i]) then return true end
    end
    return false
end

local function Estrattore(u)
    local bp = u:GetBlueprint()
    local c = bp.CategoriesHash
    return c.STRUCTURE and c.MASSEXTRACTION and u:GetFractionComplete() >= 1
        and (bp.Economy.MaintenanceConsumptionPerSecondEnergy or 0) > 0
end

local function StatoDi(u)
    for i = 1, table.getn(STATI) do
        if u:IsUnitState(STATI[i]) then return STATI[i] end
    end
    if Scudo(u) then return 'Scudo' end
    if Estrattore(u) then return 'Estrattore' end
    return nil
end

-- Il potenziamento del comandante, gli scudi e gli estrattori non hanno bersaglio (il motore agli scudi dà la loro bolla)
local function BersaglioDi(u, stato)
    if not stato or stato == 'Scudo' or stato == 'Estrattore' or stato == 'Enhancing' then return nil end
    return u:GetFocusUnit()
end

function Voce(brain, unita)
    local stato = StatoDi(unita)
    if not stato then return nil end
    if stato == 'Scudo' then return 'Scudi', 'militare' end
    if stato == 'Estrattore' then return 'Estrazione', 'economia' end
    if stato == 'Enhancing' then
        local C = brain.Comandante
        -- il potenziamento di ingegneria lo paga l'economia: lo dice comandante.lua
        if C and C.Unita == unita and C.Voce then return C.Voce, C.Lato end
        return 'Speciali', 'militare'
    end
    local bersaglio = unita:GetFocusUnit()
    if not bersaglio or Morta(bersaglio) then return nil end

    local c = bersaglio:GetBlueprint().CategoriesHash
    local classe = Memoria.ClasseDi(c)
    local lato = classe == 'Economia' and 'economia' or 'militare'
    -- su un edificio finito si ripara o si ricarica: un consumo che si può fermare
    if bersaglio:GetFractionComplete() >= 1 then
        if stato == 'Repairing' and c.STRUCTURE then return 'Riparazioni', lato end
        return nil
    end
    -- gli scudi antiatomici delle mod sono EXPERIMENTAL, ma sono difese
    if c.STRUCTURE and c.SHIELD and c.DEFENSE and not (c.STRATEGIC or c.FACTORY or c.ENERGYPRODUCTION) then
        if stato ~= 'Upgrading' then return 'Difese', lato end
    elseif (c.EXPERIMENTAL and not c.MASSEXTRACTION)
        or (c.STRUCTURE and c.STRATEGIC and not c.ANTIMISSILE and not c.TACTICALMISSILEPLATFORM) then
        return 'Speciali', lato
    end
    -- solo i generatori: ha ENERGYPRODUCTION anche il subcomandante
    if c.STRUCTURE and c.ENERGYPRODUCTION then return 'Energia', lato end
    local origine = bersaglio.originalBuilder
    -- chi si potenzia risulta anche 'Upgrading': un suo cantiere finito da altri non diventa un potenziamento
    if origine and not Morta(origine) and origine:IsUnitState('Enhancing') then origine = nil end
    if stato == 'Upgrading' or (origine and not Morta(origine) and origine:IsUnitState('Upgrading')) then
        return lato == 'economia' and 'PotenziaEconomia' or 'PotenziaMilitare', lato
    end
    if c.MASSEXTRACTION then return c.TECH1 and 'Estrattori' or 'PotenziaEconomia', lato end
    if classe == 'Aria' then
        if brain.Pressione.Attacco and (c.ANTIAIR or c.GROUNDATTACK) then return 'AereiDifesa', lato end
        return 'Aerei', lato
    end
    return VOCE_DI_CLASSE[classe], lato
end

-- Energia e massa al secondo che si risparmiano fermando l'unità
local function Consumo(u, stato)
    local energia = u:GetConsumptionPerSecondEnergy()
    if stato == 'Scudo' or stato == 'Estrattore' then return energia, 0 end
    local mantenimento = u:GetBlueprint().Economy.MaintenanceConsumptionPerSecondEnergy
    if mantenimento then
        local acceso = u.MaintenanceConsumption
        if acceso == nil then acceso = u:GetFractionComplete() >= 1 end
        if acceso then energia = math.max(0, energia - mantenimento) end
    end
    return energia, u:GetConsumptionPerSecondMass()
end

local function HaFabbrica(brain)
    local fabbriche = brain:GetListOfUnits(categories.FACTORY * categories.STRUCTURE, false)
    for i = 1, table.getn(fabbriche) do
        local u = fabbriche[i]
        if not Morta(u) and u:GetFractionComplete() >= 1 then return true end
    end
    return false
end

local function Magazzino(brain, risorsa)
    local scorta, pieno = brain:GetEconomyStored(risorsa), brain:GetEconomyStoredRatio(risorsa)
    return scorta, pieno > 0 and scorta / pieno or 0
end

-- Su cosa si calcolano le frazioni dell'energia: un minuto di consumo, non la capienza, che cresce a ogni magazzino.
-- E solo fin dove la scorta è arrivata davvero: un magazzino appena finito è vuoto, e difendere un quarto di quello che
-- terrà fermerebbe i lavori nuovi finché non si riempie.
local function Riferimento(brain, capienza)
    local consumo = brain.Bilancio.Consumo or brain:GetEconomyRequested('ENERGY') * 10
    local raggiunta = brain.Bilancio.Raggiunta or brain:GetEconomyStored('ENERGY')
    return math.min(capienza, math.max(SCORTA_COMANDANTE, math.min(raggiunta, 60 * consumo)))
end

-- Un estrattore nuovo si ripaga subito, quindi può usare la scorta di energia fino a metà. Sotto cede il passo: nella
-- partita del 30/12/2026 cinque insieme chiedevano 330 al secondo con 30 di entrata, e il generatore non finiva mai.
-- Mai oltre metà della scorta del comandante: non devono aspettare che si riempiano i magazzini appena costruiti.
local function EnergiaBassa(brain)
    local scorta, capienza = Magazzino(brain, 'ENERGY')
    -- a secco la capienza non si può ricavare e il riferimento vale zero
    return scorta <= 0 or scorta < math.min(SCORTA_COMANDANTE, Riferimento(brain, capienza)) / 2
end

function Fermabile(brain, lavoro, risorsa)
    local voce = lavoro.Voce
    if voce == 'Energia' then return false end
    -- il potenziamento del comandante in pausa non avanza, e non è misurato se il consumo resta
    local C = brain.Comandante
    if C and not lavoro.Bersaglio and lavoro.Unita[1] == C.Unita then return false end
    if voce == 'Estrazione' then return risorsa == 'ENERGY' and brain.Bilancio.MassaDiTroppo end
    if voce == 'Estrattori' then return risorsa == 'ENERGY' and EnergiaBassa(brain) end
    local p = brain.Pressione
    if voce == 'Scudi' then
        return not (p.Lontano or Pressione.SottoAttacco(brain, lavoro.Unita[1]:GetPosition()))
    end
    local bersaglio = lavoro.Bersaglio
    if voce == 'Fabbriche' and bersaglio then
        local c = bersaglio:GetBlueprint().CategoriesHash
        if c.FACTORY and c.STRUCTURE and not HaFabbrica(brain) then return false end
    elseif voce == 'Difese' then
        local c = bersaglio:GetBlueprint().CategoriesHash
        if p.Lontano and (c.SHIELD or c.ANTIMISSILE) then return false end
        if risorsa == 'ENERGY' and (p.Scoperta or Pressione.SottoAttacco(brain, bersaglio:GetPosition())) then
            return false
        end
    end
    return true
end

-- Tutti i numeri di una risorsa, al secondo tranne le scorte. Alto è il tetto per chi lavora, Basso quello per far
-- ripartire chi è fermo, Nuovo quello per cominciare un lavoro.
function Conto(brain, risorsa)
    local entrata = brain:GetEconomyIncome(risorsa) * 10
    local richiesta = brain:GetEconomyRequested(risorsa) * 10
    local scorta, capienza = Magazzino(brain, risorsa)
    local t = { Entrata = entrata, Richiesta = richiesta, Scorta = scorta, Capienza = capienza }
    if risorsa == 'MASS' then
        -- gli estrattori spenti da noi producono ancora, appena si riaccendono
        local fermi = brain.Bilancio.Fermi
        for i = 1, table.getn(fermi) do
            local f = fermi[i]
            if f.Stato == 'Estrattore' and not Morta(f.Unita) and f.Unita.MaintenanceConsumption == false then
                entrata = entrata + f.Unita:GetProductionPerSecondMass()
            end
        end
        t.Entrata = entrata
        t.Nuovo = entrata + scorta / 60
        t.Alto, t.Basso = entrata + scorta / 5, entrata + scorta / 10
        -- a magazzino vuoto va tutto un po' più piano e va bene, ma non se rallentano le difese che servono adesso
        if not (brain.Pressione.Scoperta or brain.Pressione.Attacco) then t.Alto = math.max(1.2 * entrata, t.Alto) end
        t.Avanza = capienza > 0 and (scorta > 60 * entrata
            or (entrata > richiesta and (capienza - scorta) / (entrata - richiesta) < 60))
        return t
    end

    t.Riferimento = Riferimento(brain, capienza)
    t.Pavimento = t.Riferimento / (brain.Pressione.Attacco and 2 or 4)
    -- la riserva serve agli scudi: senza, ne basta una piccola, e mai più grande di quella con gli scudi
    if not brain.Bilancio.Scudi then
        t.Pavimento = math.min(t.Pavimento, math.max(RISERVA_SENZA_SCUDI, QUOTA_SENZA_SCUDI * capienza))
    end
    -- se scudi e altri consumi che restano superano già l'entrata, la scorta è tutta per loro
    local sopra = (brain.Bilancio.Fisso or 0) > entrata and 0 or math.max(0, scorta - t.Pavimento)
    -- a magazzino pieno l'energia si butta: senza questo un lavoro grosso, fermato una volta, non ripartirebbe più
    local piena = scorta >= 0.9 * capienza
    t.Alto = entrata + sopra / 5
    t.Basso = entrata + sopra / (piena and 15 or 60)
    t.Nuovo = entrata + sopra / ((piena or Conto(brain, 'MASS').Avanza) and 15 or 60)
    t.Protetti = entrata + scorta / 5
    t.Avanza = scorta > 0 and entrata >= 1.1 * richiesta and scorta >= t.Riferimento / 2
    if brain.EnergyDepleted then
        t.Alto, t.Basso, t.Nuovo, t.Protetti = 0.8 * entrata, 0.8 * entrata, 0.8 * entrata, 0.8 * entrata
    end
    return t
end

local function Mancanza(energia, massa)
    local e, m = energia.Richiesta > energia.Alto, massa.Richiesta > massa.Alto
    if e and m then return 'tutto' end
    if e then return 'energia' end
    if m then return 'massa' end
    return 'no'
end

local function Accendi(u, stato)
    if stato == 'Scudo' then
        u:EnableShield()
    elseif stato == 'Estrattore' then
        u:OnProductionUnpaused()
    else
        u:SetPaused(false)
    end
end

local function Spegni(u, stato)
    if stato == 'Scudo' then
        u:DisableShield()
    elseif stato == 'Estrattore' then
        u:OnProductionPaused()
    else
        u:SetPaused(true)
    end
end

local function Conta(conti, voce)
    conti[voce] = (conti[voce] or 0) + 1
end

local function Scrivi(brain, inizio, conti, fine)
    local nomi = {}
    for voce in conti do table.insert(nomi, voce) end
    if not nomi[1] then return end
    table.sort(nomi)
    for i = 1, table.getn(nomi) do nomi[i] = nomi[i] .. '=' .. conti[nomi[i]] end
    Diario.Scrivi(brain, 'bilancio', inizio .. table.concat(nomi, ' ') .. fine)
end

-- Toglie dai fermi chi non ci deve più stare. Chi esce vivo non si tocca più in questo giro.
local function Pulisci(brain, intoccabili, ripartiti, energia, massa)
    local b = brain.Bilancio
    local restano = {}
    for i = 1, table.getn(b.Fermi) do
        local fermo = b.Fermi[i]
        local u = fermo.Unita
        if not Morta(u) then
            local riacceso
            if fermo.Stato == 'Scudo' then
                riacceso = u:GetScriptBit(TASTO)
            elseif fermo.Stato == 'Estrattore' then
                riacceso = u.MaintenanceConsumption ~= false
            else
                riacceso = not u:IsPaused()
            end
            if riacceso then
                intoccabili[u] = true
            else
                local stato = StatoDi(u)
                local voce = Voce(brain, u)
                -- chi aiutava un cantiere ormai finito non diventa una riparazione ferma
                if stato ~= fermo.Stato or BersaglioDi(u, stato) ~= fermo.Bersaglio or not voce
                    or (voce == 'Riparazioni') ~= (fermo.Voce == 'Riparazioni') then
                    Accendi(u, fermo.Stato)
                    intoccabili[u] = true
                    Conta(ripartiti, fermo.Voce)
                    -- la richiesta letta dal motore non lo comprende ancora
                    local e, m = Consumo(u, stato)
                    energia.Richiesta = energia.Richiesta + e
                    massa.Richiesta = massa.Richiesta + m
                else
                    table.insert(restano, fermo)
                end
            end
        end
    end
    b.Fermi = restano
end

local function Raccogli(brain, fermoDi)
    -- le riparazioni a parte: chi ricarica uno scudo ha per bersaglio l'edificio che è già il lavoro 'Scudi'
    local lavori, per, riparati = {}, {}, {}
    local unita = brain:GetListOfUnits(UNITA, false)
    for i = 1, table.getn(unita) do
        local u = unita[i]
        local fermo = not Morta(u) and fermoDi[u]
        -- in pausa ma non per mano nostra: non è un lavoro
        if fermo or (not Morta(u) and not u:IsPaused()
            and (u:GetConsumptionPerSecondEnergy() > 0 or u:GetConsumptionPerSecondMass() > 0)) then
            local voce, lato = Voce(brain, u)
            if voce then
                local stato = StatoDi(u)
                local bersaglio = BersaglioDi(u, stato)
                local chiave = bersaglio or u
                local gruppo = voce == 'Riparazioni' and riparati or per
                local lavoro = gruppo[chiave]
                if not lavoro then
                    lavoro = {
                        Unita = {}, Bersaglio = bersaglio, Voce = voce, Lato = lato,
                        Energia = 0, Massa = 0, EnergiaAccesa = 0, MassaAccesa = 0,
                        Avanzato = bersaglio and voce ~= 'Riparazioni' and bersaglio:GetFractionComplete() or 0,
                        Fermo = false, Id = tonumber(chiave.EntityId),
                    }
                    gruppo[chiave] = lavoro
                    table.insert(lavori, lavoro)
                end
                table.insert(lavoro.Unita, u)
                if fermo then
                    lavoro.Fermo = true
                    lavoro.Energia = lavoro.Energia + fermo.Energia
                    lavoro.Massa = lavoro.Massa + fermo.Massa
                    -- conta da quando si è fermato il lavoro, non l'ultimo arrivato
                    if not lavoro.Dal or fermo.Dal < lavoro.Dal then
                        lavoro.Dal, lavoro.Per = fermo.Dal, fermo.Per
                    end
                else
                    local e, m = Consumo(u, stato)
                    lavoro.Energia = lavoro.Energia + e
                    lavoro.Massa = lavoro.Massa + m
                    lavoro.EnergiaAccesa = lavoro.EnergiaAccesa + e
                    lavoro.MassaAccesa = lavoro.MassaAccesa + m
                end
            end
        end
    end
    return lavori
end

-- Il più importante per primo: la voce, poi il più avanzato, poi chi consuma meno (o di più, con `grossi`)
local function Ordina(lista, voci, campo, grossi)
    local rango = {}
    for i = 1, table.getn(voci) do rango[voci[i]] = i end
    table.sort(lista, function(a, b)
        if a.Voce ~= b.Voce then return rango[a.Voce] > rango[b.Voce] end
        if a.Avanzato ~= b.Avanzato then return a.Avanzato > b.Avanzato end
        if a[campo] ~= b[campo] then return (a[campo] < b[campo]) ~= (grossi == true) end
        return a.Id < b.Id
    end)
end

-- Con la base tranquilla un lavoro militare passa davanti anche agli scudi che si possono spegnere (nessuno, se
-- possono colpirla da lontano): l'esercito si riduce, non si azzera. Un'unità di terra o di mare se c'è, altrimenti il lavoro che consuma meno.
-- Solo se basta spegnere uno scudo, e con le sole entrate: con la scorta lo scambio andrebbe avanti e indietro.
local function Davanti(brain, lista, speso, t)
    if brain.Pressione.Attacco then return end
    local scelto, scudi, grosso = nil, 0, 0
    for i = 1, table.getn(lista) do
        local l = lista[i]
        if l.Voce == 'Scudi' then
            scudi = scudi + l.Energia
            grosso = math.max(grosso, l.Energia)
        elseif l.Lato == 'militare' then
            local prima = scelto and lista[scelto]
            local unita, primaUnita = l.Voce == 'Unita', prima and prima.Voce == 'Unita'
            if not prima or (unita and not primaUnita) or (unita == primaUnita and l.Energia < prima.Energia) then
                scelto = i
            end
        end
    end
    if scelto and speso + lista[scelto].Energia + scudi - grosso <= math.min(t.Alto, t.Entrata) then
        table.insert(lista, 1, table.remove(lista, scelto))
    end
end

-- L'energia che manca a una difesa a pochi secondi dalla fine, o nil: quella si finisce, a spese della scorta
local function QuasiFinita(l)
    if l.Voce ~= 'Difese' then return nil end
    local manca = (1 - l.Avanzato) * l.Bersaglio:GetBlueprint().Economy.BuildCostEnergy
    if manca < DIFESA_QUASI_FINITA * l.Energia then return manca end
    return nil
end

-- Restituisce la spesa di energia prevista
local function PassataEnergia(brain, lavori, t)
    local fisso, fermi, lista, protetti, scudi = t.Richiesta, 0, {}, {}, false
    local riserva = brain:GetEconomyStored('ENERGY') / 2
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        if l.Energia > 0 then
            if Fermabile(brain, l, 'ENERGY') then
                fisso = fisso - l.EnergiaAccesa
                if not (l.Tenuto or l.SenzaMassa) then table.insert(lista, l) end
            elseif l.Voce == 'Scudi' or l.Voce == 'Difese' then
                fisso = fisso - l.EnergiaAccesa
                scudi = scudi or l.Voce == 'Scudi'
                local manca = QuasiFinita(l)
                -- la paga la scorta, quindi non toglie il posto a uno scudo; a energia zero sono già caduti tutti
                if manca and (manca <= riserva or brain.EnergyDepleted) then
                    riserva = riserva - manca
                elseif not (l.Tenuto or l.SenzaMassa) then
                    table.insert(protetti, l)
                end
            elseif not (l.Tenuto or l.SenzaMassa) then
                fermi = fermi + l.Energia - l.EnergiaAccesa
            end
        end
    end
    local speso = math.max(0, fisso) + fermi

    -- Scudi e difese protetti vengono prima di tutto il resto, ma non oltre il tetto: a energia zero cadrebbero
    -- tutti gli scudi insieme, quindi se ne cede uno alla volta. Senza scudi da perdere le difese vanno avanti.
    -- contro l'artiglieria contano gli scudi grossi: l'ultimo a cedere è quello che consuma di più
    Ordina(protetti, brain.Profilo.FermaEnergia, 'Energia', brain.Pressione.Lontano)
    for i = 1, table.getn(protetti) do
        local l = protetti[i]
        -- la riserva sotto il pavimento è degli scudi, non di una torretta appena cominciata
        local tetto = l.Voce == 'Scudi' and t.Protetti or t.Alto
        if l.Fermo then tetto = math.min(tetto, t.Entrata) end
        if speso + l.Energia <= tetto or (l.Voce == 'Difese' and not scudi) then
            speso = speso + l.Energia
        else
            l.Spento = 'energia'
        end
    end

    Ordina(lista, brain.Profilo.FermaEnergia, 'Energia')
    Davanti(brain, lista, speso, t)
    for i = 1, table.getn(lista) do
        local l = lista[i]
        local tetto = l.Fermo and t.Basso or t.Alto
        -- scudi ed estrattori consumano per sempre: con la sola scorta si riaccenderebbero e spegnerebbero ogni minuto
        if l.Fermo and (l.Voce == 'Scudi' or l.Voce == 'Estrazione') then tetto = math.min(tetto, t.Entrata) end
        if speso + l.Energia <= tetto then
            speso = speso + l.Energia
        else
            l.Spento = 'energia'
        end
    end
    return speso
end

local function Militare(l) return l.Lato == 'militare' end
-- anche un generatore in costruzione: è già un lavoro dell'economia
local function Economico(l) return l.Lato == 'economia' end

local function PassataMassa(brain, lavori, t, energia, spesaEnergia)
    local p = brain.Pressione
    local coperta = not (p.Scoperta or p.Attacco)
    local fisso, fermi = t.Richiesta, 0
    local spesa = { economia = 0, militare = 0 }
    local lista, sempre = {}, {}
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        if l.Massa > 0 then
            local fermabile = Fermabile(brain, l, 'MASS')
            if fermabile or l.Spento == 'energia' then fisso = fisso - l.MassaAccesa end
            if l.Spento ~= 'energia' then
                if fermabile then
                    table.insert(lista, l)
                elseif not l.Tenuto then
                    fermi = fermi + l.Massa - l.MassaAccesa
                    spesa[l.Lato] = spesa[l.Lato] + l.Massa
                    table.insert(sempre, l)
                end
            end
        end
    end
    local speso = math.max(0, fisso) + fermi
    Ordina(lista, coperta and brain.Profilo.FermaMassaCoperta or brain.Profilo.FermaMassaScoperta, 'Massa')

    local function Prendi(l)
        l.Acceso = true
        speso = speso + l.Massa
        spesa[l.Lato] = spesa[l.Lato] + l.Massa
    end

    -- Almeno un lavoro del gruppo resta acceso: il più importante, meglio se non è nel blocco dei 5 secondi
    local function Minimo(delGruppo)
        for i = 1, table.getn(sempre) do
            if delGruppo(sempre[i]) then return end
        end
        local scelto = nil
        for i = 1, table.getn(lista) do
            local l = lista[i]
            if delGruppo(l) then
                if not (l.Tenuto or l.SenzaMassa) then
                    scelto = l
                    break
                end
                if not scelto and (l.Energia == 0 or not Fermabile(brain, l, 'ENERGY')
                    or spesaEnergia + l.Energia <= energia.Basso) then
                    scelto = l
                end
            end
        end
        if scelto and not scelto.Acceso then
            scelto.Spento = nil
            Prendi(scelto)
        end
    end
    Minimo(Militare)
    if coperta then Minimo(Economico) end

    local function Giro(lato, parte)
        for i = 1, table.getn(lista) do
            local l = lista[i]
            if not (l.Acceso or l.Tenuto or l.SenzaMassa) and (not lato or l.Lato == lato) then
                local tetto = l.Fermo and t.Basso or t.Alto
                if speso + l.Massa <= tetto and (not parte or spesa[l.Lato] + l.Massa <= tetto * parte / 100) then
                    Prendi(l)
                end
            end
        end
    end
    if coperta then
        Giro('economia', brain.Bilancio.Quota)
        Giro('militare', 100 - brain.Bilancio.Quota)
    end
    Giro()

    for i = 1, table.getn(lista) do
        if not lista[i].Acceso then lista[i].Spento = 'massa' end
    end
end

-- Decide lo stato finale di ogni lavoro, poi applica le differenze
local function Piano(brain, energia, massa)
    local b = brain.Bilancio
    local tick = GetGameTick()
    local intoccabili, ripartiti, fermati, cause = {}, {}, {}, {}
    Pulisci(brain, intoccabili, ripartiti, energia, massa)

    local fermoDi = {}
    for i = 1, table.getn(b.Fermi) do fermoDi[b.Fermi[i].Unita] = b.Fermi[i] end
    local lavori = Raccogli(brain, fermoDi)

    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        if l.Voce == 'Estrazione' then
            l.Tenuto = l.Fermo and tick - l.Dal < BLOCCO_ESTRATTORI
                and (brain:GetEconomyStoredRatio('MASS') >= 0.3 or massa.Scorta >= 15 * massa.Entrata)
        else
            l.Tenuto = l.Fermo and tick - l.Dal < BLOCCO and b.Cambiato <= l.Dal and Fermabile(brain, l, l.Per)
        end
        if l.Tenuto then l.Spento = l.Per == 'ENERGY' and 'energia' or 'massa' end
    end
    PassataMassa(brain, lavori, massa, energia, PassataEnergia(brain, lavori, energia))
    -- chi resta fermo per la massa non usa l'energia che gli era stata contata: si rifà il conto senza di lui
    local rifai = false
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        l.SenzaMassa = l.Spento == 'massa'
        rifai = rifai or (l.SenzaMassa and l.Energia > 0)
    end
    if rifai then
        for i = 1, table.getn(lavori) do
            local l = lavori[i]
            l.Acceso = false
            if not (l.Tenuto or l.SenzaMassa) then l.Spento = nil end
        end
        PassataMassa(brain, lavori, massa, energia, PassataEnergia(brain, lavori, energia))
    end

    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        for j = 1, table.getn(l.Unita) do
            local u = l.Unita[j]
            local fermo = fermoDi[u]
            if l.Spento then
                local per = l.Spento == 'energia' and 'ENERGY' or 'MASS'
                if fermo then
                    fermo.Per = per
                elseif not intoccabili[u] then
                    local stato = StatoDi(u)
                    local e, m = Consumo(u, stato) -- prima di fermarla: dopo è zero
                    table.insert(b.Fermi, { Unita = u, Bersaglio = BersaglioDi(u, stato), Stato = stato,
                        Energia = e, Massa = m, Dal = tick, Voce = l.Voce, Lato = l.Lato, Per = per })
                    Spegni(u, stato)
                    Conta(fermati, l.Voce)
                    cause[l.Spento] = true
                end
            elseif fermo then
                Accendi(u, fermo.Stato)
                fermo.Via = true
                Conta(ripartiti, l.Voce)
            end
        end
    end

    local restano = {}
    for i = 1, table.getn(b.Fermi) do
        if not b.Fermi[i].Via then table.insert(restano, b.Fermi[i]) end
    end
    b.Fermi = restano

    local causa = cause.energia and cause.massa and 'tutto' or cause.energia and 'energia' or 'massa'
    Scrivi(brain, 'si fermano: ', fermati, ' (' .. causa .. ')')
    Scrivi(brain, 'ripartono: ', ripartiti, '')
    return lavori
end

local function Quote(brain)
    local b, profilo = brain.Bilancio, brain.Profilo
    local meta = -brain.Pressione.Spinta * profilo.Spostamento
    if b.Spostato < meta then
        b.Spostato = math.min(meta, b.Spostato + PASSO)
    else
        b.Spostato = math.max(meta, b.Spostato - PASSO)
    end
    b.Quota = brain.Pressione.Attacco and profilo.Emergenza or profilo.Economia + b.Spostato
end

local function Spese(brain, lavori)
    local b = brain.Bilancio
    b.SpesaEconomia = b.SpesaEconomia * SFUMATURA
    b.SpesaMilitare = b.SpesaMilitare * SFUMATURA
    b.OraEconomia, b.OraCrescita, b.OraMilitare, b.MancaDifese = 0, 0, 0, 0
    local temporanea = 0
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        if l.Voce == 'Difese' then
            b.MancaDifese = b.MancaDifese + (1 - l.Avanzato) * l.Bersaglio:GetBlueprint().Economy.BuildCostMass
        end
        if not l.Spento then
            if l.Lato == 'economia' then
                b.SpesaEconomia = b.SpesaEconomia + l.Massa
                b.OraEconomia = b.OraEconomia + l.MassaAccesa
                if l.Voce == 'Crescita' then b.OraCrescita = b.OraCrescita + l.MassaAccesa end
            else
                b.SpesaMilitare = b.SpesaMilitare + l.Massa
                b.OraMilitare = b.OraMilitare + l.MassaAccesa
            end
        end
        -- anche chi si è fermato in questo giro: la richiesta letta dal motore lo comprende ancora
        if l.Voce ~= 'Scudi' and l.Voce ~= 'Estrazione' then temporanea = temporanea + l.EnergiaAccesa end
    end
    b.Fisso = math.max(0, brain:GetEconomyRequested('ENERGY') * 10 - temporanea)
    local totale = b.SpesaEconomia + b.SpesaMilitare
    b.Reale = totale > 0 and 100 * b.SpesaEconomia / totale or nil
end

-- Due soglie, perché gli estrattori non si accendano e spengano attorno a una sola. La scorta conta sia piena in
-- percentuale sia in secondi di entrata: con tanti magazzini la percentuale resta bassa.
local function ControllaMassa(brain)
    local b, attacco = brain.Bilancio, brain.Pressione.Attacco
    local m = Conto(brain, 'MASS')
    local pieno = brain:GetEconomyStoredRatio('MASS')
    -- senza entrata i secondi non dicono niente: resta la percentuale
    local entra = m.Entrata > 0
    if pieno >= (attacco and 0.5 or 0.9) or (entra and m.Scorta > (attacco and 30 or 60) * m.Entrata) then
        b.MassaDiTroppo = true
    elseif pieno < (attacco and 0.3 or 0.7) and not (entra and m.Scorta >= (attacco and 15 or 30) * m.Entrata) then
        b.MassaDiTroppo = false
    end
end

local function Giro(brain)
    local b, p = brain.Bilancio, brain.Pressione
    local richiesta = brain:GetEconomyRequested('ENERGY') * 10
    b.Consumo = b.Consumo and richiesta + (b.Consumo - richiesta) * SFUMATURA_CONSUMO or richiesta
    b.Raggiunta = math.max(b.Raggiunta or 0, brain:GetEconomyStored('ENERGY'))
    local scudi = HaScudo(brain)
    -- al primo giro niente riga: a inizio partita scudi non ce ne sono
    if scudi ~= b.Scudi and b.Giri > 0 then
        Diario.Scrivi(brain, 'bilancio', scudi and 'riserva: con scudi' or 'riserva: senza scudi')
    end
    b.Scudi = scudi
    ControllaMassa(brain)
    b.Giri = b.Giri + 1
    Quote(brain)

    local attacco = p.Attacco and true or false
    if b.Scoperta ~= p.Scoperta or b.Attacco ~= attacco or b.Lontano ~= p.Lontano then
        b.Scoperta, b.Attacco, b.Lontano = p.Scoperta, attacco, p.Lontano
        b.Cambiato = GetGameTick()
    end

    local energia, massa = Conto(brain, 'ENERGY'), Conto(brain, 'MASS')
    b.Manca = Mancanza(energia, massa)
    b.Avanza = energia.Avanza and massa.Avanza and 'tutto' or energia.Avanza and 'energia'
        or massa.Avanza and 'massa' or 'no'
    local lavori = nil
    if b.Manca ~= 'no' or b.Fermi[1] then lavori = Piano(brain, energia, massa) end
    if math.mod(b.Giri, GIRI_REALE) == 0 then Spese(brain, lavori or Raccogli(brain, {})) end
end

local function Intero(x) return math.floor(x + 0.5) end

local function Riferisci(brain)
    local b = brain.Bilancio
    Diario.Scrivi(brain, 'bilancio', string.format('quota=%d reale=%s spostato=%d manca=%s fermi=%d nuovo=%d avanza=%s',
        Intero(b.Quota), b.Reale and tostring(Intero(b.Reale)) or '-', Intero(b.Spostato), b.Manca,
        table.getn(b.Fermi), Intero(Conto(brain, 'MASS').Nuovo), b.Avanza))
end

local function Ciclo(brain)
    local riga = OGNI_RIGA
    while true do
        Giro(brain)
        if GetGameTick() >= riga then
            Riferisci(brain)
            riga = riga + OGNI_RIGA
        end
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(DURATA_GIRO + 1)
    end
end

-- Negate è in ordine di tempo e di grandezza decrescente: chi è più piccolo di uno più nuovo non servirà mai
local function Nega(brain, lavoro)
    -- per un lavoro di cui si può fare a meno non si costruiscono generatori apposta
    if lavoro.SenzaTraccia then return false, 'energia' end
    local b, tick = brain.Bilancio, GetGameTick()
    local quanto = lavoro.Energia + lavoro.Mantenimento
    local restano = {}
    for i = 1, table.getn(b.Negate) do
        local n = b.Negate[i]
        if tick - n.Dal < NEGATA_VALE and n.Quanto > quanto then table.insert(restano, n) end
    end
    table.insert(restano, { Quanto = quanto, Dal = tick })
    b.Negate = restano
    return false, 'energia'
end

-- Il più grande consumo negato per energia negli ultimi 5 secondi: dall'economia l'energia risulta bastare, e
-- senza questo ricordo nessuno costruirebbe il generatore
function EnergiaNegata(brain)
    local negate, tick = brain.Bilancio.Negate, GetGameTick()
    for i = 1, table.getn(negate) do
        if tick - negate[i].Dal < NEGATA_VALE then return negate[i].Quanto end
    end
    return 0
end

-- Un lavoro grosso non troverebbe mai posto, se quelli piccoli continuano a prendersi ciò che si libera: chi lo
-- chiede prenota la sua parte, e gli altri aspettano. Dura poco: si rinnova chiedendo di nuovo.
function Prenota(brain, lavoro)
    brain.Bilancio.Prenotata = { Massa = lavoro.Massa, Energia = lavoro.Energia, Fino = GetGameTick() + PRENOTATA_VALE }
end

local function FermoPerEnergia(brain)
    local fermi = brain.Bilancio.Fermi
    for i = 1, table.getn(fermi) do
        -- gli estrattori li spegniamo proprio per far lavorare gli altri
        if fermi[i].Per == 'ENERGY' and fermi[i].Voce ~= 'Estrazione' then return true end
    end
    return false
end

-- Un lavoro dello stesso lato, importante almeno quanto questo, aspetta già la massa. Uno meno importante non conta:
-- una torretta in più che aspetta non deve fermare i carri.
local function InCoda(brain, lavoro)
    local p, profilo, fermi = brain.Pressione, brain.Profilo, brain.Bilancio.Fermi
    local voci = (p.Scoperta or p.Attacco) and profilo.FermaMassaScoperta or profilo.FermaMassaCoperta
    local rango = {}
    for i = 1, table.getn(voci) do rango[voci[i]] = i end
    for i = 1, table.getn(fermi) do
        local f = fermi[i]
        if f.Per == 'MASS' and f.Lato == lavoro.Lato and rango[f.Voce] >= (rango[lavoro.Voce] or 0) then return true end
    end
    return false
end

-- L'energia che si libera spegnendo gli estrattori, quando la massa è di troppo: per un lavoro nuovo è disponibile
local function DagliEstrattori(brain)
    if not brain.Bilancio.MassaDiTroppo then return 0 end
    local totale = 0
    local estrattori = brain:GetListOfUnits(categories.STRUCTURE * categories.MASSEXTRACTION, false)
    for i = 1, table.getn(estrattori) do
        local u = estrattori[i]
        if not Morta(u) and StatoDi(u) == 'Estrattore' then totale = totale + u:GetConsumptionPerSecondEnergy() end
    end
    return totale
end

function Permesso(brain, lavoro)
    if not VOCI[lavoro.Voce] then error('Permesso: voce sconosciuta: ' .. tostring(lavoro.Voce)) end
    if not LATI[lavoro.Lato] then error('Permesso: lato sconosciuto: ' .. tostring(lavoro.Lato)) end
    for _, campo in { 'Massa', 'Energia', 'Mantenimento', 'Costo' } do
        if type(lavoro[campo]) ~= 'number' then error('Permesso: manca il campo ' .. campo) end
    end
    local voce, p, b = lavoro.Voce, brain.Pressione, brain.Bilancio

    if voce == 'Energia' or (voce == 'Estrattori' and not EnergiaBassa(brain)) then return true end
    local massa = Conto(brain, 'MASS')
    -- sotto attacco il resto si comincia solo se, pagato lui e le difese in corso, ne resta per altre difese: un minuto
    -- di entrate, ma con tante entrate bastano 5.000 (a 775 al secondo un minuto erano 46.500, e 16.000 restavano fermi)
    if p.Attacco and not (voce == 'Estrattori' or voce == 'Difese' or voce == 'AereiDifesa' or voce == 'Unita'
            or voce == 'Riparazioni')
        and massa.Scorta - lavoro.Costo - b.MancaDifese < math.min(RISERVA_DIFESE, 60 * massa.Entrata) then
        return false, 'attacco'
    end
    if voce == 'Difese' and (p.Scoperta or p.Attacco) then return true end

    local energia = Conto(brain, 'ENERGY')
    -- chi è in cammino non consuma ancora, ma la sua parte è già presa
    local promesse = b.Promesse
    local suaMassa, suaEnergia = 0, 0
    if b.Prenotata and GetGameTick() < b.Prenotata.Fino and not (lavoro.Prenota or ANCHE_PRENOTATA[voce]) then
        suaMassa, suaEnergia = b.Prenotata.Massa, b.Prenotata.Energia
    end
    local adesso = energia.Richiesta
    energia.Richiesta = adesso + promesse.Energia + suaEnergia
    massa.Richiesta = massa.Richiesta + promesse.Massa + suaMassa
    if FermoPerEnergia(brain) or energia.Richiesta + lavoro.Energia - DagliEstrattori(brain) > energia.Nuovo
        -- le costruzioni finiscono: un consumo che resta si confronta solo con gli altri che restano
        or (lavoro.Mantenimento > 0 and lavoro.Mantenimento > energia.Entrata - (b.Fisso or energia.Richiesta)) then
        -- se sono solo le promesse non manca un generatore: niente traccia
        if not FermoPerEnergia(brain) and adesso + lavoro.Energia - DagliEstrattori(brain) <= energia.Nuovo
            and not (lavoro.Mantenimento > 0 and lavoro.Mantenimento > energia.Entrata - (b.Fisso or adesso)) then
            return false, 'promesse'
        end
        return Nega(brain, lavoro)
    end
    if voce == 'Estrattori' then return true end
    local cresce = voce == 'Crescita' or voce == 'PotenziaEconomia'
    if p.Scoperta and (cresce or voce == 'PotenziaMilitare') and massa.Richiesta + lavoro.Massa > massa.Basso then
        return false, 'scoperta'
    end
    -- la massa manca quasi sempre: da sola non è un motivo per non cominciare, ci pensano le quote
    if InCoda(brain, lavoro) then return false, 'massa' end
    if massa.Richiesta + lavoro.Massa <= massa.Nuovo then return true end
    local spesa, parte = b.OraMilitare, 100 - b.Quota
    local inArrivo = promesse.Militare + suaMassa
    if voce == 'Crescita' then
        -- un posto suo: i potenziamenti occupano sempre tutta la quota, e i magazzini devono venire prima dei T3
        spesa, parte = b.OraCrescita, b.Quota / 2
        inArrivo = promesse.Crescita
    elseif lavoro.Lato == 'economia' then
        spesa, parte = b.OraEconomia, b.Quota
        inArrivo = promesse.Economia
    end
    spesa = spesa + inArrivo
    if spesa == 0 or spesa + lavoro.Massa <= parte / 100 * massa.Nuovo then return true end
    return false, 'quota'
end

function Crea(brain)
    brain.Bilancio = {
        Fermi = {}, -- { Unita, Bersaglio, Stato, Energia, Massa, Dal, Voce, Lato, Per = risorsa che l'ha fermata }
        Negate = {}, -- { Quanto, Dal }: i permessi negati per energia
        -- consumi di chi ha un ordine e sta per arrivare: li scrive cantieri.lua
        Promesse = { Massa = 0, Energia = 0, Economia = 0, Crescita = 0, Militare = 0 },
        Quota = brain.Profilo.Economia, -- dell'economia, in punti
        Reale = nil,
        Spostato = 0,
        Manca = 'no',
        SpesaEconomia = 0, SpesaMilitare = 0,
        OraEconomia = 0, OraMilitare = 0, -- massa al secondo che ogni lato spende adesso
        OraCrescita = 0, -- e quella dell'economia che va in magazzini e fabbricatori
        Fisso = nil, -- energia al secondo che resta quando finiscono i lavori: scudi, estrattori accesi, radar
        MancaDifese = 0, -- massa per finire le difese cominciate
        Consumo = nil, -- media sfumata della richiesta di energia, dal primo giro
        Raggiunta = nil, -- la scorta di energia più alta avuta finora
        Scudi = true, -- almeno uno scudo finito; prima del primo giro si suppone di sì
        Avanza = 'no', -- che cosa avanza: lo leggerà chi decide fabbriche e ingegneri
        Prenotata = nil, -- { Massa, Energia, Fino }: la parte di un lavoro grosso che sta per cominciare
        MassaDiTroppo = false, -- con la scorta quasi piena gli estrattori si possono spegnere
        Giri = 0,
        Cambiato = 0, -- ultimo tick in cui sono cambiati Scoperta, Attacco o Lontano
    }
end

function Avvia(brain)
    brain:ForkThread(Ciclo)
end
