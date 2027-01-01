-- Quante difese servono, di che tipo, e le richieste a cantieri.lua: torrette, contraeree, scudi, il primo radar, le
-- mini cittadelle (schemi in cittadelle.lua, posto da base.lua) e le difese grosse.
-- Qui non si danno ordini. Lo stato sta in `brain.Difese`.
-- Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Catalogo = import('/mods/AI-Ultimate/lua/catalogo.lua')
local Cantieri = import('/mods/AI-Ultimate/lua/cantieri.lua')
local Produzione = import('/mods/AI-Ultimate/lua/produzione.lua')
local Recupero = import('/mods/AI-Ultimate/lua/recupero.lua')
local Pressione = import('/mods/AI-Ultimate/lua/pressione.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')
local Base = import('/mods/AI-Ultimate/lua/base.lua')
local Pianta = import('/mods/AI-Ultimate/lua/pianta.lua')
local Cittadelle = import('/mods/AI-Ultimate/lua/cittadelle.lua')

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
local GROSSA = 2500 -- di massa, da qui in su una difesa è "grossa"
local INSIEME_CITTADELLA = 4
local SENZA_POSTO = 1200 -- prima di riprovare lo stesso schema
local PEZZO_PERSO, MURI_PERSI = 1200, 600
-- Lo scudo davanti, poi dal centro verso fuori torrette e contraeree; i muretti per ultimi
local ORDINE_PEZZI = { scudo = 1, torretta = 2, contraerea = 3, muro = 5 }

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

-- In quale elenco sta un edificio che sappiamo fare, o niente
local function Sistema(brain, id)
    local E = brain.Difese.Elenchi
    local bp = __blueprints[id]
    local c = bp.CategoriesHash
    if c.WALL then
        table.insert(E.muro, id)
        return
    end
    local info = Info(brain, id)
    if DIFESA[info.Ruolo] then
        -- grosse solo torrette e contraeree: le altre Guarda non le conta, e si chiederebbero all'infinito.
        -- Le categorie non dicono quali sono: alcune delle mod sono TECH2, altre EXPERIMENTAL
        if info.Massa >= GROSSA then
            if info.Terra then table.insert(E.grosse.terra, id) end
            if info.Aria then table.insert(E.grosse.aria, id) end
        end
        if not c.EXPERIMENTAL then
            if info.Terra then table.insert(E.terra, id) end
            if info.Aria then table.insert(E.aria, id) end
        end
    -- l'artiglieria di ruolo comprende i lanciamissili tattici: qui serve il cannone
    elseif not c.EXPERIMENTAL and (info.Ruolo ~= 'artiglieria' or c.ARTILLERY) then
        table.insert(E[info.Ruolo], id)
    end
end

-- Dai blueprint, una volta: con le mod sono migliaia
local function Candidati()
    local lista = {}
    for id, bp in __blueprints do
        local c = type(id) == 'string' and bp.CategoriesHash
        if c and c.STRUCTURE and bp.Physics and bp.Economy and bp.Economy.BuildCostMass and bp.Economy.BuildTime then
            local ruolo = Catalogo.Ruolo(bp)
            if (c.WALL or DIFESA[ruolo] or ruolo == 'scudo' or ruolo == 'radar' or ruolo == 'antimissile'
                or ruolo == 'artiglieria') and Catalogo.SuTerra(Catalogo.Strati(bp)) then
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
    D.Elenchi = {
        terra = {}, aria = {}, scudo = {}, radar = {},
        antimissile = {}, artiglieria = {}, muro = {}, grosse = { terra = {}, aria = {} },
    }
    for i = 1, table.getn(D.Candidati) do
        local id = D.Candidati[i]
        for j = 1, table.getn(uno) do
            if uno[j]:CanBuild(id) then
                Sistema(brain, id)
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

-- A sorte fra quelli che costano al massimo il doppio del meno caro
local function FraSimili(brain, lista)
    if not lista[1] then return nil end
    local minimo = Info(brain, MenoCaro(brain, lista)).Massa
    local scelti = {}
    for i = 1, table.getn(lista) do
        if Info(brain, lista[i]).Massa <= 2 * minimo then table.insert(scelti, lista[i]) end
    end
    return scelti[Random(1, table.getn(scelti))]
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
    return FraSimili(brain, lista)
end

