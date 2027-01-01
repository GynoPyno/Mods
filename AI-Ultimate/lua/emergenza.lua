-- Che cosa è pericoloso per chi costruisce, dove ci si rifugia, quali difese si possono finire e che cosa va
-- riparato o ricaricato.
-- Qui si legge e si risponde: gli ordini li dà cantieri.lua. Lo stato sta in brain.Emergenza, uno per IA.

local Pressione = import('/mods/AI-Ultimate/lua/pressione.lua')
local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')
local Memoria = import('/mods/AI-Ultimate/lua/memoria.lua')

-- si lascia sotto un raggio e si torna sopra uno più largo, per non andare avanti e indietro.
-- In base gli aerei non contano: basterebbe un bombardiere che gira per fermare tutti.
local FUORI = { Lascia = 45, Torna = 60, Aria = true }
local IN_BASE = { Lascia = 30, Torna = 40, Aria = false }

local RAGGIO_IGNOTO = 25 -- un puntino solo sul radar può essere un esploratore: conta da vicino. Due sono un gruppo
local RICORDO = 300 -- tick: chi è appena uscito di vista è ancora lì
local RAGGIO_RIFUGIO = 100
local PASSO_CASA = 30
local PASSO = 40
local BORDO = 10
local MARGINE_DIFESE = 1.5 -- per chi c'è già sopra
local SECONDI_ENTRATE = 20
local RIPARA_SOTTO = 0.75 -- della vita; poi si finisce
local RICARICA_SOTTO = 0.7 -- dello scudo; poi si finisce
SCUDO_PIENO = 0.98
local OGNI_EDIFICI = 20 -- tick
local FORZA_RICARICA = 10000 -- quante mani lo dice il tetto di cantieri.lua, non la forza

-- da est in senso antiorario (la z cresce verso sud)
local D = 0.70710678
local DIREZIONI = { { 1, 0 }, { D, -D }, { 0, -1 }, { -D, -D }, { -1, 0 }, { -D, D }, { 0, 1 }, { D, D } }

function Crea(brain)
    brain.Emergenza = {
        Pericoli = {},
        -- gli edifici con una riparazione o una ricarica aperta: resta aperta finché non sono pieni
        Ripara = {}, Ricarica = {},
        ProssimiEdifici = 0,
    }
end

function Raggi(brain, posizione)
    return Pressione.InBase(brain, posizione) and IN_BASE or FUORI
end

function Aggiorna(brain)
    local pericoli = {}
    local tick = GetGameTick()
    local note = brain.Memoria.Note
    for i = 1, table.getn(note) do
        local nota = note[i]
        -- i carri distruggono la fabbrica e con lei la vista: due secondi dopo il posto sembrava sicuro, e un
        -- ingegnere ci è tornato (partita del 31/12/2026). Un aereo invece è già altrove.
        local ricordo = not nota.Attivo and not nota.Vola and tick - nota.Quando <= RICORDO
        if (nota.Attivo or ricordo) and nota.Posizione and not nota.Esploratore and IsEnemy(brain.Army, nota.Armata)
            and not ArmyIsCivilian(nota.Armata) then
            local classe = nota.Classe
            local ignoto, aria = classe == 'Ignoto', false
            local conta = ignoto or classe == 'Terra' or classe == 'Mare' or classe == 'Comandante'
            if ignoto then
                aria = nota.Vola
            elseif classe == 'Aria' then
                -- un caccia non fa niente a un ingegnere
                local c = __blueprints[nota.Tipo].CategoriesHash
                conta = c.BOMBER or c.GROUNDATTACK
                aria = true
            end
            if conta then
                table.insert(pericoli, { X = nota.Posizione[1], Z = nota.Posizione[3], Ignoto = ignoto, Aria = aria,
                    Ricordo = ricordo })
            end
        end
    end
    brain.Emergenza.Pericoli = pericoli
end

-- La distanza del pericolo più vicino entro `raggio`, o nil. Con `ricordi` anche chi non si vede più da poco.
function Minaccia(brain, posizione, raggio, aria, ricordi)
    local x, z = posizione[1], posizione[3]
    local pericoli = brain.Emergenza.Pericoli
    local limite = raggio * raggio
    local migliore, puntini, puntino = nil, 0, nil
    for i = 1, table.getn(pericoli) do
        local p = pericoli[i]
        local dx, dz = p.X - x, p.Z - z
        local d = dx * dx + dz * dz
        if d <= limite and (aria or not p.Aria) and (ricordi or not p.Ricordo) then
            if p.Ignoto then
                puntini = puntini + 1
                if not puntino or d < puntino then puntino = d end
            elseif not migliore or d < migliore then
                migliore = d
            end
        end
    end
    if puntino and (puntini > 1 or puntino <= RAGGIO_IGNOTO * RAGGIO_IGNOTO) and (not migliore or puntino < migliore) then
        migliore = puntino
    end
    return migliore and math.sqrt(migliore)
