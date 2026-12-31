-- La pianta della base: che cosa occupa il terreno attorno a un centro. Qui non si sceglie niente.
-- Caselle da 1 con i bordi sui mezzi: la casella i va da i - 0.5 a i + 0.5.
-- Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Catalogo = import('/mods/AI-Ultimate/lua/catalogo.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

local LONTANO = 200
local STESSO_PUNTO = 0.5
local DURATA_PERSA = 3000 -- tick
local BORDO = 10
local LUNGHEZZA_CORSIA = 10
local PRIMA_DELLA_FINE = 2
local MARGINE_VISITA = 32
local CERCA_FUORI = 12
local SENZA_SUOLO = 100 -- in un blocco, oltre alle quattro caselle coperte possibili
local ATTORNO = { { 2, 0 }, { 0, 2 }, { -2, 0 }, { 0, -2 } } -- i posti da magazzino

Scorciatoia = true -- un test la spegne per confrontare Esce con la visita intera

local forme = {} -- [id]

------------------------------------------------------------------------------------------------
-- La forma di un edificio

local function Dati(id)
    local d = forme[id]
    if d then return d end
    local bp = __blueprints[id]
    if not bp then error('pianta: unità sconosciuta ' .. tostring(id)) end
    local piedeX = bp.Footprint and bp.Footprint.SizeX or math.max(1, math.floor(bp.SizeX + 0.5))
    local piedeZ = bp.Footprint and bp.Footprint.SizeZ or math.max(1, math.floor(bp.SizeZ + 0.5))
    local latoX = bp.Physics.SkirtSizeX or piedeX
    local latoZ = bp.Physics.SkirtSizeZ or piedeZ
    local scartoX = bp.Physics.SkirtOffsetX or 0
    local scartoZ = bp.Physics.SkirtOffsetZ or 0
    local c = bp.CategoriesHash
    d = {
        PiedeX = piedeX, PiedeZ = piedeZ, ScartoX = scartoX, ScartoZ = scartoZ,
        Forma = {
            LatoX = latoX, LatoZ = latoZ,
            InizioX = math.floor(scartoX) == scartoX and 0 or -0.5,
            InizioZ = math.floor(scartoZ) == scartoZ and 0 or -0.5,
            Ruolo = Catalogo.Ruolo(bp),
            Livello = c.EXPERIMENTAL and 4 or c.TECH3 and 3 or c.TECH2 and 2 or 1,
            Massa = bp.Economy.BuildCostMass,
            Grosso = math.min(latoX, latoZ) >= 6,
        },
    }
    forme[id] = d
    return d
end

function Forma(id) return Dati(id).Forma end

function Rettangolo(id, x, z)
    local d = Dati(id)
    local x0 = x - d.PiedeX / 2 + d.ScartoX
    local z0 = z - d.PiedeZ / 2 + d.ScartoZ
    return x0, z0, x0 + d.Forma.LatoX, z0 + d.Forma.LatoZ
end

function Centro(id, x0, z0)
    local d = Dati(id)
    return x0 + d.PiedeX / 2 - d.ScartoX, z0 + d.PiedeZ / 2 - d.ScartoZ
end

------------------------------------------------------------------------------------------------
-- Le caselle

local function Caselle(x0, z0, x1, z1)
    return math.floor(x0 + 0.5), math.floor(z0 + 0.5), math.ceil(x1 + 0.5) - 1, math.ceil(z1 + 0.5) - 1
end

local function ZonaDiPunto(P, x, z)
    local m = P.Brain.Mappa
    local gx = math.min(m.Largo - 1, math.floor(x / m.Passo))
    local gz = math.min(m.Alto - 1, math.floor(z / m.Passo))
    return m.Zone[m.ZonaDiCella[gz * m.Largo + gx + 1]]
end

local function CalcolaSuolo(P, ix, iz)
    if ix < BORDO or iz < BORDO or ix > P.MaxX - BORDO or iz > P.MaxZ - BORDO then return false end
    local altezza = GetTerrainHeight(ix, iz)
    if GetSurfaceHeight(ix, iz) > altezza then return false end
    local zona = ZonaDiPunto(P, ix, iz)
    if not zona or zona.Strato ~= 'Terra' or (P.Etichetta and zona.Etichetta ~= P.Etichetta) then return false end
    return altezza
end

-- L'altezza del terreno, o false dove non si costruisce
local function Suolo(P, ix, iz)
    if ix < 0 or iz < 0 or ix > P.MaxX or iz > P.MaxZ then return false end
    local i = iz * P.Riga + ix
    local s = P.Suolo[i]
    if s == nil then
        s = CalcolaSuolo(P, ix, iz)
        P.Suolo[i] = s
    end
    return s
end

-- Un blocco è di 2x2 caselle: 0 se ci si cammina
local function CalcolaBlocco(P, bx, bz)
    local n = 0
    for iz = 2 * bz, 2 * bz + 1 do
        for ix = 2 * bx, 2 * bx + 1 do
            if not Suolo(P, ix, iz) then
                n = n + SENZA_SUOLO
            elseif P.Copre[iz * P.Riga + ix] then
                n = n + 1
            end
        end
    end
    P.Blocco[bz * P.RigaBlocchi + bx] = n
    return n
end

-- Aggiunge (segno 1) o toglie (-1) ciò che copre un rettangolo; senza `cosa` è un posto riservato
local function Copri(P, segno, cosa, x0, z0, x1, z1)
    local cx0, cz0, cx1, cz1 = Caselle(x0, z0, x1, z1)
    for iz = math.max(0, cz0), math.min(P.MaxZ, cz1) do
        for ix = math.max(0, cx0), math.min(P.MaxX, cx1) do
            local i = iz * P.Riga + ix
            local prima = P.Copre[i] or 0
            local dopo = prima + segno
            P.Copre[i] = dopo > 0 and dopo or nil
            if prima == 0 or dopo == 0 then
                local b = math.floor(iz / 2) * P.RigaBlocchi + math.floor(ix / 2)
                -- un blocco non ancora calcolato leggerà le caselle quando servirà
                if P.Blocco[b] then P.Blocco[b] = P.Blocco[b] + (Suolo(P, ix, iz) and segno or 0) end
            end
            if cosa then
                local lista = P.Sopra[i]
                if segno > 0 then
                    if not lista then
                        lista = {}
                        P.Sopra[i] = lista
                    end
                    table.insert(lista, cosa)
                else
                    for k = table.getn(lista), 1, -1 do
                        if lista[k] == cosa then table.remove(lista, k) end
                    end
                    if not lista[1] then P.Sopra[i] = nil end
                end
            end
        end
    end
end

local function Strisce(P, segno, corsia)
    local cx0, cz0, cx1, cz1 = Caselle(corsia.X0, corsia.Z0, corsia.X1, corsia.Z1)
    for iz = math.max(0, cz0), math.min(P.MaxZ, cz1) do
        for ix = math.max(0, cx0), math.min(P.MaxX, cx1) do
            local i = iz * P.Riga + ix
            local n = (P.Corsie[i] or 0) + segno
            P.Corsie[i] = n > 0 and n or nil
        end
    end
end

local function Riserva(P, x, z, tipo)
    if tipo == 'Mass' then
        Copri(P, 1, nil, x - 1, z - 1, x + 1, z + 1)
        for i = 1, table.getn(ATTORNO) do
            local ax, az = x + ATTORNO[i][1], z + ATTORNO[i][2]
            Copri(P, 1, nil, ax - 1, az - 1, ax + 1, az + 1)
        end
    elseif tipo == 'Hydrocarbon' then
        Copri(P, 1, nil, x - 3, z - 3, x + 3, z + 3)
    else
        error('pianta: giacimento di tipo sconosciuto ' .. tostring(tipo))
    end
end

function Crea(brain, centro)
    local mappa = brain.Mappa
    local maxX, maxZ = ScenarioInfo.size[1], ScenarioInfo.size[2]
    local P = {
        Brain = brain, Centro = { centro[1], centro[2] },
        MaxX = maxX, MaxZ = maxZ, Riga = maxX + 1, RigaBlocchi = math.floor(maxX / 2) + 2,
        Suolo = {}, Copre = {}, Sopra = {}, Corsie = {}, Blocco = {},
        Etichetta = false,
        Cose = {}, DiUnita = {}, Prenotazioni = {},
        Visto = {}, Coda = {}, Giro = 0, -- della visita di Esce
    }
    local zona = ZonaDiPunto(P, centro[1], centro[2])
    if zona and zona.Strato == 'Terra' then P.Etichetta = zona.Etichetta end

    local riservati = 0
    local function Tutti(lista, tipo)
        for i = 1, table.getn(lista) do
            local p = lista[i].position
            Riserva(P, p[1], p[3], tipo or lista[i].type)
            riservati = riservati + 1
        end
    end
    for id = 1, table.getn(mappa.Zone) do
        Tutti(mappa.Zone[id].Giacimenti, 'Mass')
        Tutti(mappa.Zone[id].Idrocarburi, 'Hydrocarbon')
    end
    Tutti(mappa.SenzaZona)
    Diario.Scrivi(brain, 'base', string.format('pianta centro=%d,%d giacimenti=%d', centro[1], centro[2], riservati))
    return P
end

------------------------------------------------------------------------------------------------
-- Le cose

local function Viva(u) return not (u:BeenDestroyed() or u.Dead) end

local function StessoPunto(a, b) return VDist2(a[1], a[3], b[1], b[3]) <= STESSO_PUNTO end

local function Vicina(P, posizione)
    return VDist2(posizione[1], posizione[3], P.Centro[1], P.Centro[2]) <= LONTANO
end

local function Nuova(P, id, x, y, z, stato)
    local f = Forma(id)
    local x0, z0, x1, z1 = Rettangolo(id, x, z)
    local cosa = {
        Id = id, Ruolo = f.Ruolo, Livello = f.Livello, Massa = f.Massa, Grosso = f.Grosso,
        X = (x0 + x1) / 2, Z = (z0 + z1) / 2, X0 = x0, Z0 = z0, X1 = x1, Z1 = z1, Punto = { x, y, z },
        Stato = stato, Unita = nil, Chiave = nil, Tick = GetGameTick(), Corsia = nil, Uscita = nil,
        Scudo = f.Ruolo == 'scudo' and __blueprints[id].Defense.Shield.ShieldSize / 2 or nil,
    }
    table.insert(P.Cose, cosa)
    Copri(P, 1, cosa, x0, z0, x1, z1)
    return cosa
end

local function Togli(P, cosa)
    for i = table.getn(P.Cose), 1, -1 do
        if P.Cose[i] == cosa then table.remove(P.Cose, i) end
    end
    Copri(P, -1, cosa, cosa.X0, cosa.Z0, cosa.X1, cosa.Z1)
    if cosa.Corsia then Strisce(P, -1, cosa.Corsia) end
    if cosa.Unita then P.DiUnita[cosa.Unita] = nil end
    if cosa.Chiave then P.Prenotazioni[cosa.Chiave] = nil end
end

-- La corsia cambia proprietario: le caselle restano contate una volta
local function PassaCorsia(da, a)
    if da.Corsia and not a.Corsia then
        a.Corsia, a.Uscita = da.Corsia, da.Uscita
        da.Corsia, da.Uscita = nil, nil
    end
end

-- Un nostro edificio consuma la sua prenotazione e la cosa persa che stava lì
local function Eredita(P, cosa)
    -- prima le prenotazioni: la loro corsia vale più di quella della cosa persa
    for i = table.getn(P.Cose), 1, -1 do
        local altra = P.Cose[i]
        if altra.Stato == 'prenotata' and altra.Id == cosa.Id and StessoPunto(altra.Punto, cosa.Punto) then
            PassaCorsia(altra, cosa)
            Togli(P, altra)
        end
    end
    for i = table.getn(P.Cose), 1, -1 do
        local altra = P.Cose[i]
        if altra.Stato == 'persa' and StessoPunto(altra.Punto, cosa.Punto) then
            if altra.X0 == cosa.X0 and altra.Z0 == cosa.Z0 and altra.X1 == cosa.X1 and altra.Z1 == cosa.Z1 then
                PassaCorsia(altra, cosa)
            end
            Togli(P, altra)
        end
    end
end

local function Registra(P, u, stato)
    local p = u:GetPosition()
    local cosa = Nuova(P, u:GetUnitId(), p[1], p[2], p[3], stato)
    cosa.Unita = u
    P.DiUnita[u] = cosa
    if stato == 'nostra' then Eredita(P, cosa) end
    return cosa
end

local function Leggi(P, brain, stato, visti)
    local unita = brain:GetListOfUnits(categories.STRUCTURE, false)
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if Viva(u) then
            local cosa = P.DiUnita[u]
            if not cosa and Vicina(P, u:GetPosition()) then cosa = Registra(P, u, stato) end
            if cosa then visti[cosa] = true end
        end
    end
end

function Aggiorna(P)
    local visti = {}
    local mio = P.Brain.Army
    Leggi(P, P.Brain, 'nostra', visti)
    for i = 1, table.getn(ArmyBrains) do
        if i ~= mio and IsAlly(mio, i) then Leggi(P, ArmyBrains[i], 'alleata', visti) end
    end
    local tick = GetGameTick()
    for i = table.getn(P.Cose), 1, -1 do
        local cosa = P.Cose[i]
        if (cosa.Stato == 'nostra' or cosa.Stato == 'alleata') and not visti[cosa] then
            -- potenziamento finito: il nuovo sta nello stesso punto e tiene la corsia
            for j = 1, table.getn(P.Cose) do
                local altra = P.Cose[j]
                if altra.Stato == 'nostra' and visti[altra] and StessoPunto(altra.Punto, cosa.Punto) then
                    PassaCorsia(cosa, altra)
                end
            end
            Togli(P, cosa)
        elseif cosa.Stato == 'persa' and tick - cosa.Tick >= DURATA_PERSA then
            Togli(P, cosa)
        end
    end
end

function Prenota(P, chiave, id, x, z, corsia, uscita)
    if P.Prenotazioni[chiave] then error('pianta: prenotazione già presente: ' .. tostring(chiave)) end
    local cosa = Nuova(P, id, x, GetSurfaceHeight(x, z), z, 'prenotata')
    cosa.Chiave, cosa.Corsia, cosa.Uscita = chiave, corsia, uscita
    if corsia then Strisce(P, 1, corsia) end
    P.Prenotazioni[chiave] = cosa
    return cosa
end

-- Una cosa persa torna prenotata nello stesso punto. Il nuovo si copre prima di togliere il vecchio.
function Riprendi(P, cosa, chiave, id)
    if P.Prenotazioni[chiave] then error('pianta: prenotazione già presente: ' .. tostring(chiave)) end
    local p = cosa.Punto
    local nuova = Nuova(P, id, p[1], p[2], p[3], 'prenotata')
    PassaCorsia(cosa, nuova)
    Togli(P, cosa)
    nuova.Chiave = chiave
    P.Prenotazioni[chiave] = nuova
    return nuova
end

function Disdici(P, chiave)
    local cosa = P.Prenotazioni[chiave]
    if cosa then Togli(P, cosa) end
end

function Prenotata(P, chiave) return P.Prenotazioni[chiave] end

function Morta(P, unita)
    local c = unita:GetBlueprint().CategoriesHash
    if not c.STRUCTURE then return end
    local cosa = P.DiUnita[unita]
    if not cosa then
        if not Vicina(P, unita:GetPosition()) then return end
        cosa = Registra(P, unita, 'nostra')
    end

    local nostre = P.Brain:GetListOfUnits(categories.STRUCTURE, false)
    for i = 1, table.getn(nostre) do
        local v = nostre[i]
        if v ~= unita and Viva(v) and StessoPunto(v:GetPosition(), cosa.Punto) then
            local altra = P.DiUnita[v] or Registra(P, v, 'nostra')
            -- un potenziamento a metà sparisce insieme al vecchio: il posto è perso lo stesso
            if v:GetFractionComplete() >= 1 then
                PassaCorsia(cosa, altra)
                Togli(P, cosa)
                return
            end
        end
    end

    local persa = nil
    for i = table.getn(P.Cose), 1, -1 do
        local altra = P.Cose[i]
        if altra ~= cosa and StessoPunto(altra.Punto, cosa.Punto) then
            if altra.Stato == 'persa' then
                persa = altra
            elseif altra.Stato == 'nostra' and not Viva(altra.Unita) then
                PassaCorsia(altra, cosa)
                Togli(P, altra)
            end
        end
    end

    -- i posti di estrattori, idrocarburi e magazzini di massa sono già riservati
    if cosa.Ruolo == 'estrattore' or cosa.Ruolo == 'idrocarburi' or c.MASSSTORAGE then
        Togli(P, cosa)
    elseif persa then
        PassaCorsia(cosa, persa)
        Togli(P, cosa)
    else
        P.DiUnita[unita] = nil
        cosa.Unita, cosa.Stato, cosa.Tick = nil, 'persa', GetGameTick()
        Diario.Scrivi(P.Brain, 'base', string.format('perso %s x=%.1f z=%.1f', cosa.Id, cosa.Punto[1], cosa.Punto[3]))
    end
end

-- La persa da più tempo che passa il filtro
local function PiuVecchia(P, filtro)
    local scelta = nil
    for i = 1, table.getn(P.Cose) do
        local cosa = P.Cose[i]
        if cosa.Stato == 'persa' and filtro(cosa) and (not scelta or cosa.Tick < scelta.Tick) then scelta = cosa end
    end
    return scelta
end

function Persa(P, id)
    local f = Forma(id)
    return PiuVecchia(P, function(cosa) return cosa.Id == id end)
        or PiuVecchia(P, function(cosa)
            local g = Forma(cosa.Id)
            return g.Ruolo == f.Ruolo and g.LatoX == f.LatoX and g.LatoZ == f.LatoZ
        end)
end

------------------------------------------------------------------------------------------------
-- Domande

function Libero(P, x0, z0, x1, z1, conCorsie)
    local cx0, cz0, cx1, cz1 = Caselle(x0, z0, x1, z1)
    if cx0 < 0 or cz0 < 0 or cx1 > P.MaxX or cz1 > P.MaxZ then return false end
    local riga, suolo, copre, corsie = P.Riga, P.Suolo, P.Copre, P.Corsie
    for iz = cz0, cz1 do
        for ix = cx0, cx1 do
            local i = iz * riga + ix
            if copre[i] or (not conCorsie and corsie[i]) then return false end
            local s = suolo[i]
            if s == nil then s = Suolo(P, ix, iz) end
            if not s then return false end
        end
    end
    return true
end

function Dislivello(P, x0, z0, x1, z1)
    local cx0, cz0, cx1, cz1 = Caselle(x0, z0, x1, z1)
    local minima, massima = nil, nil
    for iz = cz0, cz1 do
        for ix = cx0, cx1 do
            local h = Suolo(P, ix, iz) or GetTerrainHeight(ix, iz)
            if not minima or h < minima then minima = h end
            if not massima or h > massima then massima = h end
        end
    end
    return massima - minima
end

-- Fuori da Vicini: una funzione creata a ogni chiamata è memoria da ripulire
local sopraP, sopraLista

local function Guarda(ix, iz)
    if ix < 0 or iz < 0 or ix > sopraP.MaxX or iz > sopraP.MaxZ then return end
    local sopra = sopraP.Sopra[iz * sopraP.Riga + ix]
    if not sopra then return end
    for i = 1, table.getn(sopra) do
        local nuova = true
        for k = 1, table.getn(sopraLista) do
            if sopraLista[k] == sopra[i] then nuova = false end
        end
        if nuova then table.insert(sopraLista, sopra[i]) end
    end
end

-- Con `lista` la si svuota e si riempie quella
function Vicini(P, x0, z0, x1, z1, lista)
    local cx0, cz0, cx1, cz1 = Caselle(x0, z0, x1, z1)
    lista = lista or {}
    for i = table.getn(lista), 1, -1 do table.remove(lista) end
    sopraP, sopraLista = P, lista
    for ix = cx0, cx1 do Guarda(ix, cz0 - 1) end
    for ix = cx0, cx1 do Guarda(ix, cz1 + 1) end
    for iz = cz0, cz1 do Guarda(cx0 - 1, iz) end
    for iz = cz0, cz1 do Guarda(cx1 + 1, iz) end
    return lista
end

local function LatiDiUscita(id)
    local punti = __blueprints[id].Physics.RollOffPoints
    if not punti or not punti[1] then return { 'E', 'W', 'S', 'N' } end
    local lati, visti = {}, {}
    for i = 1, table.getn(punti) do
        local p = punti[i]
        local lato
        if math.abs(p.X) >= math.abs(p.Z) then
            lato = p.X > 0 and 'E' or 'W'
        else
            lato = p.Z > 0 and 'S' or 'N'
        end
        if not visti[lato] then
            visti[lato] = true
            table.insert(lati, lato)
        end
    end
    return lati
end

function Corsie(id, x, z)
    local x0, z0, x1, z1 = Rettangolo(id, x, z)
    local mx, mz = (x0 + x1) / 2, (z0 + z1) / 2
    local lunga, fine = LUNGHEZZA_CORSIA, LUNGHEZZA_CORSIA - PRIMA_DELLA_FINE
    local tutte = {
        E = { Lato = 'E', X0 = x1, Z0 = z0, X1 = x1 + lunga, Z1 = z1, Uscita = { x1 + fine, mz } },
        W = { Lato = 'W', X0 = x0 - lunga, Z0 = z0, X1 = x0, Z1 = z1, Uscita = { x0 - fine, mz } },
        S = { Lato = 'S', X0 = x0, Z0 = z1, X1 = x1, Z1 = z1 + lunga, Uscita = { mx, z1 + fine } },
        N = { Lato = 'N', X0 = x0, Z0 = z0 - lunga, X1 = x1, Z1 = z0, Uscita = { mx, z0 - fine } },
    }
    local lati = LatiDiUscita(id)
    local corsie = {}
    for i = 1, table.getn(lati) do corsie[i] = tutte[lati[i]] end
    return corsie
end

------------------------------------------------------------------------------------------------
-- Le uscite

local function Blocchi(x0, z0, x1, z1)
    local cx0, cz0, cx1, cz1 = Caselle(x0, z0, x1, z1)
    return math.floor(cx0 / 2), math.floor(cz0 / 2), math.floor(cx1 / 2), math.floor(cz1 / 2)
end

-- La metà della corsia più lontana dalla fabbrica
local function MetaLontana(c)
    local x0, z0, x1, z1 = c.X0, c.Z0, c.X1, c.Z1
    if c.Lato == 'E' then x0 = (x0 + x1) / 2
    elseif c.Lato == 'W' then x1 = (x0 + x1) / 2
    elseif c.Lato == 'S' then z0 = (z0 + z1) / 2
    else z1 = (z0 + z1) / 2 end
    return x0, z0, x1, z1
end

-- Vero se nessuna strada può chiudersi: il rettangolo si aggira restando nell'anello di 2 blocchi (4 caselle)
local function SiAggira(P, q, fx, fz, ax0, az0, ax1, az1)
    -- il punto di partenza sotto il rettangolo, o il rettangolo su una corsia: serve la visita
    if fx >= ax0 - 1 and fx <= ax1 and fz >= az0 - 1 and fz <= az1 then return false end
    for i = 1, table.getn(P.Cose) do
        local c = P.Cose[i].Corsia
        if c then
            local bx0, bz0, bx1, bz1 = Blocchi(c.X0, c.Z0, c.X1, c.Z1)
            if ax0 <= bx1 and ax1 >= bx0 and az0 <= bz1 and az1 >= bz0 then return false end
        end
    end
    if ax0 - 2 < q.x0 or az0 - 2 < q.z0 or ax1 + 2 > q.x1 or az1 + 2 > q.z1 then return false end
    for bz = az0 - 2, az1 + 2 do
        for bx = ax0 - 2, ax1 + 2 do
            if bx < ax0 or bx > ax1 or bz < az0 or bz > az1 then
                if (P.Blocco[bz * P.RigaBlocchi + bx] or CalcolaBlocco(P, bx, bz)) ~= 0 then return false end
            end
        end
    end
    return true
end

function Esce(P, fuori, raggio, x0, z0, x1, z1, corsia)
    local ax0, az0, ax1, az1 = Blocchi(x0, z0, x1, z1) -- il rettangolo che si vuole aggiungere
    local largo = P.RigaBlocchi
    local r = raggio + MARGINE_VISITA
    -- il quadrato della visita, in blocchi
    local q = {
        x0 = math.max(0, math.floor((P.Centro[1] - r) / 2)), x1 = math.min(largo - 2, math.floor((P.Centro[1] + r) / 2)),
        z0 = math.max(0, math.floor((P.Centro[2] - r) / 2)),
        z1 = math.min(math.floor(P.MaxZ / 2), math.floor((P.Centro[2] + r) / 2)),
    }
    local fx, fz = math.floor(math.floor(fuori[1] + 0.5) / 2), math.floor(math.floor(fuori[2] + 0.5) / 2)
    if Scorciatoia and not corsia and SiAggira(P, q, fx, fz, ax0, az0, ax1, az1) then return true end

    -- Un nodo è un blocco con quello a destra, sotto e in diagonale: passa chi ha un varco di 4.
    -- Questi sono i limiti dei nodi nel quadrato e quelli che il rettangolo nuovo chiude.
    local nx0, nz0, nx1, nz1 = q.x0, q.z0, q.x1 - 1, q.z1 - 1
    local cx0, cz0 = ax0 - 1, az0 - 1
    local blocco = P.Blocco
    local function Buono(bx, bz)
        if bx < nx0 or bx > nx1 or bz < nz0 or bz > nz1 then return false end
        if bx >= cx0 and bx <= ax1 and bz >= cz0 and bz <= az1 then return false end
        local n = bz * largo + bx
        return (blocco[n] or CalcolaBlocco(P, bx, bz)) == 0
            and (blocco[n + 1] or CalcolaBlocco(P, bx + 1, bz)) == 0
            and (blocco[n + largo] or CalcolaBlocco(P, bx, bz + 1)) == 0
            and (blocco[n + largo + 1] or CalcolaBlocco(P, bx + 1, bz + 1)) == 0
    end

    local sx, sz = fx, fz
    if not Buono(sx, sz) then
        sx = nil
        local minima = CERCA_FUORI * CERCA_FUORI
        local passi = math.floor(CERCA_FUORI / 2) + 1
        for bz = fz - passi, fz + passi do
            for bx = fx - passi, fx + passi do
                local dx, dz = 2 * bx + 1.5 - fuori[1], 2 * bz + 1.5 - fuori[2]
                local d = dx * dx + dz * dz
                if (d < minima or (not sx and d == minima)) and Buono(bx, bz) then sx, sz, minima = bx, bz, d end
            end
        end
        if not sx then return false end
    end

    P.Giro = P.Giro + 1
    local giro, visto, coda = P.Giro, P.Visto, P.Coda
    local primo = sz * largo + sx
    visto[primo], coda[1] = giro, primo
    local testa, fondo = 1, 1
    local vicini = { 1, -1, largo, -largo }
    while testa <= fondo do
        local n = coda[testa]
        testa = testa + 1
        for i = 1, 4 do
            local m = n + vicini[i]
            if visto[m] ~= giro then
                local bx = math.mod(m, largo)
                if Buono(bx, (m - bx) / largo) then
                    visto[m] = giro
                    fondo = fondo + 1
                    coda[fondo] = m
                end
            end
        end
    end

    local function Raggiunta(c)
        local bx0, bz0, bx1, bz1 = Blocchi(MetaLontana(c))
        for bz = bz0, bz1 do
            for bx = bx0, bx1 do
                local n = bz * largo + bx
                if visto[n] == giro or visto[n - 1] == giro or visto[n - largo] == giro or visto[n - largo - 1] == giro then
                    return true
                end
            end
        end
        return false
    end
    if corsia and not Raggiunta(corsia) then return false end
    for i = 1, table.getn(P.Cose) do
        local c = P.Cose[i].Corsia
        if c and not Raggiunta(c) then return false end
    end
    return true
end

function Pieno(P, raggio)
    local x, z = P.Centro[1], P.Centro[2]
    local tutte, occupate = 0, 0
    for iz = math.ceil(z - raggio), math.floor(z + raggio) do
        for ix = math.ceil(x - raggio), math.floor(x + raggio) do
            if (ix - x) * (ix - x) + (iz - z) * (iz - z) <= raggio * raggio and Suolo(P, ix, iz) then
                tutte = tutte + 1
                local i = iz * P.Riga + ix
                if P.Copre[i] or P.Corsie[i] then occupate = occupate + 1 end
            end
        end
    end
    -- dove non c'è suolo non resta posto
    if tutte == 0 then return 1 end
    return occupate / tutte
end