-- Le grosse di quel lato: almeno il doppio abbondante della meno cara del livello più alto che sappiamo fare
local function Grosse(brain, lato)
    local E = brain.Difese.Elenchi
    local piccola = MenoCaro(brain, DiLivello(brain, E[lato], Alto(brain, E[lato])))
    local lista = {}
    if not piccola then return lista end
    for i = 1, table.getn(E.grosse[lato]) do
        local id = E.grosse[lato][i]
        if Info(brain, id).Massa > 2 * Info(brain, piccola).Massa then table.insert(lista, id) end
    end
    return lista
end

-- L'ID per un pezzo di cittadella, o nil: la gonna non supera quella disegnata
function PerCittadella(brain, ruolo, livello, gonna, grossaInCorso)
    local E = brain.Difese.Elenchi
    local tutti = E[ruolo]
    if ruolo == 'torretta' then
        tutti = E.terra
    elseif ruolo == 'contraerea' then
        tutti = E.aria
    elseif ruolo == 'grossa' then
        tutti = not grossaInCorso and Grosse(brain, 'terra') or {}
    end
    local lista = {}
    for i = 1, table.getn(tutti) do
        local id = tutti[i]
        local info, f = Info(brain, id), Pianta.Forma(id)
        if f.LatoX <= gonna and f.LatoZ <= gonna and (ruolo == 'muro' or ruolo == 'grossa'
            or (info.Livello == livello and info.Ruolo == ruolo)) then
            table.insert(lista, id)
        end
    end
    if ruolo == 'torretta' or ruolo == 'contraerea' then return FraSimili(brain, lista) end
    return MenoCaro(brain, lista)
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

-- Il pezzo scudo di una cittadella che sta in quel punto, o nil
local function ScudoDiCittadella(D, p)
    for i = 1, table.getn(D.Cittadelle) do
        local pezzi = D.Cittadelle[i].Pezzi
        for j = 1, table.getn(pezzi) do
            local q = pezzi[j]
            if q.Ruolo == 'scudo' and VDist2(p[1], p[3], q.Punto[1], q.Punto[3]) < 1 then return q end
        end
    end
    return nil
end

-- Gli scudi di cittadella già fatti che adesso non ci sono: recupero.lua li chiede, e non sono scudi della base
local function ScudiPersi(D, presenti)
    local persi = 0
    for i = 1, table.getn(D.Cittadelle) do
        local pezzi = D.Cittadelle[i].Pezzi
        for j = 1, table.getn(pezzi) do
            local q = pezzi[j]
            if q.Ruolo == 'scudo' and q.Fatto and not presenti[q] then persi = persi + 1 end
        end
    end
    return persi
end

-- Quello che è vivo e quello che recupero.lua sta chiedendo, da una sola lista di strutture
local function Guarda(brain)
    local D = brain.Difese
    local g = {
        terra = Vuoto(), aria = Vuoto(), Alto = {}, Totale = 0, Estrattori = 0, Generatore = false,
        scudo = 0, ScudiFiniti = 0, radar = 0, Grossa = false,
    }
    local scudiCittadella = {}
    for i = 1, table.getn(LATI) do g.Alto[LATI[i]] = Alto(brain, D.Elenchi[LATI[i]]) end
    local x, z = brain:GetArmyStartPos()
    local raggio = Pressione.Raggio(brain)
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
                    local diCittadella = ruolo == 'scudo' and ScudoDiCittadella(D, p)
                    if diCittadella then
                        scudiCittadella[diCittadella] = true
                    elseif DIFESA[ruolo] then
                        if not finita and info.Massa >= GROSSA then g.Grossa = true end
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
    g.scudo = g.scudo - math.min(ScudiPersi(D, scudiCittadella), (Recupero.InAttesaDi(brain, 'scudo')))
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
            if r.Pezzo then r.Pezzo.Fatto, r.Pezzo.Richiesta, D.Corso.Progresso = true, nil, tick end
        else
            r.Stato = Stato(brain, r)
            if r.Stato ~= 'libera' then
                r.Presa = tick
                -- la prima volta: questo pezzo prende il posto di uno perso che adesso non si rifà
                -- un pezzo di cittadella non prende il posto di una difesa persa
                if not (r.Sostituisce or r.Pezzo) then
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

------------------------------------------------------------------------------------------------
-- La cittadella in corso, una alla volta: D.Corso, da 'cerca' (il posto) a 'in corso' a 'finita' (restano i muretti)