end

-- Quanto il punto è lontano (al quadrato) dal più vicino della lista
local function Scampo(lista, x, z)
    local minimo = nil
    for i = 1, table.getn(lista) do
        local dx, dz = lista[i].X - x, lista[i].Z - z
        local d = dx * dx + dz * dz
        if not minimo or d < minimo then minimo = d end
    end
    return minimo
end

-- Dove scappare: il punto e 'casa' o 'lontano'
function Rifugio(brain, posizione)
    local x, z = posizione[1], posizione[3]
    local inBase = Pressione.InBase(brain, posizione)
    local vicini = {}
    local pericoli = brain.Emergenza.Pericoli
    for i = 1, table.getn(pericoli) do
        local p = pericoli[i]
        local dx, dz = p.X - x, p.Z - z
        if dx * dx + dz * dz <= RAGGIO_RIFUGIO * RAGGIO_RIFUGIO and not (p.Aria and inBase) then table.insert(vicini, p) end
    end

    local casaX, casaZ = brain:GetArmyStartPos()
    local casa = { casaX, GetSurfaceHeight(casaX, casaZ), casaZ }
    if not vicini[1] then return casa, 'casa' end
    if not inBase then
        local dx, dz = casaX - x, casaZ - z
        local d = math.sqrt(dx * dx + dz * dz)
        if Scampo(vicini, x + PASSO_CASA * dx / d, z + PASSO_CASA * dz / d) > Scampo(vicini, x, z) then
            return casa, 'casa'
        end
    end

    local scelto, migliore = nil, nil
    local largo, alto = ScenarioInfo.size[1], ScenarioInfo.size[2]
    for i = 1, table.getn(DIREZIONI) do
        local px, pz = x + PASSO * DIREZIONI[i][1], z + PASSO * DIREZIONI[i][2]
        if px >= BORDO and px <= largo - BORDO and pz >= BORDO and pz <= alto - BORDO then
            local punto = { px, GetSurfaceHeight(px, pz), pz }
            if GetTerrainHeight(px, pz) >= punto[2] and (not inBase or Pressione.InBase(brain, punto)) then
                local d = Scampo(vicini, px, pz)
                if not migliore or d > migliore then scelto, migliore = punto, d end
            end
        end
    end
    if not scelto then return casa, 'casa' end
    return scelto, 'lontano'
end

-- Massa ed energia che si possono mettere nelle difese: la scorta più un po' di entrate
function Disponibile(brain)
    local massa, energia = Bilancio.Conto(brain, 'MASS'), Bilancio.Conto(brain, 'ENERGY')
    return massa.Scorta + SECONDI_ENTRATE * massa.Entrata, energia.Scorta + SECONDI_ENTRATE * energia.Entrata
end

-- `difese`, in ordine: { Blueprint, Quota, Occupata }. Scrive `Nuove` (ci può andare qualcuno) e `Tiene` (chi c'è
-- resta). Le prime si pagano per intero, così si finiscono invece di restare tutte a metà.
function Finibili(brain, difese)
    if not difese[1] then return end
    local massa, energia = Disponibile(brain)
    for i = 1, table.getn(difese) do
        local d = difese[i]
        local economia = __blueprints[d.Blueprint].Economy
        local m, e = d.Quota * economia.BuildCostMass, d.Quota * economia.BuildCostEnergy
        d.Nuove = m <= massa and e <= energia
        d.Tiene = d.Nuove or (d.Occupata and m <= MARGINE_DIFESE * massa and e <= MARGINE_DIFESE * energia)
        if d.Tiene then massa, energia = math.max(0, massa - m), math.max(0, energia - e) end
    end
end

local function InPiedi(u) return not (u:BeenDestroyed() or u.Dead) and u:GetFractionComplete() >= 1 end

