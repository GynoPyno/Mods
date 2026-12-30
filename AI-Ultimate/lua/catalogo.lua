-- Quali edifici economici può fare una fazione, letti dai blueprint: valgono anche quelli delle mod.

local FAZIONI = { 'UEF', 'AEON', 'CYBRAN', 'SERAPHIM' }

-- L'estrattore successivo, o nil. Il T4 aggiunto da una mod per ora non si fa.
function Potenziamento(bp)
    local id = bp.General and bp.General.UpgradesTo
    if not id or id == '' then return nil end
    id = string.lower(id)
    local sopra = __blueprints[id]
    local c = sopra and sopra.CategoriesHash
    if c and c.MASSEXTRACTION and (c.TECH2 or c.TECH3) and not c.EXPERIMENTAL then return id end
    return nil
end

-- Dove si costruisce, a bit: 1 terra, 2 fondale, 4 sott'acqua, 8 acqua. Nel gioco la tabella del .bp diventa un testo:
-- il nome se lo strato è uno solo, altrimenti il numero ('3' è terra e fondale).
local STRATI = { Land = 1, Seabed = 2, Sub = 4, Water = 8, Air = 16, Orbit = 32 }
local function Strati(bp)
    local v = bp.Physics.BuildOnLayerCaps
    if not v then return 1 end
    return STRATI[v] or tonumber(v) or error('catalogo: strati sconosciuti di ' .. bp.BlueprintId .. ': ' .. tostring(v))
end

function SuTerra(strati) return math.mod(strati, 2) == 1 end
function InAcqua(strati) return math.mod(math.floor(strati / 2), 2) == 1 or math.mod(math.floor(strati / 8), 2) == 1 end

local function DaIngegnere(c)
    return c.BUILTBYTIER1ENGINEER or c.BUILTBYTIER2ENGINEER or c.BUILTBYTIER3ENGINEER
end

local function Voce(id, bp, rende)
    local e = bp.Economy
    return { Id = id, Massa = e.BuildCostMass, Energia = e.BuildCostEnergy, Rende = rende, Strati = Strati(bp) }
end

-- l'ordine di __blueprints cambia da un PC all'altro: a parità di tutto decide l'Id
local function PerResa(a, b)
    if a.Rende ~= b.Rende then return a.Rende < b.Rende end
    if a.Massa ~= b.Massa then return a.Massa < b.Massa end
    return a.Id < b.Id
end

local function MenoCaro(scelto, id, bp)
    local massa = bp.Economy.BuildCostMass
    if not scelto or massa < scelto.Massa or (massa == scelto.Massa and id < scelto.Id) then
        return { Id = id, Massa = massa }
    end
    return scelto
end

function Crea(brain)
    local fazione = FAZIONI[brain:GetFactionIndex()]
    if not fazione then error('catalogo: fazione sconosciuta: ' .. tostring(brain:GetFactionIndex())) end
    local catalogo = { Generatori = {}, Idrocarburi = {}, Fabbricatori = {} }
    local estrattore, magazzino, scorta = nil, nil, nil
    for id, bp in __blueprints do
        local c = type(id) == 'string' and bp.CategoriesHash
        if c and c.STRUCTURE and c[fazione] and not c.EXPERIMENTAL and DaIngegnere(c) then
            local economia = bp.Economy
            local energia = economia.ProductionPerSecondEnergy or 0
            local massa = economia.ProductionPerSecondMass or 0
            if c.ENERGYPRODUCTION and not c.MASSFABRICATION and energia > 0 and not (massa > 0) then
                -- il giacimento lo dice BuildRestriction: la categoria HYDROCARBON nelle mod mente
                local vincolo = bp.Physics.BuildRestriction
                if vincolo == 'RULEUBR_OnHydrocarbonDeposit' then
                    table.insert(catalogo.Idrocarburi, Voce(id, bp, energia))
                elseif vincolo ~= 'RULEUBR_OnMassDeposit' and SuTerra(Strati(bp)) then -- senza vincolo il motore scrive RULEUBR_None
                    table.insert(catalogo.Generatori, Voce(id, bp, energia))
                end
            elseif c.MASSFABRICATION and not c.ENERGYPRODUCTION and massa > 0 and SuTerra(Strati(bp)) then
                local voce = Voce(id, bp, massa)
                voce.Mantenimento = economia.MaintenanceConsumptionPerSecondEnergy or 0
                table.insert(catalogo.Fabbricatori, voce)
            end
            if c.MASSEXTRACTION and c.TECH1 and Potenziamento(bp) and SuTerra(Strati(bp)) then
                estrattore = MenoCaro(estrattore, id, bp)
            end
            if c.MASSSTORAGE and c.TECH1 and not c.ENERGYSTORAGE and SuTerra(Strati(bp)) then
                magazzino = MenoCaro(magazzino, id, bp)
            end
            if c.ENERGYSTORAGE and c.TECH1 and not c.MASSSTORAGE and (economia.StorageEnergy or 0) > 0 and SuTerra(Strati(bp)) then
                scorta = MenoCaro(scorta, id, bp)
            end
        end
    end
    if not estrattore then error('catalogo: nessun estrattore per ' .. fazione) end
    if not magazzino then error('catalogo: nessun magazzino di massa per ' .. fazione) end
    if not scorta then error('catalogo: nessun magazzino di energia per ' .. fazione) end
    scorta.Tiene = __blueprints[scorta.Id].Economy.StorageEnergy
    if not catalogo.Generatori[1] then error('catalogo: nessun generatore per ' .. fazione) end
    table.sort(catalogo.Generatori, PerResa)
    table.sort(catalogo.Idrocarburi, PerResa)
    table.sort(catalogo.Fabbricatori, PerResa)
    catalogo.Estrattore, catalogo.Magazzino = estrattore.Id, magazzino.Id
    catalogo.MagazzinoEnergia = scorta
    return catalogo
end
