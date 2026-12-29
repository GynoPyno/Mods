-- Che cosa valgono le zone della mappa per una IA: chi ci parte, come ci si arriva, quale mare serve.
-- Si scorre sempre per indice o su liste ordinate: il risultato deve essere identico su ogni PC.

local Mappa = import('/mods/AI-Ultimate/lua/mappa.lua')

local NASCOSTE = { random = true, balanced = true, balanced_flex = true } -- le stesse di simInit.lua di FAF
local MODI = { terra = 1, anfibio = 2, aria = 3 }
local GITTATA_NAVE = 60       -- il cacciatorpediniere T2 con la gittata più corta
local SPAZIO_CANTIERE = 12
local AREA_MARE = 10000       -- sotto è una pozzanghera

local function Punto(x, z) return { x, GetSurfaceHeight(x, z), z } end

local function PartenzaDi(brain)
    local x, z = brain:GetArmyStartPos()
    return Punto(x, z)
end

local function PerXZ(a, b)
    if a.Posizione[1] ~= b.Posizione[1] then return a.Posizione[1] < b.Posizione[1] end
    return a.Posizione[3] < b.Posizione[3]
end

-- Con le partenze nascoste si sa solo quello che si vede in lobby: in quale gruppo sta ogni avversario
local function Possibili(miei, nomiNemici)
    local posti = Mappa.Posti()
    local ammessi = nil
    local gruppi = ScenarioInfo.Options.RandomPositionGroups
    if gruppi then
        ammessi = {}
        for _, gruppo in gruppi do
            local conNemico = false
            for _, n in gruppo do
                if posti[n] and nomiNemici[posti[n].Name] then conNemico = true end
            end
            if conNemico then
                for _, n in gruppo do ammessi[n] = true end
            end
        end
    end
    local possibili = {}
    for n, posto in posti do
        if not miei[posto.Name] and (not ammessi or ammessi[n]) then
            table.insert(possibili, { Posizione = Punto(posto.position[1], posto.position[3]), Certa = false })
        end
    end
    if next(nomiNemici) and not possibili[1] then error('territorio: ci sono nemici ma nessuna partenza possibile') end
    -- per posizione e non per numero: dopo il sorteggio il marker di un'armata sta dove parte davvero
    table.sort(possibili, PerXZ)
    return possibili
end

function Partenze(brain)
    local nascoste = NASCOSTE[ScenarioInfo.Options.TeamSpawn]
    local alleati, nemici = {}, {}
    local miei, nomiNemici = { [brain.Name] = true }, {}
    for i = 1, table.getn(ArmyBrains) do
        local altro = ArmyBrains[i]
        if i ~= brain.Army and not ArmyIsCivilian(i) then
            if IsAlly(brain.Army, i) then
                miei[altro.Name] = true
                table.insert(alleati, PartenzaDi(altro))
            elseif IsEnemy(brain.Army, i) then
                nomiNemici[altro.Name] = true
                if not nascoste then table.insert(nemici, { Posizione = PartenzaDi(altro), Certa = true }) end
            end
        end
    end
    if nascoste then nemici = Possibili(miei, nomiNemici) end
    return { Casa = PartenzaDi(brain), Alleati = alleati, Nemici = nemici }
end

-- Etichetta di dove arriva un ingegnere, o nil
local function Galleggia(posizione)
    local foglia = import('/lua/sim/navgenerator.lua').NavGrids.Hover:FindLeafXZ(posizione[1], posizione[3])
    if foglia and foglia.Label > 0 then return foglia.Label end
    return nil
end

local function Modo(partenza, zona, galleggia)
    local z = partenza.zona
    if z and z.Strato == 'Terra' and zona.Strato == 'Terra' and z.Etichetta == zona.Etichetta then return 'terra' end
    if partenza.galleggia and partenza.galleggia == galleggia then return 'anfibio' end
    return 'aria'
end

local function InLinea(partenza, zona)
    return VDist2(partenza.posizione[1], partenza.posizione[3], zona.Centro[1], zona.Centro[3])
end