-- Gli edifici finiti in base per cui `vale(u, aperto)` è vero, ognuno con il suo numero d'ordine: prima il gruppo,
-- poi il valore più basso, poi l'EntityId
local function Cerca(brain, categoria, prima, vale)
    local aperti = {}
    for i = 1, table.getn(prima) do aperti[prima[i].Unita] = true end
    local trovati = {}
    local unita = brain:GetListOfUnits(categoria, false)
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if InPiedi(u) and Pressione.InBase(brain, u:GetPosition()) then
            local gruppo, valore = vale(u, aperti[u])
            if gruppo then
                table.insert(trovati, { Unita = u, Gruppo = gruppo, Valore = valore, Id = tonumber(u.EntityId) })
            end
        end
    end
    table.sort(trovati, function(a, b)
        if a.Gruppo ~= b.Gruppo then return a.Gruppo < b.Gruppo end
        if a.Valore ~= b.Valore then return a.Valore < b.Valore end
        return a.Id < b.Id
    end)
    return trovati
end

-- Prima energia e scudi, poi le fabbriche, poi il resto dal più caro
-- Chi ripara uno scudo che si potenzia consuma e non fa niente (lo dice FAF in StructureUnit.lua)
local function ScudoCheSale(u) return u:IsUnitState('Upgrading') and u:GetBlueprint().CategoriesHash.SHIELD end

local function Danneggiato(u, aperto)
    if ScudoCheSale(u) then return nil end
    if u:GetHealth() >= u:GetMaxHealth() * (aperto and 1 or RIPARA_SOTTO) then return nil end
    local bp = u:GetBlueprint()
    local c = bp.CategoriesHash
    local gruppo = c.ENERGYPRODUCTION and 1 or c.SHIELD and 2 or c.FACTORY and 3 or 4
    return gruppo, -bp.Economy.BuildCostMass
end

-- Non Unit:GetShieldRatio(): nella simulazione vuole un argomento in più che la documentazione non dice, e l'errore
-- ha ucciso il thread dei cantieri al primo attacco (partite `attacco2` e `attacco3`)
function QuotaScudo(u) return u.MyShield:GetHealth() / u.MyShield:GetMaxHealth() end

local function Scarico(u, aperto)
    if not u:ShieldIsOn() or ScudoCheSale(u) then return nil end
    local quota = QuotaScudo(u)
    if quota >= (aperto and SCUDO_PIENO or RICARICA_SOTTO) then return nil end
    return 1, quota
end

local function Richiesta(u, tipo, lato, subito, forza)
    return {
        Chiave = tipo .. ':' .. u.EntityId, Tipo = tipo, Voce = 'Riparazioni', Lato = lato, Subito = subito,
        Blueprint = u:GetUnitId(), Bersaglio = u, Forza = forza,
    }
end

local function Riparazioni(brain, richieste)
    local E = brain.Emergenza
    if GetGameTick() >= E.ProssimiEdifici then
        E.ProssimiEdifici = GetGameTick() + OGNI_EDIFICI
        E.Ripara = Cerca(brain, categories.STRUCTURE - categories.WALL, E.Ripara, Danneggiato)
    end
    local restano = {}
    for i = 1, table.getn(E.Ripara) do
        local u = E.Ripara[i].Unita
        if InPiedi(u) and u:GetHealth() < u:GetMaxHealth() then
            table.insert(restano, E.Ripara[i])
            local c = u:GetBlueprint().CategoriesHash
            local lato = Memoria.ClasseDi(c) == 'Economia' and 'economia' or 'militare'
            -- un minuto per la vita che manca: un generatore T3 a metà non deve portarsi via la base intera
            local forza = u:GetBlueprint().Economy.BuildTime * (1 - u:GetHealth() / u:GetMaxHealth()) / 60
            table.insert(richieste,
                Richiesta(u, 'ripara', lato, (c.ENERGYPRODUCTION or c.SHIELD) and true or false, forza))
        end
    end
    E.Ripara = restano
end

local function HaT3(brain)
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        if mani[i].Livello >= 3 and InPiedi(mani[i].Unita) then return true end
    end
    return false
end

local function Ricariche(brain, richieste)
    local E = brain.Emergenza
    E.Ricarica = Cerca(brain, categories.STRUCTURE * categories.SHIELD, E.Ricarica, Scarico)
    local manca = brain.Bilancio.Manca
    if manca == 'energia' or manca == 'tutto' or not HaT3(brain) then return end
    for i = 1, table.getn(E.Ricarica) do
        table.insert(richieste, Richiesta(E.Ricarica[i].Unita, 'ricarica', 'militare', true, FORZA_RICARICA))
    end
end

-- Che cosa va riparato (a base tranquilla) o ricaricato (sotto attacco) adesso, in ordine
function Richieste(brain)
    local richieste = {}
    if brain.Pressione.Attacco then
        Ricariche(brain, richieste)
    else
        brain.Emergenza.Ricarica = {}
        Riparazioni(brain, richieste)
    end
    return richieste
end
