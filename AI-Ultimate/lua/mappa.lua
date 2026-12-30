-- La mappa divisa in zone: giacimenti, zone vicine, passaggi e mare da cui colpire.
-- Si guarda solo il terreno, quindi vale per tutti i giocatori e si calcola una volta per partita.
-- L'ordine di scansione è sempre per indice o su liste ordinate: il risultato deve essere identico su ogni PC.

-- Raggio delle zone: un test può impostarlo prima di Prepara.
-- false e non nil: con nil la variabile non esisterebbe e leggerla sarebbe un errore.
Raggio = false

local SPAZIO_MINIMO = 12      -- una zona senza giacimenti né partenze nasce solo dove c'è posto per costruire:
                              -- questa distanza dall'ostacolo più vicino. Fra le rocce si resta con la zona accanto
local VICINANZA = 30          -- per contare quanto è affollato un giacimento
local GITTATA_MARE = 100
local LARGHEZZA_MASSIMA = 128 -- per verso
local MAI = 1000000000        -- costo di una casella mai raggiunta

local Dati = nil
local archi = nil -- [zona] = { { Zona, Costo }, ... }: costi interi, così le somme sono uguali nei due versi

-- La casella del punto se ha un valore, altrimenti la più vicina che ne ha entro 3 caselle
local function CasellaVicina(x, z, passo, largo, alto, valore)
    local gx, gz = math.floor(x / passo), math.floor(z / passo)
    local scelta, distanza = nil, MAI
    for dz = -3, 3 do
        for dx = -3, 3 do
            local cx, cz = gx + dx, gz + dz
            local d = dx * dx + dz * dz
            if d < distanza and cx >= 0 and cx < largo and cz >= 0 and cz < alto and valore(cx, cz) > 0 then
                scelta, distanza = cz * largo + cx + 1, d
            end
        end
    end
    return scelta
end

-- La griglia interna ha un bordo di caselle con etichetta 0: niente controlli sui limiti
local function CreaGriglia(G, passo, largo, alto)
    local g = { passo = passo, largo = largo, alto = alto, riga = largo + 2, totale = (largo + 2) * (alto + 2) }
    local etichetta, strato = {}, {}
    for p = 1, g.totale do etichetta[p] = 0 end
    -- Guado: acqua bassa, né terra né mare per FAF. Ci passano solo anfibi, hover e ingegneri
    local terra, acqua, anfibi = G.NavGrids.Land, G.NavGrids.Water, G.NavGrids.Amphibious
    for gz = 0, alto - 1 do
        for gx = 0, largo - 1 do
            local x, z = (gx + 0.5) * passo, (gz + 0.5) * passo
            local p = (gz + 1) * g.riga + gx + 2
            local foglia = terra:FindLeafXZ(x, z)
            if foglia and foglia.Label > 0 then
                etichetta[p] = foglia.Label
                strato[foglia.Label] = 'Terra'
            else
                foglia = acqua:FindLeafXZ(x, z)
                if foglia and foglia.Label > 0 then
                    etichetta[p] = foglia.Label
                    strato[foglia.Label] = 'Mare'
                else
                    foglia = anfibi:FindLeafXZ(x, z)
                    if foglia and foglia.Label > 0 then
                        etichetta[p] = foglia.Label
                        strato[foglia.Label] = 'Guado'
                    end
                end
            end
        end
    end
    g.etichetta, g.strato = etichetta, strato
    return g
end

-- Per ogni casella le vicine raggiungibili: prima le dritte (costo 5), poi le diagonali (costo 7)
local function Collega(g)
    local etichetta, riga = g.etichetta, g.riga
    local vicine, dritte, tutte = {}, {}, {}
    local lati = { -1, 1, -riga, riga }
    local diagonali = { { -1, -riga }, { 1, -riga }, { -1, riga }, { 1, riga } }
    for p = 1, g.totale do
        local e = etichetta[p]
        if e > 0 then
            local base, n = (p - 1) * 8, 0
            for k = 1, 4 do
                local q = p + lati[k]
                if etichetta[q] == e then
                    n = n + 1
                    vicine[base + n] = q
                end
            end
            dritte[p] = n
            for k = 1, 4 do
                local dx, dz = diagonali[k][1], diagonali[k][2]
                if etichetta[p + dx + dz] == e and etichetta[p + dx] == e and etichetta[p + dz] == e then
                    n = n + 1
                    vicine[base + n] = p + dx + dz
                end
            end
            tutte[p] = n
        end
    end
    g.vicine, g.dritte, g.tutte = vicine, dritte, tutte
