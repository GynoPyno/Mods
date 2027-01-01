-- Che cosa si ricostruisce di quello che è caduto, e quali nostri T1 si recuperano.
-- Qui si tengono gli elenchi e si risponde: gli ordini li dà cantieri.lua. Lo stato sta in brain.Recupero.
-- Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Catalogo = import('/mods/AI-Ultimate/lua/catalogo.lua')
local Pressione = import('/mods/AI-Ultimate/lua/pressione.lua')
local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')
local Pianta = import('/mods/AI-Ultimate/lua/pianta.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_VOCE = 3000 -- poi Pianta ha dimenticato il posto
local PAUSA = 100
local SPAZIO_RECENTE = 600

local SCORTA_SECONDI = 10 -- sotto questi secondi di entrate la massa manca
local MARGINE_DOMANDA = 1.25 -- più largo di quello dell'economia, che se no richiede subito il generatore
local MARGINE_FISSO = 1.1
local SUPERIORI_BASTANO = 4

-- queste le rifà già l'economia
local DELL_ECONOMIA = { estrattore = true, idrocarburi = true, energia = true, fabbricatore = true, magazzino = true }
local DIFESE = { torretta = true, contraerea = true, scudo = true, antimissile = true, antiatomica = true,
    artiglieria = true }

local function Viva(u) return not (u:BeenDestroyed() or u.Dead) end
local function Finita(u) return u:GetFractionComplete() >= 1 end
local function Intero(x) return math.floor(x + 0.5) end

local function Livello(c)
    if c.EXPERIMENTAL then return 4 end
    return c.TECH3 and 3 or c.TECH2 and 2 or 1
end

-- I nostri edifici finiti in base
local function InPiedi(brain)
    local tutti = brain:GetListOfUnits(categories.STRUCTURE, false)
    local lista = {}
    for i = 1, table.getn(tutti) do
        local u = tutti[i]
        if Viva(u) and Finita(u) and Pressione.InBase(brain, u:GetPosition()) then table.insert(lista, u) end
    end
    return lista
end

local function HaT3(brain)
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        if mani[i].Livello >= 3 and Viva(mani[i].Unita) then return true end
    end
    return false
end

-- Torrette e contraeree T1 occupano spazio e non servono più: con il T3 e abbastanza di quel ruolo sopra il T1
local function Superate(brain, ruolo, livello)
    if livello ~= 1 or (ruolo ~= 'torretta' and ruolo ~= 'contraerea') or not HaT3(brain) then return false end
    local quante = 0
    local lista = InPiedi(brain)
    for i = 1, table.getn(lista) do
        local bp = lista[i]:GetBlueprint()
        if Livello(bp.CategoriesHash) >= 2 and Catalogo.Ruolo(bp) == ruolo then quante = quante + 1 end
    end
    return quante >= SUPERIORI_BASTANO
end

------------------------------------------------------------------------------------------------
-- Ricostruire

local function Chiave(voce) return 'rifa:' .. voce.Numero end

local function Lavoro(brain, chiave)
    local lavori = brain.Cantieri.Lavori
    for i = 1, table.getn(lavori) do
        if lavori[i].Chiave == chiave then return lavori[i] end
    end
    return nil
end

local function Nata(brain, chiave)
    local l = Lavoro(brain, chiave)
    return l ~= nil and l.Bersaglio ~= nil and Viva(l.Bersaglio)
end

-- Lo stesso blueprint, o quello da cui si potenzia: una principale T2 o T3 non la costruisce nessuno
local function Come(brain, id)
    local mani = brain.Cantieri.Mani
    while id do
        for i = 1, table.getn(mani) do
            if Viva(mani[i].Unita) and mani[i].Unita:CanBuild(id) then return id end
        end
        local sotto = __blueprints[id].General and __blueprints[id].General.UpgradesFrom
        id = sotto and __blueprints[string.lower(sotto)] and string.lower(sotto) or nil
    end
    return nil
end

function Morta(brain, unita)
    local bp = unita:GetBlueprint()
    local c = bp.CategoriesHash
    if not c.STRUCTURE then return end
    local R = brain.Recupero
    R.Uccisi[unita] = true -- prima dei filtri: serve anche per il generatore che si stava recuperando
    if c.WALL or c.MASSSTORAGE or not Finita(unita) or not Pressione.InBase(brain, unita:GetPosition()) then return end
    local ruolo = Catalogo.Ruolo(bp)
    if DELL_ECONOMIA[ruolo] then return end
    -- appena finito e il lavoro non è ancora chiuso: chi l'aveva chiesto lo richiede
    local lavori = brain.Cantieri.Lavori
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        if l.Bersaglio == unita and not l.Tipo and l.Da then return end
    end

    R.Numero = R.Numero + 1
    local zona = nil
    if (ruolo == 'terra' or ruolo == 'aria') and not (c.NAVAL or c.GATE) then zona = ruolo end
    local voce = {
        Id = unita:GetUnitId(), Ruolo = ruolo, Livello = Livello(c), Tick = GetGameTick(), Numero = R.Numero,
        Massa = bp.Economy.BuildCostMass, Zona = zona,
    }
    table.insert(R.Lista, voce)
    Diario.Scrivi(brain, 'cantieri', string.format('perso da rifare cosa=%s come=%s chiave=%s', voce.Id,
        Come(brain, voce.Id) or '-', Chiave(voce)))
end

-- Le fabbriche di quella zona che si stanno per rifare e non sono ancora nate
function InAttesa(brain, zona)
    local quante = 0
    local lista = brain.Recupero.Lista
    for i = 1, table.getn(lista) do
        if lista[i].Zona == zona and not Nata(brain, Chiave(lista[i])) then quante = quante + 1 end
    end
    return quante
end

-- Quanti pezzi di quel ruolo si stanno chiedendo e non sono ancora nati, quanta massa valgono e quali blueprint sono.
-- Una voce appena caduta (Chiesta nil) non è ancora stata giudicata e conta; una che si è deciso di non rifare adesso
-- (sotto attacco e scoperta, o T1 superata) no.
function InAttesaDi(brain, ruolo)
    local quante, massa, ids = 0, 0, {}
    local lista = brain.Recupero.Lista
    for i = 1, table.getn(lista) do
        local voce = lista[i]
        if voce.Ruolo == ruolo and voce.Chiesta ~= false and not Nata(brain, Chiave(voce)) then
            local id = voce.Chiesta or voce.Id
            quante = quante + 1
            massa = massa + (__blueprints[id].Economy.BuildCostMass or 0)
            table.insert(ids, id)
        end
    end
    return quante, massa, ids
end

-- difese.lua ha una mano su un pezzo nuovo di quel ruolo, chiesto al tick `creata`: la voce più vecchia fra quelle
-- che non si chiedevano (adesso, o dopo quel tick) non si rifà più, o ne nascerebbero due. Il "dopo" serve quando
-- l'attacco finisce: la voce torna richiesta nello stesso giro in cui il pezzo nuovo trova la mano.
function Sostituita(brain, ruolo, creata)
    local lista = brain.Recupero.Lista
    for i = 1, table.getn(lista) do
        local voce = lista[i]
        if voce.Ruolo == ruolo and (voce.Chiesta == false or (voce.Ferma and voce.Ferma >= creata))
            and not Nata(brain, Chiave(voce)) then
            Diario.Scrivi(brain, 'cantieri', string.format('sostituita cosa=%s chiave=%s', voce.Id, Chiave(voce)))
            table.remove(lista, i)
            return
        end
    end
end

local function Scudato(brain, punto)
    local scudi = brain:GetListOfUnits(categories.STRUCTURE * categories.SHIELD, false)
    for i = 1, table.getn(scudi) do
        local u = scudi[i]
        if Viva(u) and Finita(u) and u:ShieldIsOn() then
            local p = u:GetPosition()
            if VDist2(p[1], p[3], punto[1], punto[3]) <= u:GetBlueprint().Defense.Shield.ShieldSize / 2 then
                return true
            end
        end
    end
    return false
end

-- Sotto attacco: il posto che la base darà è sotto uno scudo? Due voci non possono contare sullo stesso posto perso.
local function AlRiparo(brain, chiave, come, presi)
    local l = Lavoro(brain, chiave)
    local punto = l and l.Punto
    if not punto then
        local P = brain.Base and brain.Base.Pianta
        local persa = P and Pianta.Persa(P, come)
        if not persa or presi[persa] then return false end
        presi[persa] = true
        punto = persa.Punto
    end
    return Scudato(brain, punto)
end

local function Gruppo(voce)
    if voce.Ruolo == 'scudo' then return 1, 0 end
    if voce.Ruolo == 'terra' or voce.Ruolo == 'aria' then return 2, 0 end
    if voce.Ruolo == 'radar' then return 3, 0 end
    if DIFESE[voce.Ruolo] then return 4, -voce.Massa end
    return 5, 0
end

local function PerOrdine(a, b)
    local ga, va = Gruppo(a)
    local gb, vb = Gruppo(b)
    if ga ~= gb then return ga < gb end
    if va ~= vb then return va < vb end
    return a.Numero < b.Numero
end

local function HaFabbrica(brain)
    local lista = brain:GetListOfUnits(categories.STRUCTURE * categories.FACTORY, false)
    for i = 1, table.getn(lista) do
        if Viva(lista[i]) and Finita(lista[i]) then return true end
    end
    return false
end

local function Rifare(brain, richieste)
    local R = brain.Recupero
    local tick = GetGameTick()
    for i = table.getn(R.Lista), 1, -1 do
        local voce = R.Lista[i]
        if tick - voce.Tick >= DURATA_VOCE and not Nata(brain, Chiave(voce)) then
            Diario.Scrivi(brain, 'cantieri', string.format('rinuncia cosa=%s chiave=%s', voce.Id, Chiave(voce)))
            table.remove(R.Lista, i)
        end
    end

    local ordinate = {}
    for i = 1, table.getn(R.Lista) do ordinate[i] = R.Lista[i] end
    table.sort(ordinate, PerOrdine)
    local presi = {}
    for i = 1, table.getn(ordinate) do
        local voce = ordinate[i]
        voce.Chiesta = false
        local come = not Superate(brain, voce.Ruolo, voce.Livello) and Come(brain, voce.Id)
        -- senza più fabbriche si rifà anche sotto i colpi, o l'attacco finirebbe solo con la base
        if come and (not brain.Pressione.Attacco or AlRiparo(brain, Chiave(voce), come, presi)
            or (voce.Zona and not HaFabbrica(brain))) then
            voce.Chiesta = come
            table.insert(richieste, {
                Chiave = Chiave(voce), Voce = DIFESE[voce.Ruolo] and 'Difese' or 'Fabbriche', Lato = 'militare',
                Blueprint = come,
            })
        end
        if not voce.Chiesta then voce.Ferma = tick end
    end
end

------------------------------------------------------------------------------------------------
-- Recuperare

local function SenzaSpazio(brain)
    local tick = GetGameTick()
    for _, quando in brain.Cantieri.SenzaPosto do
        if tick - quando <= SPAZIO_RECENTE then return true end
    end
    return false
end

local function HaGeneratoreAlto(brain)
    local lista = brain:GetListOfUnits(categories.STRUCTURE * categories.ENERGYPRODUCTION, false)
    for i = 1, table.getn(lista) do
        local u = lista[i]
        if Viva(u) and Finita(u) then
            local bp = u:GetBlueprint()
            if Livello(bp.CategoriesHash) >= 2 and Catalogo.Ruolo(bp) == 'energia' then return true end
        end
    end
    return false
end

-- 'massa' o 'spazio' se adesso c'è motivo di recuperare un generatore, e se manca lo spazio
local function Motivo(brain)
    local spazio = SenzaSpazio(brain)
    local m = Bilancio.Conto(brain, 'MASS')
    local massa = m.Scorta < SCORTA_SECONDI * m.Entrata and m.Richiesta > m.Entrata
    if not (massa or spazio) or not HaGeneratoreAlto(brain) then return nil end
    local richieste = brain.Economia.Richieste
    for i = 1, table.getn(richieste) do
        if richieste[i].Voce == 'Energia' then return nil end
    end
    return massa and 'massa' or 'spazio', spazio
end

local function Resta(brain, u) return brain.Economia.Entrata - u:GetProductionPerSecondEnergy() end

local function EnergiaBasta(brain, u)
    local e = brain.Economia
    local resta = Resta(brain, u)
    return resta >= MARGINE_DOMANDA * e.Domanda and resta - e.Grosso >= MARGINE_FISSO * e.Fisso
end

-- Il motivo per cui `u` si può recuperare adesso, o nil. Che sia finito si guarda solo quando lo si sceglie: il
-- recupero stesso lo consuma. Cominciato un generatore, la massa non conta più: va su e giù ogni secondo, e nel banco
-- di prova nessun recupero su sette arrivava in fondo.
local function Vale(brain, u, cominciato)
    if brain.Pressione.Attacco or not Viva(u) or u:IsUnitState('Upgrading')
        or not Pressione.InBase(brain, u:GetPosition()) then
        return nil
    end
    local bp = u:GetBlueprint()
    local ruolo, livello = Catalogo.Ruolo(bp), Livello(bp.CategoriesHash)
    if livello ~= 1 then return nil end
    if ruolo == 'energia' then
        if not EnergiaBasta(brain, u) then return nil end
        if cominciato then return brain.Recupero.Perche, SenzaSpazio(brain) end
        return Motivo(brain)
    end
    if Superate(brain, ruolo, livello) then return 'vecchia', SenzaSpazio(brain) end
    return nil
end

local function TocchiFabbrica(P, u)
    local p = u:GetPosition()
    local vicini = Pianta.Vicini(P, Pianta.Rettangolo(u:GetUnitId(), p[1], p[3]))
    for i = 1, table.getn(vicini) do
        local c = vicini[i]
        if c.Stato == 'nostra' and (c.Ruolo == 'terra' or c.Ruolo == 'aria') then return true end
    end
    return false
end

-- Il migliore della lista: valore più basso, poi il più vecchio
local function Primo(lista, valore)
    local scelto, minimo = nil, nil
    for i = 1, table.getn(lista) do
        local u = lista[i]
        local v = valore(u)
        if not scelto or v < minimo or (v == minimo and tonumber(u.EntityId) < tonumber(scelto.EntityId)) then
            scelto, minimo = u, v
        end
    end
    return scelto
end

local function Generatore(brain)
    if not Motivo(brain) then return nil end
    local edifici = InPiedi(brain)
    local lista = {}
    for i = 1, table.getn(edifici) do
        local u = edifici[i]
        local bp = u:GetBlueprint()
        if Livello(bp.CategoriesHash) == 1 and Catalogo.Ruolo(bp) == 'energia' and not u:IsUnitState('Upgrading')
            and EnergiaBasta(brain, u) then
            table.insert(lista, u)
        end
    end
    if not lista[1] then return nil end
    local P = brain.Base and brain.Base.Pianta
    if P then Pianta.Aggiorna(P) end
    -- chi tocca una fabbrica dà ancora il suo bonus
    return Primo(lista, function(u) return (P and TocchiFabbrica(P, u)) and 1 or 0 end)
end

local function Difesa(brain)
    if not HaT3(brain) then return nil end
    local edifici = InPiedi(brain)
    local superate, lista = {}, {}
    for i = 1, table.getn(edifici) do
        local u = edifici[i]
        local bp = u:GetBlueprint()
        local ruolo = Catalogo.Ruolo(bp)
        if (ruolo == 'torretta' or ruolo == 'contraerea') and Livello(bp.CategoriesHash) == 1
            and not u:IsUnitState('Upgrading') then
            if superate[ruolo] == nil then superate[ruolo] = Superate(brain, ruolo, 1) end
            if superate[ruolo] then table.insert(lista, u) end
        end
    end
    local x, z = brain:GetArmyStartPos()
    return Primo(lista, function(u)
        local p = u:GetPosition()
        return VDist2(p[1], p[3], x, z)
    end)
end

local function Recuperare(brain, richieste)
    local R = brain.Recupero
    local tick = GetGameTick()
    local motivo, spazio = nil, nil
    if R.Bersaglio then
        motivo, spazio = Vale(brain, R.Bersaglio, true)
        if not motivo then R.Bersaglio, R.Pausa = nil, tick + PAUSA end
    end
    if not R.Bersaglio and tick >= R.Pausa and not brain.Pressione.Attacco then
        local u = Generatore(brain) or Difesa(brain)
        if u then
            motivo, spazio = Vale(brain, u)
            R.Bersaglio = u
        end
    end
    local u = R.Bersaglio
    if not u then return end
    R.Perche = motivo
    table.insert(richieste, {
        Chiave = 'recupera:' .. u.EntityId, Tipo = 'recupera', Voce = 'Riparazioni', Lato = 'economia',
        Blueprint = u:GetUnitId(), Bersaglio = u, Spazio = spazio,
    })
end

------------------------------------------------------------------------------------------------
-- Quello che usa cantieri.lua

-- Le richieste di adesso: prima quelle da rifare, in ordine, poi quella da recuperare
function Richieste(brain)
    local richieste = {}
    Rifare(brain, richieste)
    Recuperare(brain, richieste)
    return richieste
end

-- La prima mano parte verso il bersaglio
function Partito(brain, l)
    local e = brain.Economia
    Diario.Scrivi(brain, 'cantieri', string.format('recupera cosa=%s perche=%s energia=%d/%d massa=%d', l.Blueprint,
        brain.Recupero.Perche, Intero(Resta(brain, l.Bersaglio)), Intero(e.Domanda), Intero(Bilancio.Conto(brain, 'MASS').Scorta)))
end

function Ucciso(brain, unita) return brain.Recupero.Uccisi[unita] == true end

function Chiuso(brain, l, motivo)
    local R = brain.Recupero
    if l.Tipo == 'recupera' then
        if R.Bersaglio == l.Bersaglio then R.Bersaglio = nil end
        R.Pausa = GetGameTick() + PAUSA
        if motivo == 'fatto' then
            Diario.Scrivi(brain, 'cantieri', string.format('recuperato cosa=%s massa=%d', l.Blueprint,
                Intero(Bilancio.Conto(brain, 'MASS').Scorta)))
        end
    elseif motivo == 'fatto' then
        for i = table.getn(R.Lista), 1, -1 do
            if Chiave(R.Lista[i]) == l.Chiave then table.remove(R.Lista, i) end
        end
    end
end

function Crea(brain)
    brain.Recupero = {
        Lista = {}, -- { Id, Ruolo, Livello, Tick, Numero, Massa, Zona }: da rifare
        Numero = 0,
        Uccisi = setmetatable({}, { __mode = 'k' }), -- [unità] = true; non tiene in memoria quelle morte
        Bersaglio = nil, -- l'edificio che si sta recuperando, uno alla volta
        Perche = nil,
        Pausa = 0, -- fino a questo tick non se ne sceglie un altro
    }
end
