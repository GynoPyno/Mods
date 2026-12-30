-- Quando l'IA ha guardato ogni punto della mappa, su una griglia grossa: conta il centro della casella.
-- Si scorre sempre per indice: il risultato deve essere identico su ogni PC.

local LATO_MINIMO = 16
local CASELLE_PER_LATO = 64
local ETA_MAI = 300 -- secondi che una casella mai guardata ha in più del tempo di gioco

local function Indice(v, x, z)
    local gx = math.max(0, math.min(v.Largo - 1, math.floor(x / v.Lato)))
    local gz = math.max(0, math.min(v.Alto - 1, math.floor(z / v.Lato)))
    return gz * v.Largo + gx + 1
end

function Crea(brain, dati)
    local larghezza, altezza = ScenarioInfo.size[1], ScenarioInfo.size[2]
    local lato = math.max(LATO_MINIMO, math.max(larghezza, altezza) / CASELLE_PER_LATO)
    local v = { Lato = lato, Largo = math.ceil(larghezza / lato), Alto = math.ceil(altezza / lato), Tick = {}, Zone = {} }
    for id = 1, table.getn(dati.Zone) do v.Zone[id] = {} end
    for gz = 0, v.Alto - 1 do
        for gx = 0, v.Largo - 1 do
            local x, z = (gx + 0.5) * lato, (gz + 0.5) * lato
            local id = dati.ZonaDiCella[math.floor(z / dati.Passo) * dati.Largo + math.floor(x / dati.Passo) + 1]
            if id > 0 then table.insert(v.Zone[id], gz * v.Largo + gx + 1) end
        end
    end
    -- una zona più piccola di una casella può non contenere nessun centro
    for id = 1, table.getn(dati.Zone) do
        if not v.Zone[id][1] then
            local centro = dati.Zone[id].Centro
            v.Zone[id][1] = Indice(v, centro[1], centro[3])
        end
    end
    brain.Vista = v
end

function Segna(brain, unita)
    if unita:GetFractionComplete() < 1 then return end
    local intel = unita.Blueprint.Intel
    if not intel or not intel.VisionRadius or intel.VisionRadius == 0 then return end
    local raggio = unita:GetIntelRadius('Vision') -- un aereo a terra vede la metà
    local v, tick = brain.Vista, GetGameTick()
    local lato = v.Lato
    local posizione = unita:GetPosition()
    local x, z = posizione[1], posizione[3]
    for gz = math.max(0, math.floor((z - raggio) / lato)), math.min(v.Alto - 1, math.floor((z + raggio) / lato)) do
        for gx = math.max(0, math.floor((x - raggio) / lato)), math.min(v.Largo - 1, math.floor((x + raggio) / lato)) do
            local dx, dz = (gx + 0.5) * lato - x, (gz + 0.5) * lato - z
            if dx * dx + dz * dz <= raggio * raggio then v.Tick[gz * v.Largo + gx + 1] = tick end
        end
    end
end

function Quando(brain, posizione)
    local v = brain.Vista
    return v.Tick[Indice(v, posizione[1], posizione[3])] or false
end

local function Caselle(brain, id)
    local caselle = brain.Vista.Zone[id]
    if not caselle then error('vista: zona sconosciuta ' .. tostring(id)) end
    return caselle
end

-- Quanta parte della zona è stata guardata dal tick `da` in poi, fra 0 e 1
function Dopo(brain, id, da)
    local tick, caselle = brain.Vista.Tick, Caselle(brain, id)
    local viste, n = 0, table.getn(caselle)
    for i = 1, n do
        local t = tick[caselle[i]]
        if t and t >= da then viste = viste + 1 end
    end
    return viste / n
end

function Zona(brain, id)
    local v = brain.Vista
    local caselle = Caselle(brain, id)
    local tick, secondi = GetGameTick(), GetGameTimeSeconds()
    local somma, viste, n = 0, 0, table.getn(caselle)
    for i = 1, n do
        local t = v.Tick[caselle[i]]
        if t then
            viste = viste + 1
            somma = somma + (tick - t) / 10
        else
            somma = somma + secondi + ETA_MAI
        end
    end
    return { Eta = somma / n, Vista = viste / n }
end