end

local function SpazioLibero(g)
    local etichetta, riga = g.etichetta, g.riga
    local spazio = {}
    for p = 1, g.totale do spazio[p] = etichetta[p] > 0 and MAI or 0 end
    local function Passata(da, a, verso)
        local scarti = { verso, verso * riga, verso * (riga + 1), verso * (riga - 1) }
        local costi = { 5, 5, 7, 7 }
        for p = da, a, -verso do
            local e = etichetta[p]
            if e > 0 then
                local migliore = spazio[p]
                for k = 1, 4 do
                    local q = p + scarti[k]
                    local d = costi[k]
                    if etichetta[q] == e then d = d + spazio[q] end
                    if d < migliore then migliore = d end
                end
                spazio[p] = migliore
            end
        end
    end
    Passata(1, g.totale, -1)
    Passata(g.totale, 1, 1)
    g.spazio = spazio
end

-- Quanto è largo il terreno in ogni casella: la più corta delle 4 linee che la attraversano (stessi costi 5 e 7).
-- Serve per le strettoie: lo spazio libero è basso anche accanto a un muro in campo aperto, e lì non c'è
-- nessun passaggio stretto.
local function Ampiezze(g)
    local etichetta, riga = g.etichetta, g.riga
    local ampiezza = {}
    for p = 1, g.totale do ampiezza[p] = etichetta[p] > 0 and MAI or 0 end
    local scarti = { 1, riga, riga + 1, riga - 1 }
    local costi = { 5, 5, 7, 7 }
    for k = 1, 4 do
        local scarto, costo = scarti[k], costi[k]
        local prima, dopo = {}, {}
        for p = 1, g.totale do
            local e = etichetta[p]
            if e > 0 then prima[p] = etichetta[p - scarto] == e and prima[p - scarto] + 1 or 0 end
        end
        for p = g.totale, 1, -1 do
            local e = etichetta[p]
            if e > 0 then
                dopo[p] = etichetta[p + scarto] == e and dopo[p + scarto] + 1 or 0
                local lunga = (1 + prima[p] + dopo[p]) * costo
                if lunga < ampiezza[p] then ampiezza[p] = lunga end
            end
        end
    end
    g.ampiezza = ampiezza
end

-- I pezzi collegati sulla griglia, numerati in ordine di indice
local function TrovaPezzi(g)
    local pezzo, pezzi = {}, {}
    for p = 1, g.totale do
        if g.etichetta[p] > 0 and not pezzo[p] then
            local numero = table.getn(pezzi) + 1
            local coda, n, k = { p }, 1, 0
            local aperta = p -- la casella con più spazio libero
            pezzo[p] = numero
            while k < n do
                k = k + 1
                local q = coda[k]
                if g.spazio[q] > g.spazio[aperta] or (g.spazio[q] == g.spazio[aperta] and q < aperta) then aperta = q end
                local base = (q - 1) * 8
                for j = 1, g.tutte[q] do
                    local r = g.vicine[base + j]
                    if not pezzo[r] then
                        pezzo[r] = numero
                        n = n + 1
                        coda[n] = r
                    end
                end
            end
            table.insert(pezzi, { aperta = aperta, etichetta = g.etichetta[p] })
        end
    end
    g.pezzo, g.pezzi = pezzo, pezzi
end

