-- La sonda: misura nel gioco vero i comportamenti del motore che non sono documentati.
-- Parte solo nelle partite di prova. Ogni misura ha il suo thread, così se una muore le altre continuano.

local Diario = import('/mods/AI-Ultimate/lua/diario.lua')
local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')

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

-- Vista, radar e morte di un'unità nemica: che cosa dice davvero il motore.
local METODI = {
    { 'visto_ora', 'IsSeenNow' }, { 'visto_mai', 'IsSeenEver' }, { 'radar', 'IsOnRadar' },
    { 'omni', 'IsOnOmni' }, { 'forse_morto', 'IsMaybeDead' },
}

local function Nemico(brain)
    for i = 1, table.getn(ArmyBrains) do
        if IsEnemy(brain.Army, i) and not ArmyIsCivilian(i) then return i end
    end
    return nil
end

-- La zona di terra libera più vicina a casa, ma abbastanza lontana da non avere nostre unità
local function Posto(brain)
    if not brain.Territorio then return nil end
    local centro, minima = nil, nil
    for id = 1, table.getn(brain.Mappa.Zone) do
        local zona, voce = brain.Mappa.Zone[id], brain.Territorio.Zone[id]
        if zona.Strato == 'Terra' and zona.Spazio >= 12 and voce.DaCasa == 'terra' and not voce.Partenza
            and voce.Distanza >= 120 and (not minima or voce.Distanza < minima) then
            centro, minima = zona.Centro, voce.Distanza
        end
    end
    return centro
end

local function Segnali(brain)
    WaitTicks(80)
    local nemico = Nemico(brain)
    if not nemico then
        Scrivi(brain, 'segnali nessun nemico')
        return
    end
    local C = Posto(brain)
    if not C then
        Scrivi(brain, 'segnali nessun posto')
        return
    end

    local inizio
    local avvisi = {}
    local diPrima = brain.OnIntelChange
    brain.OnIntelChange = function(self, segnale, tipo, valore)
        -- alla morte GetSource può non dare più l'unità: la si riconosce dal segnale.
        -- '!' = senza unità, '*' = unità già distrutta, '~' = morta ma ancora presente
        local unita = segnale:GetSource() or false
        local stato = ''
        if not unita then
            stato = '!'
        elseif IsDestroyed(unita) then
            stato = '*'
        elseif unita.Dead then
            stato = '~'
        end
        table.insert(avvisi, { unita = unita, segnale = segnale, tipo = tipo, valore = valore, tick = GetGameTick(), stato = stato })
        return diPrima(self, segnale, tipo, valore)
    end

    local create = {}
    local function Crea(id, armata, dx, dz)
        local x, z = C[1] + dx, C[3] + dz
        local unita = CreateUnitHPR(id, armata, x, GetSurfaceHeight(x, z), z, 0, 0, 0)
        table.insert(create, unita)
        return unita
    end
    -- immobile: l'IA nemica gli darebbe ordini e lo porterebbe via.
    -- UEF: quello Cybran di un'IA ha sempre la mimetica accesa, e a vista non si identifica mai
    local function Esploratore(dx, dz)
        local unita = Crea('uel0101', nemico, dx, dz)
        unita:SetImmobile(true)
        return unita
    end
    -- un'unità può essere già morta per conto suo
    local function Distruggi(unita)
        if not unita:BeenDestroyed() then unita:Destroy() end
    end
    local function Uccidi(unita)
        if not unita:BeenDestroyed() then unita:Kill() end
    end

    local ultimi = {} -- l'ultimo segnale ottenuto di ogni unità
    local function Riga(passo, nome, unita)
        -- di_nessuno = gli avvisi senza unità che nemmeno dal segnale si sa di chi sono
        local elenco, diNessuno = {}, 0
        for _, a in ipairs(avvisi) do
            local sua = a.unita == unita
            if not a.unita then
                local trovata = false
                for altra, segnale in ultimi do
                    if segnale == a.segnale then
                        trovata = true
                        sua = altra == unita
                    end
                end
                if not trovata then diNessuno = diNessuno + 1 end
            end
            if sua then
                table.insert(elenco, a.tipo .. (a.valore and '+' or '-') .. (a.tick - inizio) .. a.stato)
            end
        end
        local distrutta = unita:BeenDestroyed()
        local segnale
        if distrutta then
            segnale = ultimi[unita]
        else
            segnale = unita:GetBlip(brain.Army)
            if segnale then ultimi[unita] = segnale end
        end
        local sparito = '-'
        if segnale then sparito = segnale:BeenDestroyed() end
        local campi = {}
        for _, voce in ipairs(METODI) do
            local valore = '-'
            if segnale and not sparito then
                local riuscito, risposta = pcall(function() return segnale[voce[2]](segnale, brain.Army) end)
                valore = riuscito and tostring(risposta) or 'errore'
            end
            table.insert(campi, voce[1] .. '=' .. valore)
        end
        Scrivi(brain, string.format('segnali passo=%s unita=%s avvisi=%s di_nessuno=%d segnale=%s %s sparito=%s distrutta=%s appunto=%s',
            passo, nome, elenco[1] and table.concat(elenco, ',') or 'nessuno', diNessuno, segnale and 'si' or 'no',
            table.concat(campi, ' '), tostring(sparito), tostring(distrutta),
            brain.Memoria.PerUnita[unita] and 'si' or 'no'))
    end

    -- gli avvisi possono arrivare già mentre si crea o si distrugge: si azzera prima
    local function Inizia()
        inizio = GetGameTick()
        avvisi = {}
    end

    Inizia()
    local edificio = Crea('ueb1101', nemico, 0, 0)
    local mobile = Esploratore(4, 0)
    local usati = { [edificio.EntityId] = true, [mobile.EntityId] = true }
    WaitTicks(20)
    Riga('nascita', 'edificio', edificio)
    Riga('nascita', 'mobile', mobile)

    Inizia()
    local occhio = Crea('url0101', brain.Army, 10, 0)
    occhio.Incarico = 'sonda'
    WaitTicks(30)
    Riga('vista', 'edificio', edificio)
    Riga('vista', 'mobile', mobile)

    Inizia()
    Distruggi(occhio)
    WaitTicks(30)
    Riga('perse', 'edificio', edificio)
    Riga('perse', 'mobile', mobile)

    Inizia()
    local nuovo = Esploratore(0, 4)
    usati[nuovo.EntityId] = true
    occhio = Crea('url0101', brain.Army, 36, 0)
    occhio.Incarico = 'sonda'
    WaitTicks(30)
    Riga('radar', 'edificio', edificio)
    Riga('radar', 'mobile', mobile)
    Riga('radar', 'nuovo', nuovo)

    Inizia()
    Uccidi(mobile)
    WaitTicks(30)
    Riga('morte_radar', 'mobile', mobile)

    Inizia()
    Distruggi(occhio)
    WaitTicks(30)
    Riga('perse_ancora', 'edificio', edificio)
    Riga('perse_ancora', 'nuovo', nuovo)

    Inizia()
    Uccidi(edificio)
    Uccidi(nuovo)
    WaitTicks(100)
    Riga('morte_lontano', 'edificio', edificio)
    Riga('morte_lontano', 'nuovo', nuovo)

    Inizia()
    occhio = Crea('url0101', brain.Army, 10, 0)
    occhio.Incarico = 'sonda'
    WaitTicks(30)
    Riga('ritorno', 'edificio', edificio)
    Riga('ritorno', 'nuovo', nuovo)

    -- come i carri della partita del 30/12/2026: muore sotto gli occhi dell'IA
    Inizia()
    local visto = Esploratore(4, 4)
    usati[visto.EntityId] = true
    WaitTicks(30)
    Riga('vista_ancora', 'visto', visto)

    Inizia()
    Uccidi(visto)
    WaitTicks(30)
    Riga('morte_vista', 'visto', visto)

    local altro = Crea('ueb1101', nemico, 0, 8)
    WaitTicks(10)
    Scrivi(brain, 'segnali passo=numeri riusato=' .. (usati[altro.EntityId] and 'si' or 'no'))

    for _, unita in ipairs(create) do Distruggi(unita) end
    brain.OnIntelChange = nil
    Scrivi(brain, 'segnali fine')