-- Il baricentro dei generatori di livello più alto, o nil
local function Generatori(brain)
    local alto, quanti, x, z = 0, 0, 0, 0
    local strutture = brain:GetListOfUnits(categories.STRUCTURE * categories.ENERGYPRODUCTION, false)
    for i = 1, table.getn(strutture) do
        local u = strutture[i]
        if Viva(u) and Finita(u) then
            local info = Info(brain, u:GetUnitId())
            if info.Ruolo == 'energia' then
                if info.Livello > alto then alto, quanti, x, z = info.Livello, 0, 0, 0 end
                if info.Livello == alto then
                    local p = u:GetPosition()
                    quanti, x, z = quanti + 1, x + p[1], z + p[3]
                end
            end
        end
    end
    if quanti == 0 then return nil end
    return { x / quanti, GetSurfaceHeight(x / quanti, z / quanti), z / quanti }
end

local function GrossaInCorso(brain, g)
    if g.Grossa then return true end
    local D = brain.Difese
    for i = 1, table.getn(D.Richieste) do
        if D.Richieste[i].Grossa then return true end
    end
    local pezzi = D.Corso and D.Corso.Pezzi or {}
    for i = 1, table.getn(pezzi) do
        if pezzi[i].Ruolo == 'grossa' and not (pezzi[i].Fatto or pezzi[i].Lasciato) then return true end
    end
    return false
end

-- Il sorteggio si fa una volta per ogni richiesta che sta per nascere: vero se al suo posto parte una cittadella
local function Comincia(brain, c, g, lato)
    local D = brain.Difese
    if D.Sorteggiata[lato] or D.Corso or brain.Pressione.Attacco or not brain.Base.Pianta then return false end
    D.Sorteggiata[lato] = true
    if Random(1, 4) ~= 1 then return false end
    local grossa = GrossaInCorso(brain, g)
    local function Scelta(ruolo, livello, gonna) return PerCittadella(brain, ruolo, livello, gonna, grossa) end
    local tick = GetGameTick()
    local serve = Serve(c, g, 'terra') + Serve(c, g, 'aria')
    local scelta = Cittadelle.Scegli(lato, Scelta, {
        Scudo = g.ScudiFiniti > 0, Ultima = D.Ultima, Tetto = math.max(c.Limite, serve) - g.Totale,
        Esclusa = function(nome) return D.Senza[nome] ~= nil and tick < D.Senza[nome] end,
    })
    if not scelta then return false end
    D.NumeroCittadella = D.NumeroCittadella + 1
    local fatte = {}
    for i = 1, table.getn(D.Cittadelle) do fatte[i] = D.Cittadelle[i].Centro end
    scelta.Chiave, scelta.Stato = 'cittadella:' .. D.NumeroCittadella, 'cerca'
    scelta.Opzioni = { Vicino = scelta.Nome == 'nido' and Generatori(brain) or nil, Fatte = fatte }
    D.Corso = scelta
    return true
end

local function PerPezzo(a, b)
    if a.Gruppo ~= b.Gruppo then return a.Gruppo < b.Gruppo end
    if a.Distanza ~= b.Distanza then return a.Distanza < b.Distanza end
    return a.N < b.N
end

-- Il posto c'è: la cittadella entra nello stato e da qui conta per intero
local function Trovata(brain, corso, punti)
    local D = brain.Difese
    local centro, pezzi, massa = punti.Centro, {}, 0
    for i = 1, table.getn(corso.Pezzi) do
        local p, punto = corso.Pezzi[i], punti[i]
        if punto then
            table.insert(pezzi, {
                N = i, Id = p.Id, Ruolo = p.Ruolo, Punto = punto, Fatto = false, Lasciato = false,
                Gruppo = ORDINE_PEZZI[p.Ruolo] or 4, Distanza = VDist2(punto[1], punto[3], centro[1], centro[2]),
            })
            massa = massa + Info(brain, p.Id).Massa
        end
    end
    table.sort(pezzi, PerPezzo)
    corso.Pezzi, corso.Centro, corso.Giro, corso.Stato = pezzi, centro, punti.Giro, 'in corso'
    corso.Inizio, corso.Progresso, corso.Opzioni = GetGameTick(), GetGameTick(), nil
    table.insert(D.Cittadelle, corso)
    D.Ultima, D.Sorteggiata[corso.Lato] = corso.Nome, nil
    Diario.Scrivi(brain, 'difese', string.format('cittadella cosa=%s chiave=%s x=%d z=%d giro=%d pezzi=%d massa=%d',
        corso.Nome, corso.Chiave, centro[1], centro[2], punti.Giro * 90, table.getn(pezzi), Intero(massa)))