-- Si allarga da seme con una lista per ogni costo. Prende le caselle a cui arriva con un costo minore di
-- quello che hanno, al massimo limite; con soloZona resta dentro le caselle che sono già di quella zona.
local function Allarga(g, seme, costo, zona, id, limite, soloZona)
    local vicine, dritte, tutte = g.vicine, g.dritte, g.tutte
    costo[seme] = 0
    zona[seme] = id
    local secchi = { [0] = { seme, n = 1 } }
    local attesa, c = 1, 0
    while attesa > 0 do
        local secchio = secchi[c]
        if secchio then
            for i = 1, secchio.n do
                local p = secchio[i]
                attesa = attesa - 1
                if costo[p] == c then
                    local base, d = (p - 1) * 8, dritte[p]
                    for k = 1, tutte[p] do
                        local q = vicine[base + k]
                        local nuovo = c + (k <= d and 5 or 7)
                        if nuovo < costo[q] and nuovo <= limite and (not soloZona or zona[q] == id) then
                            costo[q] = nuovo
                            zona[q] = id
                            local s = secchi[nuovo]
                            if not s then
                                s = { n = 0 }
                                secchi[nuovo] = s
                            end
                            s.n = s.n + 1
                            s[s.n] = q
                            attesa = attesa + 1
                        end
                    end
                end
            end
            secchi[c] = nil
        end
        c = c + 1
    end
end

-- Dal centro: la migliore strettoia verso ogni casella della zona e la casella in cui si trova
local function Strettoie(g, centro, id, zona, strettoia, dove)
    local ampiezza, vicine, tutte = g.ampiezza, g.vicine, g.tutte
    strettoia[centro] = ampiezza[centro]
    dove[centro] = centro
    local secchi = { [ampiezza[centro]] = { centro, n = 1 } }
    for v = ampiezza[centro], 1, -1 do
        local secchio = secchi[v]
        if secchio then
            local i = 0
            while i < secchio.n do -- il secchio cresce mentre lo si scorre
                i = i + 1
                local p = secchio[i]
                local base = (p - 1) * 8
                for k = 1, tutte[p] do
                    local q = vicine[base + k]
                    if zona[q] == id and not strettoia[q] then
                        if ampiezza[q] < v then
                            strettoia[q], dove[q] = ampiezza[q], q
                        else
                            strettoia[q], dove[q] = v, dove[p]
                        end
                        local s = secchi[strettoia[q]]
                        if not s then
                            s = { n = 0 }
                            secchi[strettoia[q]] = s
                        end
                        s.n = s.n + 1
                        s[s.n] = q
                    end
                end
            end
        end
    end
end

local function Larghezza(griglia, etichetta, x, z)
    local function Stessa(px, pz)
        local foglia = griglia:FindLeafXZ(px, pz)
        return foglia ~= nil and foglia.Label == etichetta
    end
    local function Conta(dx, dz)
        local n = 0
        while n < LARGHEZZA_MASSIMA and Stessa(x + (n + 1) * dx, z + (n + 1) * dz) do n = n + 1 end
        return n
    end
    local direzioni = { { 1, 0, 1 }, { 0, 1, 1 }, { 1, 1, 1.414 }, { 1, -1, 1.414 } }
    local minima = nil
    for i = 1, 4 do
        local dx, dz, lungo = direzioni[i][1], direzioni[i][2], direzioni[i][3]
        local somma = 1 + (Conta(dx, dz) + Conta(-dx, -dz)) * lungo
        if not minima or somma < minima then minima = somma end
    end
    return minima
end

-- Copia ordinata: la lista di FAF è in cache e il suo ordine cambia da un PC all'altro
local function Marker(tipo, prima)
    local lista, n = import('/lua/sim/markerutilities.lua').GetMarkersByType(tipo)
    local copia = {}
    for i = 1, n do copia[i] = lista[i] end
    table.sort(copia, prima)
    return copia
end

local function PerPosizione(a, b)
    if a.position[1] ~= b.position[1] then return a.position[1] < b.position[1] end
    return a.position[3] < b.position[3]
end

local function PerNome(a, b) return a.Name < b.Name end

