-- Come va la partita: chi preme chi. Una misura sola, che leggono gli altri moduli; qui non si danno ordini.
-- Dei nemici si legge solo brain.Memoria, cioè quello che l'IA ha visto.

local Memoria = import('/mods/AI-Ultimate/lua/memoria.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

RAGGIO_BASE = 100
local OLTRE_BASE = 36 -- oltre il raggio di base.lua stanno le cittadelle
local MARGINE_ATTACCO = 30
local RAGGIO_VICINO = 60
local MEDIA_IGNOTA = 50
local SOGLIA_MINIMA = 150
local QUOTA_SOGLIA = 0.25

-- tempi in tick
local DURATA_GIRO = 10
local RECENTE = 200
local CALMA = 200
local OGNI_RIGA = 300

-- i totali si dimezzano ogni 120 secondi: contano gli ultimi minuti, non tutta la partita
local SFUMATURA = math.pow(0.5, DURATA_GIRO / 10 / 120)
local TOTALI = { 'Persa', 'PersaBase', 'PersaEstrattori', 'Distrutta', 'Prodotta' }

local ATTACCANTI = { Terra = true, Mare = true, Aria = true, Comandante = true, Ignoto = true }

local function Limita(x) return math.max(0, math.min(1, x)) end

local function Costo(bp) return bp.Economy and bp.Economy.BuildCostMass or 0 end

-- La base che si allarga porta con sé il raggio: oltre nessuno la riparerebbe né la rifarebbe
function Raggio(brain)
    local B = brain.Base
    return math.max(RAGGIO_BASE, B and B.Raggio and B.Raggio + OLTRE_BASE or 0)
end

function InBase(brain, posizione)
    local x, z = brain:GetArmyStartPos()
    return VDist2(posizione[1], posizione[3], x, z) <= Raggio(brain)
end

function Crea(brain)
    brain.Pressione = {
        Persa = 0, PersaBase = 0, -- massa nostra uccisa, tutta e solo in base
        PersaEstrattori = 0,
        Distrutta = 0, Prodotta = 0, -- massa nemica distrutta, massa nostra prodotta
        Spinta = 0, -- da -1 (verso l'economia) a 1 (verso l'esercito)
        ScopertaTerra = true, ScopertaAria = false, Scoperta = true,
        Lontano = true, -- possono colpirla da lontano, o non lo sa
        Attacco = false, -- oppure { Dal = tick, Persa = massa persa in base finora }
        UltimoAttacco = nil, -- { Persa = , Durata = secondi }
        Attivi = {}, -- posizioni dei nemici che si vedono adesso e possono attaccare
        Livelli = {}, -- per armata, il livello più alto mai visto
        LivelliGuerra = {}, -- lo stesso senza economia, radar e ingegneri
        Recenti = {}, -- perdite in base degli ultimi secondi
        Statistica = 0,
        MinacciaTerra = 0, MinacciaAria = 0, -- massa del nemico più forte fra quelli conosciuti
        CalmoDal = false,
    }
end

function Morta(brain, unita)
    if unita:GetFractionComplete() < 1 or EntityCategoryContains(categories.WALL, unita) then return end
    local p = brain.Pressione
    local massa = Costo(unita:GetBlueprint())
    p.Persa = p.Persa + massa
    if EntityCategoryContains(categories.MASSEXTRACTION, unita) then
        p.PersaEstrattori = p.PersaEstrattori + massa
    end
    if InBase(brain, unita:GetPosition()) then
        p.PersaBase = p.PersaBase + massa
        table.insert(p.Recenti, { Tick = GetGameTick(), Massa = massa })
        if p.Attacco then p.Attacco.Persa = p.Attacco.Persa + massa end
    end
end

function SottoAttacco(brain, posizione)
    local p = brain.Pressione
    if p.Attacco and InBase(brain, posizione) then return true end
    for i = 1, table.getn(p.Attivi) do
        local nemico = p.Attivi[i]
        if VDist2(posizione[1], posizione[3], nemico[1], nemico[3]) <= RAGGIO_VICINO then return true end
    end
    return false
end

local function Nemici(brain)
    local nemici = {}
    for i = 1, table.getn(ArmyBrains) do
        if IsEnemy(brain.Army, i) and not ArmyIsCivilian(i) and not ArmyIsOutOfGame(i) then
            table.insert(nemici, i)
        end
    end
    return nemici
end

-- Quanto esercito c'è in quella classe: un esploratore non attacca nessuno
local function Esercito(totali, classe, campo)
    return totali[classe][campo] - totali.Esploratori[classe][campo]
end

-- La massa media delle unità mobili che si conoscono: vale per i puntini di cui non si sa niente
local function Media(totali)
    if totali then
        local quante, massa = 0, 0
        for _, classe in ipairs({ 'Terra', 'Mare', 'Aria' }) do
            quante = quante + Esercito(totali, classe, 'Quante')
            massa = massa + Esercito(totali, classe, 'Massa')
        end
        if quante > 0 then return massa / quante end
    end
    return MEDIA_IGNOTA
end

local function Nostre(brain)
    local n = { Difese = 0, Contraerea = 0, UnitaTerra = 0, UnitaAria = 0, Estrattori = 0 }
    local unita = brain:GetListOfUnits(categories.ALLUNITS - categories.WALL, false)
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if not u:BeenDestroyed() and not u.Dead and u:GetFractionComplete() >= 1 then
            local bp = u:GetBlueprint()
            local c = bp.CategoriesHash
            if c.MASSEXTRACTION then n.Estrattori = n.Estrattori + Costo(bp) end
            if InBase(brain, u:GetPosition()) then
                local classe = Memoria.ClasseDi(c)
                if classe == 'Difese' or classe == 'Contraerea' then
                    n[classe] = n[classe] + Costo(bp)
                elseif (classe == 'Terra' or classe == 'Mare' or classe == 'Aria') and not c.SCOUT then
                    local lato = c.ANTIAIR and 'UnitaAria' or 'UnitaTerra'
                    n[lato] = n[lato] + Costo(bp)
                end
            end
        end
    end
    return n
end

-- Che cosa si sa di quello che possono fare i nemici. La minaccia è del più forte, non la somma.
local function Guarda(brain, nemici)
    local p = brain.Pressione
    local quadro = brain.Memoria.Quadro
    local g = { Terra = 0, Aria = 0, Fisse = 0, Mobili = 0, Lontano = false, Medie = {} }
    for i = 1, table.getn(nemici) do
        local armata = nemici[i]
        local t = quadro.Nemici[armata]
        local media = Media(t)
        g.Medie[armata] = media
        local livello = p.Livelli[armata] or 0
        if t then
            -- gli sperimentali stanno a parte e non contano in Livello
            livello = math.max(livello, t.Livello, t.Sperimentali[1] and 4 or 0)
            g.Terra = math.max(g.Terra, Esercito(t, 'Terra', 'Fidata') + Esercito(t, 'Mare', 'Fidata')
                + t.IgnotiSuolo * media)
            g.Aria = math.max(g.Aria, Esercito(t, 'Aria', 'Fidata') + t.IgnotiAria * media)
            -- la massa intera e non quella fidata: gli edifici si ricordano per sempre e le unità sbiadiscono,
            -- e dopo ogni ricognizione i nemici sembrerebbero chiusi in difesa
            g.Fisse = g.Fisse + t.Difese.Massa + t.Contraerea.Massa
            g.Mobili = g.Mobili + Esercito(t, 'Terra', 'Massa') + Esercito(t, 'Aria', 'Massa')
                + Esercito(t, 'Mare', 'Massa') + (t.IgnotiSuolo + t.IgnotiAria) * media
        end
        p.Livelli[armata] = livello
        p.LivelliGuerra[armata] = math.max(p.LivelliGuerra[armata] or 0, t and t.LivelloGuerra or 0)
        if livello == 0 or livello >= 3 or (t and (t.Sperimentali[1] or t.Atomiche[1])) then
            g.Lontano = true
        end
    end
    return g
end

-- Raccoglie i nemici attivi e restituisce la massa di quelli vicini alla base
local function Vicini(brain, medie)
    -- senza l'analisi della mappa la memoria non gira, e i suoi appunti resterebbero attivi per sempre
    if not brain.Vista then return 0 end
    local x, z = brain:GetArmyStartPos()
    local raggio = Raggio(brain)
    local attivi, massa = {}, 0
    local ignoti, massaIgnoti = 0, 0
    local note = brain.Memoria.Note
    for i = 1, table.getn(note) do
        local nota = note[i]
        -- la memoria registra anche alleati e civili fino al suo giro: contano solo i nemici
        local media = medie[nota.Armata]
        if media and nota.Attivo and nota.Posizione and ATTACCANTI[nota.Classe]
            and not nota.Esploratore then
            table.insert(attivi, nota.Posizione)
            if VDist2(nota.Posizione[1], nota.Posizione[3], x, z) <= raggio + MARGINE_ATTACCO then
                if nota.Classe == 'Ignoto' then
                    ignoti = ignoti + 1
                    massaIgnoti = massaIgnoti + media
                else
                    massa = massa + nota.Massa
                end
            end
        end
    end
    brain.Pressione.Attivi = attivi
    -- un puntino solo sul radar può essere un esploratore: non è un attacco, per quanto pesi la media
    if ignoti > 1 then massa = massa + massaIgnoti end
    return massa
end

-- Coperto il lato scoperto solo a 1,2 volte il necessario, per non cambiare idea a ogni giro.
-- Scritto come forza * 5 < serve * 6 per non avere errori di arrotondamento sul confine.
local function Scoperto(prima, forza, serve)
    if prima then return forza * 5 < serve * 6 end
    return forza < serve
end

local function Copertura(brain, nostre, g)
    local p = brain.Pressione
    local coefficiente = brain.Profilo.Copertura
    local terra = math.max(nostre.Difese, nostre.UnitaTerra)
    local aria = math.max(nostre.Contraerea, nostre.UnitaAria)
    p.ScopertaTerra = terra == 0 or Scoperto(p.ScopertaTerra, terra, coefficiente * g.Terra)
    p.ScopertaAria = g.Aria > 0 and Scoperto(p.ScopertaAria, aria, coefficiente * g.Aria)
    p.Scoperta = p.ScopertaTerra or p.ScopertaAria
end

local function Attacco(brain, nostre, vicini)
    local p = brain.Pressione
    local tick = GetGameTick()
    local recente, restano = 0, {}
    for i = 1, table.getn(p.Recenti) do
        local perdita = p.Recenti[i]
        if tick - perdita.Tick < RECENTE then
            table.insert(restano, perdita)
            recente = recente + perdita.Massa
        end
    end
    p.Recenti = restano
    local forza = math.max(nostre.Difese + nostre.Contraerea, nostre.UnitaTerra + nostre.UnitaAria)
    local soglia = math.max(SOGLIA_MINIMA, QUOTA_SOGLIA * forza)

    if not p.Attacco then
        if vicini + recente >= soglia then
            -- le perdite che l'hanno fatto scattare fanno parte dell'attacco
            p.Attacco = { Dal = tick, Persa = recente }
            p.CalmoDal = false
            Diario.Scrivi(brain, 'pressione', string.format('attacco alla base: vicini=%.0f persa=%.0f forza=%.0f',
                vicini, recente, forza))
        end
    elseif vicini + recente < soglia / 2 then
        p.CalmoDal = p.CalmoDal or tick
        if tick - p.CalmoDal >= CALMA then
            p.UltimoAttacco = { Persa = p.Attacco.Persa, Durata = (tick - p.Attacco.Dal) / 10 }
            p.Attacco = false
            Diario.Scrivi(brain, 'pressione', string.format('attacco finito: durata=%.0f persa=%.0f',
                p.UltimoAttacco.Durata, p.UltimoAttacco.Persa))
        end
    else
        p.CalmoDal = false
    end
end

local function Spinta(p, nostre, g)
    local persa = math.max(p.PersaBase, p.Persa - p.Distrutta)
    local esercito = 0
    if p.Prodotta > 0 then
        esercito = Limita(persa / p.Prodotta)
    elseif persa > 0 then
        esercito = 1
    end
    local estrattori = 0
    if p.PersaEstrattori > 0 then
        estrattori = p.PersaEstrattori / (p.PersaEstrattori + nostre.Estrattori)
    end
    local chiusi = 0
    if g.Fisse + g.Mobili > 0 then
        chiusi = Limita((g.Fisse / (g.Fisse + g.Mobili) - 0.5) * 2)
    end
    p.Spinta = esercito - math.max(estrattori, chiusi)
end

local function Giro(brain)
    local p = brain.Pressione
    for i = 1, table.getn(TOTALI) do p[TOTALI[i]] = p[TOTALI[i]] * SFUMATURA end
    local distrutta = brain:GetArmyStat('Enemies_MassValue_Destroyed', 0).Value
    p.Distrutta = p.Distrutta + distrutta - p.Statistica
    p.Statistica = distrutta
    -- GetEconomyIncome è per tick
    p.Prodotta = p.Prodotta + brain:GetEconomyIncome('MASS') * DURATA_GIRO

    local nostre = Nostre(brain)
    local g = Guarda(brain, Nemici(brain))
    p.Lontano = g.Lontano
    p.MinacciaTerra, p.MinacciaAria = g.Terra, g.Aria
    Copertura(brain, nostre, g)
    Attacco(brain, nostre, Vicini(brain, g.Medie))
    Spinta(p, nostre, g)
end

local function Riferisci(brain)
    local p = brain.Pressione
    local scoperta = 'no'
    if p.ScopertaTerra and p.ScopertaAria then
        scoperta = 'tutto'
    elseif p.ScopertaTerra then
        scoperta = 'terra'
    elseif p.ScopertaAria then
        scoperta = 'aria'
    end
    Diario.Scrivi(brain, 'pressione', string.format(
        'spinta=%.2f persa=%.0f distrutta=%.0f prodotta=%.0f scoperta=%s attacco=%s lontano=%s',
        p.Spinta, p.Persa, p.Distrutta, p.Prodotta, scoperta,
        p.Attacco and 'si' or 'no', p.Lontano and 'si' or 'no'))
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

function Avvia(brain)
    brain:ForkThread(Ciclo)
end