end

local ESPLORATORI = {
    terra = { 'uel0101', 'ual0101', 'url0101', 'xsl0101' },
    aria = { 'uea0101', 'uaa0101', 'ura0101', 'xsa0101' },
}

-- Unità vere da far muovere agli esploratori: quello che fanno si legge nel loro canale del diario.
local function Esploratori(brain)
    WaitTicks(601) -- i segnali hanno finito
    local x, z = brain:GetArmyStartPos()
    local fazione = brain:GetFactionIndex()
    local quanti = 0
    local function Crea(mezzo, dx, dz)
        local px, pz = x + dx, z + dz
        CreateUnitHPR(ESPLORATORI[mezzo][fazione], brain.Army, px, GetSurfaceHeight(px, pz), pz, 0, 0, 0)
        quanti = quanti + 1
    end
    Crea('terra', 8, 0)
    Crea('aria', -8, 0)
    Scrivi(brain, string.format('esploratori creati=%d', quanti))
    WaitTicks(901)
    Crea('aria', 0, 8)
    Crea('aria', 0, -8)
    Crea('aria', 8, 8)
    Crea('aria', -8, -8)
    Scrivi(brain, string.format('esploratori creati=%d', quanti))
    -- con pochi aerei e poca contraerea un gruppo non si formerebbe mai: se ne chiede uno
    WaitTicks(301)
    if not brain.Esploratori or not brain.Territorio then
        Scrivi(brain, 'esploratori gruppo=no')
        return
    end
    for id = 1, table.getn(brain.Territorio.Zone) do
        if brain.Territorio.Zone[id].Partenza == 'nemica' then
            brain.Esploratori.Zone[id].Livello = 3
            import('/mods/AI-Ultimate/lua/esploratori.lua').Chiedi(brain, id)
            Scrivi(brain, string.format('esploratori gruppo zona=%d livello=3', id))
            return
        end
    end
    Scrivi(brain, 'esploratori gruppo=nessuna base nemica')
end

-- Dove sono gli aerei in missione, una volta al secondo per un minuto da quando ne nascono quattro: x, z, zona e fase
local function Traccia(brain)
    WaitTicks(1521)
    if not brain.Esploratori then return end
    for _ = 1, 60 do
        local parti = {}
        local voci = brain.Esploratori.Voci
        for i = 1, table.getn(voci) do
            local v = voci[i]
            if v.Mezzo == 'aria' and not v.Unita:BeenDestroyed() and not v.Unita.Dead then
                local p = v.Unita:GetPosition()
                table.insert(parti, string.format('%s:%.0f,%.0f,%s', tostring(v.Unita.EntityId), p[1], p[3],
                    v.Missione and v.Missione.Zona .. v.Missione.Fase or 'nessuna'))
            end
        end
        Scrivi(brain, 'traccia ' .. table.concat(parti, ' '))
        WaitTicks(11)
    end
end