end

local function Cerca(brain)
    local D = brain.Difese
    local corso = D.Corso
    local punti, motivo = Base.Blocco(brain, corso.Chiave, corso.Pezzi, corso.Opzioni)
    if punti then
        Trovata(brain, corso, punti)
    elseif motivo ~= 'in calcolo' then
        Diario.Scrivi(brain, 'difese', 'cittadella senza posto cosa=' .. corso.Nome)
        D.Senza[corso.Nome] = GetGameTick() + SENZA_POSTO
        Base.LiberaBlocco(brain, corso.Chiave)
        D.Corso = nil
    end
end

-- La richiesta di un pezzo si toglie e il pezzo torna fra quelli da chiedere
local function Ritira(brain, p)
    Togli(brain, p.Richiesta)
    p.Richiesta = nil
end

-- Lascia perdere i pezzi che non si riesce a fare; di muretti sotto attacco non se ne chiedono
local function Scarta(brain, corso)
    local tick = GetGameTick()
    local pezzi = corso.Pezzi
    for i = 1, table.getn(pezzi) do
        local r = pezzi[i].Richiesta
        if r and r.Stato == 'nata' then corso.Progresso = tick end
    end
    for i = 1, table.getn(pezzi) do
        local p = pezzi[i]
        local r = p.Richiesta
        if r and r.Stato ~= 'nata' and tick - math.max(r.Creata, corso.Progresso) >= PEZZO_PERSO then
            p.Lasciato = true
            Ritira(brain, p)
        elseif r and r.Stato == 'libera' and p.Ruolo == 'muro' and brain.Pressione.Attacco then
            Ritira(brain, p)
        end
    end
end

-- Quanti pezzi mancano ancora: i muretti o tutti gli altri
local function Mancanti(corso, muri)
    local quanti = 0
    for i = 1, table.getn(corso.Pezzi) do
        local p = corso.Pezzi[i]
        if (p.Ruolo == 'muro') == muri and not (p.Fatto or p.Lasciato) then quanti = quanti + 1 end
    end
    return quanti
end

local function Chiedi(brain, corso)
    local D = brain.Difese
    local tick = GetGameTick()
    local aperte = Aperte(brain, 'cittadella')
    for i = 1, table.getn(corso.Pezzi) do
        local p = corso.Pezzi[i]
        if aperte >= INSIEME_CITTADELLA then return end
        if not (p.Fatto or p.Lasciato or p.Richiesta) and not (p.Ruolo == 'muro' and brain.Pressione.Attacco) then
            p.Richiesta = {
                Per = 'cittadella', Chiave = corso.Chiave .. ':' .. p.N, Blueprint = p.Id, Posizione = p.Punto,
                Voce = 'Difese', Lato = 'militare', Creata = tick, Presa = tick, Stato = 'libera', Pezzo = p,
            }
            table.insert(D.Richieste, p.Richiesta)
            aperte = aperte + 1
        end
    end
end

-- Finiti i pezzi è finita; i muretti che mancano ancora per un po', poi si chiude
local function Concludi(brain, corso)
    local D = brain.Difese
    local tick = GetGameTick()
    if corso.Stato == 'in corso' and Mancanti(corso, false) == 0 then
        corso.Stato, corso.Fine = 'finita', tick
        Diario.Scrivi(brain, 'difese', string.format('cittadella finita chiave=%s secondi=%d', corso.Chiave,
            math.floor((tick - corso.Inizio) / 10)))
    end
    if corso.Stato == 'finita' and (Mancanti(corso, true) == 0 or tick - corso.Fine >= MURI_PERSI) then
        for i = 1, table.getn(corso.Pezzi) do
            if corso.Pezzi[i].Richiesta then Ritira(brain, corso.Pezzi[i]) end
        end
        Base.LiberaBlocco(brain, corso.Chiave)
        D.Corso = nil
        return true
    end
    return false
end

