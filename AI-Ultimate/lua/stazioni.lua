-- Le stazioni di ingegneria: quando chiederne una a cantieri.lua. Il posto lo sceglie base.lua.
-- Lavorano da sole: qui non si danno ordini. Lo stato sta in `brain.Stazioni`.
-- Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Catalogo = import('/mods/AI-Ultimate/lua/catalogo.lua')
local Cantieri = import('/mods/AI-Ultimate/lua/cantieri.lua')
local Produzione = import('/mods/AI-Ultimate/lua/produzione.lua')
local Recupero = import('/mods/AI-Ultimate/lua/recupero.lua')
local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')
local Base = import('/mods/AI-Ultimate/lua/base.lua')
local Pianta = import('/mods/AI-Ultimate/lua/pianta.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_GIRO = 50
local OGNI_RIGA = 300
local AVANZA_DA = 300
local SENZA_MANO = 1200
local SENZA_POSTO = 1200

local OCCUPATE_BASTANO = 0.8

local STAZIONI = categories.STRUCTURE * categories.ENGINEERSTATION
local FABBRICHE = categories.STRUCTURE * categories.FACTORY

local function Viva(u) return not (u:BeenDestroyed() or u.Dead) end
local function Finita(u) return u:GetFractionComplete() >= 1 end
local function PerId(a, b) return tonumber(a.Unita.EntityId) < tonumber(b.Unita.EntityId) end

------------------------------------------------------------------------------------------------
-- Quale stazione

-- La forza di costruzione: quella dei droni che nascono con lei, se ne ha; 0 se non si sa
local function Forza(bp)
    local droni = bp.Economy.EngineeringPods
    if not droni then return bp.Economy.BuildRate or 0 end
    local forza = 0
    for i = 1, table.getn(droni) do
        local id = droni[i].CreateWithUnit and droni[i].PodUnitID
        if id then
            local drone = __blueprints[string.lower(id)]
            forza = forza + (drone and drone.Economy and drone.Economy.BuildRate or 0)
        end
    end
    return forza
end

-- l'ordine di __blueprints cambia da un PC all'altro: a parità decide l'Id
local function PiuConveniente(a, b)
    if a.PerForza ~= b.PerForza then return a.PerForza < b.PerForza end
    return a.Id < b.Id
end

local function Candidati()
    local lista = {}
    for id, bp in __blueprints do
        local c = type(id) == 'string' and bp.CategoriesHash
        if c and c.STRUCTURE and c.ENGINEERSTATION and not c.EXPERIMENTAL and bp.Physics and bp.Economy
            and bp.Economy.BuildCostMass and bp.Economy.BuildTime and Catalogo.SuTerra(Catalogo.Strati(bp)) then
            local forza = Forza(bp)
            if forza > 0 and Base.Portata(id) then
                table.insert(lista, { Id = id, Massa = bp.Economy.BuildCostMass, PerForza = bp.Economy.BuildCostMass / forza })
            end
        end
    end
    table.sort(lista, PiuConveniente)
    return lista
end

-- La scelta si rifà quando cambia l'insieme dei tipi di mani; comandante e subcomandanti contano uno per uno
local function Aggiorna(brain)
    local Z = brain.Stazioni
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
    if firma == Z.Firma then return end
    Z.Firma, Z.Scelta = firma, nil
    Z.Candidati = Z.Candidati or Candidati()
    for i = 1, table.getn(Z.Candidati) do
        for j = 1, table.getn(uno) do
            if uno[j]:CanBuild(Z.Candidati[i].Id) then
                Z.Scelta = Z.Candidati[i]
                return
            end
        end
    end
end

------------------------------------------------------------------------------------------------
-- Che cosa c'è

local function Centro(id, punto)
    local x0, z0, x1, z1 = Pianta.Rettangolo(id, punto[1], punto[3])
    return (x0 + x1) / 2, (z0 + z1) / 2
end

-- Un edificio nello stesso punto di un altro (un potenziamento) si conta una volta. Per punto, non scorrendo la lista:
-- con decine di stazioni il giro costerebbe il doppio
local function Punto(x, z) return math.floor(x + 0.5) * 10000 + math.floor(z + 0.5) end

local function Segna(lista, presi, id, x, z)
    local punto = Punto(x, z)
    if not presi[punto] then
        presi[punto] = true
        table.insert(lista, { X = x, Z = z, Portata = Base.Portata(id) })
    end
end

local function Lavoro(brain, chiave)
    local lavori = brain.Cantieri.Lavori
    for i = 1, table.getn(lavori) do
        if lavori[i].Chiave == chiave then return lavori[i] end
    end
    return nil
end

-- Le stazioni finite, iniziate, con un posto nei cantieri e quelle che recupero.lua sta rifacendo.
-- Il secondo valore sono le unità, il terzo i punti dove ce n'è già una
local function Stazioni(brain)
    local tutte = brain:GetListOfUnits(STAZIONI, false)
    local lista, unita, presi, nate = {}, {}, {}, {}
    for i = 1, table.getn(tutte) do
        local u = tutte[i]
        if Viva(u) then
            local x, z = Centro(u:GetUnitId(), u:GetPosition())
            table.insert(unita, u)
            Segna(lista, presi, u:GetUnitId(), x, z)
            nate[Punto(x, z)] = true
        end
    end
    local _, _, rifacendo = Recupero.InAttesaDi(brain, 'stazione')
    local senzaPosto = table.getn(rifacendo)
    local lavori = brain.Cantieri.Lavori
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        if l.Punto and Pianta.Forma(l.Blueprint).Ruolo == 'stazione' then
            local x, z = Centro(l.Blueprint, l.Punto)
            if string.sub(l.Chiave, 1, 5) == 'rifa:' and not nate[Punto(x, z)] then senzaPosto = senzaPosto - 1 end
            Segna(lista, presi, l.Blueprint, x, z)
        end
    end
    -- le altre stanno ancora dov'erano: la pianta ricorda il posto. Lei ricorda anche quelle morte a metà, che
    -- recupero.lua non rifà: per questo solo quante ne aspetta lui
    local P = brain.Base.Pianta
    local cose = P and P.Cose or {}
    for i = 1, table.getn(cose) do
        local c = cose[i]
        if senzaPosto > 0 and c.Stato == 'persa' and c.Ruolo == 'stazione' and not presi[Punto(c.X, c.Z)] then
            Segna(lista, presi, c.Id, c.X, c.Z)
            senzaPosto = senzaPosto - 1
        end
    end
    return lista, unita, nate
end

local function Quante(stazioni, f)
    local quante = 0
    for i = 1, table.getn(stazioni) do
        local s = stazioni[i]
        if Base.Arriva(s.Portata, s.X, s.Z, f.X, f.Z, f.Lato) then quante = quante + 1 end
    end
    return quante
end

-- Le fabbriche di terra e d'aria: tutte, anche in costruzione, e quelle finite in ordine di EntityId
local function Fabbriche(brain, stazioni)
    local tutte, finite = {}, {}
    local unita = brain:GetListOfUnits(FABBRICHE, false)
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if Viva(u) and Produzione.ZonaDi(u:GetBlueprint().CategoriesHash) then
            local id = u:GetUnitId()
            local x, z = Centro(id, u:GetPosition())
            local f = { Unita = u, Id = id, X = x, Z = z, Lato = Pianta.Forma(id).LatoX }
            f.Arrivano = Quante(stazioni, f)
            table.insert(tutte, f)
            if Finita(u) then table.insert(finite, f) end
        end
    end
    table.sort(finite, PerId)
    return tutte, finite
end

------------------------------------------------------------------------------------------------
-- La richiesta

local function Ritira(brain, motivo)
    local Z = brain.Stazioni
    Diario.Scrivi(brain, 'stazioni', string.format('ritira chiave=%s perche=%s', Z.Chiesta.Chiave, motivo))
    Z.Chiesta = nil
    if motivo == 'posto' then Z.NonPrima = GetGameTick() + SENZA_POSTO end
end

-- Se il posto dato serve a qualcuno: la stazione chiesta è già fra quelle contate
local function Utile(id, x, z, fabbriche)
    local portata = Base.Portata(id)
    for i = 1, table.getn(fabbriche) do
        local f = fabbriche[i]
        if f.Arrivano <= Base.STAZIONI_PER_FABBRICA and Base.Arriva(portata, x, z, f.X, f.Z, f.Lato) then return true end
    end
    return false
end

local function Rivedi(brain, nate, fabbriche)
    local Z, C = brain.Stazioni, brain.Cantieri
    local r = Z.Chiesta
    if not r then return end
    if C.Soddisfatte[r.Chiave] then
        Z.Chiesta = nil
        return
    end
    if (C.SenzaPosto[r.Blueprint] or -1) >= r.Creata and C.Falliti[r.Chiave] then return Ritira(brain, 'posto') end
    local l = Lavoro(brain, r.Chiave)
    local x, z
    if l and l.Punto then x, z = Centro(r.Blueprint, l.Punto) end
    if x and nate[Punto(x, z)] then return end -- è nata: si finisce
    if brain.Pressione.Attacco then return Ritira(brain, 'attacco') end
    -- base.lua un posto lo dà comunque, anche lontano da tutto: senza questo se ne farebbero all'infinito
    if x and not Utile(r.Blueprint, x, z, fabbriche) then return Ritira(brain, 'posto') end
    if l and (l.Mani[1] or l.Stato == 'sospeso') then
        r.Presa = GetGameTick()
    elseif GetGameTick() - r.Presa >= SENZA_MANO then
        return Ritira(brain, 'mani')
    end
end

-- La fabbrica bisognosa con meno stazioni; se non c'è, perché
local function Bisognosa(brain, finite)
    local scelta, adatte = nil, false
    for i = 1, table.getn(finite) do
        local f = finite[i]
        local zona = Produzione.ZonaDi(f.Unita:GetBlueprint().CategoriesHash)
        local stato = brain.Produzione.Stato[zona]
        if (Produzione.Livello(f.Id) > 1 or brain.Sviluppo.Meta[zona] == 1)
            and not f.Unita:IsUnitState('Upgrading') and not brain.Produzione.Riservate[f.Unita]
            and stato and stato.Occupate and stato.Occupate >= OCCUPATE_BASTANO then
            adatte = true
            if f.Arrivano < Base.STAZIONI_PER_FABBRICA and (not scelta or f.Arrivano < scelta.Arrivano) then scelta = f end
        end
    end
    if scelta then return scelta end
    return nil, adatte and 'piene' or 'occupate'
end

-- Torna '-' se ha chiesto o sta già chiedendo, se no il motivo
local function Chiedi(brain, finite)
    local Z = brain.Stazioni
    local tick = GetGameTick()
    if Z.Chiesta then return '-' end
    local p = brain.Pressione
    if p.Attacco or p.Scoperta then return 'attacco' end
    if tick < Z.NonPrima then return 'posto' end
    if not Z.Scelta then return 'livello' end
    local dal = brain.Sviluppo.AvanzaDal
    if not (dal and tick - dal >= AVANZA_DA) or Bilancio.Conto(brain, 'MASS').Scorta < Z.Scelta.Massa then
        return 'massa'
    end
    local f, no = Bisognosa(brain, finite)
    if not f then return no end
    Z.Numero = Z.Numero + 1
    Z.Chiesta = {
        Chiave = 'stazione:' .. Z.Numero, Voce = 'Fabbriche', Lato = 'militare', Blueprint = Z.Scelta.Id,
        Creata = tick, Presa = tick,
    }
    Diario.Scrivi(brain, 'stazioni', string.format('chiede cosa=%s chiave=%s fabbrica=%s arrivano=%d',
        Z.Scelta.Id, Z.Chiesta.Chiave, f.Id, f.Arrivano))
    return '-'
end

------------------------------------------------------------------------------------------------

-- Il motore dovrebbe farle lavorare da sole: si misura se è vero
local function Lavora(u)
    if u:GetFocusUnit() then return true end
    for _, dati in u.PodData or {} do
        local drone = dati.PodHandle
        if drone and Viva(drone) and drone:GetFocusUnit() then return true end
    end
    return false
end

local function Riferisci(brain, unita, finite, no)
    local quante, lavorano, forza, piene = 0, 0, 0, 0
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if Finita(u) then
            quante = quante + 1
            forza = forza + Forza(u:GetBlueprint())
            if Lavora(u) then lavorano = lavorano + 1 end
        end
    end
    for i = 1, table.getn(finite) do
        if finite[i].Arrivano >= Base.STAZIONI_PER_FABBRICA then piene = piene + 1 end
    end
    Diario.Scrivi(brain, 'stazioni', string.format(
        'stazioni finite=%d lavorano=%d forza=%d chieste=%d fabbriche=%d piene=%d no=%s', quante, lavorano, forza,
        brain.Stazioni.Chiesta and 1 or 0, table.getn(finite), piene, no))
end

local function Giro(brain)
    local Z = brain.Stazioni
    local inizio = GetSystemTimeSecondsOnlyForProfileUse()
    Aggiorna(brain)
    local stazioni, unita, nate = Stazioni(brain)
    local fabbriche, finite = Fabbriche(brain, stazioni)
    Rivedi(brain, nate, fabbriche)
    local no = Chiedi(brain, finite)
    Cantieri.Elenco(brain, 'stazioni', Z.Chiesta and { Z.Chiesta } or {})
    if GetGameTick() >= Z.ProssimaRiga then
        Z.ProssimaRiga = Z.ProssimaRiga + OGNI_RIGA
        Riferisci(brain, unita, finite, no)
    end
    Z.Millisecondi = math.max(Z.Millisecondi, (GetSystemTimeSecondsOnlyForProfileUse() - inizio) * 1000)
end

local function Ciclo(brain)
    while true do
        Giro(brain)
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(DURATA_GIRO + 1)
    end
end

function Crea(brain)
    brain.Stazioni = {
        Candidati = nil, -- le stazioni dei blueprint, la più conveniente per prima: una volta
        Firma = nil, -- i tipi di mani per cui vale la scelta
        Scelta = nil, -- { Id, Massa, PerForza }, o nil se nessuna mano ne sa fare
        Chiesta = nil, -- la richiesta aperta, una alla volta
        Numero = 0,
        NonPrima = 0, -- dopo un posto mancato
        ProssimaRiga = OGNI_RIGA,
        Millisecondi = 0, -- del giro più lento
    }
end

function Avvia(brain)
    brain:ForkThread(Ciclo)
end