-- Che cosa dice il gioco di un'unità arrivata: ordini in coda, riposo, atterraggio, carburante e vista.
-- Prima due tappe, poi senza ordini.
local function Viaggio(brain, mezzo)
    WaitTicks(451) -- i segnali hanno finito
    local x, z = brain:GetArmyStartPos()
    local dx, dz = ScenarioInfo.size[1] / 2 - x, ScenarioInfo.size[2] / 2 - z
    local lungo = math.max(1, math.sqrt(dx * dx + dz * dz))
    local function Tappa(quanto)
        local px, pz = x + dx / lungo * quanto, z + dz / lungo * quanto
        return { px, GetSurfaceHeight(px, pz), pz }
    end
    local da, prima, meta = Tappa(12), Tappa(40), Tappa(80)
    local u = CreateUnitHPR(ESPLORATORI[mezzo][brain:GetFactionIndex()], brain.Army, da[1], da[2], da[3], 0, 0, 0)
    u.Incarico = 'sonda'
    if mezzo == 'aria' then u:SetFuelRatio(0.5) end
    local inizio = GetGameTick()
    local function Guarda(passo, volte, ogni)
        for _ = 1, volte do
            WaitTicks(ogni + 1)
            if u:BeenDestroyed() or u.Dead then
                Scrivi(brain, string.format('viaggio mezzo=%s perso', mezzo))
                return false
            end
            local p = u:GetPosition()
            Scrivi(brain, string.format(
                'viaggio mezzo=%s passo=%s secondi=%d distanza=%.0f ordini=%d riposo=%s strato=%s carburante=%s vista=%s',
                mezzo, passo, (GetGameTick() - inizio) / 10, VDist2(p[1], p[3], meta[1], meta[3]),
                table.getn(u:GetCommandQueue()), tostring(u:IsIdleState()), tostring(u:GetCurrentLayer()),
                Valore(u:GetFuelRatio()), Valore(u:GetIntelRadius('Vision'))))
        end
        return true
    end
    IssueMove({ u }, prima)
    IssueMove({ u }, meta)
    if not Guarda('ordini', 8, 50) then return end
    IssueClearCommands({ u })
    if not Guarda('libero', 6, 50) or not Guarda('dopo', 6, 200) then return end
    u:Destroy()
    Scrivi(brain, string.format('viaggio mezzo=%s fine', mezzo))
end

-- Scena di prova del bilancio (T04.3). Le unità sono UEF per tutte le fazioni.
local function Persa(u) return u:BeenDestroyed() or u.Dead end
local function SiNo(v) return v and 'si' or 'no' end
local function Intero(v) return math.floor(v + 0.5) end

-- Aggiunge a 'presi' dei posti ad anello intorno a un centro (di base la partenza), cominciando da dietro, cioè
-- dalla parte opposta al centro mappa. Si allarga oltre i 60 gradi solo se lì non ci stanno: contro un bordo la
-- scena gira di lato, invece di schiacciarsi e perdere le distanze. Con un id, solo dove quell'edificio si può costruire.
local function Posti(brain, raggi, presi, quanti, distanza, centro, id)
    local x, z = brain:GetArmyStartPos()
    local larghezza, altezza = GetMapSize()
    local dietro = math.atan2(z - altezza / 2, x - larghezza / 2)
    if centro then x, z = centro[1], centro[3] end
    local nuovi = {}
    for _, limite in ipairs({ 60, 180 }) do
        for _, raggio in ipairs(raggi) do
            -- 0, +3, -3, +6, -6 ... gradi
            for passo = 0, 2 * limite / 3 do
                local gradi = 3 * math.floor((passo + 1) / 2)
                if math.mod(passo, 2) == 0 then gradi = -gradi end
                local angolo = dietro + gradi * math.pi / 180
                local px, pz = x + raggio * math.cos(angolo), z + raggio * math.sin(angolo)
                local libero = table.getn(nuovi) < quanti and px >= 10 and pz >= 10
                    and px <= larghezza - 10 and pz <= altezza - 10
                for _, p in ipairs(presi) do
                    -- il margine: un posto a distanza esatta non si perde per l'arrotondamento
                    if libero and VDist2(px, pz, p[1], p[3]) < distanza - 0.001 then libero = false end
                end
                if libero and (not id or brain:CanBuildStructureAt(id, { px, GetSurfaceHeight(px, pz), pz })) then
                    local posto = { px, GetSurfaceHeight(px, pz), pz }
                    table.insert(presi, posto)
                    table.insert(nuovi, posto)
                end
            end
        end
    end
    if table.getn(nuovi) < quanti then error('sonda: non ci sono posti per la scena') end
    return nuovi
end

local function CreaIn(brain, id, posto)
    return CreateUnitHPR(id, brain.Army, posto[1], posto[2], posto[3], 0, 0, 0)
end

