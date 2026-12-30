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
end
