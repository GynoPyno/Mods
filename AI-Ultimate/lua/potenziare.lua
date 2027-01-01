-- Potenzia radar e scudi finiti in base, uno alla volta in tutto, quando l'energia regge anche dopo.
-- Lo stato sta in `brain.Potenziare`. Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')
local Catalogo = import('/mods/AI-Ultimate/lua/catalogo.lua')
local Produzione = import('/mods/AI-Ultimate/lua/produzione.lua')
local Pressione = import('/mods/AI-Ultimate/lua/pressione.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_GIRO = 50
local OGNI_RIGA = 300
local PARTENZA_ENTRO = 50
local RIPROVA = 600

local MARGINE_ENERGIA = 1.2

local function Viva(u) return not (u:BeenDestroyed() or u.Dead) end
local function Finita(u) return u:GetFractionComplete() >= 1 end
local function Mantenimento(bp) return bp.Economy.MaintenanceConsumptionPerSecondEnergy or 0 end
local function PerEta(a, b) return tonumber(a.EntityId) < tonumber(b.EntityId) end

------------------------------------------------------------------------------------------------
-- Dai blueprint

-- In che cosa può diventare, o nil
local function Sopra(bp)
    local id = bp.Economy and bp.General and bp.General.UpgradesTo
    if not id or id == '' then return nil end
    id = string.lower(id)
    local nuovo = __blueprints[id]
    if not nuovo or not nuovo.Economy or nuovo.CategoriesHash.EXPERIMENTAL then return nil end
    return id
end

local function Info(brain, id)
    local info = brain.Potenziare.Info[id]
    if not info then
        local bp = __blueprints[id]
        local ruolo, sopra = Catalogo.Ruolo(bp), nil
        if ruolo == 'radar' or ruolo == 'scudo' then sopra = Sopra(bp) end
        info = {
            Ruolo = ruolo, Livello = Produzione.Livello(id), Sopra = sopra,
            Serve = sopra and Produzione.Livello(sopra), -- la meta che occorre: il livello di quello che si ottiene
            Generatore = bp.CategoriesHash.ENERGYPRODUCTION and bp.Economy and bp.Economy.BuildCostMass or nil,
        }
        brain.Potenziare.Info[id] = info
    end
    return info
end

local function Modello(u, id)
    local nuovo, vecchio = __blueprints[id], u:GetBlueprint()
    local tempo, energia, massa = import('/lua/game.lua').GetConstructEconomyModel(u, nuovo.Economy, vecchio.Economy)
    return {
        Voce = 'PotenziaMilitare', Lato = 'militare', Massa = massa / tempo, Energia = energia / tempo,
        Mantenimento = Mantenimento(nuovo) - Mantenimento(vecchio), Costo = massa, SenzaTraccia = true,
    }
end

------------------------------------------------------------------------------------------------
-- Che cosa c'è

local function Guarda(brain)
    local g = { Radar = {}, Scudi = {}, Generatori = {}, LivelloRadar = 0, ScudiPerLivello = { 0, 0, 0 } }
    local strutture = brain:GetListOfUnits(categories.STRUCTURE, false)
    for i = 1, table.getn(strutture) do
        local u = strutture[i]
        if Viva(u) and Finita(u) then
            local info = Info(brain, u:GetUnitId())
            if info.Generatore then
                table.insert(g.Generatori, { Posto = u:GetPosition(), Massa = info.Generatore })
            end
            if (info.Ruolo == 'radar' or info.Ruolo == 'scudo') and Pressione.InBase(brain, u:GetPosition()) then
                if info.Ruolo == 'radar' then
                    table.insert(g.Radar, u)
                    g.LivelloRadar = math.max(g.LivelloRadar, info.Livello)
                else
                    table.insert(g.Scudi, u)
                    g.ScudiPerLivello[info.Livello] = g.ScudiPerLivello[info.Livello] + 1
                end
            end
        end
    end
    return g
end

-- Il passo che `u` può fare adesso, o nil
local function Passo(brain, u, meta, tick)
    local info = Info(brain, u:GetUnitId())
    if not info.Sopra or info.Serve < 2 or info.Serve > meta or tick < (brain.Potenziare.Esclusi[u] or 0)
        or u:IsUnitState('Upgrading') or not u:CanBuild(info.Sopra) then
        return nil
    end
    return { Unita = u, In = info.Sopra, Copre = 0 }
end

-- Il radar (uno solo: il più avanzato, a parità il più vecchio) e poi gli scudi
local function Candidati(brain, g, tick)
    local meta = math.max(brain.Sviluppo.Meta.terra, brain.Sviluppo.Meta.aria)
    local radar, scudi = nil, {}
    for i = 1, table.getn(g.Radar) do
        local u = g.Radar[i]
        if Info(brain, u:GetUnitId()).Livello == g.LivelloRadar and (not radar or PerEta(u, radar)) then radar = u end
    end
    for i = 1, table.getn(g.Scudi) do
        local passo = Passo(brain, g.Scudi[i], meta, tick)
        if passo then table.insert(scudi, passo) end
    end
    return radar and Passo(brain, radar, meta, tick), scudi
end

-- La massa di generatori sotto la bolla
local function Copre(u, generatori)
    local raggio = u:GetBlueprint().Defense.Shield.ShieldSize / 2
    local p, massa = u:GetPosition(), 0
    for i = 1, table.getn(generatori) do
        local q = generatori[i].Posto
        if VDist2(p[1], p[3], q[1], q[3]) <= raggio then massa = massa + generatori[i].Massa end
    end
    return massa
end

------------------------------------------------------------------------------------------------
-- Cominciare

local function Conta(brain, motivo)
    local no = brain.Potenziare.No
    no[motivo] = (no[motivo] or 0) + 1
end

local function EnergiaRegge(brain, modello)
    local e = Bilancio.Conto(brain, 'ENERGY')
    return e.Entrata - e.Richiesta >= MARGINE_ENERGIA * (modello.Energia + modello.Mantenimento)
end

local function Ordina(brain, passo, modello)
    local u = passo.Unita
    local cosa = u:GetUnitId()
    IssueClearCommands({ u })
    IssueUpgrade({ u }, passo.In)
    local p = u:GetPosition()
    brain.Potenziare.Lavoro = { Unita = u, Cosa = cosa, In = passo.In, Posto = { p[1], p[2], p[3] }, Tick = GetGameTick() }
    Diario.Scrivi(brain, 'potenziare', string.format('potenzia cosa=%s in=%s massa=%d energia=%d mantenimento=%d copre=%d',
        cosa, passo.In, math.floor(modello.Massa), math.floor(modello.Energia), math.floor(modello.Mantenimento),
        math.floor(passo.Copre)))
end

local function Scelta(brain, g, tick)
    local radar, scudi = Candidati(brain, g, tick)
    if not (radar or scudi[1]) then return end
    local p = brain.Pressione
    if p.Attacco or p.Scoperta then
        Conta(brain, p.Attacco and 'attacco' or 'scoperta')
        return
    end

    -- stesso edificio, stessa risposta: si chiede una volta sola per tipo
    local modelli = {}
    local function Regge(passo)
        local id = passo.Unita:GetUnitId()
        if modelli[id] == nil then
            local modello = Modello(passo.Unita, passo.In)
            if EnergiaRegge(brain, modello) then
                modelli[id] = modello
            else
                modelli[id] = false
                Conta(brain, 'energia')
            end
        end
        return modelli[id]
    end
    local function Prova(passo)
        local modello = Regge(passo)
        if not modello then return false end
        local si, motivo = Bilancio.Permesso(brain, modello)
        if not si then
            Conta(brain, motivo)
            modelli[passo.Unita:GetUnitId()] = false
            return false
        end
        Ordina(brain, passo, modello)
        return true
    end

    if radar and Prova(radar) then return end
    local buoni = {}
    for i = 1, table.getn(scudi) do
        if Regge(scudi[i]) then
            scudi[i].Copre = Copre(scudi[i].Unita, g.Generatori)
            table.insert(buoni, scudi[i])
        end
    end
    table.sort(buoni, function(a, b)
        if a.Copre ~= b.Copre then return a.Copre > b.Copre end
        return PerEta(a.Unita, b.Unita)
    end)
    for i = 1, table.getn(buoni) do
        if Prova(buoni[i]) then return end
    end
end

------------------------------------------------------------------------------------------------
-- Seguire quello in corso

-- L'edificio nuovo al suo posto: serve se è finito tutto fra un giro e l'altro e non lo si è mai visto nascere
local function AlPosto(brain, l)
    local lista = brain:GetListOfUnits(categories.STRUCTURE, false)
    for i = 1, table.getn(lista) do
        local u = lista[i]
        if Viva(u) and u:GetUnitId() == l.In then
            local p = u:GetPosition()
            if VDist2(p[1], p[3], l.Posto[1], l.Posto[3]) < 1 then return u end
        end
    end
    return nil
end

local function Segui(brain, tick)
    local S = brain.Potenziare
    local l = S.Lavoro
    local u = l.Unita
    if not Viva(u) then
        -- il vecchio sparisce sia quando il potenziamento riesce sia quando muore
        local nuova = l.Nuova or AlPosto(brain, l)
        if nuova and Viva(nuova) and Finita(nuova) then
            Diario.Scrivi(brain, 'potenziare', 'finito cosa=' .. l.In)
        else
            Diario.Scrivi(brain, 'potenziare', 'perso cosa=' .. l.Cosa)
        end
    elseif u:IsUnitState('Upgrading') then
        local nuova = u:GetFocusUnit()
        if nuova and Viva(nuova) then l.Nuova = nuova end
        l.Partito = true
        return
    elseif l.Partito then
        -- la nuova è stata uccisa a metà: la vecchia resta
        Diario.Scrivi(brain, 'potenziare', 'perso cosa=' .. l.Cosa)
    elseif tick - l.Tick >= PARTENZA_ENTRO then
        Diario.Scrivi(brain, 'potenziare', 'non partito cosa=' .. l.Cosa)
        S.Esclusi[u] = tick + RIPROVA
    else
        return
    end
    S.Lavoro = nil
end

------------------------------------------------------------------------------------------------

local function Riferisci(brain, g)
    local S = brain.Potenziare
    local no = {}
    for motivo in S.No do table.insert(no, motivo) end
    table.sort(no)
    for i = 1, table.getn(no) do no[i] = no[i] .. ':' .. S.No[no[i]] end
    S.No = {}
    local s = g.ScudiPerLivello
    Diario.Scrivi(brain, 'potenziare', string.format('radar=%d scudi=%d/%d/%d corso=%s no=%s', g.LivelloRadar, s[1], s[2],
        s[3], S.Lavoro and S.Lavoro.Cosa or '-', no[1] and table.concat(no, ',') or '-'))
end

local function Giro(brain)
    local S = brain.Potenziare
    local tick = GetGameTick()
    local inizio = GetSystemTimeSecondsOnlyForProfileUse()
    if S.Lavoro then Segui(brain, tick) end
    local g = Guarda(brain)
    if not S.Lavoro then Scelta(brain, g, tick) end
    if tick >= S.ProssimaRiga then
        S.ProssimaRiga = tick + OGNI_RIGA
        Riferisci(brain, g)
    end
    S.Millisecondi = math.max(S.Millisecondi, (GetSystemTimeSecondsOnlyForProfileUse() - inizio) * 1000)
end

local function Ciclo(brain)
    while true do
        Giro(brain)
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(DURATA_GIRO + 1)
    end
end

function Crea(brain)
    brain.Potenziare = {
        Info = {}, -- [UnitId] = { Ruolo, Livello, Sopra, Serve, Generatore }
        Lavoro = nil, -- { Unita, Cosa, In, Posto, Tick, Nuova, Partito }: quello in corso, uno solo
        Esclusi = {}, -- [unità] = tick da cui si riprova
        No = {}, -- [motivo] = no dall'ultima riga
        ProssimaRiga = OGNI_RIGA,
        Millisecondi = 0, -- del giro più lento
    }
end

function Avvia(brain)
    brain:ForkThread(Ciclo)
end