local function Interruttori(brain)
    WaitTicks(201)
    local presi = {}
    local posti = Posti(brain, { 40, 52, 28, 64 }, presi, 6, 12)
    -- il generatore che l'ingegnere costruisce, a 15 da lui
    local cantiere = Posti(brain, { 15 }, presi, 1, 10, posti[2])[1]

    local create, mie, bersagli = {}, {}, {}
    local function Crea(id, posto)
        local u = CreaIn(brain, id, posto)
        table.insert(create, u)
        mie[u] = true
        return u
    end
    -- magazzini pieni a ogni passo, così il bilancio non interviene. Solo quello che manca: il gioco conta
    -- come entrata tutto ciò che si regala, e falserebbe la misura della pressione
    local function Riempi()
        for _, r in ipairs({ { 'ENERGY', 'Economy_MaxStorage_Energy' }, { 'MASS', 'Economy_MaxStorage_Mass' } }) do
            local manca = brain:GetArmyStat(r[2], 0).Value - brain:GetEconomyStored(r[1])
            if manca > 0 then brain:GiveResource(r[1], manca) end
        end
    end
    local function Aspetta(tick)
        Riempi()
        WaitTicks(tick + 1)
    end

    local function Misura()
        Riempi()
        local fabbrica = Crea('ueb0101', posti[1])
        local ingegnere = Crea('uel0105', posti[2])
        Crea('ueb1301', posti[3])
        Crea('ueb1301', posti[4])

        local function Riga(passo, tick, unita, stato)
            if Persa(unita) or Persa(ingegnere) then return false end
            local suo = unita:GetFocusUnit()
            -- in pausa il bersaglio può sparire: si guarda sempre l'ultimo avuto
            if suo then bersagli[unita] = suo end
            local bersaglio = bersagli[unita]
            local aiuto, aiutoBersaglio = ingegnere:GetFocusUnit(), 'no'
            if aiuto then aiutoBersaglio = aiuto == bersaglio and 'stesso' or 'altro' end
            local aiutoStato = 'nessuno'
            for _, nome in ipairs({ 'Building', 'Repairing', 'Guarding' }) do
                if ingegnere:IsUnitState(nome) then
                    aiutoStato = nome
                    break
                end
            end
            local completo = '-'
            if bersaglio and not Persa(bersaglio) then completo = Valore(bersaglio:GetFractionComplete()) end
            Scrivi(brain, string.format('interruttori passo=%s tick=%d stato=%s bersaglio=%s energia=%s massa=%s '
                .. 'in_pausa=%s aiuto_energia=%s aiuto_bersaglio=%s aiuto_stato=%s completo=%s richiesta=%.1f',
                passo, tick, SiNo(unita:IsUnitState(stato)), SiNo(suo),
                Valore(unita:GetConsumptionPerSecondEnergy()), Valore(unita:GetConsumptionPerSecondMass()),
                SiNo(unita:IsPaused()), Valore(ingegnere:GetConsumptionPerSecondEnergy()), aiutoBersaglio,
                aiutoStato, completo, brain:GetEconomyRequested('ENERGY') * 10))
            return true
        end

        IssueBuildFactory({ fabbrica }, 'uel0201', 3)
        IssueGuard({ ingegnere }, fabbrica)
        Aspetta(50)
        if not Riga('pausa_prima', 0, fabbrica, 'Building') then return false end
        fabbrica:SetPaused(true)
        local passati = 0
        for _, tick in ipairs({ 1, 2, 5, 20 }) do
            Aspetta(tick - passati)
            passati = tick
            if not Riga('pausa_dopo', tick, fabbrica, 'Building') then return false end
        end
        fabbrica:SetPaused(false)
        Aspetta(10)
        if not Riga('pausa_fine', 10, fabbrica, 'Building') then return false end

        ingegnere:SetPaused(true)
        IssueClearCommands({ ingegnere })
        IssueBuildMobile({ ingegnere }, cantiere, 'ueb1101', {})
        Aspetta(60)
        if Persa(ingegnere) or Persa(fabbrica) then return false end
        Scrivi(brain, string.format('interruttori passo=ordine_nuovo in_pausa=%s stato=%s bersaglio=%s',
            SiNo(ingegnere:IsPaused()), SiNo(ingegnere:IsUnitState('Building')), SiNo(ingegnere:GetFocusUnit())))
        ingegnere:SetPaused(false)

        local estrattore = Crea('ueb1103', posti[5])
        IssueUpgrade({ estrattore }, 'ueb1202')
        Aspetta(30)
        if Persa(fabbrica) or not Riga('potenzia', 0, estrattore, 'Upgrading') then return false end
        estrattore:SetPaused(true)
        Aspetta(5)
        if Persa(fabbrica) or not Riga('potenzia', 5, estrattore, 'Upgrading') then return false end

        local scudo = Crea('ueb4301', posti[6])
        local function Vivi() return not (Persa(scudo) or Persa(ingegnere) or Persa(fabbrica)) end
        Aspetta(100)
        if not Vivi() then return false end
        local acceso = scudo:GetConsumptionPerSecondEnergy()
        scudo:DisableShield()
        Aspetta(30)
        if not Vivi() then return false end
        local spento = scudo:GetConsumptionPerSecondEnergy()
        scudo:EnableShield()
        local torna = 'mai'
        for tick = 1, 100 do
            Aspetta(1)
            if not Vivi() then return false end
            if scudo:ShieldIsOn() then
                torna = tick
                break
            end
        end
        Scrivi(brain, string.format('interruttori passo=scudo acceso_consumo=%s spento_consumo=%s torna_tick=%s',
            Valore(acceso), Valore(spento), tostring(torna)))
        return true
    end

    if not Misura() then Scrivi(brain, 'interruttori perso') end
    -- anche ciò che le nostre unità hanno costruito: FAF lo segna in originalBuilder
    local costruite = categories.uel0201 + categories.ueb1101 + categories.ueb1202
    for _, u in ipairs(brain:GetListOfUnits(costruite, false)) do
        if u.originalBuilder and mie[u.originalBuilder] then table.insert(create, u) end
    end
    for _, u in ipairs(create) do
        if not u:BeenDestroyed() then u:Destroy() end
    end
    Scrivi(brain, 'interruttori fine')
end

local function Lavoro(u)
    if Persa(u) then return 'perso' end
    if u:IsPaused() then return 'fermo' end
    if u:IsUnitState('Building') or u:IsUnitState('Repairing') then return 'acceso' end
    return 'riposo'
end

local function Risorsa(brain, nome, massimo)
    return string.format('%d/%d entra=%d chiede=%d', Intero(brain:GetEconomyStored(nome)),
        Intero(brain:GetArmyStat(massimo, 0).Value), Intero(brain:GetEconomyIncome(nome) * 10),
        Intero(brain:GetEconomyRequested(nome) * 10))
end