local function Segui(brain)
    local D = brain.Difese
    if D.Corso and D.Corso.Stato == 'cerca' then Cerca(brain) end
    local corso = D.Corso
    if not corso or corso.Stato == 'cerca' then return end
    Scarta(brain, corso)
    if not Concludi(brain, corso) then Chiedi(brain, corso) end
end

-- I pezzi non ancora nati contano dal momento in cui si è trovato il posto; quelli nati li vede Guarda
local function ContaCittadella(brain, g)
    local corso = brain.Difese.Corso
    if not corso or corso.Stato == 'cerca' then return end
    for i = 1, table.getn(corso.Pezzi) do
        local p = corso.Pezzi[i]
        local info = Info(brain, p.Id)
        if DIFESA[info.Ruolo] and not (p.Fatto or p.Lasciato) and not (p.Richiesta and p.Richiesta.Stato == 'nata') then
            Conta(g, info, 1)
        end
    end
end

-- Mentre se ne fa una, di quel lato non si chiedono difese sciolte, a meno di un attacco
local function Occupa(brain, lato)
    local corso = brain.Difese.Corso
    return corso ~= nil and corso.Stato ~= 'finita' and corso.Lato == lato and not brain.Pressione.Attacco
end

-- La difesa grossa al posto delle piccole, metà delle volte che si può; o nil
local function Grossa(brain, c, g, lato)
    local manca = Serve(c, g, lato) - g[lato].Massa
    local lista, possibili = Grosse(brain, lato), {}
    for i = 1, table.getn(lista) do
        local massa = Info(brain, lista[i]).Massa
        if massa <= manca and massa <= c.Limite - g.Totale then table.insert(possibili, lista[i]) end
    end
    if not possibili[1] or GrossaInCorso(brain, g) or Random(1, 2) ~= 1 then return nil end
    return possibili[Random(1, table.getn(possibili))]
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
    ContaCittadella(brain, g)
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
        while not Occupa(brain, lato) and Aperte(brain, lato) < INSIEME_MOLTE do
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
            if Comincia(brain, c, g, lato) then break end
            local grossa = Grossa(brain, c, g, lato)
            if grossa then id, info = grossa, Info(brain, grossa) end
            local r = Nuova(brain, lato, id)
            r.Grossa = grossa ~= nil or nil
            D.Prossimo[lato], D.Sorteggiata[lato] = nil, nil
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
    local gruppi = haScudo and { 'radar', 'cittadella', ordine[1], ordine[2], 'scudo' }
        or { 'radar', 'scudo', 'cittadella', ordine[1], ordine[2] }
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
    local cittadelle = table.getn(brain.Difese.Cittadelle)
    Diario.Scrivi(brain, 'difese', string.format(
        'terra=%d/%d massa=%d/%d aria=%d/%d massa=%d/%d scudi=%d/%d radar=%d speso=%d limite=%d no=%s',
        t.Finiti, t.Tutti, Intero(t.Massa), Intero(t.Serve), a.Finiti, a.Tutti, Intero(a.Massa), Intero(a.Serve),
        s.ScudiFiniti, s.Scudi, s.Radar, Intero(s.Speso), Intero(s.Limite), s.No)
        .. (cittadelle > 0 and ' cittadelle=' .. cittadelle or ''))
end

local function Giro(brain)
    local D = brain.Difese
    local inizio = GetSystemTimeSecondsOnlyForProfileUse()
    Aggiorna(brain)
    Rivedi(brain)
    Segui(brain)
    local g = Guarda(brain)
    D.Quattro = D.Quattro or g.Estrattori >= ESTRATTORI_RADAR
    D.Otto = D.Otto or g.Estrattori >= ESTRATTORI_MINIMO

    local speso = brain:GetArmyStat('Economy_TotalConsumed_Mass', 0).Value
    local c = { Minimo = D.Otto and speso * MINIMO / 2 or 0, Abbiamo = {} }
    local limite
    c.Visto, c.Parte, limite = Visto(brain, speso)
    c.Limite = limite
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
        Elenchi = nil,
        Cittadelle = {}, -- { Nome, Lato, Livello, Chiave, Centro, Giro, Specchio, Pezzi, Stato }: le cittadelle trovate
        Corso = nil, -- quella che si sta facendo
        Ultima = nil, Senza = {}, -- il nome dell'ultima; [nome] = tick fino a cui non si riprova
        Sorteggiata = {}, -- [lato] = per la prossima richiesta si è già tirato
        NumeroCittadella = 0,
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