-- I posti della lobby: [numero del posto] = { Name, position }. Il nome è quello dell'armata, e non sempre è ARMY_n.
-- L'elenco vero sta nella mappa; M28AI però lo cancella a inizio partita, e allora restano i marker ARMY_n.
-- Secondo risultato: i nomi in elenco che sulla mappa non hanno un punto di partenza.
function Posti()
    local posti, senzaPunto = {}, {}
    local elenco = ScenarioInfo.Configurations and ScenarioInfo.Configurations.standard.teams[1].armies
    if elenco then
        local marker = Scenario.MasterChain._MASTERCHAIN_.Markers
        for n, nome in elenco do
            if marker[nome] then
                posti[n] = { Name = nome, position = marker[nome].position }
            else
                table.insert(senzaPunto, nome)
            end
        end
        return posti, senzaPunto
    end
    local lista = Marker('Spawn', PerNome)
    for i = 1, table.getn(lista) do
        local _, _, n = string.find(lista[i].Name, '^ARMY_(%d+)$')
        if n then posti[tonumber(n)] = { Name = lista[i].Name, position = lista[i].position } end
    end
    return posti, senzaPunto
end

local function PerAffollamento(a, b)
    if a.vicini ~= b.vicini then return a.vicini > b.vicini end
    return PerPosizione(a.marker, b.marker)
end

local function PerDistanza(a, b)
    if a.Distanza ~= b.Distanza then return a.Distanza < b.Distanza end
    if a.Posizione[1] ~= b.Posizione[1] then return a.Posizione[1] < b.Posizione[1] end
    if a.Posizione[3] ~= b.Posizione[3] then return a.Posizione[3] < b.Posizione[3] end
    return a.Tipo < b.Tipo
end

local function Semina(g, raggio, partenze, massa)
    local passo, riga = g.passo, g.riga
    local costo, zona, semi = {}, {}, {}
    for p = 1, g.totale do costo[p], zona[p] = MAI, 0 end
    local function NuovoSeme(p)
        table.insert(semi, p)
        -- la riva è un guado sottile lungo tutta la costa: senza limite una zona ne farebbe il giro
        local limite = g.strato[g.etichetta[p]] == 'Guado' and raggio * 5 / passo or MAI
        Allarga(g, p, costo, zona, table.getn(semi), limite, false)
    end

    for i = 1, table.getn(partenze) do
        local p = partenze[i].casella
        if p and not (costo[p] * passo / 5 < raggio / 2) then NuovoSeme(p) end
    end

    local affollati = {}
    for i = 1, table.getn(massa) do
        local a = massa[i]
        if a.casella then
            local vicini = 0
            for j = 1, table.getn(massa) do
                local b = massa[j]
                if b.casella and g.etichetta[b.casella] == g.etichetta[a.casella]
                    and VDist2(a.marker.position[1], a.marker.position[3], b.marker.position[1], b.marker.position[3]) <= VICINANZA
                then
                    vicini = vicini + 1
                end
            end
            table.insert(affollati, { marker = a.marker, casella = a.casella, vicini = vicini })
        end
    end
    table.sort(affollati, PerAffollamento)
    for i = 1, table.getn(affollati) do
        local p = affollati[i].casella
        if costo[p] == MAI or costo[p] * passo / 5 > raggio then NuovoSeme(p) end
    end

    -- Vuoti: il seme va nella casella più lontana fra una ogni due per lato, se lì c'è posto per costruire
    local posto = SPAZIO_MINIMO * 5 / passo
    while true do
        local scelta, lontano = nil, raggio * 5 / passo
        for gz = 0, g.alto - 1, 2 do
            for gx = 0, g.largo - 1, 2 do
                local p = (gz + 1) * riga + gx + 2
                if costo[p] > lontano and g.spazio[p] >= posto then
                    scelta, lontano = p, costo[p]
                end
            end
        end
        if not scelta then break end
        NuovoSeme(scelta)
    end
    -- i pezzi con abbastanza posto che il campionamento non ha toccato
    for numero = 1, table.getn(g.pezzi) do
        local p = g.pezzi[numero].aperta
        if costo[p] == MAI and g.spazio[p] >= posto then NuovoSeme(p) end
    end

    g.costo, g.zona, g.semi = costo, zona, semi
