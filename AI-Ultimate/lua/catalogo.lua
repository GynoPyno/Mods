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

local function DaIngegnere(c)
    return c.BUILTBYTIER1ENGINEER or c.BUILTBYTIER2ENGINEER or c.BUILTBYTIER3ENGINEER
end

local function Voce(id, bp, rende)
    local e = bp.Economy
    return { Id = id, Massa = e.BuildCostMass, Energia = e.BuildCostEnergy, Rende = rende }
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
    local estrattore, magazzino = nil, nil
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
                elseif not vincolo then
                    table.insert(catalogo.Generatori, Voce(id, bp, energia))
                end
            elseif c.MASSFABRICATION and not c.ENERGYPRODUCTION and massa > 0 then
                local voce = Voce(id, bp, massa)
                voce.Mantenimento = economia.MaintenanceConsumptionPerSecondEnergy or 0
                table.insert(catalogo.Fabbricatori, voce)
            end
            if c.MASSEXTRACTION and c.TECH1 and Potenziamento(bp) then
                estrattore = MenoCaro(estrattore, id, bp)
            end
            if c.MASSSTORAGE and c.TECH1 and not c.ENERGYSTORAGE then
                magazzino = MenoCaro(magazzino, id, bp)
            end
        end
    end
    if not estrattore then error('catalogo: nessun estrattore per ' .. fazione) end
    if not magazzino then error('catalogo: nessun magazzino di massa per ' .. fazione) end
    if not catalogo.Generatori[1] then error('catalogo: nessun generatore per ' .. fazione) end
    table.sort(catalogo.Generatori, PerResa)
    table.sort(catalogo.Idrocarburi, PerResa)
    table.sort(catalogo.Fabbricatori, PerResa)
    catalogo.Estrattore, catalogo.Magazzino = estrattore.Id, magazzino.Id
    return catalogo
end
