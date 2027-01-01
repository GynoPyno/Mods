-- Il comandante: si potenzia secondo un profilo sorteggiato, difende la base e si ritira quando è ferito.
-- Lo stato sta in brain.Comandante, uno per IA. Le minacce sono quelle di emergenza.lua, aggiornate da cantieri.lua.

local Pressione = import('/mods/AI-Ultimate/lua/pressione.lua')
local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')
local Emergenza = import('/mods/AI-Ultimate/lua/emergenza.lua')
local Cantieri = import('/mods/AI-Ultimate/lua/cantieri.lua')
local Catalogo = import('/mods/AI-Ultimate/lua/catalogo.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_GIRO = 10 -- la prenotazione del bilancio vale 15: va rinnovata più spesso
local OGNI_SCELTA = 20
local OGNI_RIGA = 300
local PARTENZA_ENTRO = 50
local RIPROVA = 600
local NEGATA_DA = 1200
local PRENOTA_AL_MASSIMO = 600

local PASSO_BREVE = 30 -- secondi
local SI_FINISCE = 10 -- secondi
local ADDOSSO = 40 -- una minaccia così vicina annulla il potenziamento, o sposta il riparo
local CALMA = 60
local DIFENDE_ENTRO = 80
local SPERIMENTALE_ENTRO = 120
local SI_RITIRA = 0.5 -- della vita
local TORNA_A_FARE = 0.75 -- sotto, non combatte e non si potenzia
local DIETRO_LA_TORRETTA = 6
local LONTANO_DA = 20 -- da generatori e fabbriche: esplodendo fa 12.000 danni
local ARRIVATO = 5
local BORDO = 10
local ANELLI = { 20, 40, 60, 80, 95 }
local DIREZIONI = 16

-- 1 e 2 'ingegnere': l'utente vuole i profili circa 50/25/25
local PROFILI = { 'ingegnere', 'ingegnere', 'combattente', 'corazzato' }
local INGEGNERIA = {
    AdvancedEngineering = true, T3Engineering = true,
    ImprovedEngineering = true, ExperimentalEngineering = true,
    CombatEngineering = true, AssaultEngineering = true, ApocalypticEngineering = true,
}

-- in ordine di preferenza: si fa il primo che si può fare adesso
local ELENCHI = {
    uel0001 = {
        ingegnere = { 'AdvancedEngineering', 'T3Engineering', 'ResourceAllocation', 'Shield' },
        combattente = { 'HeavyAntiMatterCannon', 'AdvancedEngineering', 'T3Engineering', 'Shield' },
        corazzato = { 'Shield', 'AdvancedEngineering', 'T3Engineering', 'HeavyAntiMatterCannon' },
    },
    ual0001 = {
        ingegnere = { 'AdvancedEngineering', 'T3Engineering', 'ResourceAllocation', 'ResourceAllocationAdvanced', 'HeatSink' },
        combattente = { 'HeatSink', 'AdvancedEngineering', 'T3Engineering', 'Shield', 'ShieldHeavy' },
        corazzato = { 'Shield', 'AdvancedEngineering', 'T3Engineering', 'ShieldHeavy', 'HeatSink' },
    },
    url0001 = {
        ingegnere = { 'AdvancedEngineering', 'T3Engineering', 'ResourceAllocation', 'MicrowaveLaserGenerator' },
        combattente = { 'AdvancedEngineering', 'MicrowaveLaserGenerator', 'T3Engineering', 'StealthGenerator',
            'FAF_SelfRepairSystem' },
        corazzato = { 'StealthGenerator', 'FAF_SelfRepairSystem', 'AdvancedEngineering', 'T3Engineering',
            'MicrowaveLaserGenerator' },
    },
    xsl0001 = {
        ingegnere = { 'AdvancedEngineering', 'T3Engineering', 'ResourceAllocation', 'ResourceAllocationAdvanced',
            'DamageStabilization' },
        combattente = { 'RateOfFire', 'AdvancedEngineering', 'T3Engineering', 'DamageStabilization',
            'DamageStabilizationAdvanced' },
        corazzato = { 'DamageStabilization', 'AdvancedEngineering', 'T3Engineering', 'RateOfFire',
            'DamageStabilizationAdvanced' },
    },
}

-- BlackOps: il braccio dell'ingegneria ha due catene, e arma e difesa cambiano per razza
local SCUDI = { 'ShieldBattery', 'ImprovedShieldBattery', 'AdvancedShieldBattery' }
local BRACCI = {
    eel0001 = { Arma = { 'AntiMatterCannon', 'ImprovedParticleAccelerator', 'EnhancedMagBottle' }, Difesa = SCUDI },
    eal0001 = { Arma = { 'PhasonBeamCannon', 'DualChannelBooster', 'EnergizedMolecularInducer' }, Difesa = SCUDI },
    erl0001 = {
        Arma = { 'Mazer', 'AlternatingLaserAssembly', 'SuperconductivePowerConduits' },
        Difesa = { 'ArmorPlating', 'StructuralIntegrityFields', 'CompositeMaterials' },
    },
    esl0001 = {
        Arma = { 'PlasmaGatlingCannon', 'PhasedEnergyFields', 'SecondaryPowerFeeds' },
        Difesa = { 'LambdaFieldEmitters', 'EnhancedLambdaEmitters', 'ControlledQuantumRuptures' },
    },
}
local CIVILE = { 'ImprovedEngineering', 'AdvancedEngineering', 'ExperimentalEngineering' }
local GUERRIERA = { 'CombatEngineering', 'AssaultEngineering', 'ApocalypticEngineering' }
-- E ingegneria, A arma, D difesa; il numero è il gradino
local GRADINI = { ingegnere = 'E1 E2 E3 D1 D2 A1', combattente = 'A1 E1 A2 E2 A3 E3 D1', corazzato = 'D1 E1 D2 E2 D3 E3 A1' }

local function Intero(x) return math.floor(x + 0.5) end
local function Distanza(a, b) return VDist2(a[1], a[3], b[1], b[3]) end
local function Vita(u) return u:GetHealth() / u:GetMaxHealth() end
local function Morta(u) return u:BeenDestroyed() or u.Dead end
local function Finita(u) return u:GetFractionComplete() >= 1 end
local function PerId(a, b) return tonumber(a.EntityId) < tonumber(b.EntityId) end

local function Scrivi(brain, testo) Diario.Scrivi(brain, 'comandante', testo) end

------------------------------------------------------------------------------------------------
-- Profili e passi

local function Potenziamenti(u) return u:GetBlueprint().Enhancements or {} end

local function Elenco(id, profilo, tutti)
    if ELENCHI[id] then return ELENCHI[id][profilo] end
    local lista = {}
    local braccio = BRACCI[id]
    if braccio then
        local catene = { E = profilo == 'ingegnere' and CIVILE or GUERRIERA, A = braccio.Arma, D = braccio.Difesa }
        for passo in string.gfind(GRADINI[profilo], '%a%d') do
            table.insert(lista, catene[string.sub(passo, 1, 1)][tonumber(string.sub(passo, 2))])
        end
        return lista
    end
    -- un comandante di altre mod: solo l'ingegneria
    for _, nome in ipairs({ 'AdvancedEngineering', 'T3Engineering' }) do
        if tutti[nome] then table.insert(lista, nome) end
    end
    return lista
end

-- Vero se `x` è `nome` o un gradino successivo della sua catena: installando T3 il motore toglie Advanced
local function Discende(tutti, x, nome)
    while x do
        if x == nome then return true end
        x = tutti[x] and tutti[x].Prerequisite
    end
    return false
end

local function Fatto(u, tutti, nome)
    for x in tutti do
        if u:HasEnhancement(x) and Discende(tutti, x, nome) then return true end
    end
    return false
end

local function Occupante(u, tutti, posto)
    for x, e in tutti do
        if e.Slot == posto and u:HasEnhancement(x) then return x end
    end
    return nil
end

-- I passi non fatti che il loro posto può ricevere adesso, in ordine di preferenza
local function Possibili(brain, u)
    local C = brain.Comandante
    local tutti = Potenziamenti(u)
    local tick = GetGameTick()
    local lista = {}
    for i = 1, table.getn(C.Elenco) do
        local nome = C.Elenco[i]
        local e = tutti[nome]
        if not e then
            if not C.Saltati[nome] then
                C.Saltati[nome] = true
                Scrivi(brain, 'manca cosa=' .. nome)
            end
        elseif not Fatto(u, tutti, nome) and Occupante(u, tutti, e.Slot) == e.Prerequisite
            and tick >= (C.Riprova[nome] or 0) then
            table.insert(lista, nome)
        end
    end
    return lista
end

-- Il lavoro come lo vuole il bilancio, e quanti secondi dura
local function Modello(u, nome)
    local e = Potenziamenti(u)[nome]
    local tempo = e.BuildTime / u:GetBuildRate()
    local ingegneria = INGEGNERIA[nome]
    return {
        Voce = ingegneria and 'PotenziaEconomia' or 'Speciali', Lato = ingegneria and 'economia' or 'militare',
        Massa = e.BuildCostMass / tempo, Energia = e.BuildCostEnergy / tempo,
        Mantenimento = e.MaintenanceConsumptionPerSecondEnergy or 0, Costo = e.BuildCostMass,
        -- lo scudo UEF chiede 4.500 di energia al secondo: l'economia farebbe solo generatori
        SenzaTraccia = not ingegneria,
    }, tempo
end

local function Concesso(brain, u, nome, prenota)
    local modello, tempo = Modello(u, nome)
    modello.Prenota = prenota
    -- i passi brevi e cari il bilancio li negherebbe quasi sempre: se la scorta li paga per intero, si fanno
    if tempo < PASSO_BREVE and brain:GetEconomyStored('ENERGY')
        >= Potenziamenti(u)[nome].BuildCostEnergy + Bilancio.Conto(brain, 'ENERGY').Pavimento then
        return true
    end
    return Bilancio.Permesso(brain, modello)
end

local function AltraPrenotazione(brain)
    local p = brain.Bilancio.Prenotata
    return p ~= nil and GetGameTick() < p.Fino and p ~= brain.Comandante.Mia
end

local function Prenota(brain, u, nome)
    if AltraPrenotazione(brain) then return end
    Bilancio.Prenota(brain, Modello(u, nome))
    brain.Comandante.Mia = brain.Bilancio.Prenotata
end

------------------------------------------------------------------------------------------------
-- Riserva

local function Riserva(brain, vero)
    local C = brain.Comandante
    C.Riservato = vero
    Cantieri.Riserva(brain, C.Unita, vero)
end

local function Restituisci(brain)
    local C = brain.Comandante
    Riserva(brain, false)
    C.Stato, C.Passo, C.Posto, C.Dove = 'lavora', nil, nil, nil
end

local function Vai(u, x, z)
    IssueClearCommands({ u })
    IssueMove({ u }, { x, GetSurfaceHeight(x, z), z })
end

------------------------------------------------------------------------------------------------
-- Il potenziamento

local function Ordina(brain, u, nome)
    local C = brain.Comandante
    local modello, tempo = Modello(u, nome)
    C.Voce, C.Lato = modello.Voce, modello.Lato
    C.Stato, C.Prenota = 'potenzia', nil
    -- se parte un altro passo, l'ingegneria continua ad aspettare
    if C.Negato and C.Negato.Nome == nome then C.Negato = nil end
    C.Passo = { Nome = nome, Ordinato = GetGameTick(), Partito = false, Durata = Potenziamenti(u)[nome].BuildTime }
    Riserva(brain, true)
    IssueToUnitStop(u)
    IssueToUnitClearCommands(u)
    IssueToUnitScript(u, { TaskName = 'EnhanceTask', Enhancement = nome })
    Scrivi(brain, string.format('potenzia cosa=%s massa=%d energia=%d secondi=%d', nome, Intero(modello.Massa),
        Intero(modello.Energia), Intero(tempo)))
end

local function SeguiPotenziamento(brain, u)
    local C = brain.Comandante
    local passo = C.Passo
    if u:HasEnhancement(passo.Nome) then
        Scrivi(brain, 'finito cosa=' .. passo.Nome)
        Restituisci(brain)
        return
    end
    local minaccia = Emergenza.Minaccia(brain, u:GetPosition(), ADDOSSO, false, true)
    if minaccia or Vita(u) < SI_RITIRA then
        -- WorkProgress e WorkItemBuildTime li scrive FAF, e ci sono solo a lavoro cominciato
        local manca = (1 - (u.WorkProgress or 0)) * (u.WorkItemBuildTime or passo.Durata) / u:GetBuildRate()
        if manca >= SI_FINISCE then
            IssueClearCommands({ u })
            Scrivi(brain, string.format('annulla cosa=%s manca=%d minaccia=%s', passo.Nome, Intero(manca),
                minaccia and tostring(Intero(minaccia)) or '-'))
            Restituisci(brain)
            return
        end
    end
    if u:IsUnitState('Enhancing') then
        passo.Partito = true
    elseif passo.Partito then
        Scrivi(brain, 'interrotto cosa=' .. passo.Nome)
        C.Riprova[passo.Nome] = GetGameTick() + RIPROVA
        Restituisci(brain)
    elseif GetGameTick() - passo.Ordinato >= PARTENZA_ENTRO then
        Scrivi(brain, 'non partito cosa=' .. passo.Nome)
        C.Riprova[passo.Nome] = GetGameTick() + RIPROVA
        -- l'ordine ancora in coda potrebbe partire più tardi, senza nessuno che lo segua
        IssueClearCommands({ u })
        Restituisci(brain)
    end
end

local function PuoPotenziarsi(brain, u)
    local C = brain.Comandante
    return C.Generatore and not brain.Pressione.Attacco and Vita(u) >= TORNA_A_FARE
        and not u:IsUnitState('Enhancing') and not u:IsUnitState('Attached')
        and not Emergenza.Minaccia(brain, u:GetPosition(), CALMA, false, true)
end

local function Scelta(brain, u)
    local C = brain.Comandante
    local tick = GetGameTick()
    local possibili = Possibili(brain, u)
    local ingegneria = nil
    for i = table.getn(possibili), 1, -1 do
        if INGEGNERIA[possibili[i]] then ingegneria = possibili[i] end
    end
    if C.Negato and C.Negato.Nome ~= ingegneria then C.Negato, C.Prenota = nil, nil end
    -- al massimo un minuto, poi il conto dell'attesa ricomincia
    if C.Prenota and tick - C.Prenota >= PRENOTA_AL_MASSIMO then C.Negato, C.Prenota = nil, nil end

    -- mentre prenota aspetta solo l'ingegneria: un altro passo si prenderebbe la scorta che sta crescendo
    if C.Prenota then
        local si, motivo = Concesso(brain, u, ingegneria, not AltraPrenotazione(brain))
        if si then
            Ordina(brain, u, ingegneria)
        else
            C.No[motivo] = (C.No[motivo] or 0) + 1
        end
        return
    end

    for i = 1, table.getn(possibili) do
        local nome = possibili[i]
        local si, motivo = Concesso(brain, u, nome)
        if si then
            Ordina(brain, u, nome)
            return
        end
        C.No[motivo] = (C.No[motivo] or 0) + 1
        if nome == ingegneria then
            C.Negato = C.Negato or { Nome = nome, Dal = tick }
            if tick - C.Negato.Dal >= NEGATA_DA and not AltraPrenotazione(brain)
                and Modello(u, nome).Energia <= brain:GetEconomyIncome('ENERGY') * 10 / 2 then
                C.Prenota = tick
                Prenota(brain, u, nome)
                Scrivi(brain, 'prenota cosa=' .. nome)
                return
            end
        end
    end
end

------------------------------------------------------------------------------------------------
-- Difesa e ritirata

local function Sperimentale(brain, posizione)
    local note = brain.Memoria.Note
    for i = 1, table.getn(note) do
        local nota = note[i]
        if nota.Livello == 4 and nota.Attivo and nota.Posizione and not nota.Edificio
            and IsEnemy(brain.Army, nota.Armata) and Distanza(posizione, nota.Posizione) <= SPERIMENTALE_ENTRO then
            return true
        end
    end
    return false
end

-- Gli edifici nostri di una categoria per cui `vale` è vero, in ordine di EntityId
local function Edifici(brain, categoria, vale)
    local lista = {}
    local unita = brain:GetListOfUnits(categoria, false)
    for i = 1, table.getn(unita) do
        if not Morta(unita[i]) and vale(unita[i]) then table.insert(lista, unita[i]) end
    end
    table.sort(lista, PerId)
    return lista
end

local function DaEvitare(u)
    local c = u:GetBlueprint().CategoriesHash
    return c.FACTORY or (c.ENERGYPRODUCTION and (c.TECH2 or c.TECH3 or c.EXPERIMENTAL))
end

local function ScudoAcceso(u) return Finita(u) and u:ShieldIsOn() end

local function Meglio(a, b)
    for i = 1, table.getn(a) do
        if a[i] ~= b[i] then return a[i] > b[i] end
    end
    return false
end

local function Posizioni(unita)
    local lista = {}
    for i = 1, table.getn(unita) do lista[i] = unita[i]:GetPosition() end
    return lista
end

-- Dalla parte opposta alle minacce, sotto uno scudo se c'è, e lontano da ciò che la sua esplosione distruggerebbe.
-- Restituisce x, z e se è coperto.
local function Riparo(brain, posizione)
    local cx, cz = brain:GetArmyStartPos()
    local minacce, mx, mz = {}, 0, 0
    local pericoli = brain.Emergenza.Pericoli
    for i = 1, table.getn(pericoli) do
        local p = pericoli[i]
        if VDist2(posizione[1], posizione[3], p.X, p.Z) <= SPERIMENTALE_ENTRO then
            table.insert(minacce, p)
            mx, mz = mx + p.X, mz + p.Z
        end
    end
    local n = table.getn(minacce)
    local versoX, versoZ = 0, 0
    if n > 0 then versoX, versoZ = cx - mx / n, cz - mz / n end

    local evitare = Posizioni(Edifici(brain, categories.STRUCTURE, DaEvitare))
    local scudi = Edifici(brain, categories.STRUCTURE * categories.SHIELD, ScudoAcceso)
    local centri = Posizioni(scudi)
    local punti = { { cx, cz } }
    for i = 1, table.getn(ANELLI) do
        for d = 0, DIREZIONI - 1 do
            local angolo = 2 * math.pi * d / DIREZIONI
            table.insert(punti, { cx + ANELLI[i] * math.cos(angolo), cz + ANELLI[i] * math.sin(angolo) })
        end
    end
    -- anche attorno agli scudi, che possono essere piccoli e stare fra un anello e l'altro
    for i = 1, table.getn(scudi) do
        local p = centri[i]
        local passo = scudi[i]:GetBlueprint().Defense.Shield.ShieldSize / 4
        for d = 0, DIREZIONI - 1 do
            local angolo = 2 * math.pi * d / DIREZIONI
            table.insert(punti, { p[1] + passo * math.cos(angolo), p[3] + passo * math.sin(angolo) })
        end
    end

    local largo, alto = ScenarioInfo.size[1], ScenarioInfo.size[2]
    local scelto, migliore = nil, nil
    for i = 1, table.getn(punti) do
        local x, z = punti[i][1], punti[i][2]
        if x >= BORDO and x <= largo - BORDO and z >= BORDO and z <= alto - BORDO
            and GetTerrainHeight(x, z) >= GetSurfaceHeight(x, z) and Pressione.InBase(brain, { x, 0, z }) then
            local lontano = 10000
            for j = 1, table.getn(evitare) do
                local p = evitare[j]
                lontano = math.min(lontano, VDist2(x, z, p[1], p[3]))
            end
            local coperto = 0
            for j = 1, table.getn(scudi) do
                local p = centri[j]
                if VDist2(x, z, p[1], p[3]) <= scudi[j]:GetBlueprint().Defense.Shield.ShieldSize / 2 then coperto = 1 end
            end
            -- senza minacce note va bene il più vicino
            local scampo = -VDist2(x, z, posizione[1], posizione[3])
            if n > 0 then
                scampo = 10000
                for j = 1, n do scampo = math.min(scampo, VDist2(x, z, minacce[j].X, minacce[j].Z)) end
            end
            local sicuro = lontano > LONTANO_DA
            local dietro = (x - cx) * versoX + (z - cz) * versoZ > 0 and 1 or 0
            -- se non c'è un posto sicuro conta solo quanto si è lontani
            local voto = { sicuro and 1 or 0, sicuro and dietro or lontano, coperto, scampo }
            if not migliore or Meglio(voto, migliore) then scelto, migliore = punti[i], voto end
        end
    end
    -- l'intera base in acqua o fuori mappa: resta il punto di partenza
    if not scelto then return cx, cz, false end
    return scelto[1], scelto[2], migliore[3] == 1
end

local function Ripara(brain, u)
    local C = brain.Comandante
    local x, z, coperto = Riparo(brain, u:GetPosition())
    -- un posto nuovo quasi uguale non vale un ordine
    if C.Posto and VDist2(x, z, C.Posto[1], C.Posto[3]) <= ARRIVATO then return false end
    C.Posto = { x, 0, z }
    Vai(u, x, z)
    Scrivi(brain, string.format('ritira vita=%d x=%d z=%d scudo=%s', Intero(100 * Vita(u)), Intero(x), Intero(z),
        coperto and 'si' or 'no'))
    return true
end

local function DaRitirare(brain, u, calando)
    local C = brain.Comandante
    local posizione = u:GetPosition()
    if Sperimentale(brain, posizione) then return true end
    local poca = Vita(u) < SI_RITIRA
    if not (poca or C.Ferito) then return false end
    -- al riparo con poca vita si lavora: ci si muove di nuovo solo se qualcuno si avvicina o la vita cala ancora
    return (poca and calando) or Emergenza.Minaccia(brain, posizione, CALMA, false, true) ~= nil
end

local function SeguiRitirata(brain, u, calando)
    local C = brain.Comandante
    -- l'ordine appena dato nel gioco non ha ancora effetto: sembrerebbe già fermo
    if Emergenza.Minaccia(brain, C.Posto, ADDOSSO, false, true) and Ripara(brain, u) then return end
    local posizione = u:GetPosition()
    local arrivato = Distanza(posizione, C.Posto) <= ARRIVATO or u:IsIdleState()
    if arrivato and not calando and not Emergenza.Minaccia(brain, posizione, CALMA, false, true)
        and not Sperimentale(brain, posizione) then
        Scrivi(brain, string.format('torna vita=%d', Intero(100 * Vita(u))))
        IssueClearCommands({ u })
        Restituisci(brain)
    end
end

local function Torretta(u) return Finita(u) and Catalogo.Ruolo(u:GetBlueprint()) == 'torretta' end

-- Accanto alla torretta più vicina al nemico, dalla parte di casa. Spara da solo: nessun ordine d'attacco.
local function Difendi(brain, u)
    local C = brain.Comandante
    local posizione = u:GetPosition()
    local nemico, vicino = nil, nil
    local pericoli = brain.Emergenza.Pericoli
    for i = 1, table.getn(pericoli) do
        local p = pericoli[i]
        local d = VDist2(posizione[1], posizione[3], p.X, p.Z)
        if not (p.Aria or p.Ricordo) and d <= DIFENDE_ENTRO and (not vicino or d < vicino) then nemico, vicino = p, d end
    end
    C.Stato = 'difende'
    local m = brain.Cantieri.PerUnita[u]
    -- una torretta da finire: la sta già aiutando
    local scelta, minima = nil, nil
    if not (m and m.Lavoro and m.Lavoro.Voce == 'Difese') then
        local torrette = Edifici(brain, categories.STRUCTURE, Torretta)
        for i = 1, table.getn(torrette) do
            local p = torrette[i]:GetPosition()
            local d = VDist2(p[1], p[3], nemico.X, nemico.Z)
            if Pressione.InBase(brain, p) and (not minima or d < minima) then scelta, minima = p, d end
        end
    end
    if not scelta then
        if C.Riservato then
            IssueClearCommands({ u })
            Riserva(brain, false)
        end
        C.Dove = nil
        return
    end
    local cx, cz = brain:GetArmyStartPos()
    local dx, dz = cx - scelta[1], cz - scelta[3]
    local d = math.max(1, math.sqrt(dx * dx + dz * dz))
    local dove = { scelta[1] + DIETRO_LA_TORRETTA * dx / d, 0, scelta[3] + DIETRO_LA_TORRETTA * dz / d }
    if not C.Riservato or not C.Dove or Distanza(dove, C.Dove) > 1 then
        Riserva(brain, true)
        C.Dove = dove
        Vai(u, dove[1], dove[3])
        Scrivi(brain, string.format('difende x=%d z=%d', Intero(dove[1]), Intero(dove[3])))
    end
end

local function VaADifendere(brain, u)
    local posizione = u:GetPosition()
    if not (brain.Pressione.Attacco and Pressione.InBase(brain, posizione)) then return false end
    if Vita(u) < SI_RITIRA or brain.Comandante.Ferito then return false end
    local pericoli = brain.Emergenza.Pericoli
    for i = 1, table.getn(pericoli) do
        local p = pericoli[i]
        if not (p.Aria or p.Ricordo) and VDist2(posizione[1], posizione[3], p.X, p.Z) <= DIFENDE_ENTRO then return true end
    end
    return false
end

------------------------------------------------------------------------------------------------

local function Trova(brain)
    local C = brain.Comandante
    local unita = brain:GetListOfUnits(categories.COMMAND, false)
    local trovato = nil
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if not Morta(u) and Finita(u) and (not trovato or PerId(u, trovato)) then trovato = u end
    end
    if not trovato then return end
    local profilo = PROFILI[Random(1, table.getn(PROFILI))]
    local id = trovato:GetUnitId()
    C.Unita, C.Profilo = trovato, profilo
    C.Elenco = Elenco(id, profilo, Potenziamenti(trovato))
    Scrivi(brain, string.format('profilo=%s unita=%s', profilo, id))
end

local function HaGeneratore(brain)
    local generatori = Edifici(brain, categories.STRUCTURE * categories.ENERGYPRODUCTION, function(u)
        local bp = u:GetBlueprint()
        local c = bp.CategoriesHash
        return Finita(u) and (c.TECH2 or c.TECH3 or c.EXPERIMENTAL) and Catalogo.Ruolo(bp) == 'energia'
    end)
    return generatori[1] ~= nil
end

-- Falso quando il comandante è morto: non c'è più niente da fare
local function Giro(brain)
    local C = brain.Comandante
    if not C.Unita then
        Trova(brain)
        if not C.Unita then return true end
    end
    local u = C.Unita
    if Morta(u) then
        Riserva(brain, false)
        C.Stato, C.Passo, C.Prenota = 'lavora', nil, nil
        Scrivi(brain, 'morto')
        return false
    end
    C.Generatore = C.Generatore or HaGeneratore(brain)

    if C.Stato == 'potenzia' then
        SeguiPotenziamento(brain, u)
        if C.Stato == 'potenzia' then return true end
    end

    -- si confronta con l'ultima volta che si è guardato qui: ciò che ha preso potenziandosi conta
    local vita = Vita(u)
    local calando = vita < C.VitaPrima - 0.0001
    C.VitaPrima = vita
    if vita >= TORNA_A_FARE then C.Ferito = false end

    if C.Stato == 'ritira' then
        SeguiRitirata(brain, u, calando)
        return true
    end
    if Pressione.InBase(brain, u:GetPosition()) and DaRitirare(brain, u, calando) then
        C.Stato, C.Ferito, C.Posto, C.Dove, C.Prenota, C.Negato = 'ritira', vita < TORNA_A_FARE, nil, nil, nil, nil
        Riserva(brain, true)
        Ripara(brain, u)
        return true
    end
    if VaADifendere(brain, u) then
        C.Prenota, C.Negato = nil, nil
        Difendi(brain, u)
        return true
    end
    if C.Stato == 'difende' then
        if C.Riservato then IssueClearCommands({ u }) end
        Restituisci(brain)
    end

    if not PuoPotenziarsi(brain, u) then
        C.Prenota, C.Negato = nil, nil
        return true
    end
    if GetGameTick() >= C.ProssimaScelta then
        C.ProssimaScelta = GetGameTick() + OGNI_SCELTA
        Scelta(brain, u)
    end
    if C.Prenota and C.Stato == 'lavora' then Prenota(brain, u, C.Negato.Nome) end
    return true
end

local function Riferisci(brain)
    local C = brain.Comandante
    local u = C.Unita
    if not u then return end
    local tutti, fatti = Potenziamenti(u), 0
    for i = 1, table.getn(C.Elenco) do
        if Fatto(u, tutti, C.Elenco[i]) then fatti = fatti + 1 end
    end
    local no = {}
    for motivo in C.No do table.insert(no, motivo) end
    table.sort(no)
    for i = 1, table.getn(no) do no[i] = no[i] .. ':' .. C.No[no[i]] end
    Scrivi(brain, string.format('stato=%s vita=%d fatti=%d/%d no=%s', C.Stato, Intero(100 * Vita(u)), fatti,
        table.getn(C.Elenco), no[1] and table.concat(no, ',') or '-'))
    C.No = {}
end

local function Ciclo(brain)
    local riga = OGNI_RIGA
    while true do
        if not Giro(brain) then return end
        if GetGameTick() >= riga then
            Riferisci(brain)
            riga = riga + OGNI_RIGA
        end
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(DURATA_GIRO + 1)
    end
end

function Crea(brain)
    brain.Comandante = {
        Stato = 'lavora', -- 'potenzia', 'difende', 'ritira'
        Unita = nil, Profilo = nil, Elenco = nil,
        Voce = nil, Lato = nil, -- del potenziamento in corso: le legge bilancio.lua
        Passo = nil, -- { Nome, Ordinato, Partito, Durata }
        Riprova = {}, -- [nome] = tick
        Saltati = {}, No = {},
        Negato = nil, -- { Nome, Dal }: l'ingegneria che aspetta
        Prenota = nil, Mia = nil, -- tick in cui ha cominciato a prenotare, e la sua prenotazione
        Generatore = false, Riservato = false, Ferito = false,
        VitaPrima = 1,
        Posto = nil, -- dove si ritira
        Dove = nil, -- dove difende
        ProssimaScelta = 0,
    }
end

function Avvia(brain)
    brain:ForkThread(Ciclo)
end