end

local function CreaZone(g, raggio)
    local passo, riga = g.passo, g.riga
    local zone, caselle, centro = {}, {}, {}
    for id = 1, table.getn(g.semi) do
        local e = g.etichetta[g.semi[id]]
        zone[id] = {
            Id = id, Strato = g.strato[e], Etichetta = e,
            Giacimenti = {}, Idrocarburi = {}, Partenze = {}, Vicine = {}, Bersagli = {},
        }
        caselle[id] = 0
    end
    for p = 1, g.totale do
        local id = g.zona[p]
        if id > 0 then
            caselle[id] = caselle[id] + 1
            if g.costo[p] * passo / 5 <= raggio / 3 and (not centro[id] or g.spazio[p] > g.spazio[centro[id]]) then
                centro[id] = p
            end
        end
    end
    for id = 1, table.getn(zone) do
        local p = centro[id]
        local x = (math.mod(p - 1, riga) - 0.5) * passo
        local z = (math.floor((p - 1) / riga) - 0.5) * passo
        zone[id].Centro = { x, GetSurfaceHeight(x, z), z }
        zone[id].Area = caselle[id] * passo * passo
        zone[id].Spazio = g.spazio[p] * passo / 5
    end
    g.centro = centro
    return zone
end

local function CreaVicine(g, G, zone)
    local passo, riga, zona = g.passo, g.riga, g.zona
    local distanza, strettoia, dove = {}, {}, {}
    for p = 1, g.totale do distanza[p] = MAI end
    for id = 1, table.getn(zone) do
        Allarga(g, g.centro[id], distanza, zona, id, MAI, true)
        Strettoie(g, g.centro[id], id, zona, strettoia, dove)
    end

    local coppie = {}
    for id = 1, table.getn(zone) do coppie[id] = {} end
    for p = 1, g.totale do
        local a = zona[p]
        if a > 0 then
            local base = (p - 1) * 8
            for k = 1, g.tutte[p] do
                local q = g.vicine[base + k]
                local b = zona[q]
                if q > p and b > 0 and b ~= a then
                    local costo = distanza[p] + (k <= g.dritte[p] and 5 or 7) + distanza[q]
                    local valore, punto = strettoia[p], dove[p]
                    if strettoia[q] < valore then valore, punto = strettoia[q], dove[q] end
                    local basso, alto = math.min(a, b), math.max(a, b)
                    local c = coppie[basso][alto]
                    if not c then
                        coppie[basso][alto] = { costo = costo, valore = valore, contatto = costo, punto = punto }
                    else
                        if costo < c.costo then c.costo = costo end
                        if valore > c.valore or (valore == c.valore and costo < c.contatto) then
                            c.valore, c.contatto, c.punto = valore, costo, punto
                        end
                    end
                end
            end
        end
    end

    local collegamenti, passaggi = {}, 0
    for id = 1, table.getn(zone) do collegamenti[id] = {} end
    for a = 1, table.getn(zone) do
        for b = a + 1, table.getn(zone) do
            local c = coppie[a][b]
            if c then
                local x = (math.mod(c.punto - 1, riga) - 0.5) * passo
                local z = (math.floor((c.punto - 1) / riga) - 0.5) * passo
                local griglia = G.NavGrids.Land
                if zone[a].Strato == 'Mare' then griglia = G.NavGrids.Water end
                if zone[a].Strato == 'Guado' then griglia = G.NavGrids.Amphibious end
                local larghezza = Larghezza(griglia, zone[a].Etichetta, x, z)
                local punto = { x, GetSurfaceHeight(x, z), z }
                local lunga = c.costo * passo / 5
                table.insert(zone[a].Vicine, { Zona = b, Larghezza = larghezza, Punto = punto, Distanza = lunga })
                table.insert(zone[b].Vicine, { Zona = a, Larghezza = larghezza, Punto = punto, Distanza = lunga })
                table.insert(collegamenti[a], { Zona = b, Costo = c.costo })
                table.insert(collegamenti[b], { Zona = a, Costo = c.costo })
                passaggi = passaggi + 1
            end
        end
    end
    return collegamenti, passaggi