local function Cantiere(brain)
    WaitTicks(1001)
    local raggi = { 40, 51, 30, 60, 35, 46, 56 }
    local presi = {}
    -- il più grande per primo, dove si può costruire: nella prova del 30/12/2026 era finito dove non si poteva
    local grande = Posti(brain, raggi, presi, 1, 10, nil, 'ueb1301')[1]
    local posti = Posti(brain, raggi, presi, 14, 10)
    table.insert(posti, 12, grande)
    -- gli ingegneri nascono accanto al loro lavoro: camminando non misurerebbero niente
    local function Accanto(meta) return Posti(brain, { 8, 10, 12 }, presi, 1, 5, meta)[1] end
    local mani = { Accanto(posti[9]), Accanto(posti[11]), Accanto(posti[12]), Accanto(posti[13]), Accanto(posti[13]) }
    local function Crea(id, posto) return CreaIn(brain, id, posto) end

    local scudi = { Crea('ueb4301', posti[1]), Crea('ueb4301', posti[2]) }
    local generatori = { Crea('ueb1201', posti[3]), Crea('ueb1201', posti[4]) }
    local estrattori = {}
    for i = 1, 4 do estrattori[i] = Crea('ueb1202', posti[4 + i]) end
    local aerea = Crea('ueb0302', posti[9])
    local terra = Crea('ueb0201', posti[10])
    local aiutante = Crea('uel0309', mani[1])
    local perTorretta = Crea('uel0309', mani[2])
    local perGeneratore = Crea('uel0309', mani[3])
    local perContraerea = Crea('uel0208', mani[4])
    local secondo = Crea('uel0208', mani[5])

    IssueBuildFactory({ aerea }, 'uea0304', 2)
    IssueGuard({ aiutante }, aerea)
    IssueBuildFactory({ terra }, 'uel0202', 10)
    IssueUpgrade({ estrattori[1] }, 'ueb1302')
    IssueUpgrade({ estrattori[2] }, 'ueb1302')
    IssueBuildMobile({ perTorretta }, posti[11], 'ueb2301', {})
    IssueBuildMobile({ perGeneratore }, posti[12], 'ueb1301', {})
    -- un ordine di costruzione va a una sola unità: il secondo aiuta il primo
    IssueBuildMobile({ perContraerea }, posti[13], 'ueb2204', {})
    IssueGuard({ secondo }, perContraerea)

    local blackout = 0
    local prima = brain.EnergyDepleted
    local filo = brain:ForkThread(function()
        while true do
            WaitTicks(1)
            if brain.EnergyDepleted and not prima then blackout = blackout + 1 end
            prima = brain.EnergyDepleted
        end
    end)

    for giro = 1, 75 do
        WaitTicks(21)
        local accesi, vivi = 0, 0
        for _, u in ipairs(scudi) do
            if not Persa(u) then
                vivi = vivi + 1
                if u:ShieldIsOn() then accesi = accesi + 1 end
            end
        end
        local lavorano, siPotenziano = 0, 0
        for i = 1, 2 do
            local u = estrattori[i]
            if not Persa(u) and (u:IsPaused() or u:IsUnitState('Upgrading')) then
                siPotenziano = siPotenziano + 1
                if not u:IsPaused() then lavorano = lavorano + 1 end
            end
        end
        Scrivi(brain, string.format('cantiere t=%d energia=%s massa=%s blackout=%d scudi=%d/%d aereo=%s terra=%s '
            .. 'potenzia=%d/%d torretta=%s generatore=%s contraerea=%s', giro * 2,
            Risorsa(brain, 'ENERGY', 'Economy_MaxStorage_Energy'), Risorsa(brain, 'MASS', 'Economy_MaxStorage_Mass'),
            blackout, accesi, vivi, Lavoro(aerea), Lavoro(terra), lavorano, siPotenziano,
            Lavoro(perTorretta), Lavoro(perGeneratore), Lavoro(perContraerea)))
        if giro == 30 then
            for _, u in ipairs(generatori) do
                if not Persa(u) then
                    u:Destroy()
                    break
                end
            end
            -- via anche chi costruisce quello grosso: da solo prende l'energia di uno scudo e mezzo, e nella prova
            -- del 30/12/2026 ha fatto spegnere tutti e due gli scudi
            if not Persa(perGeneratore) then perGeneratore:Destroy() end
            Scrivi(brain, 'cantiere generatore tolto')
        elseif giro == 50 then
            Crea('ueb1201', posti[14])
            Crea('ueb1201', posti[15])
            Scrivi(brain, 'cantiere generatori aggiunti')
        end
    end
    KillThread(filo)
    Scrivi(brain, string.format('cantiere fine blackout=%d', blackout))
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
    brain:ForkThread(Segnali)
    brain:ForkThread(Esploratori)
    brain:ForkThread(Traccia)
    brain:ForkThread(Viaggio, 'terra')
    brain:ForkThread(Viaggio, 'aria')
    brain:ForkThread(Interruttori)
    brain:ForkThread(Cantiere)
end

-- Scena di prova dell'economia (T05.3): chi costruisce davvero arriva col topic 6, qui bastano mani comandate a vista.
local INGEGNERI = {
    { 'uel0105', 'ual0105', 'url0105', 'xsl0105' },
    { 'uel0208', 'ual0208', 'url0208', 'xsl0208' },
    { 'uel0309', 'ual0309', 'url0309', 'xsl0309' },
}
local FABBRICHE = { 'ueb0101', 'uab0101', 'urb0101', 'xsb0101' }
local TORRETTE = { 'ueb2101', 'uab2101', 'urb2101', 'xsb2101' }
local CONTRAEREE = { 'ueb2104', 'uab2104', 'urb2104', 'xsb2104' }

-- tempi in tick
local PASSO_MANI = 10
local APPENA_ORDINATO = 20 -- l'ordine non ha effetto subito: prima di allora chi lo riceve risulta ancora fermo
local TROPPO = 900
local PASSO_INGEGNERE = 1.5 -- distanza al secondo, per concedere il tempo della strada
local OGNI_CRESCITA = 100
local SECONDA_ONDATA = 2400
local TERZA_ONDATA = 4800
local FINE_CRESCITA = 9000
local RAGGIO_AIUTI = 80

