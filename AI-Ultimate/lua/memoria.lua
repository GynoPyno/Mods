-- Che cosa l'IA si ricorda dei nemici: solo quello che saprebbe un giocatore.
-- Il motore al codice dice sempre la verità: qui passa soltanto ciò che viene da un segnale attivo.
-- Si scorre solo la lista Note: l'ordine di una tabella con le unità come chiavi cambia da un PC all'altro.

local Mappa = import('/mods/AI-Ultimate/lua/mappa.lua')
local Vista = import('/mods/AI-Ultimate/lua/vista.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local POSIZIONE_VALIDA = 600  -- oltre, un'unità mobile può essere ovunque
local TOLLERANZA_VISTA = 100  -- punto riguardato dopo tanto senza trovarla: non è lì
local DIMENTICA = 6000
local OGNI_RIGA = 300
local DURATA_GIRO = 20
local PER_TICK = 100

-- muri, e unità che nessuno può colpire: ancore e fabbriche esterne dei colossi, fantasmi senza costo
local IGNORATE = categories.WALL + categories.UNTARGETABLE

local senzaCosto = {} -- tipi già segnalati

local CLASSI = { 'Comandante', 'Fabbriche', 'Economia', 'Contraerea', 'Difese', 'Radar', 'Altro', 'Ingegneri', 'Aria', 'Mare', 'Terra' }

local function Classe(c)
    if c.COMMAND then return 'Comandante' end
    if c.STRUCTURE then
        if c.FACTORY then return 'Fabbriche' end
        if c.MASSEXTRACTION or c.MASSFABRICATION or c.MASSSTORAGE or c.ENERGYPRODUCTION or c.ENERGYSTORAGE then
            return 'Economia'
        end
        if c.ANTIAIR then return 'Contraerea' end
        if c.DIRECTFIRE or c.INDIRECTFIRE or c.DEFENSE or c.SHIELD then return 'Difese' end
        if c.INTELLIGENCE then return 'Radar' end
        return 'Altro'
    end
    if c.ENGINEER and not c.SUBCOMMANDER then return 'Ingegneri' end
    if c.AIR then return 'Aria' end
    if c.NAVAL then return 'Mare' end
    return 'Terra'
end

local function Livello(c)
    if c.EXPERIMENTAL then return 4 end
    if c.TECH3 then return 3 end
    if c.TECH2 then return 2 end
    if c.TECH1 then return 1 end
    return 0
end

-- Classi che dicono a che livello combatte un nemico: un estrattore T2 lo fanno tutti presto, e non spara
local GUERRA = { Fabbriche = true, Contraerea = true, Difese = true, Aria = true, Mare = true, Terra = true }

local function Costo(bp)
    local massa = bp.Economy and bp.Economy.BuildCostMass
    if massa then return massa end
    -- un'unità di una mod fatta male non deve fermare la memoria per tutta la partita
    if not senzaCosto[bp.BlueprintId] then
        senzaCosto[bp.BlueprintId] = true
        WARN('[AIU] unità senza costo in massa: ' .. bp.BlueprintId)
    end
    return 0
end

-- La categoria da sola non basta: il Seawolf di BlackOps è NUKE e SILO, ma lancia missili tattici
local function LanciaAtomiche(bp)
    if not (bp.CategoriesHash.NUKE and bp.CategoriesHash.SILO and bp.Weapon) then return false end
    for i = 1, table.getn(bp.Weapon) do
        if bp.Weapon[i].NukeWeapon then return true end
    end
    return false
end

local function Identifica(nota, bp)
    local c = bp.CategoriesHash
    nota.Tipo = bp.BlueprintId
    nota.Classe = Classe(c)
    nota.Massa = Costo(bp)
    nota.Livello = Livello(c)
    nota.Edificio = c.STRUCTURE == true
    nota.Atomica = LanciaAtomiche(bp)
    nota.Esploratore = c.SCOUT == true
end

-- Tutta la lettura dei segnali sta qui: il comportamento del motore non è ancora verificato in partita.
-- false se l'appunto va tolto.
local function Leggi(brain, nota)
    local unita = nota.Unita
    if unita:BeenDestroyed() or unita.Dead then
        -- se il segnale era attivo l'ha vista morire
        if nota.Attivo then return false end
        if nota.Edificio then
            local guardata = Vista.Quando(brain, nota.Posizione)
            if guardata and guardata > nota.Quando then return false end
        end
        return true
    end
    local armata = brain.Army
    local segnale = unita:GetBlip(armata)
    if not segnale or segnale:BeenDestroyed()
        or not (segnale:IsSeenNow(armata) or segnale:IsOnRadar(armata) or segnale:IsOnSonar(armata) or segnale:IsOnOmni(armata)) then
        nota.Attivo = false
        return true
    end
    local p = segnale:GetPosition()
    nota.Posizione = { p[1], p[2], p[3] }
    local zona = brain.Mappa and Mappa.ZonaDi(nota.Posizione) -- un avviso può arrivare prima dell'analisi
    nota.Zona = zona and zona.Id
    nota.Quando = GetGameTick()
    nota.Vola = unita:GetCurrentLayer() == 'Air'
    nota.Attivo = true
    if not nota.Tipo and segnale:IsSeenEver(armata) then Identifica(nota, segnale:GetBlueprint()) end
    return true
end

-- Un'unità mobile di cui non si sa più niente. false se l'appunto va tolto.
local function Sfuma(brain, nota)
    if nota.Attivo or nota.Edificio then return true end
    local passati = GetGameTick() - nota.Quando
    if passati > DIMENTICA then return false end
    if nota.Posizione then
        local guardata = Vista.Quando(brain, nota.Posizione)
        if passati > POSIZIONE_VALIDA or (guardata and guardata > nota.Quando + TOLLERANZA_VISTA) then
            nota.Posizione = nil
            nota.Zona = nil
        end
    end
    return true
end

function Fiducia(nota)
    if nota.Edificio then return 1 end
    local secondi = (GetGameTick() - nota.Quando) / 10
    if secondi <= 60 then return 1 end
    return 60 / secondi
end

function Crea(brain)
    brain.Memoria = { Note = {}, PerUnita = {}, Quadro = { Nemici = {}, Zone = {} } }
end

function Avviso(brain, segnale, tipo, valore)
    local unita = segnale:GetSource()
    -- quando muore un'unità che l'IA vedeva, gli avvisi di perdita arrivano con l'unità già sparita:
    -- l'appunto lo toglie il prossimo giro
    if IsDestroyed(unita) or unita.Dead then return end
    local memoria = brain.Memoria
    if memoria.PerUnita[unita] then
        -- persa adesso: se morisse prima del prossimo giro non deve sembrare vista morire
        if not valore then Leggi(brain, memoria.PerUnita[unita]) end
        return
    end
    if not valore or unita.Army == brain.Army or EntityCategoryContains(IGNORATE, unita) then return end
    -- l'avviso è già un segnale: Quando c'è anche se la prima lettura non lo trovasse attivo
    local nota = { Unita = unita, Armata = unita.Army, Classe = 'Ignoto', Vola = false, Attivo = false, Quando = GetGameTick() }
    memoria.PerUnita[unita] = nota -- per unità e non per EntityId, che il gioco potrebbe riusare
    table.insert(memoria.Note, nota)
    Leggi(brain, nota)
end

local function Totali()
    local t = { IgnotiSuolo = 0, IgnotiAria = 0, Livello = 0, LivelloGuerra = 0, Sperimentali = {}, Atomiche = {} }
    for i = 1, table.getn(CLASSI) do t[CLASSI[i]] = { Massa = 0, Quante = 0, Fidata = 0 } end
    -- contati anche nella loro classe: chi misura la minaccia li toglie
    t.Esploratori = {}
    for _, classe in ipairs({ 'Terra', 'Aria', 'Mare' }) do t.Esploratori[classe] = { Massa = 0, Quante = 0, Fidata = 0 } end
    return t
end

local function Somma(t, nota)
    if nota.Classe == 'Ignoto' then
        if nota.Vola then t.IgnotiAria = t.IgnotiAria + 1 else t.IgnotiSuolo = t.IgnotiSuolo + 1 end
        return
    end
    local voce = t[nota.Classe]
    voce.Massa = voce.Massa + nota.Massa
    voce.Quante = voce.Quante + 1
    voce.Fidata = voce.Fidata + nota.Massa * Fiducia(nota)
    local spie = nota.Esploratore and t.Esploratori[nota.Classe]
    if spie then
        spie.Massa = spie.Massa + nota.Massa
        spie.Quante = spie.Quante + 1
        spie.Fidata = spie.Fidata + nota.Massa * Fiducia(nota)
    end
    if nota.Livello == 4 then
        table.insert(t.Sperimentali, nota)
    elseif nota.Livello > t.Livello then
        t.Livello = nota.Livello
    end
    if GUERRA[nota.Classe] then t.LivelloGuerra = math.max(t.LivelloGuerra, nota.Livello) end
    if nota.Atomica then table.insert(t.Atomiche, nota) end
end

-- Un giro: che cosa si vede adesso, poi gli appunti e il quadro nuovo
local function Giro(brain)
    local trattati = 0
    local function Conta()
        if trattati == PER_TICK then
            WaitTicks(2)
            trattati = 0
        end
        trattati = trattati + 1
    end

    local unita = brain:GetListOfUnits(categories.ALLUNITS - categories.WALL, false)
    for i = 1, table.getn(unita) do
        Conta()
        local u = unita[i]
        if not u:BeenDestroyed() and not u.Dead then Vista.Segna(brain, u) end
    end

    local quadro = { Nemici = {}, Zone = {} }
    for i = 1, table.getn(ArmyBrains) do
        if IsEnemy(brain.Army, i) and not ArmyIsCivilian(i) then quadro.Nemici[i] = Totali() end
    end

    local memoria = brain.Memoria
    local restano = {}
    local letti = table.getn(memoria.Note)
    for i = 1, letti do
        Conta()
        local nota = memoria.Note[i]
        -- l'armata si controlla qui e non nell'avviso: prima dell'avvio le squadre non ci sono
        local totali = quadro.Nemici[nota.Armata]
        if totali and Leggi(brain, nota) and Sfuma(brain, nota) then
            table.insert(restano, nota)
            Somma(totali, nota)
            if nota.Zona then
                quadro.Zone[nota.Zona] = quadro.Zone[nota.Zona] or Totali()
                Somma(quadro.Zone[nota.Zona], nota)
            end
        else
            memoria.PerUnita[nota.Unita] = nil
        end
    end
    -- gli appunti arrivati durante il giro restano, e si leggono al prossimo
    for i = letti + 1, table.getn(memoria.Note) do table.insert(restano, memoria.Note[i]) end
    memoria.Note = restano
    memoria.Quadro = quadro
end

local function Riferisci(brain)
    for armata = 1, table.getn(ArmyBrains) do
        local t = brain.Memoria.Quadro.Nemici[armata]
        if t then
            local appunti, comandante = 0, 'no'
            for i = 1, table.getn(brain.Memoria.Note) do
                local nota = brain.Memoria.Note[i]
                if nota.Armata == armata then
                    appunti = appunti + 1
                    if nota.Classe == 'Comandante' and nota.Posizione then comandante = 'si' end
                end
            end
            local function Voce(classe) return string.format('%.0f/%d', t[classe].Massa, t[classe].Quante) end
            Diario.Scrivi(brain, 'memoria', string.format(
                'nemico=%d appunti=%d terra=%s aria=%s mare=%s difese=%s contraerea=%s economia=%s fabbriche=%s ignoti=%d+%d livello=%d comandante=%s',
                armata, appunti, Voce('Terra'), Voce('Aria'), Voce('Mare'), Voce('Difese'), Voce('Contraerea'),
                Voce('Economia'), Voce('Fabbriche'), t.IgnotiSuolo, t.IgnotiAria, t.Livello, comandante))
        end
    end
end

local function Ciclo(brain)
    local riga = OGNI_RIGA
    while true do
        local inizio = GetGameTick()
        Giro(brain)
        local tick = GetGameTick()
        if tick >= riga then
            Riferisci(brain)
            riga = riga + OGNI_RIGA
        end
        -- WaitTicks(n) aspetta n - 1 tick, almeno uno
        WaitTicks(math.max(2, inizio + DURATA_GIRO + 1 - tick))
    end
end

function Avvia(brain)
    brain:ForkThread(Ciclo)
end

function ClasseDi(c) return Classe(c) end