end

local function CreaBersagli(g, zone, bersagli)
    local passo, largo, alto = g.passo, g.largo, g.alto
    local portata = math.floor(GITTATA_MARE / passo) + 1
    for i = 1, table.getn(bersagli) do
        local b = bersagli[i]
        local x, z = b.posizione[1], b.posizione[3]
        local gx, gz = math.floor(x / passo), math.floor(z / passo)
        local minime = {}
        for cz = math.max(0, gz - portata), math.min(alto - 1, gz + portata) do
            for cx = math.max(0, gx - portata), math.min(largo - 1, gx + portata) do
                local id = g.zona[(cz + 1) * g.riga + cx + 2]
                if id > 0 and zone[id].Strato == 'Mare' then
                    local d = VDist2(x, z, (cx + 0.5) * passo, (cz + 0.5) * passo)
                    if d <= GITTATA_MARE and (not minime[id] or d < minime[id]) then minime[id] = d end
                end
            end
        end
        local propria = nil
        if b.casella and g.zona[b.casella] > 0 then propria = g.zona[b.casella] end
        for id = 1, table.getn(zone) do
            if minime[id] then
                table.insert(zone[id].Bersagli, { Tipo = b.tipo, Posizione = b.posizione, Zona = propria, Distanza = minime[id] })
            end
        end
    end
    for id = 1, table.getn(zone) do table.sort(zone[id].Bersagli, PerDistanza) end
end

