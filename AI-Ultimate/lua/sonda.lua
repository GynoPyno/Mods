-- La sonda: misura nel gioco vero i comportamenti del motore che non sono documentati.
-- Parte solo nelle partite di prova. Ogni misura ha il suo thread, così se una muore le altre continuano.

local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

local CARRI = { 'uel0201', 'ual0201', 'url0107', 'xsl0201' }

local function Scrivi(brain, testo)
    Diario.Scrivi(brain, 'prova', testo)
end

-- Il motore può rispondere con qualunque cosa: la riga deve uscire lo stesso.
local function Valore(v)
    if type(v) == 'number' then
        return string.format('%.3f', v)
    end
    return tostring(v)
end

local function Fili(brain, inizio)
    local partenza = GetGameTick() - inizio
    local function Dura(attesa, quanto)
        local prima = GetGameTick()
        attesa(quanto)
        return GetGameTick() - prima
    end
    local attesa1 = Dura(WaitTicks, 1)
    local attesa2 = Dura(WaitTicks, 2)
    local attesa10 = Dura(WaitTicks, 10)
    local secondo = Dura(WaitSeconds, 1)
    Scrivi(brain, string.format('fili partenza=%d attesa1=%d attesa2=%d attesa10=%d secondo=%d',
        partenza, attesa1, attesa2, attesa10, secondo))
end

local function Nil(brain)
    local vuoto = nil
    local function Prova(confronto)
        local riuscito, risultato = pcall(confronto)
        if riuscito then
            return tostring(risultato)
        end
        return 'errore'
    end
    Scrivi(brain, string.format('nil maggiore=%s minore=%s maggiore_uguale=%s uguale=%s',
        Prova(function() return vuoto > 0 end),
        Prova(function() return 0 > vuoto end),
        Prova(function() return vuoto >= 0 end),
        Prova(function() return vuoto == 0 end)))
end

local function Comandante(brain)
    WaitTicks(50)
    local unita = brain:GetListOfUnits(categories.COMMAND, false)[1]
    if not unita then
        Scrivi(brain, 'comandante assente')
        return
    end
    Scrivi(brain, string.format(
        'comandante tipo_id=%s id=%s costruzione=%s blueprint=%s massa=%s energia=%s omni=%s fermo=%s',
        type(unita.EntityId), tostring(unita.EntityId), Valore(unita:GetBuildRate()),
        Valore(unita.Blueprint.Economy.BuildRate), Valore(unita.MassProdAdjMod), Valore(unita.EnergyProdAdjMod),
        Valore(unita:GetIntelRadius('Omni')), tostring(unita:IsIdleState())))
end

local function Tetto(brain)
    WaitTicks(50)
    Scrivi(brain, string.format('tetto massimo=%d usate=%d',
        GetArmyUnitCap(brain.Army), GetArmyUnitCostTotal(brain.Army)))
end

local function Depositi(brain)
    local x, z = brain:GetArmyStartPos()
    for tipo = 0, 2 do
        local trovati = GetDepositsAroundPoint(x, z, 60, tipo)
        local testo = string.format('depositi tipo=%d quanti=%d', tipo, table.getn(trovati))
        local primo = trovati[1]
        if primo then
            local campi = {}
            for campo in primo do
                table.insert(campi, campo)
            end
            table.sort(campi, function(a, b) return tostring(a) < tostring(b) end)
            testo = testo .. ' primo'
            for _, campo in ipairs(campi) do
                testo = testo .. ' ' .. tostring(campo) .. '=' .. Valore(primo[campo])
            end
        end
        Scrivi(brain, testo)
    end
end

local function InElenco(brain, categoria, cercata)
    for _, unita in ipairs(brain:GetListOfUnits(categoria, false)) do
        if unita == cercata then
            return true
        end
    end
    return false
end

local function Carri(brain)
    WaitTicks(60)

    local eventi = 0
    local prima = brain.OnUnitStopBeingBuilt
    brain.OnUnitStopBeingBuilt = function(...)
        eventi = eventi + 1
        return prima(unpack(arg))
    end

    local x, z = brain:GetArmyStartPos()
    local larghezza, altezza = GetMapSize()
    local dx, dz = larghezza / 2 - x, altezza / 2 - z
    local lunghezza = math.sqrt(dx * dx + dz * dz)
    if lunghezza == 0 then
        dx, dz = 1, 0
    else
        dx, dz = dx / lunghezza, dz / lunghezza
    end

    local id = CARRI[brain:GetFactionIndex()]
    local function Crea(distanza)
        local px, pz = x + dx * distanza, z + dz * distanza
        return CreateUnitHPR(id, brain.Army, px, GetSurfaceHeight(px, pz), pz, 0, 0, 0)
    end
    local primo = Crea(12)
    local secondo = Crea(16)

    WaitTicks(10)
    brain.OnUnitStopBeingBuilt = nil
    Scrivi(brain, string.format('carri eventi=%d', eventi))

    local mx, mz = x + dx * 60, z + dz * 60
    IssueMove({ secondo }, { mx, GetSurfaceHeight(mx, mz), mz })
    WaitTicks(10)

    local categoria = categories.MOBILE * categories.LAND * categories.TECH1 * categories.DIRECTFIRE
    local tutte = table.getn(brain:GetListOfUnits(categoria, false))
    -- il filtro delle ferme forse nel gioco non funziona: è quello che si misura
    local riuscito, filtro = pcall(function() return table.getn(brain:GetListOfUnits(categoria, true)) end)
    if not riuscito then
        filtro = 'errore'
    end
    local ferme = 0
    for _, carro in ipairs({ primo, secondo }) do
        if not carro:BeenDestroyed() and carro:IsIdleState() then
            ferme = ferme + 1
        end
    end
    Scrivi(brain, string.format('carri tutte=%d filtro_ferme=%s ferme=%d', tutte, tostring(filtro), ferme))

    local morte = GetGameTick()
    primo:Kill()
    local fuori, distrutto
    while (not fuori or not distrutto) and GetGameTick() - morte < 600 do
        WaitTicks(1)
        if not fuori and not InElenco(brain, categoria, primo) then
            fuori = GetGameTick() - morte
        end
        if not distrutto and primo:BeenDestroyed() then
            distrutto = GetGameTick() - morte
        end
    end
    Scrivi(brain, string.format('carri fuori_elenco=%s distrutto=%s',
        tostring(fuori or 'mai'), tostring(distrutto or 'mai')))

    if not secondo:BeenDestroyed() then
        secondo:Destroy()
    end
end

function Avvia(brain)
    local inizio = GetGameTick()
    Diario.Canali.prova = true
    brain:ForkThread(Fili, inizio)
    brain:ForkThread(Nil)
    brain:ForkThread(Comandante)
    brain:ForkThread(Tetto)
    brain:ForkThread(Depositi)
    brain:ForkThread(Carri)
end