local function CreaMari(dati, zone, nemici)
    local mari, perEtichetta = {}, {}
    for id = 1, table.getn(dati.Zone) do
        local zona = dati.Zone[id]
        if zona.Strato == 'Mare' then
            local mare = perEtichetta[zona.Etichetta]
            if not mare then
                mare = { Etichetta = zona.Etichetta, Zone = {}, Area = 0, Cantieri = {}, Giacimenti = 0, Partenze = 0 }
                perEtichetta[zona.Etichetta] = mare
                table.insert(mari, mare)
            end
            table.insert(mare.Zone, id)
            mare.Area = mare.Area + zona.Area
            if zona.Spazio >= SPAZIO_CANTIERE and zone[id].DaCasa ~= 'aria' and zone[id].Posizione <= 0.5 then
                table.insert(mare.Cantieri, id)
            end
        end
    end

    local function PerDistanza(a, b)
        if zone[a].Distanza ~= zone[b].Distanza then return zone[a].Distanza < zone[b].Distanza end
        return a < b
    end

    local function Nemica(posizione)
        for i = 1, table.getn(nemici) do
            local n = nemici[i].Posizione
            if VDist2(posizione[1], posizione[3], n[1], n[3]) < 1 then return true end
        end
        return false
    end

    for m = 1, table.getn(mari) do
        local mare = mari[m]
        table.sort(mare.Cantieri, PerDistanza)
        local visti = {}
        for i = 1, table.getn(mare.Zone) do
            local bersagli = dati.Zone[mare.Zone[i]].Bersagli
            for j = 1, table.getn(bersagli) do
                local b = bersagli[j]
                if b.Distanza <= GITTATA_NAVE and not visti[b.Posizione] then
                    visti[b.Posizione] = true
                    if b.Tipo == 'Giacimento' then
                        if b.Zona and zone[b.Zona].Posizione > 0.5 then mare.Giacimenti = mare.Giacimenti + 1 end
                    elseif Nemica(b.Posizione) then
                        mare.Partenze = mare.Partenze + 1
                    end
                end
            end
        end
        mare.Utile = mare.Area >= AREA_MARE and table.getn(mare.Cantieri) > 0 and (mare.Giacimenti > 0 or mare.Partenze > 0)
    end
    return mari
end

function Calcola(partenze)
    local dati = Mappa.Prepara()

    local distanze = {} -- [zona] = Distanze(zona), che costa
    local function Info(posizione)
        local zona = Mappa.ZonaDi(posizione)
        local piedi = nil
        if zona and zona.Strato == 'Terra' then
            piedi = distanze[zona.Id]
            if not piedi then
                piedi = Mappa.Distanze(zona.Id)
                distanze[zona.Id] = piedi
            end
        end
        local galleggia = Galleggia(zona and zona.Centro or posizione)
        return { posizione = posizione, zona = zona, piedi = piedi, galleggia = galleggia }
    end

    local casa = Info(partenze.Casa)
    local nemici, certi = {}, true
    for i = 1, table.getn(partenze.Nemici) do
        nemici[i] = Info(partenze.Nemici[i].Posizione)
        if not partenze.Nemici[i].Certa then certi = false end
    end

    -- chi viene dopo sovrascrive: mia, poi nemica, possibile, alleata
    local chi = {}
    local function Segna(posizione, nome)
        local zona = Mappa.ZonaDi(posizione)
        if zona then chi[zona.Id] = nome end
    end
    for i = 1, table.getn(partenze.Alleati) do Segna(partenze.Alleati[i], 'alleata') end
    for i = 1, table.getn(partenze.Nemici) do
        if not partenze.Nemici[i].Certa then Segna(partenze.Nemici[i].Posizione, 'possibile') end
    end
    for i = 1, table.getn(partenze.Nemici) do
        if partenze.Nemici[i].Certa then Segna(partenze.Nemici[i].Posizione, 'nemica') end
    end
    Segna(partenze.Casa, 'mia')

    local zone, quante = {}, { terra = 0, anfibio = 0, aria = 0 }
    for id = 1, table.getn(dati.Zone) do
        local zona = dati.Zone[id]
        local galleggia = Galleggia(zona.Centro)
        local daCasa = Modo(casa, zona, galleggia)
        local aPiedi = casa.piedi and casa.piedi[id]
        local inLinea = InLinea(casa, zona)
        local voce = { Partenza = chi[id], DaCasa = daCasa, Distanza = inLinea, Posizione = 0 }
        if daCasa == 'terra' and aPiedi then voce.Distanza = aPiedi end

        local massima = nil
        for i = 1, table.getn(nemici) do
            local n = nemici[i]
            local verso = Modo(n, zona, galleggia)
            if not voce.VersoNemico or MODI[verso] < MODI[voce.VersoNemico] then voce.VersoNemico = verso end

            local mia, sua = inLinea, InLinea(n, zona)
            -- le due distanze dello stesso tipo; a piedi non dicono niente se partiamo dalla stessa zona
            if aPiedi and n.piedi and n.piedi[id] and casa.zona.Id ~= n.zona.Id then mia, sua = aPiedi, n.piedi[id] end
            local posizione = 0
            if mia + sua > 0 then posizione = mia / (mia + sua) end
            if not massima or posizione > massima then
                massima = posizione
                voce.Posizione, voce.DistanzaNemico = posizione, sua
            end
        end
        zone[id] = voce
        quante[daCasa] = quante[daCasa] + 1
    end

    local mari = CreaMari(dati, zone, partenze.Nemici)
    local utili = 0
    for i = 1, table.getn(mari) do
        if mari[i].Utile then utili = utili + 1 end
    end
    local idCasa = casa.zona and casa.zona.Id
    return {
        Casa = idCasa, Zone = zone, Mari = mari,
        Riassunto = string.format('casa=%s nemici=%d certi=%s terra=%d anfibio=%d aria=%d mari=%d utili=%d',
            tostring(idCasa or 'nessuna'), table.getn(partenze.Nemici), certi and 'si' or 'no',
            quante.terra, quante.anfibio, quante.aria, table.getn(mari), utili),
    }
end

function Prepara(brain)
    return Calcola(Partenze(brain))
end