local function Analizza()
    if not import('/lua/sim/navutils.lua').IsGenerated() then
        error('mappa: manca la mappa di navigazione')
    end
    local G = import('/lua/sim/navgenerator.lua')

    local largoMappa, altoMappa = ScenarioInfo.size[1], ScenarioInfo.size[2]
    local passo = math.max(1, math.max(largoMappa, altoMappa) / 256)
    local largo, alto = math.floor(largoMappa / passo), math.floor(altoMappa / passo)
    local raggio = Raggio or math.max(60, math.max(largoMappa, altoMappa) * 3 / 64) -- 96 su una 40x40

    local g = CreaGriglia(G, passo, largo, alto)
    Collega(g)
    SpazioLibero(g)
    Ampiezze(g)
    TrovaPezzi(g)

    local function Etichetta(gx, gz) return g.etichetta[(gz + 1) * g.riga + gx + 2] end
    -- casella nella griglia interna del marker, o nil
    local function ConCasella(lista)
        local trovati = {}
        for i = 1, table.getn(lista) do
            local posizione = lista[i].position
            local c = CasellaVicina(posizione[1], posizione[3], passo, largo, alto, Etichetta)
            local p = nil
            if c then p = (math.floor((c - 1) / largo) + 1) * g.riga + math.mod(c - 1, largo) + 2 end
            trovati[i] = { marker = lista[i], casella = p }
        end
        return trovati
    end
    local posti = {}
    local elenco, senzaPunto = Posti()
    for _, posto in elenco do table.insert(posti, posto) end
    table.sort(posti, PerNome)
    local partenze = ConCasella(posti)
    local massa = ConCasella(Marker('Mass', PerPosizione))
    local idrocarburi = ConCasella(Marker('Hydrocarbon', PerPosizione))
    Semina(g, raggio, partenze, massa)
    local zone = CreaZone(g, raggio)

    -- i marker si assegnano alla fine: un seme successivo può aver preso la loro casella
    -- nelle mappe di sopravvivenza la partenza dei nemici può stare sul terreno che blocca
    local senzaZona, partenzeSenzaZona, bersagli = {}, {}, {}
    local function Assegna(lista, campo)
        for i = 1, table.getn(lista) do
            local a = lista[i]
            if a.casella and g.zona[a.casella] > 0 then
                table.insert(zone[g.zona[a.casella]][campo], a.marker)
            else
                table.insert(senzaZona, a.marker)
            end
        end
    end
    Assegna(massa, 'Giacimenti')
    Assegna(idrocarburi, 'Idrocarburi')
    for i = 1, table.getn(partenze) do
        local a = partenze[i]
        if a.casella then
            table.insert(zone[g.zona[a.casella]].Partenze, a.marker.Name)
        else
            table.insert(partenzeSenzaZona, a.marker.Name)
        end
        table.insert(bersagli, { tipo = 'Partenza', posizione = a.marker.position, casella = a.casella })
    end
    for i = 1, table.getn(massa) do
        table.insert(bersagli, { tipo = 'Giacimento', posizione = massa[i].marker.position, casella = massa[i].casella })
    end

    for i = 1, table.getn(senzaPunto) do table.insert(partenzeSenzaZona, senzaPunto[i]) end

    local collegamenti, passaggi = CreaVicine(g, G, zone)
    CreaBersagli(g, zone, bersagli)

    local staccati, viste = 0, {}
    for numero = 1, table.getn(g.pezzi) do
        local pezzo = g.pezzi[numero]
        if g.zona[pezzo.aperta] > 0 then
            if viste[pezzo.etichetta] then staccati = staccati + 1 end
            viste[pezzo.etichetta] = true
        end
    end

    local diCella = {}
    for gz = 0, alto - 1 do
        for gx = 0, largo - 1 do
            diCella[gz * largo + gx + 1] = g.zona[(gz + 1) * g.riga + gx + 2]
        end
    end

    local quante = { Terra = 0, Mare = 0, Guado = 0 }
    for id = 1, table.getn(zone) do quante[zone[id].Strato] = quante[zone[id].Strato] + 1 end
    local riassunto = string.format('zone=%d terra=%d mare=%d guado=%d giacimenti=%d senza_zona=%d partenze_senza_zona=%d passaggi=%d pezzi_staccati=%d',
        table.getn(zone), quante.Terra, quante.Mare, quante.Guado, table.getn(massa), table.getn(senzaZona),
        table.getn(partenzeSenzaZona), passaggi, staccati)

    archi = collegamenti
    return {
        Passo = passo, Largo = largo, Alto = alto, Raggio = raggio,
        ZonaDiCella = diCella, Zone = zone, SenzaZona = senzaZona, PartenzeSenzaZona = partenzeSenzaZona,
        PezziStaccati = staccati, Riassunto = riassunto,
    }
end

function Prepara()
    if not Dati then Dati = Analizza() end
    return Dati
end

function ZonaDi(posizione)
    local d = Prepara()
    local c = CasellaVicina(posizione[1], posizione[3], d.Passo, d.Largo, d.Alto, function(gx, gz)
        return d.ZonaDiCella[gz * d.Largo + gx + 1]
    end)
    if not c then return nil end
    return d.Zone[d.ZonaDiCella[c]]
end

function Distanze(id)
    local d = Prepara()
    if not d.Zone[id] then error('mappa: zona sconosciuta ' .. tostring(id)) end
    local costi, fatte = { [id] = 0 }, {}
    local n = table.getn(d.Zone)
    while true do
        local scelta = nil
        for z = 1, n do
            if costi[z] and not fatte[z] and (not scelta or costi[z] < costi[scelta]) then scelta = z end
        end
        if not scelta then break end
        fatte[scelta] = true
        for i = 1, table.getn(archi[scelta]) do
            local a = archi[scelta][i]
            local nuovo = costi[scelta] + a.Costo
            if not costi[a.Zona] or nuovo < costi[a.Zona] then costi[a.Zona] = nuovo end
        end
    end
    local distanze = {}
    for z = 1, n do
        if costi[z] then distanze[z] = costi[z] * d.Passo / 5 end
    end
    return distanze
end