-- Le posizioni di edifici e giacimenti si riservano tutte subito: nessun generatore le prende prima della loro ondata
local function Scena(brain)
    local scena = {
        Mani = {}, Fabbriche = {}, Presi = {}, Magazzini = {},
        SenzaPosto = {}, Negati = {}, Carri = 0, Permesso = '-', Blackout = 0,
    }
    local giacimenti = brain.Economia.Posti
    for i = 1, table.getn(giacimenti) do table.insert(scena.Presi, giacimenti[i].Posizione) end
    local fazione = brain:GetFactionIndex()
    local raggi = { 40, 51, 30, 60, 35, 46, 56 }
    scena.PostiFabbriche = Posti(brain, raggi, scena.Presi, 2, 10, nil, FABBRICHE[fazione])
    scena.PostiTorrette = Posti(brain, raggi, scena.Presi, 8, 10, nil, TORRETTE[fazione])
    scena.PostiContraeree = Posti(brain, raggi, scena.Presi, 2, 10, nil, CONTRAEREE[fazione])
    local comandante = brain:GetListOfUnits(categories.COMMAND, false)[1]
    if comandante then table.insert(scena.Mani, { Unita = comandante }) end
    return scena
end

local function Ingegneri(brain, scena, livello, quanti)
    local presi = {}
    for i = 1, table.getn(scena.Presi) do presi[i] = scena.Presi[i] end
    local posti = Posti(brain, { 12, 16, 20 }, presi, quanti, 4)
    for i = 1, quanti do
        table.insert(scena.Mani, { Unita = CreaIn(brain, INGEGNERI[livello][brain:GetFactionIndex()], posti[i]) })
    end
end

local function Fabbrica(brain, scena, quale)
    local id = FABBRICHE[brain:GetFactionIndex()]
    table.insert(scena.Fabbriche, { Unita = CreaIn(brain, id, scena.PostiFabbriche[quale]) })
end

local function Torrette(brain, scena, da, a)
    local id = TORRETTE[brain:GetFactionIndex()]
    for i = da, a do CreaIn(brain, id, scena.PostiTorrette[i]) end
end

local function Consumi(costruttore, id, voce, lato)
    local economia = __blueprints[id].Economy
    local tempo, energia, massa = import('/lua/game.lua').GetConstructEconomyModel(costruttore, economia)
    return {
        Voce = voce, Lato = lato, Massa = massa / tempo, Energia = energia / tempo,
        Mantenimento = economia.MaintenanceConsumptionPerSecondEnergy or 0, Costo = massa,
    }
end

-- Chiude o abbandona i compiti di tutte le mani prima di assegnarne di nuovi
local function Compiti(brain, scena, tick)
    local vive = {}
    for i = 1, table.getn(scena.Mani) do
        local mano = scena.Mani[i]
        if not Persa(mano.Unita) then
            local c = mano.Compito
            -- un generatore T3 con un solo ingegnere richiede minuti: conta il tempo passato senza costruire
            if c and (mano.Unita:IsUnitState('Building') or mano.Unita:IsUnitState('Repairing')) then c.Lavora = tick end
            if c and tick - c.Dal >= APPENA_ORDINATO and mano.Unita:IsIdleState() then
                Scrivi(brain, string.format('crescita fatto chiave=%s secondi=%d', c.Chiave,
                    math.floor((tick - c.Dal) / 10)))
                mano.Compito = nil
            elseif c and tick - (c.Lavora or c.Dal + c.Strada) >= TROPPO then
                IssueClearCommands({ mano.Unita })
                Scrivi(brain, 'crescita abbandona chiave=' .. c.Chiave)
                mano.Compito, mano.Abbandonata = nil, c.Chiave
            end
            table.insert(vive, mano)
        end
    end
    scena.Mani = vive
end

local function Generatore(chiave) return chiave == 'generatore' or chiave == 'generatore:piccolo' end

