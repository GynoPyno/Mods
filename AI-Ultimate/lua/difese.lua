-- Quante difese servono, di che tipo, e le richieste a cantieri.lua: torrette, contraeree, scudi e il primo radar.
-- Qui non si danno ordini. Lo stato sta in `brain.Difese`.
-- Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Catalogo = import('/mods/AI-Ultimate/lua/catalogo.lua')
local Cantieri = import('/mods/AI-Ultimate/lua/cantieri.lua')
local Produzione = import('/mods/AI-Ultimate/lua/produzione.lua')
local Recupero = import('/mods/AI-Ultimate/lua/recupero.lua')
local Pressione = import('/mods/AI-Ultimate/lua/pressione.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_GIRO = 20
local OGNI_RIGA = 300
local RIFA_DOPO = 600

local MINIMO = 0.10 -- della massa spesa, metà per lato
local PEZZI_MINIMI = 2
local ESTRATTORI_MINIMO, ESTRATTORI_RADAR = 8, 4
-- Pezzi oltre i quali il minimo non ne chiede altri: quelli del livello più alto e, al T3, anche T2 fino a metà.
-- Quelli più vecchi non contano, o l'IA resterebbe al T3 con le difese del T1
local TETTO = { terra = 12, aria = 10 }
local INSIEME, INSIEME_MOLTE = 2, 4
local MOLTE = 4 -- se ne mancano tante, due alla volta restano sempre indietro
local SCUDO_OGNI = 5000 -- di massa di difese
local OLTRE_BASE = 16 -- base.lua mette torrette e contraeree fin qui oltre il suo raggio

local LATI = { 'terra', 'aria' }
local ELENCHI = { 'terra', 'aria', 'scudo', 'radar' }
local SCOPERTA = { terra = 'ScopertaTerra', aria = 'ScopertaAria' }
local MINACCIA = { terra = 'MinacciaTerra', aria = 'MinacciaAria' }
local DIFESA = { torretta = true, contraerea = true }

local function Viva(u) return not (u:BeenDestroyed() or u.Dead) end
local function Finita(u) return u:GetFractionComplete() >= 1 end
local function Intero(x) return math.floor(x + 0.5) end

local function Info(brain, id)
    local info = brain.Difese.Info[id]
    if not info then
        local bp = __blueprints[id]
        local terra, aria = Catalogo.Colpisce(bp)
        info = {
            Ruolo = Catalogo.Ruolo(bp), Terra = terra, Aria = aria, Livello = Produzione.Livello(id),
            Massa = bp.Economy and bp.Economy.BuildCostMass or 0,
        }
        brain.Difese.Info[id] = info
    end
    return info
end

local function Colpisce(info, lato)
    if lato == 'terra' then return info.Terra end
    return info.Aria
end

------------------------------------------------------------------------------------------------
-- Che cosa sappiamo costruire

-- Dai blueprint, una volta: con le mod sono migliaia
local function Candidati()
    local lista = {}
    for id, bp in __blueprints do
        local c = type(id) == 'string' and bp.CategoriesHash
        if c and c.STRUCTURE and not (c.EXPERIMENTAL or c.WALL) and bp.Physics and bp.Economy
            and bp.Economy.BuildCostMass and bp.Economy.BuildTime then
            local ruolo = Catalogo.Ruolo(bp)
            if (DIFESA[ruolo] or ruolo == 'scudo' or ruolo == 'radar') and Catalogo.SuTerra(Catalogo.Strati(bp)) then
                table.insert(lista, id)
            end
        end
    end
    table.sort(lista) -- l'ordine di __blueprints cambia da un PC all'altro
    return lista
end

-- Si rifà quando cambia l'insieme dei tipi di mani. Comandante e subcomandanti contano uno per uno: un potenziamento
-- cambia quello che sanno fare, e mentre lo fanno escono dalle mani di cantieri.
local function Aggiorna(brain)
    local D = brain.Difese
    local mani, tipi, visti, uno = brain.Cantieri.Mani, {}, {}, {}
    for i = 1, table.getn(mani) do
        local m = mani[i]
        if Viva(m.Unita) then
            local tipo = m.PerSe and m.UnitId .. '/' .. m.Unita.EntityId or m.UnitId
            if not visti[tipo] then
                visti[tipo] = true
                table.insert(tipi, tipo)
                table.insert(uno, m.Unita)
            end
        end
    end
    table.sort(tipi)
    local firma = table.concat(tipi, ' ')
    if firma == D.Firma then return end
    D.Firma, D.Prossimo = firma, {}
    D.Candidati = D.Candidati or Candidati()
    D.Elenchi = { terra = {}, aria = {}, scudo = {}, radar = {} }
    for i = 1, table.getn(D.Candidati) do
        local id = D.Candidati[i]
        for j = 1, table.getn(uno) do
            if uno[j]:CanBuild(id) then
                local info = Info(brain, id)
                if DIFESA[info.Ruolo] then
                    if info.Terra then table.insert(D.Elenchi.terra, id) end
                    if info.Aria then table.insert(D.Elenchi.aria, id) end
                else
                    table.insert(D.Elenchi[info.Ruolo], id)
                end
                break
            end
        end
    end
end

local function DiLivello(brain, lista, livello)
    local scelti = {}
    for i = 1, table.getn(lista) do
        if Info(brain, lista[i]).Livello == livello then table.insert(scelti, lista[i]) end
    end
    return scelti
end

-- Il meno caro, a parità il primo per Id (la lista è ordinata)
local function MenoCaro(brain, lista)
    local scelto = nil
    for i = 1, table.getn(lista) do
        if not scelto or Info(brain, lista[i]).Massa < Info(brain, scelto).Massa then scelto = lista[i] end
    end
    return scelto
end

local function Alto(brain, lista)
    local alto = 0
    for i = 1, table.getn(lista) do alto = math.max(alto, Info(brain, lista[i]).Livello) end
    return alto
end

-- La torretta o la contraerea da costruire per quel lato, o nil. `soloAlto`: di quelle del livello sotto ce n'è abbastanza
function Scegli(brain, lato, soloAlto)
    Aggiorna(brain)
    local tutte = brain.Difese.Elenchi[lato]
    local alto = Alto(brain, tutte)
    if alto == 0 then return nil end
    local lista = DiLivello(brain, tutte, alto)
    if alto == 3 and not soloAlto then
        local sotto = DiLivello(brain, tutte, 2)
        if sotto[1] and Random(1, 2) == 1 then lista = sotto end
    end
    local minimo = Info(brain, MenoCaro(brain, lista)).Massa
    local scelti = {}
    for i = 1, table.getn(lista) do
        if Info(brain, lista[i]).Massa <= 2 * minimo then table.insert(scelti, lista[i]) end
    end
    return scelti[Random(1, table.getn(scelti))]
end

local function Scudo(brain)
    local tutti = brain.Difese.Elenchi.scudo
    local due, tre = DiLivello(brain, tutti, 2), DiLivello(brain, tutti, 3)
    if tre[1] and (not due[1] or Random(1, 2) == 1) then return MenoCaro(brain, tre) end
    return MenoCaro(brain, due)
end

local function Radar(brain) return MenoCaro(brain, brain.Difese.Elenchi.radar) end

------------------------------------------------------------------------------------------------
-- Che cosa c'è

local function Vuoto() return { Massa = 0, Pezzi = 0, Alti = 0, Sotto = 0, Finiti = 0, Tutti = 0 } end

-- Somma (o toglie, con segno -1) un pezzo ai lati che colpisce
local function Conta(g, info, segno)
    for i = 1, table.getn(LATI) do
        local lato = LATI[i]
        if Colpisce(info, lato) then
            local l = g[lato]
            l.Massa = l.Massa + segno * info.Massa
            l.Pezzi = l.Pezzi + segno
            if info.Livello >= g.Alto[lato] then
                l.Alti = l.Alti + segno
            elseif g.Alto[lato] == 3 and info.Livello == 2 then
                l.Sotto = l.Sotto + segno
            end
        end
    end
end

-- Quello che è vivo e quello che recupero.lua sta chiedendo, da una sola lista di strutture
local function Guarda(brain)
    local D = brain.Difese
    local g = {
        terra = Vuoto(), aria = Vuoto(), Alto = {}, Totale = 0, Estrattori = 0, Generatore = false,
        scudo = 0, ScudiFiniti = 0, radar = 0,
    }
    for i = 1, table.getn(LATI) do g.Alto[LATI[i]] = Alto(brain, D.Elenchi[LATI[i]]) end
    -- la base cresce oltre il raggio di Pressione.InBase: contando solo lì, quello messo più fuori si richiederebbe
    -- all'infinito
    local x, z = brain:GetArmyStartPos()
    local raggio = math.max(Pressione.RAGGIO_BASE, (brain.Base.Raggio or 0) + OLTRE_BASE)
    local strutture = brain:GetListOfUnits(categories.STRUCTURE, false)
    for i = 1, table.getn(strutture) do
        local u = strutture[i]
        if Viva(u) then
            local finita = Finita(u)
            local origine = not finita and u.originalBuilder
            -- quella nuova di un potenziamento sta sopra la vecchia: non è una in più
            if not (origine and Viva(origine) and origine:IsUnitState('Upgrading')) then
                local info = Info(brain, u:GetUnitId())
                local ruolo = info.Ruolo
                if finita then
                    if ruolo == 'estrattore' then
                        g.Estrattori = g.Estrattori + 1
                    elseif (ruolo == 'energia' or ruolo == 'idrocarburi') and info.Livello >= 2 then
                        g.Generatore = true
                    end
                end
                local p = u:GetPosition()
                if (DIFESA[ruolo] or ruolo == 'scudo' or ruolo == 'radar') and VDist2(p[1], p[3], x, z) <= raggio then
                    if DIFESA[ruolo] then
                        Conta(g, info, 1)
                        if info.Terra or info.Aria then g.Totale = g.Totale + info.Massa end
                        for j = 1, table.getn(LATI) do
                            if Colpisce(info, LATI[j]) then
                                local l = g[LATI[j]]
                                l.Tutti = l.Tutti + 1
                                if finita then l.Finiti = l.Finiti + 1 end
                            end
                        end
                    else
                        g[ruolo] = g[ruolo] + 1
                        if ruolo == 'scudo' and finita then g.ScudiFiniti = g.ScudiFiniti + 1 end
                    end
                end
            end
        end
    end
    for _, ruolo in { 'torretta', 'contraerea' } do
        local _, _, ids = Recupero.InAttesaDi(brain, ruolo)
        for i = 1, table.getn(ids) do
            local info = Info(brain, ids[i])
            Conta(g, info, 1)
            if info.Terra or info.Aria then g.Totale = g.Totale + info.Massa end
        end
    end
    g.scudo = g.scudo + Recupero.InAttesaDi(brain, 'scudo')
    g.radar = g.radar + Recupero.InAttesaDi(brain, 'radar')
    return g
end

------------------------------------------------------------------------------------------------
-- Quanto serve

-- Quello che si vede, per lato, e la parte che ne sta nel limite
local function Visto(brain, speso)
    local visto, parte = {}, {}
    for i = 1, table.getn(LATI) do
        visto[LATI[i]] = brain.Profilo.Copertura * brain.Pressione[MINACCIA[LATI[i]]]
    end
    local limite = Produzione.Parti(brain).difese / 100 * (100 - brain.Profilo.Economia) / 100 * speso
    local somma = visto.terra + visto.aria
    for i = 1, table.getn(LATI) do
        local lato = LATI[i]
        parte[lato] = somma > limite and visto[lato] * limite / somma or visto[lato]
    end
    return visto, parte, limite
end

local function MetaSotto(g, lato) return g[lato].Sotto >= TETTO[lato] / 2 end

-- Il tetto ferma solo il minimo: arrivati lì non ne chiede altre, ma quello che si vede sì
local function Serve(c, g, lato)
    local minimo = c.Minimo
    if g[lato].Alti + math.min(g[lato].Sotto, TETTO[lato] / 2) >= TETTO[lato] then minimo = math.min(minimo, g[lato].Massa) end
    return math.max(minimo, c.Parte[lato])
end

local function Manca(brain, c, g, lato, costo)
    if brain.Difese.Otto and g[lato].Pezzi < PEZZI_MINIMI then return true end
    return Serve(c, g, lato) - g[lato].Massa >= costo / 2
end

local function ServeAQualcuno(brain, c, g, info)
    for i = 1, table.getn(LATI) do
        if Colpisce(info, LATI[i]) and Manca(brain, c, g, LATI[i], info.Massa) then return true end
    end
    return false
end

------------------------------------------------------------------------------------------------
-- Le richieste

-- Il cantiere appena aperto, che cantieri.lua non ha ancora riconosciuto: contato anche come richiesta, farebbe
-- sembrare di troppo le altre
local function Aperto(l)
    for i = 1, table.getn(l.Mani) do
        local u = l.Mani[i].Unita
        local f = Viva(u) and u:GetFocusUnit()
        if f and Viva(f) and f:GetUnitId() == l.Blueprint then return true end
    end
    return false
end

-- 'nata' se l'edificio c'è già, 'presa' se ha una mano, 'libera'
local function Stato(brain, r)
    local lavori = brain.Cantieri.Lavori
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        if l.Chiave == r.Chiave then
            if l.Bersaglio and Viva(l.Bersaglio) or not l.Bersaglio and Aperto(l) then return 'nata' end
            if l.Mani[1] or l.Stato == 'sospeso' then return 'presa' end
        end
    end
    return 'libera'
end

local function Nuova(brain, tipo, id)
    local D = brain.Difese
    D.Numero = D.Numero + 1
    local prefisso = (tipo == 'terra' or tipo == 'aria') and 'difesa:' or ''
    local r = {
        Per = tipo, Chiave = prefisso .. tipo .. ':' .. D.Numero, Blueprint = id,
        Voce = tipo == 'radar' and 'Fabbriche' or 'Difese', Lato = 'militare', Creata = GetGameTick(), Presa = GetGameTick(), Stato = 'libera',
    }
    table.insert(D.Richieste, r)
    return r
end

local function Chiede(brain, r, serve, abbiamo, visto)
    Diario.Scrivi(brain, 'difese', string.format('chiede cosa=%s lato=%s chiave=%s serve=%d abbiamo=%d visto=%d',
        r.Blueprint, r.Per, r.Chiave, Intero(serve), Intero(abbiamo), Intero(visto)))
end

-- Toglie le richieste fatte e segna quelle con una mano o un cantiere
local function Rivedi(brain)
    local D = brain.Difese
    local tick = GetGameTick()
    for i = table.getn(D.Richieste), 1, -1 do
        local r = D.Richieste[i]
        if brain.Cantieri.Soddisfatte[r.Chiave] then
            table.remove(D.Richieste, i)
        else
            r.Stato = Stato(brain, r)
            if r.Stato ~= 'libera' then
                r.Presa = tick
                -- la prima volta: questo pezzo prende il posto di uno perso che adesso non si rifà
                if not r.Sostituisce then
                    r.Sostituisce = true
                    Recupero.Sostituita(brain, Info(brain, r.Blueprint).Ruolo, r.Creata)
                end
            end
        end
    end
end

local function Togli(brain, r)
    local D = brain.Difese
    for i = table.getn(D.Richieste), 1, -1 do
        if D.Richieste[i] == r then table.remove(D.Richieste, i) end
    end
    D.Prossimo[r.Per] = nil
end

local function Vecchia(r) return GetGameTick() - r.Presa >= RIFA_DOPO end

local function Aperte(brain, tipo)
    local quante = 0
    local richieste = brain.Difese.Richieste
    for i = 1, table.getn(richieste) do
        if richieste[i].Per == tipo then quante = quante + 1 end
    end
    return quante
end

-- Il lato a cui manca la parte più grande di quello che serve viene prima
local function PerScoperto(c, g)
    local quota = {}
    for i = 1, table.getn(LATI) do
        local lato = LATI[i]
        local serve = Serve(c, g, lato)
        quota[lato] = serve > 0 and (serve - g[lato].Massa) / serve or 0
    end
    if quota.aria > quota.terra then return { 'aria', 'terra' } end
    return LATI
end

local function Difendi(brain, c, g, no)
    local D = brain.Difese
    local ordine = PerScoperto(c, g)
    -- prima si contano quelle con una mano, poi di quelle libere resta solo chi servirebbe ancora adesso
    local libere = {}
    for i = 1, table.getn(D.Richieste) do
        local r = D.Richieste[i]
        if (r.Per == 'terra' or r.Per == 'aria') and r.Stato ~= 'nata' then
            Conta(g, Info(brain, r.Blueprint), 1)
            if r.Stato == 'libera' then table.insert(libere, r) end
        end
    end
    for i = table.getn(libere), 1, -1 do
        local r = libere[i]
        local info = Info(brain, r.Blueprint)
        Conta(g, info, -1)
        if Vecchia(r) or not ServeAQualcuno(brain, c, g, info) then
            Togli(brain, r)
        else
            Conta(g, info, 1)
        end
    end

    for i = 1, table.getn(ordine) do
        local lato = ordine[i]
        local fretta = brain.Pressione[SCOPERTA[lato]] or brain.Pressione.Attacco
        local mancano = Serve(c, g, lato) - g[lato].Massa
        while Aperte(brain, lato) < INSIEME_MOLTE do
            local id = D.Prossimo[lato]
            if id and MetaSotto(g, lato) and Info(brain, id).Livello < g.Alto[lato] then id = nil end
            id = id or Scegli(brain, lato, MetaSotto(g, lato))
            D.Prossimo[lato] = id
            if not id then
                if D.Otto and g[lato].Pezzi < PEZZI_MINIMI or c.Parte[lato] > g[lato].Massa then no[lato] = true end
                break
            end
            local info = Info(brain, id)
            if Aperte(brain, lato) >= INSIEME and not (fretta or mancano >= MOLTE * info.Massa) then break end
            if not Manca(brain, c, g, lato, info.Massa) then break end
            local r = Nuova(brain, lato, id)
            D.Prossimo[lato] = nil
            Chiede(brain, r, Serve(c, g, lato), c.Abbiamo[lato], c.Visto[lato])
            Conta(g, info, 1)
        end
    end
    return ordine
end

-- Quanti scudi o radar ci sono, contando le richieste di qui non ancora nate
local function Quanti(brain, tipo, presenti)
    local richieste = brain.Difese.Richieste
    for i = 1, table.getn(richieste) do
        if richieste[i].Per == tipo and richieste[i].Stato ~= 'nata' then presenti = presenti + 1 end
    end
    return presenti
end

-- Scudi e radar: ne servono `voluti`, se ne chiede uno alla volta
local function Singoli(brain, tipo, presenti, voluti, scelta, no, serve, abbiamo, visto)
    local richieste = brain.Difese.Richieste
    local totale = Quanti(brain, tipo, presenti)
    for i = table.getn(richieste), 1, -1 do
        local r = richieste[i]
        if r.Per == tipo and r.Stato == 'libera' and (totale > voluti or Vecchia(r)) then
            Togli(brain, r)
            totale = totale - 1
        end
    end
    if totale >= voluti or Aperte(brain, tipo) > 0 then return end
    local id = scelta(brain)
    if not id then
        no[tipo] = true
        return
    end
    Chiede(brain, Nuova(brain, tipo, id), serve, abbiamo, visto)
end

-- Radar, primo scudo, il lato più scoperto, l'altro, gli altri scudi
local function Elenco(brain, ordine, haScudo)
    local gruppi = haScudo and { 'radar', ordine[1], ordine[2], 'scudo' } or { 'radar', 'scudo', ordine[1], ordine[2] }
    local richieste = brain.Difese.Richieste
    local lista = {}
    for i = 1, table.getn(gruppi) do
        for j = 1, table.getn(richieste) do
            if richieste[j].Per == gruppi[i] then table.insert(lista, richieste[j]) end
        end
    end
    Cantieri.Elenco(brain, 'difese', lista)
end

------------------------------------------------------------------------------------------------

local function Riferisci(brain)
    local s = brain.Difese.Stato
    local t, a = s.terra, s.aria
    Diario.Scrivi(brain, 'difese', string.format(
        'terra=%d/%d massa=%d/%d aria=%d/%d massa=%d/%d scudi=%d/%d radar=%d speso=%d limite=%d no=%s',
        t.Finiti, t.Tutti, Intero(t.Massa), Intero(t.Serve), a.Finiti, a.Tutti, Intero(a.Massa), Intero(a.Serve),
        s.ScudiFiniti, s.Scudi, s.Radar, Intero(s.Speso), Intero(s.Limite), s.No))
end

local function Giro(brain)
    local D = brain.Difese
    local inizio = GetSystemTimeSecondsOnlyForProfileUse()
    Aggiorna(brain)
    Rivedi(brain)
    local g = Guarda(brain)
    D.Quattro = D.Quattro or g.Estrattori >= ESTRATTORI_RADAR
    D.Otto = D.Otto or g.Estrattori >= ESTRATTORI_MINIMO

    local speso = brain:GetArmyStat('Economy_TotalConsumed_Mass', 0).Value
    local c = { Minimo = D.Otto and speso * MINIMO / 2 or 0, Abbiamo = {} }
    local limite
    c.Visto, c.Parte, limite = Visto(brain, speso)
    local stato = { Totale = g.Totale, Speso = speso, Limite = limite }
    for i = 1, table.getn(LATI) do
        local lato = LATI[i]
        local l = g[lato]
        c.Abbiamo[lato] = l.Massa
        stato[lato] = { Massa = l.Massa, Finiti = l.Finiti, Tutti = l.Tutti }
    end

    local no = {}
    local ordine = Difendi(brain, c, g, no)
    for i = 1, table.getn(LATI) do stato[LATI[i]].Serve = Serve(c, g, LATI[i]) end
    local serve = stato.terra.Serve + stato.aria.Serve
    local visto = c.Visto.terra + c.Visto.aria

    -- il primo aspetta un generatore di livello 2; gli altri vengono dopo di lui
    local voluti = (g.Generatore or g.scudo > 0) and 1 + math.floor(serve / SCUDO_OGNI) or 0
    Singoli(brain, 'scudo', g.scudo, voluti, Scudo, no, serve, g.Totale, visto)
    Singoli(brain, 'radar', g.radar, D.Quattro and 1 or 0, Radar, no, serve, g.Totale, visto)
    Elenco(brain, ordine, g.scudo > 0)

    stato.Scudi, stato.ScudiFiniti, stato.Radar = g.scudo, g.ScudiFiniti, g.radar
    local nomi = {}
    for i = 1, table.getn(ELENCHI) do
        if no[ELENCHI[i]] then table.insert(nomi, ELENCHI[i]) end
    end
    stato.No = nomi[1] and table.concat(nomi, ',') or '-'
    D.Stato = stato
    if GetGameTick() >= D.ProssimaRiga then
        D.ProssimaRiga = D.ProssimaRiga + OGNI_RIGA
        Riferisci(brain)
    end
    D.Millisecondi = math.max(D.Millisecondi, (GetSystemTimeSecondsOnlyForProfileUse() - inizio) * 1000)
end

local function Ciclo(brain)
    while true do
        Giro(brain)
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(DURATA_GIRO + 1)
    end
end

function Crea(brain)
    brain.Difese = {
        Info = {}, -- [UnitId] = { Ruolo, Terra, Aria, Livello, Massa }
        Candidati = nil, -- gli edifici dei blueprint che potrebbero servire, una volta
        Firma = nil, -- i tipi di mani per cui valgono gli elenchi
        Elenchi = { terra = {}, aria = {}, scudo = {}, radar = {} },
        Prossimo = {}, -- [lato] = il pezzo già sorteggiato: risorteggiarlo a ogni giro favorirebbe i meno cari
        Richieste = {}, -- { Per, Chiave, Blueprint, Voce, Lato, Creata, Presa, Stato, Sostituisce }
        Numero = 0,
        Quattro = false, Otto = false, -- estrattori finiti insieme almeno una volta
        Stato = nil, -- i numeri dell'ultimo giro
        ProssimaRiga = OGNI_RIGA,
        Millisecondi = 0, -- del giro più lento
    }
end

function Avvia(brain)
    brain:ForkThread(Ciclo)
end
