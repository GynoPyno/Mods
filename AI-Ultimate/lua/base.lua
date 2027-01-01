-- Dove si costruisce: ogni posto libero prende un voto guardando quello che c'è già.
-- Si scorrono solo liste: il risultato deve essere identico su ogni PC.

local Pianta = import('/mods/AI-Ultimate/lua/pianta.lua')
local Catalogo = import('/mods/AI-Ultimate/lua/catalogo.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- Il lavoro si conta e non si cronometra: con l'orologio ogni PC si fermerebbe in un punto diverso
local LAVORO_PER_TICK = 400
local SCARTATO = 0.25 -- un posto occupato costa molto meno di uno votato
local SCADENZA = 200 -- tick
local RIPROVA = 300
local RAGGIO_INIZIALE = 45
local PASSO_RAGGIO = 8
local RAGGIO_MINIMO, RAGGIO_MASSIMO, QUOTA_DISTANZA = 60, 160, 0.4
local PIENO = 0.25
local FASCIA = 0.6 -- si sorteggia fra i voti a meno di così dal migliore
local TENTATIVI = 40
local STRADA_ANGOLO = 95
local UNISCI = 0.5 -- radianti
local SPICCHI = 72
local BORDO_MINIMO = 28
local OLTRE = { torretta = true, contraerea = true, antimissile = true, artiglieria = true }
-- I quarti attorno al centro: 0 davanti, 1 destra, 2 dietro, 3 sinistra. A parità vale questo ordine
local ORDINE_QUARTI = { 0, 1, 3, 2 }
local PESO_CONTRAEREA = { [0] = 1, [1] = 0.8, [2] = 0.8, [3] = 0.8 }
local PESO_TORRETTA = { [0] = 1, [1] = 0.25, [2] = 0.2, [3] = 0.25 }
local FUORI_QUARTO = 4
local VUOTO_SERVE = { terra = true, aria = true, antiatomica = true, altro = true }
-- un generatore scoperto deve valere quanto il premio per la catena
local PESO_SCUDO = { energia = 3, idrocarburi = 2.2, strategica = 3 }
local ANGOLO_LATO = { E = 0, S = math.pi / 2, W = math.pi, N = -math.pi / 2 }
local DUE_PI = 2 * math.pi
STAZIONI_PER_FABBRICA = 4

------------------------------------------------------------------------------------------------
-- Piccoli conti

local function Differenza(a, b)
    local d = math.mod(a - b, DUE_PI)
    if d < 0 then d = d + DUE_PI end
    if d > math.pi then d = DUE_PI - d end
    return d
end

local function Gradi(a)
    return math.mod(math.floor(a * 180 / math.pi + 0.5) + 360, 360)
end

local function SiNo(x) return x and 'si' or 'no' end

------------------------------------------------------------------------------------------------
-- Dove arriva una stazione. Sta qui perché serve anche a stazioni.lua, e base non può importarlo.

local portate = {} -- [id]

local function Positivo(x) return x and x > 0 and x or nil end

-- Il raggio entro cui una stazione aiuta, o nil. Lo zero vale come mancante: FAF mette GuardScanRadius = 0 agli
-- edifici che non sono ENGINEER, fra cui la stazione UEF
function Portata(id)
    local p = portate[id]
    if p == nil then
        local bp = __blueprints[id]
        local ai = bp.AI or {}
        local a, b = Positivo(ai.GuardScanRadius), Positivo(ai.StagingPlatformScanRadius)
        p = a and b and math.min(a, b) or a or b or Positivo(bp.Economy.MaxBuildDistance) or false
        portate[id] = p
    end
    return p or nil
end

-- Se una stazione in (x, z) arriva alla fabbrica in (fx, fz) con la gonna larga `lato`. La portata (anche nil) la dà
-- chi chiama, una volta per stazione: qui si passa per ogni coppia
function Arriva(portata, x, z, fx, fz, lato)
    if not portata then return false end
    -- sui quadrati: senza radice il conto di tutte le coppie costa meno
    local dx, dz, r = x - fx, z - fz, portata + lato / 2 - 2
    return r >= 0 and dx * dx + dz * dz <= r * r
end

------------------------------------------------------------------------------------------------
-- Il lavoro a pezzi

local Scadute

local function Misura(B)
    local durata = GetSystemTimeSecondsOnlyForProfileUse() - B.Inizio
    if durata > B.Lento then B.Lento = durata end
end

local function Spendi(brain, quanto)
    local B = brain.Base
    B.Lavoro = B.Lavoro + quanto
    if B.Lavoro >= LAVORO_PER_TICK then
        Misura(B)
        WaitTicks(1)
        B.Inizio = GetSystemTimeSecondsOnlyForProfileUse()
        B.Lavoro = 0
        Scadute(brain)
    end
end

------------------------------------------------------------------------------------------------
-- Le richieste

local function Togli(brain, r)
    local B = brain.Base
    if Pianta.Prenotata(B.Pianta, r.Chiave) then
        -- l'edificio può essere appena cominciato: prima lo si legge, o la sua corsia si perde
        Pianta.Aggiorna(B.Pianta)
        Pianta.Disdici(B.Pianta, r.Chiave)
    end
    r.Tolta = true
    B.Richieste[r.Chiave] = nil
    for i = table.getn(B.Lista), 1, -1 do
        if B.Lista[i] == r then table.remove(B.Lista, i) end
    end
    for i = table.getn(B.Coda), 1, -1 do
        if B.Coda[i] == r then table.remove(B.Coda, i) end
    end
end

local function Scaduta(r, tick)
    return tick - r.Chiesta >= SCADENZA and (r.Stato ~= 'senza' or tick >= r.Riprova)
end

Scadute = function(brain)
    local B = brain.Base
    local tick = GetGameTick()
    for i = table.getn(B.Lista), 1, -1 do
        if Scaduta(B.Lista[i], tick) then Togli(brain, B.Lista[i]) end
    end
end

------------------------------------------------------------------------------------------------
-- Il voto

local function Tocca(vicini, ruolo, da, a)
    for i = 1, table.getn(vicini) do
        local c = vicini[i]
        if c.Stato ~= 'alleata' and c.Ruolo == ruolo and (not da or (c.Livello >= da and c.Livello <= a)) then
            return true
        end
    end
    return false
end

local function ToccaGrossa(vicini)
    for i = 1, table.getn(vicini) do
        local c = vicini[i]
        if c.Stato ~= 'alleata' and c.Ruolo == 'energia' and c.Grosso then return true end
    end
    return false
end

local function Artiglieria(id) return __blueprints[id].CategoriesHash.ARTILLERY end

local function Fra(a, b) return VDist2(a.X, a.Z, b.X, b.Z) end

local function Spicchio(angolo)
    return math.mod(math.floor(angolo / DUE_PI * SPICCHI + 0.5) + SPICCHI, SPICCHI)
end

local function Coperto(S, k)
    for i = 1, table.getn(S.Scudi) do
        local s = S.Scudi[i]
        if Fra(s, k) < s.Scudo - 2 then return 1 end
    end
    return 0
end

local function Distanti(lista, k, portata)
    local somma = 0
    for i = 1, table.getn(lista) do somma = somma + math.max(0, 1 - Fra(lista[i], k) / portata) end
    return somma
end

local function Vicino(lista, k)
    for i = 1, table.getn(lista) do
        if Fra(lista[i], k) < 4 then return true end
    end
    return false
end

-- Quello che serve a torrette e contraeree: il quarto si sceglie dopo, quando si sa quali hanno posto
local function Anello(S, k, stessi, apertura, scarto)
    local c = 0
    for i = 1, table.getn(stessi) do
        local o = stessi[i]
        c = c + math.max(0, 1 - Differenza(k.Angolo, math.atan2(o.Z - S.Z, o.X - S.X)) / apertura)
    end
    local v = 9 / (1 + c) - math.abs(k.Lontano - S.Bordo[Spicchio(k.Angolo)] + scarto) / 6
    if Vicino(stessi, k) or Vicino(S.Antimissili, k) then v = v - 3 end
    if k.Vicini[1] then v = v - 1.5 end
    return v
end

local function VotoGrandeEnergia(S, k)
    local v = 0
    local livello = S.Livello
    if Tocca(k.Vicini, 'aria') then v = v + (livello == 2 and 2.2 or 2.6) end
    if Tocca(k.Vicini, 'scudo') then v = v + 2.4 end
    local artiglieria = false
    for i = 1, table.getn(k.Vicini) do
        local o = k.Vicini[i]
        if o.Stato ~= 'alleata' and o.Ruolo == 'strategica' and Artiglieria(o.Id) then
            v = v + 6
            artiglieria = true
            break
        end
    end
    if Tocca(k.Vicini, 'antiatomica') then v = v + 2.4 end
    v = v + 1.2 * Coperto(S, k)
    v = v - math.max(0, k.pe + 24 * S.Carattere.Larga) / 7 - math.max(0, -k.pe - 62) / 8
    if S.Carattere.Energia == 'insieme' then return v - math.abs(k.qe - 20 * S.Carattere.Lato) / 24 end

    -- gruppi non troppo lontani: uno scudo arriva a 20 e deve poter fare catena fra l'uno e l'altro
    -- accanto a un'artiglieria resta solo la regola della catena
    if not artiglieria then v = v - math.abs(k.qe - S.Parte * 18 * S.Carattere.Larga) / 7 end
    if livello >= 3 then
        local vicini, catena = 0, false
        local lontani = 0
        for i = 1, table.getn(S.Grandi) do
            local g = S.Grandi[i]
            local d = Fra(g.Cosa, k)
            if d < 15 then
                vicini = vicini + 1
                if g.Accanto > 0 then catena = true end
            end
            if d < 44 then lontani = lontani + 1 end
        end
        if vicini > 1 or catena then v = v - 14 end
        if lontani > 2 and not artiglieria then v = v - 14 end
    end
    return v
end

local function VotoMagazzino(S, k)
    local v = 0
    if ToccaGrossa(k.Vicini) then v = v + 2.5 end
    if Tocca(k.Vicini, 'magazzino') then v = v + 1.5 end
    return v + Coperto(S, k) - math.max(0, k.pe) / 6 - k.Lontano / 40
end

-- Un 8x8 libero a contatto dell'artiglieria vale solo entro il raggio: più in là un generatore non si può mettere
local function LatoLibero(S, x0, z0)
    if VDist2(x0 + 4, z0 + 4, S.X, S.Z) <= S.Raggio and Pianta.Libero(S.Pianta, x0, z0, x0 + 8, z0 + 8) then return 1.6 end
    return 0
end

local function VicinoAlComandante(k)
    return -math.abs(k.p - 12) / 5 - math.abs(k.q) / 10
end

local VOTI = {
    terra = function(S, k)
        if S.PrimaFabbrica then return VicinoAlComandante(k) end
        local c = S.Carattere
        local v = -math.abs(k.p - c.Fronte * c.Larga) / 6 - math.abs(k.q) / (26 * c.Larga)
        if k.Vuoto < 4 then v = v - 6 end
        if k.Vuoto <= 10 then v = v + 2 * c.Vicine end
        return v + 1.5 * math.cos(ANGOLO_LATO[k.Corsia.Lato] - S.Fronte)
    end,

    aria = function(S, k)
        if S.PrimaFabbrica then return VicinoAlComandante(k) end
        local c = S.Carattere
        local v = -math.abs(k.pe + 14 * c.Larga) / 9 - math.abs(k.qe - 26 * c.Lato) / 22
        if Tocca(k.Vicini, 'energia', 2, 2) then v = v + 2.2 end
        if Tocca(k.Vicini, 'energia', 3, 4) then v = v + 2.2 end
        if k.Vuoto == 0 and not Tocca(k.Vicini, 'energia') then v = v - 6 end
        return v
    end,

    energia = function(S, k)
        if S.Grosso then return VotoGrandeEnergia(S, k) end
        local v = 0
        if Tocca(k.Vicini, 'terra') then v = v + 3.2 end
        if Tocca(k.Vicini, 'aria') then v = v + 2.4 end
        if Tocca(k.Vicini, 'energia') then v = v + 1.2 end
        return v - k.Lontano / 25 - math.max(0, k.p - 30) / 8
    end,

    fabbricatore = function(S, k)
        if not S.Grosso then return VotoMagazzino(S, k) end
        local v = -math.max(0, k.pe + 30 * S.Carattere.Larga) / 7 - math.abs(k.qe) / 30 + 1.2 * Coperto(S, k)
        for i = 1, table.getn(k.Vicini) do
            local o = k.Vicini[i]
            if o.Ruolo == 'energia' and o.Grosso then return v - 6 end
        end
        return v
    end,

    magazzino = VotoMagazzino,

    scudo = function(S, k)
        local r = S.Scudo
        local v = 0
        if S.ValoreGiro[k.Chiave] == S.Giro then v = S.Valore[k.Chiave] end
        if ToccaGrossa(k.Vicini) then v = v + 0.8 end
        v = v - math.max(0, k.p - 30) / 10
        local dentro, troppi = 0, false
        for i = 1, table.getn(S.Scudi) do
            local s = S.Scudi[i]
            local d = Fra(s, k)
            if d <= s.Scudo - 2 then dentro = dentro + 1 end
            -- quello nuovo si aggiunge a chi gli sta dentro, anche se è già costruito
            if d <= r - 2 and S.Dentro[i] >= 3 then troppi = true end
            v = v - 3 * math.max(0, 1 - d / (0.6 * math.min(r, s.Scudo)))
        end
        if dentro >= 1 and dentro <= 2 then v = v + 3 end
        if dentro >= 3 or troppi then v = v - 12 end
        return v
    end,

    torretta = function(S, k)
        return Anello(S, k, S.Torrette, 0.75, -9)
    end,

    contraerea = function(S, k)
        return Anello(S, k, S.Contraeree, 1.1, 4)
    end,

    antimissile = function(S, k)
        return -math.abs(k.p - 34) / 8 - math.abs(k.q) / 20 + 1.5 * Coperto(S, k) - 4 * Distanti(S.Antimissili, k, 30)
    end,

    antiatomica = function(S, k)
        local v = -math.abs(k.pe + 22) / 9 - math.abs(k.qe) / 20 + 2.5 * Coperto(S, k)
        if k.Vuoto == 0 then v = v - 4 end
        return v
    end,

    artiglieria = function(S, k)
        local c = S.Carattere
        local v = -math.abs(k.p - c.Fronte * c.Larga - 6) / 8 - math.abs(k.q) / 24 + 1.5 * Coperto(S, k)
        if k.Vicini[1] then v = v - 1.5 end
        return v
    end,

    strategica = function(S, k)
        local c = S.Carattere
        -- non più indietro dei generatori: oltre il raggio non avrebbe lati dove metterli
        local v = -math.abs(k.pe + 24 * c.Larga) / 8 - math.abs(k.qe + 24 * c.Lato) / 16 + 2 * Coperto(S, k)
        for i = 1, table.getn(k.Vicini) do
            local o = k.Vicini[i]
            if o.Ruolo ~= 'energia' and o.Ruolo ~= 'scudo' then
                v = v - 5
                break
            end
        end
        if S.Artiglieria then
            local mx, mz = k.X, k.Z
            v = v + LatoLibero(S, k.X1, mz - 4) + LatoLibero(S, k.X0 - 8, mz - 4)
                + LatoLibero(S, mx - 4, k.Z1) + LatoLibero(S, mx - 4, k.Z0 - 8)
            for i = 1, table.getn(k.Vicini) do
                local o = k.Vicini[i]
                if o.Stato ~= 'alleata' and o.Ruolo == 'energia' and o.Livello >= 3 then v = v + 6 end
            end
        end
        return v
    end,

    radar = function(S, k)
        local v = (GetSurfaceHeight(k.PX, k.PZ) - S.Quota) / 4 - math.abs(k.Lontano - 18) / 10
        if k.Vicini[1] then v = v - 2 end
        return v
    end,

    stazione = function(S, k)
        local arrivate, piene, vicina = 0, 0, nil
        for i = 1, table.getn(S.Fabbriche) do
            local f = S.Fabbriche[i]
            local d = Fra(f, k)
            if not vicina or d < vicina then vicina = d end
            if Arriva(S.Portata, k.X, k.Z, f.X, f.Z, f.Lato) then
                if f.Libera then arrivate = arrivate + 1 else piene = piene + 1 end
            end
        end
        local v = arrivate > 0 and 2 * math.min(arrivate, 4) or -20
        if vicina then v = v - vicina / 10 end
        if k.Vicini[1] then v = v - 1.5 end
        -- al massimo quattro per fabbrica: una quinta solo se non c'è un altro posto
        return v - 10 * piene
    end,

    altro = function(S, k)
        local v = -k.Lontano / 15
        if k.Vuoto == 0 then v = v - 2 end
        return v
    end,
}

local function Voto(S, k)
    local v = VOTI[S.Ruolo](S, k)
    if S.Grosso and k.Vuoto > 0 and k.Vuoto < S.Carattere.Passaggio then v = v - 3 end
    if S.Ruolo ~= 'energia' and S.Ruolo ~= 'scudo' and S.Ruolo ~= 'strategica' then
        for i = 1, table.getn(k.Vicini) do
            if k.Vicini[i].Ruolo == 'strategica' then
                v = v - 5
                break
            end
        end
    end
    return math.floor(v * 1000 + 0.5) / 1000
end

------------------------------------------------------------------------------------------------
-- Prima di cercare: quello che si guarda a ogni posto si mette in ordine una volta sola

-- Per ogni casella entro 11 da un edificio grosso, la sua distanza
-- La tabella si riusa da una ricerca all'altra: valgono solo i numeri da S.Base in su
local function SegnaVuoto(brain, S, cose)
    local P = S.Pianta
    local B = brain.Base
    local tabella, riga = B.Distanze, P.Riga
    local base = B.Giro * 100
    S.Distanze, S.Base = tabella, base
    for n = 1, table.getn(cose) do
        local c = cose[n]
        if c.Grosso then
            local ix0, iz0 = math.floor(c.X0 + 0.5), math.floor(c.Z0 + 0.5)
            local ix1, iz1 = math.ceil(c.X1 + 0.5) - 1, math.ceil(c.Z1 + 0.5) - 1
            for iz = math.max(0, iz0 - 11), math.min(P.MaxZ, iz1 + 11) do
                local dz = math.max(0, iz0 - iz, iz - iz1)
                for ix = math.max(0, ix0 - 11), math.min(P.MaxX, ix1 + 11) do
                    local d = base + math.max(dz, ix0 - ix, ix - ix1)
                    local i = iz * riga + ix
                    local prima = tabella[i]
                    if not prima or prima < base or d < prima then tabella[i] = d end
                end
            end
            Spendi(brain, (ix1 - ix0 + 23) * (iz1 - iz0 + 23) / 20)
        end
    end
end

-- i numeri delle ricerche vecchie stanno sotto la base: non contano
local function Minore(tabella, i, minima, base)
    local d = tabella[i]
    if d and d >= base and d < minima then return d end
    return minima
end

-- Si guardano gli angoli e i punti di mezzo dei lati
local function Vuoto(S, x0, z0, x1, z1)
    local t, riga, base = S.Distanze, S.Pianta.Riga, S.Base
    local ix0, iz0 = math.floor(x0 + 0.5), math.floor(z0 + 0.5)
    local ix1, iz1 = math.ceil(x1 + 0.5) - 1, math.ceil(z1 + 0.5) - 1
    local mx, mz = math.floor((ix0 + ix1) / 2), math.floor((iz0 + iz1) / 2)
    local nord, mezzo, sud = iz0 * riga, mz * riga, iz1 * riga
    local minima = base + 99
    minima = Minore(t, nord + ix0, minima, base)
    minima = Minore(t, nord + mx, minima, base)
    minima = Minore(t, nord + ix1, minima, base)
    minima = Minore(t, mezzo + ix0, minima, base)
    minima = Minore(t, mezzo + ix1, minima, base)
    minima = Minore(t, sud + ix0, minima, base)
    minima = Minore(t, sud + mx, minima, base)
    minima = Minore(t, sud + ix1, minima, base)
    if minima > base + 11 then return 99 end
    return math.max(0, minima - base - 1)
end

local function SegnaBordo(S, cose)
    local bordo = {}
    for s = 0, SPICCHI - 1 do bordo[s] = BORDO_MINIMO end
    for i = 1, table.getn(cose) do
        local c = cose[i]
        if c.Stato ~= 'alleata' and c.Ruolo ~= 'torretta' and c.Ruolo ~= 'contraerea' and c.Ruolo ~= 'antimissile' then
            local d = VDist2(c.X, c.Z, S.X, S.Z)
            local angolo = math.atan2(c.Z - S.Z, c.X - S.X)
            local centro = Spicchio(angolo)
            for k = -6, 6 do
                local s = math.mod(centro + k + SPICCHI, SPICCHI)
                if d > bordo[s] and Differenza(angolo, s * DUE_PI / SPICCHI) < 0.45 then bordo[s] = d end
            end
        end
    end
    S.Bordo = bordo
end

-- Il valore di ogni edificio si spande sui posti del reticolo da cui lo scudo lo coprirebbe
local function SegnaScudo(brain, S, cose)
    local B = brain.Base
    local valore, giro = B.Valore, B.Giro
    local diChi = B.ValoreGiro
    S.Valore, S.ValoreGiro, S.Giro = valore, diChi, giro
    local portata = S.Scudo - 2
    for n = 1, table.getn(cose) do
        local c = cose[n]
        if c.Stato ~= 'alleata' then
            local peso = (PESO_SCUDO[c.Ruolo] or 1) * math.sqrt(math.min(c.Massa, 9000)) / 60
            for i = 1, table.getn(S.Scudi) do
                local s = S.Scudi[i]
                if s ~= c and Fra(s, c) <= s.Scudo - 2 then
                    peso = peso * 0.15
                    break
                end
            end
            local punti = 0
            for j = math.ceil((c.Z - portata - S.ScartoZ) / 2), math.floor((c.Z + portata - S.ScartoZ) / 2) do
                local z = 2 * j + S.ScartoZ
                for i = math.ceil((c.X - portata - S.ScartoX) / 2), math.floor((c.X + portata - S.ScartoX) / 2) do
                    if VDist2(2 * i + S.ScartoX, z, c.X, c.Z) <= portata then
                        local k = j * 10000 + i
                        if diChi[k] ~= giro then
                            diChi[k], valore[k] = giro, 0
                        end
                        valore[k] = valore[k] + peso
                    end
                    punti = punti + 1
                end
            end
            Spendi(brain, punti / 10)
        end
    end
end

-- Un potenziamento mette due edifici nello stesso punto: si contano una volta
local function GiaVisto(lista, cosa)
    for i = 1, table.getn(lista) do
        if Fra(lista[i], cosa) < 1 then return true end
    end
    return false
end

-- Le fabbriche di terra e d'aria, finite o no, e se hanno ancora posto per una stazione
local function SegnaFabbriche(brain, S, cose)
    local stazioni = {}
    for i = 1, table.getn(S.Stazioni) do
        local s = S.Stazioni[i]
        if not GiaVisto(stazioni, s) then table.insert(stazioni, { X = s.X, Z = s.Z, Portata = Portata(s.Id) }) end
        Spendi(brain, i / 20)
    end
    local fabbriche = S.Fabbriche
    S.Portata = Portata(S.Id)
    for i = 1, table.getn(cose) do
        local c = cose[i]
        if c.Stato == 'nostra' and (c.Ruolo == 'terra' or c.Ruolo == 'aria') then
            local categorie = __blueprints[c.Id].CategoriesHash
            if not (categorie.NAVAL or categorie.GATE) and not GiaVisto(fabbriche, c) then
                local lato, quante = Pianta.Forma(c.Id).LatoX, 0
                for j = 1, table.getn(stazioni) do
                    local s = stazioni[j]
                    if Arriva(s.Portata, s.X, s.Z, c.X, c.Z, lato) then quante = quante + 1 end
                end
                table.insert(fabbriche, { X = c.X, Z = c.Z, Lato = lato, Libera = quante < STAZIONI_PER_FABBRICA })
                Spendi(brain, table.getn(stazioni) / 20)
            end
        end
    end
end

local function Prepara(brain, id)
    local B = brain.Base
    local P = B.Pianta
    local f = Pianta.Forma(id)
    local S = {
        Pianta = P, Id = id, Forma = f, Ruolo = f.Ruolo, Livello = f.Livello, Grosso = f.Grosso,
        Carattere = B.Carattere, Raggio = B.Raggio, Fronte = B.Fronte, Terra = B.Terra, Aria = B.Aria,
        X = P.Centro[1], Z = P.Centro[2], Quota = GetSurfaceHeight(P.Centro[1], P.Centro[2]),
        ScartoX = f.InizioX + f.LatoX / 2, ScartoZ = f.InizioZ + f.LatoZ / 2,
        Scudi = {}, Dentro = {}, Torrette = {}, Contraeree = {}, Antimissili = {}, Stazioni = {}, Grandi = {},
        Fabbriche = {},
        PrimaFabbrica = true,
    }
    local cose = {}
    local liste = { torretta = S.Torrette, contraerea = S.Contraeree, antimissile = S.Antimissili, stazione = S.Stazioni }
    local stessoLivello = 0
    for i = 1, table.getn(P.Cose) do
        local c = P.Cose[i]
        cose[i] = c
        if c.Stato ~= 'alleata' then
            if c.Scudo then table.insert(S.Scudi, c) end
            if liste[c.Ruolo] then table.insert(liste[c.Ruolo], c) end
            if c.Ruolo == 'terra' or c.Ruolo == 'aria' then S.PrimaFabbrica = false end
            if c.Ruolo == 'energia' and c.Grosso then
                if c.Livello == f.Livello then stessoLivello = stessoLivello + 1 end
                if c.Livello >= 3 then table.insert(S.Grandi, { Cosa = c, Accanto = 0 }) end
            end
        end
    end
    for i = 1, table.getn(S.Grandi) do
        local g = S.Grandi[i]
        for j = 1, table.getn(S.Grandi) do
            if i ~= j and Fra(g.Cosa, S.Grandi[j].Cosa) < 15 then g.Accanto = g.Accanto + 1 end
        end
    end
    for i = 1, table.getn(S.Scudi) do
        local n = 0
        for j = 1, table.getn(S.Scudi) do
            if i ~= j and Fra(S.Scudi[i], S.Scudi[j]) <= S.Scudi[j].Scudo - 2 then n = n + 1 end
        end
        S.Dentro[i] = n
    end
    B.Giro = B.Giro + 1
    local segno = B.Carattere.Lato >= 0 and 1 or -1
    S.Parte = math.mod(math.floor(stessoLivello / 2), 2) == 0 and segno or -segno

    if f.Ruolo == 'scudo' then
        S.Scudo = __blueprints[id].Defense.Shield.ShieldSize / 2
        SegnaScudo(brain, S, cose)
    end
    if f.Grosso or VUOTO_SERVE[f.Ruolo] then SegnaVuoto(brain, S, cose) end
    if f.Ruolo == 'torretta' or f.Ruolo == 'contraerea' then SegnaBordo(S, cose) end
    if f.Ruolo == 'strategica' then S.Artiglieria = Artiglieria(id) end
    if f.Ruolo == 'stazione' then SegnaFabbriche(brain, S, cose) end
    return S
end

------------------------------------------------------------------------------------------------
-- La ricerca

-- Le corsie di un edificio messo in (0, 0): per provarne una basta spostarla, senza crearne di nuove
local function CorsiaMigliore(S, corsie, x, z)
    local scelta, voto = 0, nil
    for i = 1, table.getn(corsie) do
        local c = corsie[i]
        local v = math.cos(ANGOLO_LATO[c.Lato] - S.Fronte)
        if (not voto or v > voto) and Pianta.Libero(S.Pianta, c.X0 + x, c.Z0 + z, c.X1 + x, c.Z1 + z, true) then
            scelta, voto = i, v
        end
    end
    return scelta
end

local function Quarto(angolo, fronte)
    local d = math.mod(angolo - fronte + math.pi / 4, DUE_PI)
    if d < 0 then d = d + DUE_PI end
    return math.min(3, math.floor(d / (math.pi / 2)))
end

-- Vota tutti i posti buoni in un candidato solo; restano liste di numeri. Torna quanti sono
local function Candidati(brain, S, r)
    local B = brain.Base
    local f, P = S.Forma, S.Pianta
    local raggio = B.Raggio + (OLTRE[S.Ruolo] and 16 or 0)
    local cos, sin = math.cos(S.Fronte), math.sin(S.Fronte)
    local cosE, sinE = math.cos(S.Fronte + S.Carattere.Storta), math.sin(S.Fronte + S.Carattere.Storta)
    local X0, Z0, Voti, Corsia, Quarti = B.X0, B.Z0, B.Voti, B.Corsia, B.Quarti
    local corsie = S.Ruolo == 'terra' and Pianta.Corsie(S.Id, 0, 0)
    local k = B.Candidato
    local n = 0
    for j = math.ceil((S.Z - raggio - S.ScartoZ) / 2), math.floor((S.Z + raggio - S.ScartoZ) / 2) do
        local z0 = 2 * j + f.InizioZ
        local z1 = z0 + f.LatoZ
        local dz = 2 * j + S.ScartoZ - S.Z
        for i = math.ceil((S.X - raggio - S.ScartoX) / 2), math.floor((S.X + raggio - S.ScartoX) / 2) do
            local dx = 2 * i + S.ScartoX - S.X
            if dx * dx + dz * dz <= raggio * raggio then
                local x0 = 2 * i + f.InizioX
                local x1 = x0 + f.LatoX
                local costo = SCARTATO
                if Pianta.Libero(P, x0, z0, x1, z1) then
                    local px, pz = Pianta.Centro(S.Id, x0, z0)
                    local corsia = 0
                    if corsie then corsia = CorsiaMigliore(S, corsie, px, pz) end
                    if not corsie or corsia > 0 then
                        k.X0, k.Z0, k.X1, k.Z1, k.X, k.Z, k.PX, k.PZ = x0, z0, x1, z1, S.X + dx, S.Z + dz, px, pz
                        k.Corsia = corsie and corsie[corsia]
                        k.Chiave = j * 10000 + i
                        k.p, k.q = dx * cos + dz * sin, dz * cos - dx * sin
                        k.pe, k.qe = dx * cosE + dz * sinE, dz * cosE - dx * sinE
                        k.Lontano, k.Angolo = math.sqrt(dx * dx + dz * dz), math.atan2(dz, dx)
                        Pianta.Vicini(P, x0, z0, x1, z1, k.Vicini)
                        if S.Distanze then k.Vuoto = Vuoto(S, x0, z0, x1, z1) end
                        n = n + 1
                        X0[n], Z0[n], Voti[n], Corsia[n] = x0, z0, Voto(S, k), corsia
                        Quarti[n] = Quarto(k.Angolo, S.Fronte)
                        costo = 1
                        if S.Scudo then costo = costo + table.getn(S.Scudi) / 10 end
                        -- chi guarda tutti gli altri come lui costa di più
                        if S.Ruolo == 'torretta' then costo = costo + table.getn(S.Torrette) / 20 end
                        if S.Ruolo == 'contraerea' then costo = costo + table.getn(S.Contraeree) / 20 end
                        if S.Ruolo == 'stazione' then costo = costo + table.getn(S.Fabbriche) / 10 end
                    end
                end
                Spendi(brain, costo)
                if r.Tolta then return n end
            end
        end
    end
    return n
end

-- Prima il quarto, poi il posto: i posti degli altri quarti perdono punti
local function ScegliQuarto(brain, S, n)
    local stessi, pesi = S.Contraeree, PESO_CONTRAEREA
    if S.Ruolo == 'torretta' then stessi, pesi = S.Torrette, PESO_TORRETTA end
    local quante, haPosto = { [0] = 0, 0, 0, 0 }, {}
    for i = 1, table.getn(stessi) do
        local q = Quarto(math.atan2(stessi[i].Z - S.Z, stessi[i].X - S.X), S.Fronte)
        quante[q] = quante[q] + 1
    end
    local B = brain.Base
    for i = 1, n do haPosto[B.Quarti[i]] = true end

    local scelto, minimo = nil, nil
    for i = 1, 4 do
        local q = ORDINE_QUARTI[i]
        local peso = pesi[q]
        if S.Ruolo == 'torretta' then
            -- dove c'è un altro fronte il quarto pesa di più
            local altro = 0
            for t = 1, table.getn(S.Terra) do
                local v = S.Terra[t]
                altro = math.max(altro, v.Peso * math.cos(S.Fronte + q * math.pi / 2 - v.Angolo))
            end
            peso = peso + (1 - peso) * altro
        end
        local valore = (quante[q] + 0.5) / peso
        if haPosto[q] and (not minimo or valore < minimo) then scelto, minimo = q, valore end
    end
    for i = 1, n do
        if B.Quarti[i] ~= scelto then B.Voti[i] = B.Voti[i] - FUORI_QUARTO end
    end
    Spendi(brain, n / 10)
end

local function Prenota(brain, S, r, i)
    local B = brain.Base
    local P = B.Pianta
    local x0, z0 = B.X0[i], B.Z0[i]
    local px, pz = Pianta.Centro(S.Id, x0, z0)
    Pianta.Aggiorna(P)
    if not Pianta.Libero(P, x0, z0, x0 + S.Forma.LatoX, z0 + S.Forma.LatoZ) then return false end
    local c = B.Corsia[i] > 0 and Pianta.Corsie(S.Id, px, pz)[B.Corsia[i]]
    if c and not Pianta.Libero(P, c.X0, c.Z0, c.X1, c.Z1, true) then return false end
    Pianta.Prenota(P, r.Chiave, r.Id, px, pz, c or nil, c and c.Uscita or nil)
    r.Stato = 'posto'
    return true
end

-- Dal più economico al più caro. Vero se prenotato; il secondo valore dice se si è consumato un tentativo.
-- Pendii e "no" del gioco non ne consumano: se rifiutano tutta la zona migliore, i posti più in là si provano lo stesso
local function Prova(brain, S, r, i)
    local B = brain.Base
    local x0, z0 = B.X0[i], B.Z0[i]
    local x1, z1 = x0 + S.Forma.LatoX, z0 + S.Forma.LatoZ
    Spendi(brain, 1)
    if Pianta.Dislivello(S.Pianta, x0, z0, x1, z1) > (__blueprints[S.Id].Physics.MaxGroundVariation or 1) then
        return false, 0
    end
    local punto = B.Punto
    punto[1], punto[3] = Pianta.Centro(S.Id, x0, z0)
    punto[2] = GetSurfaceHeight(punto[1], punto[3])
    Spendi(brain, 1)
    if not brain:CanBuildStructureAt(S.Id, punto) then
        B.Rifiuti = B.Rifiuti + 1
        if not B.Rifiutati[S.Id] then
            B.Rifiutati[S.Id] = true
            Diario.Scrivi(brain, 'base', string.format('il gioco rifiuta %s x=%.1f z=%.1f', S.Id, punto[1], punto[3]))
        end
        return false, 0
    end
    local tentativo = 0
    if B.Uscite then
        local c = B.Corsia[i] > 0 and Pianta.Corsie(S.Id, punto[1], punto[3])[B.Corsia[i]] or nil
        local esce = Pianta.Esce(S.Pianta, B.Uscita, B.Raggio, x0, z0, x1, z1, c)
        Spendi(brain, 1000)
        tentativo = 1
        if not esce then return false, tentativo end
    end
    if r.Tolta then return false, tentativo end
    return Prenota(brain, S, r, i), tentativo
end

-- I candidati in secchi larghi quanto la fascia: il migliore e i vicini si trovano senza riguardarli tutti
local function Scegli(brain, S, r, n)
    local B = brain.Base
    local voti, secchi, quanti, fascia = B.Voti, B.Secchi, B.Quanti, B.Fascia
    for s in quanti do quanti[s] = 0 end
    local alto, basso = nil, nil
    for i = 1, n do
        local s = math.floor(voti[i] / FASCIA)
        if not secchi[s] then secchi[s] = {} end
        quanti[s] = (quanti[s] or 0) + 1
        secchi[s][quanti[s]] = i
        if not alto or s > alto then alto = s end
        if not basso or s < basso then basso = s end
        Spendi(brain, 0.1)
    end
    if not alto then return nil end

    local inFascia, tentativi = 0, 0
    while tentativi < TENTATIVI and not r.Tolta do
        if inFascia == 0 then
            while alto >= basso and (quanti[alto] or 0) == 0 do alto = alto - 1 end
            if alto < basso then return nil end
            local secchio, migliore = secchi[alto], nil
            for k = 1, quanti[alto] do
                local i = secchio[k]
                if not migliore or voti[i] > migliore then migliore = voti[i] end
                inFascia = inFascia + 1
                fascia[inFascia] = i
            end
            local guardati = quanti[alto]
            quanti[alto] = 0
            local sotto = quanti[alto - 1] or 0
            if sotto > 0 then
                local lista, restano = secchi[alto - 1], 0
                for k = 1, sotto do
                    local i = lista[k]
                    if voti[i] > migliore - FASCIA then
                        inFascia = inFascia + 1
                        fascia[inFascia] = i
                    else
                        restano = restano + 1
                        lista[restano] = i
                    end
                end
                quanti[alto - 1] = restano
            end
            Spendi(brain, (guardati + sotto) / 10)
        end
        local quale = Random(1, inFascia)
        local i = fascia[quale]
        fascia[quale] = fascia[inFascia]
        inFascia = inFascia - 1
        local fatto, consumato = (S.Prova or Prova)(brain, S, r, i)
        if fatto then return i end
        tentativi = tentativi + consumato
    end
    return nil
end

------------------------------------------------------------------------------------------------
-- Direzioni e raggio

-- Il primo punto della strada, guardata ogni 4, a più di `lontano` dal centro, o l'ultimo
local function Fuori(strada, centro, lontano)
    for i = 2, table.getn(strada) do
        local a, b = strada[i - 1], strada[i]
        local lunga = VDist2(a[1], a[3], b[1], b[3])
        local passi = math.max(1, math.ceil(lunga / 4))
        for k = 1, passi do
            local t = k / passi
            local x, z = a[1] + (b[1] - a[1]) * t, a[3] + (b[3] - a[3]) * t
            if VDist2(x, z, centro[1], centro[2]) > lontano then return { x, z } end
        end
    end
    local ultimo = strada[table.getn(strada)]
    return { ultimo[1], ultimo[3] }
end

local function Allarga(brain, pieno)
    local B = brain.Base
    B.Raggio = math.min(B.Massimo, B.Raggio + PASSO_RAGGIO)
    if B.Strada then B.Uscita = Fuori(B.Strada, B.Pianta.Centro, B.Raggio + 16) end
    Diario.Scrivi(brain, 'base', string.format('raggio=%.0f pieno=%.2f', B.Raggio, pieno))
end

local function ScriviPosto(brain, r, come)
    local c = Pianta.Prenotata(brain.Base.Pianta, r.Chiave)
    Diario.Scrivi(brain, 'base', string.format('posto %s ruolo=%s chiave=%s x=%.1f z=%.1f %s uscita=%s',
        r.Id, c.Ruolo, r.Chiave, c.Punto[1], c.Punto[3], come, c.Corsia and c.Corsia.Lato or '-'))
end

local function Servi(brain, r)
    local B = brain.Base
    local P = B.Pianta
    Pianta.Aggiorna(P)
    Spendi(brain, table.getn(P.Cose))
    if r.Tolta then return end
    local persa = Pianta.Persa(P, r.Id)
    if persa and brain:CanBuildStructureAt(r.Id, { persa.Punto[1], persa.Punto[2], persa.Punto[3] }) then
        Pianta.Riprendi(P, persa, r.Chiave, r.Id)
        r.Stato = 'posto'
        ScriviPosto(brain, r, 'ripreso')
        return
    end

    if Pianta.Forma(r.Id).Ruolo == 'altro' and not B.Generici[r.Id] then
        B.Generici[r.Id] = true
        Diario.Scrivi(brain, 'base', 'voto generico per ' .. r.Id)
    end
    local inizio, rifiuti = GetGameTick(), B.Rifiuti
    -- Pieno non si può spezzare: ha un tick tutto suo
    Spendi(brain, LAVORO_PER_TICK)
    local pieno = Pianta.Pieno(P, B.Raggio)
    B.Pieno = pieno
    Spendi(brain, LAVORO_PER_TICK)
    if r.Tolta then return end
    if pieno >= PIENO and B.Raggio < B.Massimo then Allarga(brain, pieno) end

    while true do
        local S = Prepara(brain, r.Id)
        local n = Candidati(brain, S, r)
        if (S.Ruolo == 'torretta' or S.Ruolo == 'contraerea') and not r.Tolta then ScegliQuarto(brain, S, n) end
        local scelto = Scegli(brain, S, r, n)
        if r.Tolta then return end
        if scelto then
            ScriviPosto(brain, r, string.format('voto=%.2f candidati=%d rifiuti=%d tick=%d',
                B.Voti[scelto], n, B.Rifiuti - rifiuti, GetGameTick() - inizio))
            return
        end
        if B.Raggio >= B.Massimo then break end
        Spendi(brain, LAVORO_PER_TICK)
        B.Pieno = Pianta.Pieno(P, B.Raggio)
        Allarga(brain, B.Pieno)
        Spendi(brain, LAVORO_PER_TICK)
    end
    r.Stato = 'senza'
    r.Riprova = GetGameTick() + RIPROVA
    Diario.Scrivi(brain, 'base', string.format('senza posto %s raggio=%.0f', r.Id, B.Raggio))
end

------------------------------------------------------------------------------------------------
-- Un gruppo di edifici già disegnato (le cittadelle): stesso posto per tutti, girato verso il nemico.
-- Non allarga mai la base.

local function Ruota(x, z, giro)
    for i = 1, giro do x, z = -z, x end
    return x, z
end

-- Il rettangolo del pezzo con il blocco in (cx, cz) girato di `giro` quarti. La griglia di ogni edificio è la sua
local function Posato(pezzo, cx, cz, giro)
    local f = Pianta.Forma(pezzo.Id)
    local x, z = Ruota(pezzo.X + f.LatoX / 2, pezzo.Z + f.LatoZ / 2, giro)
    local x0 = math.ceil(cx + x - f.LatoX / 2 - f.InizioX - 0.5) + f.InizioX
    local z0 = math.ceil(cz + z - f.LatoZ / 2 - f.InizioZ - 0.5) + f.InizioZ
    return x0, z0, x0 + f.LatoX, z0 + f.LatoZ
end

local function PezzoLibero(brain, pezzo, x0, z0, x1, z1)
    local P = brain.Base.Pianta
    Spendi(brain, 0.5 + (x1 - x0) * (z1 - z0) / 20)
    return Pianta.Libero(P, x0, z0, x1, z1)
        and Pianta.Dislivello(P, x0, z0, x1, z1) <= (__blueprints[pezzo.Id].Physics.MaxGroundVariation or 1)
end

local function Costruibile(brain, pezzo, x0, z0)
    local punto = brain.Base.Punto
    punto[1], punto[3] = Pianta.Centro(pezzo.Id, x0, z0)
    punto[2] = GetSurfaceHeight(punto[1], punto[3])
    Spendi(brain, 1)
    return brain:CanBuildStructureAt(pezzo.Id, punto)
end

local function PreparaBlocco(brain, r)
    local duri, muri = {}, {}
    for i = 1, table.getn(r.Pezzi) do
        local p = r.Pezzi[i]
        if p.Muro then
            table.insert(muri, i)
        else
            local f = Pianta.Forma(p.Id)
            table.insert(duri, { I = i, Lato = f.LatoX * f.LatoZ })
        end
    end
    -- i più larghi per primi: un posto sbagliato si scarta subito
    table.sort(duri, function(a, b)
        if a.Lato ~= b.Lato then return a.Lato > b.Lato end
        return a.I < b.I
    end)
    for i = 1, table.getn(duri) do duri[i] = duri[i].I end
    return { Duri = duri, Muri = muri }
end

local function VotoBlocco(brain, r, S, x, z, giro)
    local B = brain.Base
    local centro = B.Pianta.Centro
    local angolo = math.atan2(z - centro[2], x - centro[1])
    local verso = nil
    for i = 1, table.getn(B.Terra) do
        local t = B.Terra[i]
        local v = t.Peso * math.cos(angolo - t.Angolo)
        if not verso or v > verso then verso = v end
    end
    local voto = 3 * (verso or 0)
    local fatte = r.O.Fatte or {}
    for i = 1, table.getn(fatte) do
        if VDist2(x, z, fatte[i][1], fatte[i][2]) <= 30 then voto = voto - 3 end
    end
    local bassa, alta = nil, nil
    for i = 1, table.getn(S.Duri) do
        local x0, z0, x1, z1 = Posato(r.Pezzi[S.Duri[i]], x, z, giro)
        local h = GetSurfaceHeight((x0 + x1) / 2, (z0 + z1) / 2)
        if not bassa or h < bassa then bassa = h end
        if not alta or h > alta then alta = h end
    end
    if bassa then voto = voto - (alta - bassa) end
    return math.floor(voto * 1000 + 0.5) / 1000
end

-- Centri ogni 4: sul bordo della base, o attorno al punto a cui stare vicino. Restano quelli dove ci sta tutto
local function CandidatiBlocco(brain, r, S)
    local B = brain.Base
    local base = B.Pianta.Centro
    local ox, oz = math.floor(base[1]), math.floor(base[2])
    local vicino = r.O.Vicino
    local mx, mz = base[1], base[2]
    local minimo, massimo = B.Raggio - 6, B.Raggio + 20
    if vicino then mx, mz, minimo, massimo = vicino[1], vicino[3], 0, 25 end
    local n = 0
    for j = math.ceil((mz - massimo - oz) / 4), math.floor((mz + massimo - oz) / 4) do
        local z = oz + 4 * j
        for i = math.ceil((mx - massimo - ox) / 4), math.floor((mx + massimo - ox) / 4) do
            local x = ox + 4 * i
            local d = VDist2(x, z, mx, mz)
            if d >= minimo and d <= massimo then
                -- il fronte dello schema (-z) guarda dalla parte del posto; con un punto vicino, dalla parte del nemico
                local verso = vicino and B.Fronte or math.atan2(z - base[2], x - base[1])
                local giro = math.mod(math.floor((verso + math.pi / 2) / (math.pi / 2) + 0.5) + 4, 4)
                local buono = true
                for k = 1, table.getn(S.Duri) do
                    local pezzo = r.Pezzi[S.Duri[k]]
                    if not PezzoLibero(brain, pezzo, Posato(pezzo, x, z, giro)) then
                        buono = false
                        break
                    end
                end
                if buono and not r.Tolta then
                    n = n + 1
                    B.X0[n], B.Z0[n], B.Quarti[n] = x, z, giro
                    B.Voti[n] = VotoBlocco(brain, r, S, x, z, giro)
                    Spendi(brain, 1)
                end
                if r.Tolta then return n end
            end
        end
    end
    return n
end

-- Come Prova, per tutto il blocco: dal meno caro al più caro, e solo l'uscita consuma un tentativo
local function ProvaBlocco(brain, S, r, i)
    local B = brain.Base
    local P = B.Pianta
    local x, z, giro = B.X0[i], B.Z0[i], B.Quarti[i]
    for k = 1, table.getn(S.Duri) do
        local pezzo = r.Pezzi[S.Duri[k]]
        if not Costruibile(brain, pezzo, Posato(pezzo, x, z, giro)) then return false, 0 end
    end
    local muri = {}
    for k = 1, table.getn(S.Muri) do
        local pezzo = r.Pezzi[S.Muri[k]]
        local x0, z0, x1, z1 = Posato(pezzo, x, z, giro)
        if PezzoLibero(brain, pezzo, x0, z0, x1, z1) and Costruibile(brain, pezzo, x0, z0) then
            table.insert(muri, S.Muri[k])
        end
    end

    local tentativo = 0
    if B.Uscite then
        -- le strade restano aperte anche ai nostri carri: conta il rettangolo di tutto, muretti compresi
        local ax0, az0, ax1, az1 = nil, nil, nil, nil
        local function Allunga(k)
            local x0, z0, x1, z1 = Posato(r.Pezzi[k], x, z, giro)
            if not ax0 then ax0, az0, ax1, az1 = x0, z0, x1, z1 end
            ax0, az0 = math.min(ax0, x0), math.min(az0, z0)
            ax1, az1 = math.max(ax1, x1), math.max(az1, z1)
        end
        for k = 1, table.getn(S.Duri) do Allunga(S.Duri[k]) end
        for k = 1, table.getn(muri) do Allunga(muri[k]) end
        local esce = Pianta.Esce(P, B.Uscita, B.Raggio, ax0, az0, ax1, az1)
        Spendi(brain, 1000)
        tentativo = 1
        if not esce then return false, tentativo end
    end
    if r.Tolta then return false, tentativo end

    -- da qui nessuna attesa: il mondo è quello che si sta guardando
    Pianta.Aggiorna(P)
    local presi, punti = {}, { Centro = { x, z }, Giro = giro }
    for k = 1, table.getn(r.Pezzi) do punti[k] = false end
    local function Libero(k)
        local x0, z0, x1, z1 = Posato(r.Pezzi[k], x, z, giro)
        return Pianta.Libero(P, x0, z0, x1, z1)
    end
    for k = 1, table.getn(S.Duri) do
        if not Libero(S.Duri[k]) then return false, tentativo end
        table.insert(presi, S.Duri[k])
    end
    for k = 1, table.getn(muri) do
        if Libero(muri[k]) then table.insert(presi, muri[k]) end
    end
    -- prima tutti i controlli e poi le prenotazioni: nella pianta due pezzi accanto si toccano
    for k = 1, table.getn(presi) do
        local n = presi[k]
        local pezzo = r.Pezzi[n]
        local px, pz = Pianta.Centro(pezzo.Id, Posato(pezzo, x, z, giro))
        Pianta.Prenota(P, r.Chiave .. ':' .. n, pezzo.Id, px, pz)
        punti[n] = { px, GetSurfaceHeight(px, pz), pz }
    end
    B.Blocchi[r.Chiave] = { Punti = punti, Quanti = table.getn(r.Pezzi) }
    r.Stato = 'posto'
    return true, tentativo
end

local function ServiBlocco(brain, r)
    local P = brain.Base.Pianta
    Pianta.Aggiorna(P)
    Spendi(brain, table.getn(P.Cose))
    if r.Tolta then return end
    local S = PreparaBlocco(brain, r)
    S.Prova = ProvaBlocco
    local n = CandidatiBlocco(brain, r, S)
    if r.Tolta then return end
    local scelto = Scegli(brain, S, r, n)
    if r.Tolta or scelto then return end
    r.Stato = 'senza'
    r.Riprova = GetGameTick() + RIPROVA
end

local function Lavoro(brain)
    local B = brain.Base
    while true do
        WaitTicks(1)
        B.Inizio = GetSystemTimeSecondsOnlyForProfileUse()
        B.Lavoro = 0
        Scadute(brain)
        while B.Coda[1] do
            local r = table.remove(B.Coda, 1)
            if r.Pezzi then ServiBlocco(brain, r) else Servi(brain, r) end
        end
        Misura(B)
    end
end

local function Racconta(brain)
    local B = brain.Base
    local P = B.Pianta
    while true do
        WaitSeconds(30)
        Pianta.Aggiorna(P)
        local prenotate, perse = 0, 0
        for i = 1, table.getn(P.Cose) do
            if P.Cose[i].Stato == 'prenotata' then prenotate = prenotate + 1 end
            if P.Cose[i].Stato == 'persa' then perse = perse + 1 end
        end
        Diario.Scrivi(brain, 'base', string.format('cose=%d prenotate=%d perse=%d raggio=%.0f pieno=%.2f coda=%d ms=%.1f',
            table.getn(P.Cose), prenotate, perse, B.Raggio, B.Pieno, table.getn(B.Coda), B.Lento * 1000))
    end
end

local function Carattere()
    local passaggi = { 4, 4, 6, 8 }
    local c = {}
    c.Energia = Random() < 0.5 and 'insieme' or 'gruppi'
    c.Storta = -0.7 + 1.4 * Random()
    c.Larga = 0.8 + 0.55 * Random()
    c.Passaggio = passaggi[Random(1, 4)]
    c.Lato = -1 + 2 * Random()
    c.Fronte = 14 + 16 * Random()
    c.Vicine = -0.6 + 1.5 * Random()
    return c
end

-- Gli angoli vicini si sommano; di un gruppo vale quello del primo che ha una strada
local function Somma(lista, angolo, strada)
    for i = 1, table.getn(lista) do
        local v = lista[i]
        if Differenza(v.Angolo, angolo) < UNISCI then
            v.Peso = v.Peso + 1
            if strada and not v.Strada then v.Angolo, v.Strada = angolo, strada end
            return
        end
    end
    table.insert(lista, { Angolo = angolo, Peso = 1, Strada = strada })
end

local function Normalizza(lista)
    local alto = 0
    for i = 1, table.getn(lista) do alto = math.max(alto, lista[i].Peso) end
    for i = 1, table.getn(lista) do lista[i].Peso = lista[i].Peso / alto end
end

local function Elenco(lista)
    local pezzi = {}
    for i = 1, table.getn(lista) do
        pezzi[i] = string.format('%d:%.1f', Gradi(lista[i].Angolo), lista[i].Peso)
    end
    return table.concat(pezzi, ',')
end

local function Direzioni(brain)
    local B = brain.Base
    local NavUtils = import('/lua/sim/navutils.lua')
    local partenze = import('/mods/AI-Ultimate/lua/territorio.lua').Partenze(brain)
    local casa, centro = partenze.Casa, B.Pianta.Centro
    local nemici = {}
    for i = 1, table.getn(partenze.Nemici) do nemici[i] = partenze.Nemici[i].Posizione end
    table.sort(nemici, function(a, b)
        local da, db = VDist2(casa[1], casa[3], a[1], a[3]), VDist2(casa[1], casa[3], b[1], b[3])
        if da ~= db then return da < db end
        if a[1] ~= b[1] then return a[1] < b[1] end
        return a[3] < b[3]
    end)
    local massimo = RAGGIO_MASSIMO
    if nemici[1] then
        massimo = math.min(massimo, QUOTA_DISTANZA * VDist2(casa[1], casa[3], nemici[1][1], nemici[1][3]))
    else
        local x, z = ScenarioInfo.size[1] / 2, ScenarioInfo.size[2] / 2
        nemici[1] = { x, GetSurfaceHeight(x, z), z }
    end
    B.Massimo = math.max(RAGGIO_MINIMO, massimo)

    local terra, aria = {}, {}
    for i = 1, table.getn(nemici) do
        local n = nemici[i]
        local inLinea = math.atan2(n[3] - centro[2], n[1] - centro[1])
        local punti = NavUtils.PathTo('Land', casa, { n[1], n[2], n[3] })
        local angolo, strada = inLinea, nil
        if punti then
            strada = { casa }
            for k = 1, table.getn(punti) do table.insert(strada, punti[k]) end
            -- partenza e arrivo nella stessa sezione: la strada è il solo arrivo, in posizione 0
            if table.getn(strada) == 1 then table.insert(strada, punti[0] or n) end
            local punto = strada[table.getn(strada)]
            for k = 2, table.getn(strada) do
                if VDist2(strada[k][1], strada[k][3], centro[1], centro[2]) > STRADA_ANGOLO then
                    punto = strada[k]
                    break
                end
            end
            angolo = math.atan2(punto[3] - centro[2], punto[1] - centro[1])
        end
        Somma(terra, angolo, strada)
        Somma(aria, inLinea)
    end
    Normalizza(terra)
    Normalizza(aria)

    local fronte = nil
    for i = 1, table.getn(terra) do
        if terra[i].Strada and (not fronte or terra[i].Peso > fronte.Peso) then fronte = terra[i] end
    end
    if not fronte then
        for i = 1, table.getn(terra) do
            if not fronte or terra[i].Peso > fronte.Peso then fronte = terra[i] end
        end
    end
    B.Terra, B.Aria, B.Fronte, B.Strada = terra, aria, fronte.Angolo, fronte.Strada
end

------------------------------------------------------------------------------------------------
-- Quello che usano gli altri

function Crea(brain)
    brain.Base = {
        Pianta = false, Richieste = {}, Lista = {}, Coda = {}, Generici = {},
        Blocchi = {}, -- [chiave] = i posti trovati: restano finché non si chiama LiberaBlocco
        Lavoro = 0, Inizio = 0, Lento = 0,
        Rifiuti = 0, Rifiutati = {}, -- i no di CanBuildStructureAt, e gli id per cui il primo è già nel diario
        -- quello che una ricerca riempie si riusa: ripulire la memoria ferma il gioco
        Candidato = { Vicini = {} }, Punto = { 0, 0, 0 }, X0 = {}, Z0 = {}, Voti = {}, Corsia = {}, Quarti = {},
        Secchi = {}, Quanti = {}, Fascia = {}, Distanze = {}, Valore = {}, ValoreGiro = {}, Giro = 0,
    }
end

function Avvia(brain)
    local B = brain.Base
    B.Carattere = Carattere()
    local x, z = brain:GetArmyStartPos()
    B.Pianta = Pianta.Crea(brain, { x, z })
    Direzioni(brain)
    B.Raggio = RAGGIO_INIZIALE
    B.Pieno = Pianta.Pieno(B.Pianta, B.Raggio)
    -- la prima visita calcola il suolo: adesso, non in partita
    Pianta.Pieno(B.Pianta, B.Massimo + 32)

    B.Uscite = false
    if B.Strada then
        B.Uscita = Fuori(B.Strada, B.Pianta.Centro, B.Raggio + 16)
        local finta = { Lato = 'E', X0 = x - 4, Z0 = z - 4, X1 = x + 4, Z1 = z + 4 }
        B.Uscite = Pianta.Esce(B.Pianta, B.Uscita, B.Raggio, 0, 0, 1, 1, finta)
    end

    local c = B.Carattere
    Diario.Scrivi(brain, 'base', string.format(
        'carattere energia=%s storta=%.2f larga=%.2f passaggio=%d lato=%.2f fronte=%.1f vicine=%.2f',
        c.Energia, c.Storta, c.Larga, c.Passaggio, c.Lato, c.Fronte, c.Vicine))
    Diario.Scrivi(brain, 'base', string.format('fronte=%d terra=%s aria=%s strada=%s uscita=%s raggio=%.0f massimo=%.0f',
        Gradi(B.Fronte), Elenco(B.Terra), Elenco(B.Aria), SiNo(B.Strada), SiNo(B.Uscite), B.Raggio, B.Massimo))
    brain:ForkThread(Lavoro)
    brain:ForkThread(Racconta)
end

local function Punto(p) return { p[1], GetSurfaceHeight(p[1], p[2]), p[2] } end

function Posto(brain, chiave, id)
    local B = brain.Base
    if not (B and B.Pianta) then return nil, 'spenta' end
    local bp = __blueprints[id]
    if not bp then error('base: unità sconosciuta ' .. tostring(id)) end
    if not bp.CategoriesHash.STRUCTURE then return nil, 'mobile' end
    if not Catalogo.SuTerra(Catalogo.Strati(bp)) then return nil, 'acqua' end
    local ruolo = Pianta.Forma(id).Ruolo
    if ruolo == 'estrattore' or ruolo == 'idrocarburi' then return nil, 'giacimento' end

    local tick = GetGameTick()
    local r = B.Richieste[chiave]
    -- un posto già consumato dalla costruzione non vale per la richiesta dopo
    if r and (r.Id ~= id or Scaduta(r, tick) or (r.Stato == 'posto' and not Pianta.Prenotata(B.Pianta, chiave))) then
        Togli(brain, r)
        r = nil
    end
    if not r then
        r = { Chiave = chiave, Id = id, Stato = 'coda', Chiesta = tick }
        B.Richieste[chiave] = r
        table.insert(B.Lista, r)
        table.insert(B.Coda, r)
    end
    r.Chiesta = tick
    if r.Stato == 'posto' then
        local c = Pianta.Prenotata(B.Pianta, chiave)
        return { c.Punto[1], c.Punto[2], c.Punto[3] }, c.Uscita and Punto(c.Uscita)
    end
    if r.Stato == 'senza' then
        if tick < r.Riprova then return nil, 'senza posto' end
        r.Stato = 'coda'
        table.insert(B.Coda, r)
    end
    return nil, 'in calcolo'
end

local function Copia(punti)
    local copia = { Centro = punti.Centro, Giro = punti.Giro }
    for i = 1, table.getn(punti) do
        local p = punti[i]
        copia[i] = p and { p[1], p[2], p[3] }
    end
    return copia
end

-- pezzi = { { Id, X, Z, Muro } }, X e Z l'angolo della gonna rispetto al centro, con il nemico verso -z.
-- o: Vicino = punto a cui stare, Fatte = centri { x, z } dei blocchi da cui tenersi lontani.
-- Come Posto; i punti sono nell'ordine dei pezzi (false il muretto che non ci sta), con anche Centro e Giro.
function Blocco(brain, chiave, pezzi, o)
    local B = brain.Base
    if not (B and B.Pianta) then return nil, 'spenta' end
    if B.Blocchi[chiave] then return Copia(B.Blocchi[chiave].Punti) end
    local tick = GetGameTick()
    local r = B.Richieste[chiave]
    if r and Scaduta(r, tick) then
        Togli(brain, r)
        r = nil
    end
    if not r then
        r = { Chiave = chiave, Pezzi = pezzi, O = o or {}, Stato = 'coda', Chiesta = tick }
        B.Richieste[chiave] = r
        table.insert(B.Lista, r)
        table.insert(B.Coda, r)
    end
    r.Chiesta = tick
    if r.Stato == 'senza' then
        if tick < r.Riprova then return nil, 'senza posto' end
        r.Stato = 'coda'
        table.insert(B.Coda, r)
    end
    return nil, 'in calcolo'
end

-- Da chiamare quando si rinuncia o si è finito: ferma la ricerca e toglie le prenotazioni rimaste
function LiberaBlocco(brain, chiave)
    local B = brain.Base
    if not (B and B.Pianta) then return end
    local r = B.Richieste[chiave]
    if r then Togli(brain, r) end
    local b = B.Blocchi[chiave]
    if b then
        -- un edificio appena nato consuma la sua prenotazione: prima lo si legge
        Pianta.Aggiorna(B.Pianta)
        for i = 1, b.Quanti do Pianta.Disdici(B.Pianta, chiave .. ':' .. i) end
        B.Blocchi[chiave] = nil
    end
end

function Morta(brain, unita)
    local B = brain.Base
    if B and B.Pianta then Pianta.Morta(B.Pianta, unita) end
end