-- Le chiavi si spostano mentre si lavora (un cantiere passa al piccolo, l'energia:2 diventa la prima): chi ha già un
-- cantiere davanti conta per la richiesta che lo ha come bersaglio, gli altri per la chiave con cui sono partiti
local function Conta(brain, mano, r, bersaglio)
    local c = mano.Compito
    if not c then return false end
    -- appena richiamata può avere ancora davanti quello che ha lasciato
    local davanti = mano.Unita:GetFocusUnit()
    if not davanti or davanti == c.Lasciato or Persa(davanti) then davanti = c.Bersaglio end
    if davanti and not Persa(davanti) then
        local richieste = brain.Economia.Richieste
        for i = 1, table.getn(richieste) do
            if richieste[i].Bersaglio == davanti then return richieste[i].Chiave == r.Chiave end
        end
    end
    if c.Chiave ~= r.Chiave then return false end
    if not Generatore(r.Chiave) then return true end
    return c.Costruisce or (bersaglio ~= nil and c.Bersaglio == bersaglio)
end

-- La velocità di chi è già su quella richiesta
local function Sopra(brain, scena, r, bersaglio)
    local somma = 0
    for i = 1, table.getn(scena.Mani) do
        local mano = scena.Mani[i]
        if Conta(brain, mano, r, bersaglio) then somma = somma + mano.Unita:GetBuildRate() end
    end
    return somma
end

-- Su un generatore si va in più d'uno fino a Forza, ma a costruirlo uno solo; il resto è di una mano sola
local function Occupata(brain, scena, mano, r, bersaglio)
    local somma = Sopra(brain, scena, r, bersaglio)
    if somma == 0 then return false end
    if not Generatore(r.Chiave) or not bersaglio then return true end
    return somma + mano.Unita:GetBuildRate() > r.Forza
end

local function PostoLibero(brain, scena, id)
    -- i magazzini di energia stanno su raggi loro e stretti, così non prendono il posto ai generatori
    local raggi, distanza = { 20, 25, 30, 35, 40, 45, 50 }, 8
    local c = __blueprints[id].CategoriesHash
    if c.ENERGYSTORAGE and not c.MASSSTORAGE then raggi, distanza = { 56, 60, 64, 68 }, 4 end
    local presi = {}
    for i = 1, table.getn(scena.Presi) do presi[i] = scena.Presi[i] end
    for i = 1, table.getn(scena.Mani) do
        local c = scena.Mani[i].Compito
        if c then
            for j = 1, table.getn(c.Punti) do table.insert(presi, c.Punti[j]) end
        end
    end
    -- Posti dà errore se non c'è spazio, e a metà prova ucciderebbe il thread
    local riuscito, nuovi = pcall(Posti, brain, raggi, presi, 1, distanza, nil, id)
    if not riuscito then
        if not scena.SenzaPosto[id] then
            scena.SenzaPosto[id] = true
            Scrivi(brain, string.format('crescita senza posto cosa=%s errore=%s', id, tostring(nuovi)))
        end
        return nil
    end
    return nuovi[1]
end

local function RigaOrdine(brain, mano, r, punto)
    Scrivi(brain, string.format('crescita ordine chi=%s cosa=%s chiave=%s x=%d z=%d', mano.Unita:GetUnitId(),
        r.Blueprint, r.Chiave, Intero(punto[1]), Intero(punto[3])))
end

-- Vero se la mano ha preso la richiesta. L'economia può essere vecchia di qualche secondo: si ricontrolla tutto.
local function Prendi(brain, scena, mano, r, tick)
    local u, id = mano.Unita, r.Blueprint
    if not u:CanBuild(id) then return false end
    local bersaglio = r.Bersaglio
    if bersaglio and (Persa(bersaglio) or bersaglio:GetFractionComplete() >= 1) then
        if not r.Posizioni then return false end
        bersaglio = nil
    end
    if Occupata(brain, scena, mano, r, bersaglio) then return false end

    local voluti = r.Posizioni
    if not voluti then
        voluti = {}
        if not bersaglio then voluti[1] = r.Posizione or PostoLibero(brain, scena, id) end
    end
    local punti = {}
    for i = 1, table.getn(voluti) do
        if brain:CanBuildStructureAt(id, voluti[i]) then table.insert(punti, voluti[i]) end
    end
    if not bersaglio and not punti[1] then return false end
    -- per ultimo: chiedere il permesso lascia traccia nel bilancio
    local si, motivo = Bilancio.Permesso(brain, Consumi(u, id, r.Voce, r.Lato))
    if not si then
        scena.Negati[motivo] = (scena.Negati[motivo] or 0) + 1
        return false
    end

    local da, a = u:GetPosition(), bersaglio and bersaglio:GetPosition() or punti[1]
    local strada = VDist2(da[1], da[3], a[1], a[3]) / PASSO_INGEGNERE * 10
    -- chi viene richiamato lascia il lavoro solo adesso che è certo di prendere l'altro
    local lasciato = nil
    if mano.Compito then
        lasciato = u:GetFocusUnit()
        IssueClearCommands({ u })
        Scrivi(brain, 'crescita richiamata chiave=' .. mano.Compito.Chiave)
    end
    if bersaglio then
        IssueRepair({ u }, bersaglio)
        RigaOrdine(brain, mano, r, bersaglio:GetPosition())
    end
    for i = 1, table.getn(punti) do
        IssueBuildMobile({ u }, punti[i], id, {})
        RigaOrdine(brain, mano, r, punti[i])
    end
    mano.Compito = {
        Chiave = r.Chiave, Voce = r.Voce, Bersaglio = bersaglio, Costruisce = not bersaglio, Punti = punti,
        Dal = tick, Strada = strada, Lasciato = lasciato,
    }
    mano.Abbandonata = nil
    return true
end

-- Il generatore va alla mano più vicina, anche richiamandola dalla crescita; chi ha un estrattore non si tocca.
-- A cantiere aperto gli aiuti entrano uno per passaggio, e solo da vicino.
local function Generatori(brain, scena, tick)
    local richieste = brain.Economia.Richieste
    for i = 1, table.getn(richieste) do
        local r = richieste[i]
        if Generatore(r.Chiave) then
            local bersaglio = r.Bersaglio
            if bersaglio and (Persa(bersaglio) or bersaglio:GetFractionComplete() >= 1) then bersaglio = nil end
            local avviato = Sopra(brain, scena, r, bersaglio) > 0
            if bersaglio or not avviato then
                local dove = r.Posizione or (bersaglio and bersaglio:GetPosition())
                if not dove then
                    local x, z = brain:GetArmyStartPos()
                    dove = { x, 0, z }
                end
                local vicine = {}
                for j = 1, table.getn(scena.Mani) do
                    local mano = scena.Mani[j]
                    local c = mano.Compito
                    local disponibile
                    if c then
                        disponibile = c.Voce == 'Crescita'
                    else
                        disponibile = mano.Unita:IsIdleState() and mano.Abbandonata ~= r.Chiave
                    end
                    if disponibile then
                        local p = mano.Unita:GetPosition()
                        local d = VDist2(p[1], p[3], dove[1], dove[3])
                        if not avviato or d <= RAGGIO_AIUTI then
                            table.insert(vicine, { Mano = mano, Distanza = d, Ordine = j })
                        end
                    end
                end
                table.sort(vicine, function(a, b)
                    if a.Distanza ~= b.Distanza then return a.Distanza < b.Distanza end
                    return a.Ordine < b.Ordine
                end)
                for j = 1, table.getn(vicine) do
                    if Prendi(brain, scena, vicine[j].Mano, r, tick) then break end
                end
            end
        end
    end
end

local function Assegna(brain, scena, tick)
    local richieste = brain.Economia.Richieste
    for i = 1, table.getn(scena.Mani) do
        local mano = scena.Mani[i]
        if not mano.Compito and mano.Unita:IsIdleState() then
            -- quella appena abbandonata per ultima, altrimenti la riprenderebbe all'infinito
            local ultima = nil
            for j = 1, table.getn(richieste) do
                local r = richieste[j]
                if r.Chiave == mano.Abbandonata then
                    ultima = r
                elseif Prendi(brain, scena, mano, r, tick) then
                    break
                end
            end
            if not mano.Compito and ultima then Prendi(brain, scena, mano, ultima, tick) end
        end
    end
end

local function Produci(brain, scena, tick)
    local carro = CARRI[brain:GetFactionIndex()]
    for i = 1, table.getn(scena.Fabbriche) do
        local f = scena.Fabbriche[i]
        if not Persa(f.Unita) and (not f.Dal or tick - f.Dal >= APPENA_ORDINATO) and f.Unita:IsIdleState() then
            if f.Dal then
                scena.Carri = scena.Carri + 1
                f.Dal = nil
            end
            local si, motivo = Bilancio.Permesso(brain, Consumi(f.Unita, carro, 'Unita', 'militare'))
            scena.Permesso = si and 'si' or motivo
            if si then
                IssueBuildFactory({ f.Unita }, carro, 1)
                f.Dal = tick
            end
        end
    end
end

local function GuardaMagazzini(brain, scena)
    local e = brain.Economia
    for i = 1, table.getn(e.Posti) do
        local p = e.Posti[i]
        local voce = e.Magazzini[p.Id]
        if voce and p.Livello >= 2 and p.Livello <= 3 and p.Unita and not Persa(p.Unita) then
            local quanti = table.getn(voce.Fatti)
            if quanti ~= (scena.Magazzini[p.Id] or 0) then
                scena.Magazzini[p.Id] = quanti
                Scrivi(brain, string.format('crescita magazzini posto=%d livello=%d quanti=%d massa=%.3f', p.Id,
                    p.Livello, quanti, p.Unita:GetProductionPerSecondMass()))
            end
        end
    end
end

local function RigaCrescita(brain, scena, tick)
    local livelli = { 0, 0, 0 }
    local estrattori = brain:GetListOfUnits(categories.STRUCTURE * categories.MASSEXTRACTION, false)
    for i = 1, table.getn(estrattori) do
        local u = estrattori[i]
        if not Persa(u) and u:GetFractionComplete() >= 1 then
            local c = u:GetBlueprint().CategoriesHash
            local livello = c.TECH1 and 1 or c.TECH2 and 2 or c.TECH3 and 3
            if livello then livelli[livello] = livelli[livello] + 1 end
        end
    end
    local vive, lavorano = 0, 0
    for i = 1, table.getn(scena.Mani) do
        local mano = scena.Mani[i]
        if not Persa(mano.Unita) then
            vive = vive + 1
            if mano.Compito then lavorano = lavorano + 1 end
        end
    end
    local function AlSecondo(nome)
        return Intero(brain:GetEconomyIncome(nome) * 10), Intero(brain:GetEconomyRequested(nome) * 10)
    end
    local massa, chiestaMassa = AlSecondo('MASS')
    local energia, chiestaEnergia = AlSecondo('ENERGY')
    -- quante volte una mano si è sentita dire di no dall'ultima riga, e perché
    local negati = {}
    for motivo, quanti in scena.Negati do table.insert(negati, motivo .. ':' .. quanti) end
    table.sort(negati)
    scena.Negati = {}
    Scrivi(brain, string.format('crescita t=%d massa=%d/%d scorta=%d energia=%d/%d scorta=%d blackout=%d '
        .. 'estrattori=%d/%d/%d carri=%d mani=%d/%d permesso_carro=%s negati=%s', math.floor(tick / 10), massa, chiestaMassa,
        Intero(brain:GetEconomyStored('MASS')), energia, chiestaEnergia, Intero(brain:GetEconomyStored('ENERGY')),
        scena.Blackout, livelli[1], livelli[2], livelli[3], scena.Carri, lavorano, vive, scena.Permesso,
        negati[1] and table.concat(negati, ',') or '-'))
end

function Crescita(brain)
    WaitTicks(51)
    local scena = Scena(brain)
    Ingegneri(brain, scena, 1, 4)
    Fabbrica(brain, scena, 1)
    Torrette(brain, scena, 1, 4)
    local contraerea = CONTRAEREE[brain:GetFactionIndex()]
    for i = 1, 2 do CreaIn(brain, contraerea, scena.PostiContraeree[i]) end

    local prima = brain.EnergyDepleted
    local filo = brain:ForkThread(function()
        while true do
            WaitTicks(1)
            if brain.EnergyDepleted and not prima then scena.Blackout = scena.Blackout + 1 end
            prima = brain.EnergyDepleted
        end
    end)

    local riga, ondata = OGNI_CRESCITA, 1
    while true do
        local tick = GetGameTick()
        if ondata == 1 and tick >= SECONDA_ONDATA then
            ondata = 2
            Ingegneri(brain, scena, 2, 2)
            Fabbrica(brain, scena, 2)
            Torrette(brain, scena, 5, 8)
        elseif ondata == 2 and tick >= TERZA_ONDATA then
            ondata = 3
            Ingegneri(brain, scena, 3, 2)
        end
        Compiti(brain, scena, tick)
        Generatori(brain, scena, tick)
        Assegna(brain, scena, tick)
        Produci(brain, scena, tick)
        GuardaMagazzini(brain, scena)
        if tick >= riga then
            RigaCrescita(brain, scena, tick)
            riga = riga + OGNI_CRESCITA
        end
        if tick >= FINE_CRESCITA then break end
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(PASSO_MANI + 1)
    end
    KillThread(filo)
    Scrivi(brain, string.format('crescita fine blackout=%d', scena.Blackout))
end

function AvviaEconomia(brain)
    Diario.Canali.prova = true
    brain:ForkThread(Crescita)
end
