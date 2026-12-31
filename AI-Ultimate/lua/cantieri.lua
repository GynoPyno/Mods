-- Chi costruisce: dà gli ordini a ingegneri e comandante. L'economia dice che cosa serve, la base dove.
-- Un lavoro è un edificio solo, dal posto alla fine: le mani si attaccano e si staccano, il lavoro resta.
-- Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Base = import('/mods/AI-Ultimate/lua/base.lua')
local Pianta = import('/mods/AI-Ultimate/lua/pianta.lua')
local Pressione = import('/mods/AI-Ultimate/lua/pressione.lua')
local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_GIRO = 10
local APPENA_ORDINATO = 20
local SENZA_RICHIESTA = 20
local BLOCCATO = 300
local ATTESA = 300
local ATTESA_MASSIMA = 1200
local SOSPESO_DI_TUTTI = 1200
local ENTRO_PROMESSA = 100
local OGNI_FABBRICHE = 50
local OGNI_RIGA = 300

local SPOSTATO = 3
local POSTI_INSIEME = 4
local RAGGIO_COMANDANTE = 30 -- oltre quello della base
local RAGGIO_AIUTI = 80
local PER_LIVELLO = 10 -- secondi
local VANTAGGIO_RICHIAMO = 15 -- secondi
local QUASI_FINITO = 10 -- secondi
local A_TIRO = 0.8 -- della portata: da lì l'ordine si ridà, o il gioco porta la mano fin quasi a contatto
local MARGINE_AIUTO = 5 -- secondi

local MANI = categories.ENGINEER * categories.MOBILE + categories.COMMAND + categories.SUBCOMMANDER - categories.POD

local function Viva(u) return not (u:BeenDestroyed() or u.Dead) end
local function Finita(u) return u:GetFractionComplete() >= 1 end
local function Intero(x) return math.floor(x + 0.5) end
local function Distanza(a, b) return VDist2(a[1], a[3], b[1], b[3]) end
local function Copia(p) return { p[1], p[2], p[3] } end
local function Nome(m) return m.UnitId .. '/' .. m.Unita.EntityId end

function Consumi(costruttore, id, voce, lato, quota)
    local economia = __blueprints[id].Economy
    local tempo, energia, massa = import('/lua/game.lua').GetConstructEconomyModel(costruttore, economia)
    return {
        Voce = voce, Lato = lato, Massa = massa / tempo, Energia = energia / tempo,
        Mantenimento = economia.MaintenanceConsumptionPerSecondEnergy or 0, Costo = massa * (quota or 1),
    }
end

local function Quota(l)
    if l.Bersaglio then return 1 - l.Bersaglio:GetFractionComplete() end
    return 1
end

------------------------------------------------------------------------------------------------
-- Lavori

local function Apri(C, r, stato)
    C.Prossimo = C.Prossimo + 1
    local l = {
        Id = C.Prossimo, Chiave = r.Chiave, Blueprint = r.Blueprint, Voce = r.Voce, Lato = r.Lato,
        Forza = r.Forza, Da = r.Da, Mani = {}, Stato = stato, Massimo = 0, Visto = GetGameTick(),
    }
    table.insert(C.Lavori, l)
    return l
end

local function Stacca(l, m)
    for i = table.getn(l.Mani), 1, -1 do
        if l.Mani[i] == m then table.remove(l.Mani, i) end
    end
    m.Lavoro = nil
end

local function Attendi(C, chiave)
    local f = C.Falliti[chiave]
    local quante = f and f.Quante + 1 or 1
    C.Falliti[chiave] = { Quante = quante, Riprova = GetGameTick() + math.min(ATTESA_MASSIMA, ATTESA * quante) }
end

local function NellElenco(C, nome, chiave)
    for i = 1, table.getn(C.Elenchi) do
        local elenco = C.Elenchi[i]
        if elenco.Nome == nome then
            for j = 1, table.getn(elenco.Richieste) do
                if elenco.Richieste[j].Chiave == chiave then return true end
            end
        end
    end
    return false
end

local function Chiudi(brain, l, motivo)
    local C = brain.Cantieri
    local tick = GetGameTick()
    if motivo == 'fallito' or motivo == 'bloccato' or motivo == 'senza posto' then
        Attendi(C, l.Chiave)
    elseif motivo == 'fatto' then
        C.Falliti[l.Chiave] = nil
        if l.Da and NellElenco(C, l.Da, l.Chiave) then
            C.Soddisfatte[l.Chiave] = l.Da
        else
            C.Fatte[l.Chiave] = tick
        end
    end
    for i = table.getn(l.Mani), 1, -1 do
        local m = l.Mani[i]
        if Viva(m.Unita) then IssueClearCommands({ m.Unita }) end
        Stacca(l, m)
    end
    for i = 1, table.getn(C.Mani) do
        if C.Mani[i].Sospeso == l then C.Mani[i].Sospeso = nil end
    end
    for i = table.getn(C.Lavori), 1, -1 do
        if C.Lavori[i] == l then table.remove(C.Lavori, i) end
    end
    l.Chiuso = true
    if motivo ~= 'annullato' or l.Partito then
        Diario.Scrivi(brain, 'cantieri', string.format('chiuso cosa=%s chiave=%s motivo=%s secondi=%d mani=%d lavoro=%d',
            l.Blueprint, l.Chiave, motivo, l.Partito and math.floor((tick - l.Partito) / 10) or 0, l.Massimo, l.Id))
    end
end

------------------------------------------------------------------------------------------------
-- Mani

local function Mani(brain)
    local C = brain.Cantieri
    local unita = brain:GetListOfUnits(MANI, false)
    local scelte = {}
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if Viva(u) and Finita(u) and not C.Riservate[u]
            and not u:IsUnitState('Attached') and not u:IsUnitState('Enhancing') then
            table.insert(scelte, u)
        end
    end
    table.sort(scelte, function(a, b) return tonumber(a.EntityId) < tonumber(b.EntityId) end)

    local nuove, per = {}, {}
    for i = 1, table.getn(scelte) do
        local u = scelte[i]
        local m = C.PerUnita[u]
        if not m then
            local bp = u:GetBlueprint()
            local c = bp.CategoriesHash
            m = {
                Unita = u, UnitId = u:GetUnitId(), Velocita = bp.Physics.MaxSpeed,
                -- letta in partita: le mod la cambiano, "2x Build Range" la porta da 5 a 20
                Portata = bp.Economy.MaxBuildDistance or 0,
                Livello = c.TECH3 and 3 or c.TECH2 and 2 or 1,
                Comandante = c.COMMAND, PerSe = c.COMMAND or c.SUBCOMMANDER,
            }
        end
        m.Posizione = u:GetPosition()
        per[u] = m
        table.insert(nuove, m)
    end

    local vecchie = C.Mani
    C.Mani, C.PerUnita = nuove, per
    for i = 1, table.getn(vecchie) do
        local m = vecchie[i]
        if per[m.Unita] ~= m then
            if m.Lavoro then Stacca(m.Lavoro, m) end
            local l = m.Sospeso
            m.Sospeso = nil
            if l and l.Stato == 'sospeso' then
                local altri = false
                for j = 1, table.getn(nuove) do
                    if nuove[j].Sospeso == l then altri = true end
                end
                if not altri then l.Stato = l.Bersaglio and 'orfano' or 'pronto' end
            end
        end
    end
end

local function Puo(g, m, id)
    local per = g.Puo[id]
    if not per then
        per = {}
        g.Puo[id] = per
    end
    local chiave = m.PerSe and m.Unita or m.UnitId
    local puo = per[chiave]
    if puo == nil then
        puo = m.Unita:CanBuild(id)
        per[chiave] = puo
    end
    return puo
end

local function Esiste(brain, g, id)
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        if Puo(g, mani[i], id) then return true end
    end
    return false
end

-- Il livello più basso fra le mani capaci: chi è più in alto parte con uno svantaggio
local function LivelloMinimo(brain, g, id)
    local minimo = g.Minimo[id]
    if not minimo then
        local mani = brain.Cantieri.Mani
        minimo = 3
        for i = 1, table.getn(mani) do
            if mani[i].Livello < minimo and Puo(g, mani[i], id) then minimo = mani[i].Livello end
        end
        g.Minimo[id] = minimo
    end
    return minimo
end

-- niente mani sotto i colpi fuori dalla base, se non per difendersi
local function Sicuro(brain, voce, punto)
    return voce == 'Difese' or not Pressione.SottoAttacco(brain, punto) or Pressione.InBase(brain, punto)
end

local function Vicino(brain, m, punto)
    if not m.Comandante then return true end
    local x, z = brain:GetArmyStartPos()
    return VDist2(punto[1], punto[3], x, z) <= brain.Base.Raggio + RAGGIO_COMANDANTE
end

-- Secondi di cammino: ci si ferma appena il punto è a tiro
local function Strada(m, distanza) return math.max(0, distanza - m.Portata) / m.Velocita end

local function Consuma(m, l)
    local u = m.Unita
    return l.Bersaglio ~= nil and (u:IsUnitState('Building') or u:IsUnitState('Repairing'))
        and u:GetFocusUnit() == l.Bersaglio
end

-- Fra quanti secondi il cantiere finisce con chi c'è già sopra: chi sta ancora camminando non lavora
local function Resta(l)
    if not (l.Bersaglio and l.Mani[1]) then return nil end
    local tick = GetGameTick()
    local forza, attesa = 0, nil
    for i = 1, table.getn(l.Mani) do
        local m = l.Mani[i]
        forza = forza + m.Unita:GetBuildRate()
        local sua = Consuma(m, l) and 0 or math.max(0, m.Arrivo - tick) / 10
        if not attesa or sua < attesa then attesa = sua end
    end
    return attesa + (1 - l.Bersaglio:GetFractionComplete()) * __blueprints[l.Blueprint].Economy.BuildTime / forza
end

local function Promesse(brain)
    local p = brain.Bilancio.Promesse
    p.Massa, p.Energia, p.Economia, p.Crescita, p.Militare = 0, 0, 0, 0, 0
    local tick = GetGameTick()
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        local m = mani[i]
        local l = m.Lavoro
        if l and Viva(m.Unita) and m.Arrivo - tick <= ENTRO_PROMESSA and not m.Unita:IsPaused()
            and not Consuma(m, l) then
            local c = m.Consumi
            p.Massa = p.Massa + c.Massa
            p.Energia = p.Energia + c.Energia
            if c.Lato == 'economia' then p.Economia = p.Economia + c.Massa else p.Militare = p.Militare + c.Massa end
            if c.Voce == 'Crescita' then p.Crescita = p.Crescita + c.Massa end
        end
    end
end

local function ATiro(m, l, dove)
    local bp = __blueprints[l.Blueprint]
    local lato = math.min(bp.Physics.SkirtSizeX or bp.SizeX, bp.Physics.SkirtSizeZ or bp.SizeZ)
    return Distanza(m.Unita:GetPosition(), dove) <= A_TIRO * m.Portata + lato / 2
end

-- Chi era già a tiro quando ha ricevuto l'ordine comincia da sé: ripeterlo farebbe solo perdere tempo
local function Ordina(m, l, punto)
    m.Ripara, m.Ridato = l.Bersaglio ~= nil, false
    m.ATiro = ATiro(m, l, l.Bersaglio and l.Bersaglio:GetPosition() or punto)
    if l.Bersaglio then
        IssueRepair({ m.Unita }, l.Bersaglio)
    else
        IssueBuildMobile({ m.Unita }, punto, l.Blueprint, {})
    end
end

-- `verbo`: 'ordine', 'riprende'; con altre mani già sul lavoro diventa 'aiuta'
local function Manda(brain, g, m, l, punto, consumi, verbo)
    local C = brain.Cantieri
    local tick = GetGameTick()
    local u = m.Unita
    local vecchio = m.Lavoro
    if vecchio then
        Stacca(vecchio, m)
        if not vecchio.Mani[1] then vecchio.Stato, vecchio.SospesoDal = 'sospeso', tick end
        m.Sospeso = vecchio
        Diario.Scrivi(brain, 'cantieri', string.format('richiamata chi=%s da=%s per=%s', Nome(m), vecchio.Chiave, l.Chiave))
        IssueClearCommands({ u })
    end
    -- un sospeso preso da un altro non è più di chi l'aveva lasciato
    if not l.Mani[1] then
        for i = 1, table.getn(C.Mani) do
            if C.Mani[i].Sospeso == l then C.Mani[i].Sospeso = nil end
        end
    end
    local dove = l.Bersaglio and l.Bersaglio:GetPosition() or punto
    local strada = Strada(m, Distanza(u:GetPosition(), dove))
    if l.Mani[1] then verbo = 'aiuta' end
    Ordina(m, l, punto)
    m.Dato, m.Previsti, m.Cominciato = tick, Intero(strada), false
    for i = table.getn(g.Libere), 1, -1 do
        if g.Libere[i] == m then table.remove(g.Libere, i) end
    end
    g.Richiamabili, g.Capaci = {}, {}
    table.insert(l.Mani, m)
    m.Lavoro, m.Dal, m.Arrivo, m.Consumi = l, tick, tick + math.floor(strada * 10), consumi
    m.Ripetuto = nil
    m.Ferma, m.FermaDal = Copia(u:GetPosition()), tick
    l.Stato = 'mani'
    l.Partito = l.Partito or tick
    l.Massimo = math.max(l.Massimo, table.getn(l.Mani))
    Diario.Scrivi(brain, 'cantieri', string.format('%s chi=%s cosa=%s chiave=%s x=%d z=%d strada=%d lavoro=%d', verbo,
        Nome(m), l.Blueprint, l.Chiave, Intero(dove[1]), Intero(dove[3]), Intero(strada), l.Id))
    Promesse(brain)
end

------------------------------------------------------------------------------------------------
-- Come procede un lavoro

local function Nascita(brain, l)
    local vicini = brain:GetUnitsAroundPoint(categories.STRUCTURE, l.Punto, 2, 'Ally')
    for i = 1, table.getn(vicini) do
        local u = vicini[i]
        if u.Army == brain.Army and Viva(u) and u:GetUnitId() == l.Blueprint and Distanza(u:GetPosition(), l.Punto) < 1 then
            l.Bersaglio, l.Nato = u, GetGameTick()
            return
        end
    end
end

-- La prenotazione scade se nessuno la chiede: si richiede a ogni giro, finché il cantiere non nasce
local function ChiediPosto(brain, l)
    local punto, motivo = Base.Posto(brain, 'cantiere:' .. l.Id, l.Blueprint)
    if not punto then
        if motivo == 'in calcolo' then return end
        if motivo == 'senza posto' then
            brain.Cantieri.SenzaPosto[l.Blueprint] = GetGameTick()
            return Chiudi(brain, l, 'senza posto')
        end
        return Chiudi(brain, l, 'fallito')
    end
    local cambiato = l.Punto and Distanza(l.Punto, punto) > 0.1
    l.Punto = punto
    if l.Stato == 'posto' then l.Stato = 'pronto' end
    if cambiato then
        for i = 1, table.getn(l.Mani) do
            local m = l.Mani[i]
            IssueClearCommands({ m.Unita })
            Ordina(m, l, punto)
            m.Dal = GetGameTick()
        end
    end
end

-- Si guarda se si muove, non se si avvicina: per aggirare un ostacolo ci si allontana anche a lungo
local function Bloccate(brain, l)
    local tick = GetGameTick()
    for i = table.getn(l.Mani), 1, -1 do
        local m = l.Mani[i]
        local u = m.Unita
        if u:IsUnitState('Building') or u:IsUnitState('Repairing') or u:IsUnitState('Reclaiming') or u:IsPaused()
            or Distanza(u:GetPosition(), m.Ferma) >= SPOSTATO then
            m.Ferma, m.FermaDal = Copia(u:GetPosition()), tick
        elseif l.Bersaglio and not m.Ripetuto and tick - m.Dal > APPENA_ORDINATO and u:IsIdleState() then
            -- ha perso l'ordine a cantiere aperto: lo riceve una volta ancora, poi vale la regola dei bloccati
            m.Ripetuto, m.Dal = true, tick
            Ordina(m, l)
        elseif tick - m.FermaDal >= BLOCCATO then
            if table.getn(l.Mani) == 1 and not l.Bersaglio then return Chiudi(brain, l, 'bloccato') end
            IssueClearCommands({ u })
            Stacca(l, m)
            -- un cantiere cominciato non si chiude: aspetta come dopo un fallimento
            if not l.Mani[1] then
                l.Stato = 'orfano'
                Attendi(brain.Cantieri, l.Chiave)
            end
        end
    end
end

-- Un ingegnere chiamato da lontano cammina fin quasi a contatto: arrivato a tiro l'ordine si ridà, una volta sola.
-- Chi ha già cominciato non si tocca, e nemmeno chi ha costruito il cantiere ormai nato.
local function DaLontano(brain, l)
    local tick = GetGameTick()
    for i = 1, table.getn(l.Mani) do
        local m = l.Mani[i]
        local u = m.Unita
        if not m.Cominciato and Consuma(m, l) then
            m.Cominciato, m.ATiro = true, true
            local p, meta = u:GetPosition(), l.Bersaglio:GetPosition()
            Diario.Scrivi(brain, 'cantieri', string.format(
                'comincia chi=%s chiave=%s distanza=%.1f secondi=%d previsti=%d ridato=%s lavoro=%d', Nome(m), l.Chiave,
                Distanza(p, meta), math.floor((tick - m.Dato) / 10), m.Previsti, m.Ridato and 'si' or 'no', l.Id))
        end
        -- lo stato 'Building' non si guarda: nel gioco potrebbe essere acceso già mentre cammina
        if not m.ATiro and not u:IsPaused() and not (l.Bersaglio and not m.Ripara)
            and ATiro(m, l, l.Bersaglio and l.Bersaglio:GetPosition() or l.Punto) then
            IssueClearCommands({ u })
            Ordina(m, l, l.Punto)
            m.ATiro, m.Ridato, m.Dal = true, true, tick
        end
    end
end

local function Procede(brain, l)
    local tick = GetGameTick()
    if not l.Bersaglio and l.Partito then Nascita(brain, l) end
    if l.Bersaglio then
        if not Viva(l.Bersaglio) then return Chiudi(brain, l, 'perso') end
        if Finita(l.Bersaglio) then return Chiudi(brain, l, 'fatto') end
    else
        if l.DaBase then
            ChiediPosto(brain, l)
            if l.Chiuso then return end
        end
        if tick - l.Visto > SENZA_RICHIESTA then return Chiudi(brain, l, 'annullato') end
        for i = 1, table.getn(l.Mani) do
            local m = l.Mani[i]
            if tick - m.Dal > APPENA_ORDINATO and m.Unita:IsIdleState() then return Chiudi(brain, l, 'fallito') end
        end
    end
    DaLontano(brain, l)
    Bloccate(brain, l)
    if l.Chiuso or l.Mani[1] or l.Stato == 'posto' or l.Stato == 'pronto' or l.Stato == 'sospeso' then return end
    if l.Bersaglio then
        l.Stato = 'orfano'
    else
        Chiudi(brain, l, 'annullato')
    end
end

local function Lavori(brain)
    local lista = {}
    for i = 1, table.getn(brain.Cantieri.Lavori) do lista[i] = brain.Cantieri.Lavori[i] end
    for i = 1, table.getn(lista) do
        if not lista[i].Chiuso then Procede(brain, lista[i]) end
    end
end

------------------------------------------------------------------------------------------------
-- A quale lavoro corrisponde una richiesta

local function Aggiungi(C, lista, r, nome, scritto)
    if nome then
        if C.Soddisfatte[r.Chiave] then return end
    elseif not r.Posizioni and (C.Fatte[r.Chiave] or 0) > scritto then
        return
    end
    local bersaglio = r.Bersaglio
    if bersaglio then
        if not Viva(bersaglio) then
            bersaglio = nil
        elseif Finita(bersaglio) then
            if not r.Posizioni then return end
            bersaglio = nil
        end
    end
    if r.Posizioni and not bersaglio and not r.Posizioni[1] then return end
    table.insert(lista, {
        Chiave = r.Chiave, Voce = r.Voce, Lato = r.Lato, Blueprint = r.Blueprint, Bersaglio = bersaglio,
        Posizione = r.Posizione, Posizioni = r.Posizioni, Forza = r.Forza or __blueprints[r.Blueprint].Economy.BuildTime / 60,
        Da = nome, Scritto = scritto,
    })
end

local function Richieste(brain)
    local C = brain.Cantieri
    local lista = {}
    local economia = brain.Economia.Richieste
    for i = 1, table.getn(economia) do Aggiungi(C, lista, economia[i], nil, brain.Economia.Tick) end
    for i = 1, table.getn(C.Elenchi) do
        local elenco = C.Elenchi[i]
        for j = 1, table.getn(elenco.Richieste) do
            Aggiungi(C, lista, elenco.Richieste[j], elenco.Nome, elenco.Tick)
        end
    end
    return lista
end

local function Abbina(r, l)
    r.Lavoro = l
    l.Visto = GetGameTick()
    l.Voce, l.Lato, l.Forza, l.Da = r.Voce, r.Lato, r.Forza, r.Da
    l.Nuova = r.Chiave -- la prende quando tutti sono abbinati: due cantieri possono scambiarsela
end

local function Libero(l) return l.Visto ~= GetGameTick() end

local function Prefisso(chiave)
    local i = string.find(chiave, ':', 1, true)
    return i and string.sub(chiave, 1, i - 1) or chiave
end

local function PerBersaglio(C, richieste, conChiave)
    for i = 1, table.getn(richieste) do
        local r = richieste[i]
        if r.Bersaglio and not r.Lavoro and not r.Servita then
            for j = 1, table.getn(C.Lavori) do
                local l = C.Lavori[j]
                if l.Bersaglio == r.Bersaglio then
                    if Libero(l) then
                        if not conChiave or l.Chiave == r.Chiave then Abbina(r, l) end
                    elseif not conChiave then
                        r.Servita = true -- un cantiere chiesto due volte è un lavoro solo
                    end
                end
            end
        end
    end
end

local function PerChiave(brain, richieste)
    local C = brain.Cantieri
    for i = 1, table.getn(richieste) do
        local r = richieste[i]
        if not r.Lavoro and not r.Servita then
            for j = 1, table.getn(C.Lavori) do
                local l = C.Lavori[j]
                if Libero(l) and l.Chiave == r.Chiave
                    and (not l.Bersaglio or r.Da or r.Posizioni or l.Nato > r.Scritto) then
                    local suo = r.Posizione or r.Posizioni or r.Bersaglio
                    if l.Partito or l.Bersaglio then
                        Abbina(r, l)
                    elseif suo then
                        Chiudi(brain, l, 'annullato')
                    else
                        if l.Blueprint ~= r.Blueprint then
                            l.Blueprint, l.Stato, l.Punto = r.Blueprint, 'posto', nil
                        end
                        Abbina(r, l)
                    end
                    break
                end
            end
        end
    end
end

local function PerTipo(C, richieste)
    for i = 1, table.getn(richieste) do
        local r = richieste[i]
        if not (r.Lavoro or r.Servita or r.Posizione or r.Posizioni or r.Bersaglio) then
            for j = 1, table.getn(C.Lavori) do
                local l = C.Lavori[j]
                if Libero(l) and l.DaBase and not l.Bersaglio and l.Blueprint == r.Blueprint
                    and Prefisso(l.Chiave) == Prefisso(r.Chiave) then
                    Abbina(r, l)
                    break
                end
            end
        end
    end
end

local function Rinomina(brain, l, chiave)
    -- il numero del lavoro serve proprio qui: due possono scambiarsi la chiave nello stesso istante
    Diario.Scrivi(brain, 'cantieri', string.format('chiave cosa=%s da=%s a=%s lavoro=%d', l.Blueprint, l.Chiave, chiave, l.Id))
    l.Chiave = chiave
end

-- Una chiave è di un lavoro solo. Chi ha perso la richiesta la lascia a chi ce l'ha: altrimenti il suo fallimento
-- terrebbe fermo anche l'altro. Se non è ancora nato non serve più a nessuno, se è nato si finisce.
local function Chiavi(brain, richieste)
    local chieste, lista = {}, {}
    for i = 1, table.getn(richieste) do chieste[richieste[i].Chiave] = true end
    for i = 1, table.getn(brain.Cantieri.Lavori) do lista[i] = brain.Cantieri.Lavori[i] end
    for i = 1, table.getn(lista) do
        local l = lista[i]
        if Libero(l) and chieste[l.Chiave] then
            if l.Bersaglio then
                Rinomina(brain, l, l.Chiave .. '#' .. l.Id)
            else
                Chiudi(brain, l, 'annullato')
            end
        end
    end
    for i = 1, table.getn(lista) do
        local l = lista[i]
        if not Libero(l) and not l.Chiuso and l.Nuova ~= l.Chiave then Rinomina(brain, l, l.Nuova) end
    end
end

local function Abbinamento(brain)
    local C = brain.Cantieri
    local richieste = Richieste(brain)
    PerBersaglio(C, richieste, true)
    PerBersaglio(C, richieste, false)
    PerChiave(brain, richieste)
    PerTipo(C, richieste)
    Chiavi(brain, richieste)
    -- un cantiere rimasto solo
    for i = 1, table.getn(richieste) do
        local r = richieste[i]
        if r.Bersaglio and not r.Lavoro and not r.Servita then
            for j = 1, table.getn(C.Lavori) do
                if C.Lavori[j].Bersaglio == r.Bersaglio then r.Servita = true end
            end
            if not r.Servita then
                local l = Apri(C, r, 'orfano')
                l.Bersaglio, l.Blueprint, l.Nato = r.Bersaglio, r.Bersaglio:GetUnitId(), r.Scritto
                l.Punto = Copia(r.Bersaglio:GetPosition())
                r.Lavoro = l
            end
        end
    end
    return richieste
end

------------------------------------------------------------------------------------------------
-- Chi va

local function Occupato(C, punto)
    local x, z, lavori = punto[1], punto[3], C.Lavori
    for i = 1, table.getn(lavori) do
        local p = lavori[i].Punto
        if p then
            local dx, dz = p[1] - x, p[3] - z
            if dx * dx + dz * dz < 1 then return true end
        end
    end
    return false
end

-- Chi nella lista sa costruire `id`: si cerca una volta per giro, non a ogni richiesta
local function Capaci(g, mani, id)
    if not id then return mani end
    local per = g.Capaci[mani]
    if not per then
        per = {}
        g.Capaci[mani] = per
    end
    local capaci = per[id]
    if not capaci then
        capaci = {}
        for i = 1, table.getn(mani) do
            if Puo(g, mani[i], id) then table.insert(capaci, mani[i]) end
        end
        per[id] = capaci
    end
    return capaci
end

-- La mano che arriva prima, con il punto che le tocca. `raggio`: solo chi è entro quella distanza; `spazio`: solo chi
-- ha una velocità di costruzione che ci sta ancora.
-- È il conto che si ripete di più: niente chiamate dove basta l'aritmetica.
local function Scegli(brain, g, punti, mani, id, raggio, spazio)
    local scelta, dove, migliore, lontano = nil, nil, nil, nil
    local capaci = Capaci(g, mani, id)
    local minimo = id and LivelloMinimo(brain, g, id)
    local quanti, sqrt = table.getn(punti), math.sqrt
    for i = 1, table.getn(capaci) do
        local m = capaci[i]
        local posizione = m.Posizione
        local x, z = posizione[1], posizione[3]
        local punto, distanza = nil, nil
        local quanti = (not spazio or m.Unita:GetBuildRate() <= spazio) and quanti or 0
        for j = 1, quanti do
            local p = punti[j]
            local dx, dz = p[1] - x, p[3] - z
            local d = sqrt(dx * dx + dz * dz)
            if (not distanza or d < distanza) and (not raggio or d <= raggio)
                and (not m.Comandante or Vicino(brain, m, p)) then
                punto, distanza = p, d
            end
        end
        if punto then
            local tempo = Strada(m, distanza)
            if id then tempo = tempo + PER_LIVELLO * (m.Livello - minimo) end
            -- chi è già a tiro non cammina: fra più d'uno resta il più vicino
            if not migliore or tempo < migliore or (tempo == migliore and distanza < lontano) then
                scelta, dove, migliore, lontano = m, punto, tempo, distanza
            end
        end
    end
    return scelta, dove, migliore
end

local function Libere(brain)
    local lista = {}
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        if not mani[i].Lavoro and mani[i].Libera then table.insert(lista, mani[i]) end
    end
    return lista
end

-- `anche`: pure chi sta ancora andando a un estrattore. Solo per un idrocarburo, che il comandante a livello 1 non sa
-- fare: senza, nei primi minuti sono tutti in viaggio e nessuno ci va.
local function Richiamabili(brain, anche)
    local lista = {}
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        local m = mani[i]
        local l = m.Lavoro
        if l and not m.Sospeso and (l.Voce == 'Crescita' or (anche and l.Voce == 'Estrattori' and not l.Bersaglio)) then
            local resta = Resta(l)
            if not resta or resta > QUASI_FINITO then table.insert(lista, m) end
        end
    end
    return lista
end

-- Con `richiama` ('crescita' o 'idrocarburo') si guarda anche chi lavora già: vince solo se arriva molto prima di chi è libero
local function Migliore(brain, g, voce, punti, richiama, id, raggio, spazio)
    local sicuri = {}
    for i = 1, table.getn(punti) do
        if Sicuro(brain, voce, punti[i]) then table.insert(sicuri, punti[i]) end
    end
    if not sicuri[1] then return nil end
    local m, punto, tempo = Scegli(brain, g, sicuri, g.Libere, id, raggio, spazio)
    if richiama then
        g.Richiamabili[richiama] = g.Richiamabili[richiama] or Richiamabili(brain, richiama == 'idrocarburo')
        local r, puntoR, tempoR = Scegli(brain, g, sicuri, g.Richiamabili[richiama], id, raggio, spazio)
        if r and (not m or tempoR <= tempo - VANTAGGIO_RICHIAMO) then return r, puntoR end
    end
    return m, punto
end

-- Per ultimo: chiedere il permesso lascia traccia nel bilancio
local function Permesso(brain, g, m, voce, lato, id, quota)
    local chiave = voce .. ' ' .. id .. ' ' .. m.UnitId
    if g.No[chiave] then return nil end
    local consumi = Consumi(m.Unita, id, voce, lato, quota)
    local si, motivo = Bilancio.Permesso(brain, consumi)
    if si then return consumi end
    g.No[chiave] = true
    local no = brain.Cantieri.No
    no[motivo] = (no[motivo] or 0) + 1
    return nil
end

local function InPosto(C)
    local quanti = 0
    for i = 1, table.getn(C.Lavori) do
        if C.Lavori[i].Stato == 'posto' then quanti = quanti + 1 end
    end
    return quanti
end

local function Aspetta(C, chiave)
    local f = C.Falliti[chiave]
    return f ~= nil and GetGameTick() < f.Riprova
end

-- Manda una mano a una richiesta che ne ha bisogno. 'posto' se intanto si è solo chiesto il punto.
local function Prova(brain, g, r, richiama)
    local C = brain.Cantieri
    if Aspetta(C, r.Chiave) then return nil end
    local l = r.Lavoro
    local id = l and l.Blueprint or r.Blueprint
    local punti = {}
    if l then
        if l.Stato == 'posto' then return nil end
        punti[1] = l.Bersaglio and l.Bersaglio:GetPosition() or l.Punto
    elseif r.Posizione then
        if not Occupato(C, r.Posizione) then punti[1] = r.Posizione end
    elseif r.Posizioni then
        if not (g.Libere[1] or richiama) then return nil end
        for i = 1, table.getn(r.Posizioni) do
            local p = r.Posizioni[i]
            if not Occupato(C, p) and brain:CanBuildStructureAt(id, p) then table.insert(punti, p) end
        end
    else
        if InPosto(C) >= POSTI_INSIEME or not Esiste(brain, g, id) then return nil end
        Apri(C, r, 'posto').DaBase = true
        return 'posto'
    end
    if not punti[1] then return nil end

    local m, punto = Migliore(brain, g, r.Voce, punti, richiama, id)
    if not m or g.No[r.Voce .. ' ' .. id .. ' ' .. m.UnitId] then return nil end
    -- i punti di `Posizioni` di un lavoro nuovo sono già stati provati
    if not (l and l.Bersaglio) and (l or not r.Posizioni) and not brain:CanBuildStructureAt(id, punto) then
        -- senza Base il punto non cambia: si chiude, e la richiesta riapre su un altro
        if l then Chiudi(brain, l, l.DaBase and 'fallito' or 'annullato') end
        return nil
    end
    local consumi = Permesso(brain, g, m, r.Voce, r.Lato, id, l and Quota(l))
    if not consumi then return nil end
    if not l then
        l = Apri(C, r, 'pronto')
        l.Punto = Copia(punto)
        r.Lavoro = l
    end
    Manda(brain, g, m, l, punto, consumi, 'ordine')
    return 'mano'
end

-- Un aiuto su un cantiere, finché chi c'è sopra o ci sta andando non supera Forza. La prima mano entra sempre:
-- un lavoro lasciato da un richiamato lo riprende chi non ha altro da fare. Riparare può chiunque.
local function Aiuta(brain, g, l, richiama)
    if Aspetta(brain.Cantieri, l.Chiave) then return end
    local forza = 0
    for i = 1, table.getn(l.Mani) do forza = forza + l.Mani[i].Unita:GetBuildRate() end
    local punti = { l.Bersaglio:GetPosition() }
    local m = Migliore(brain, g, l.Voce, punti, richiama, nil, RAGGIO_AIUTI, l.Mani[1] and l.Forza - forza)
    if not m then return end
    -- chi arriverebbe a lavoro quasi finito non parte; un cantiere senza nessuno sopra si riprende sempre
    local resta = Resta(l)
    if resta and Strada(m, Distanza(m.Posizione, punti[1])) + MARGINE_AIUTO >= resta then return end
    local consumi = Permesso(brain, g, m, l.Voce, l.Lato, l.Blueprint, Quota(l))
    if consumi then Manda(brain, g, m, l, punti[1], consumi, 'aiuta') end
end

local function Riprendono(brain, g)
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        local m = mani[i]
        local l = m.Sospeso
        if l and not m.Lavoro and m.Libera then
            local punto = l.Bersaglio and l.Bersaglio:GetPosition() or l.Punto
            if l.Stato ~= 'sospeso' then
                m.Sospeso = nil
            elseif Sicuro(brain, l.Voce, punto) and Vicino(brain, m, punto) then
                if l.Bersaglio or brain:CanBuildStructureAt(l.Blueprint, punto) then
                    m.Sospeso = nil
                    local consumi = Consumi(m.Unita, l.Blueprint, l.Voce, l.Lato, Quota(l))
                    Manda(brain, g, m, l, punto, consumi, 'riprende')
                else
                    Chiudi(brain, l, l.DaBase and 'fallito' or 'annullato')
                end
            end
        end
    end
end

local function DaServire(l)
    return l.Stato == 'pronto' or l.Stato == 'orfano'
        or (l.Stato == 'sospeso' and GetGameTick() - l.SospesoDal > SOSPESO_DI_TUTTI)
end

local function Urgente(brain, voce)
    local p = brain.Pressione
    return voce == 'Energia' or (voce == 'Difese' and (p.Attacco or p.Scoperta) and true) or false
end

-- Le richieste in ordine, con davanti i cantieri rimasti senza richiesta
local function Code(brain, richieste)
    local tutte = {}
    local lavori = brain.Cantieri.Lavori
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        if Libero(l) and l.Bersaglio and DaServire(l) then
            table.insert(tutte, {
                Chiave = l.Chiave, Voce = l.Voce, Lato = l.Lato, Blueprint = l.Blueprint, Forza = l.Forza, Lavoro = l,
            })
        end
    end
    for i = 1, table.getn(richieste) do
        if not richieste[i].Servita then table.insert(tutte, richieste[i]) end
    end
    local urgenti, economia, militare = {}, {}, {}
    for i = 1, table.getn(tutte) do
        local r = tutte[i]
        local lista = Urgente(brain, r.Voce) and urgenti or r.Lato == 'economia' and economia or militare
        table.insert(lista, r)
    end
    return urgenti, economia, militare
end

local function Urgenti(brain, g, urgenti)
    for i = 1, table.getn(urgenti) do
        local r = urgenti[i]
        local l = r.Lavoro
        -- gli aiuti a un generatore si scelgono qui, richiamabili comprese
        if l and r.Voce == 'Energia' then l.Urgente = g.Tick end
        if not l or (not l.Chiuso and DaServire(l)) then
            Prova(brain, g, r, r.Voce == 'Energia' and r.Posizione and 'idrocarburo' or 'crescita')
            if r.Lavoro and r.Voce == 'Energia' then r.Lavoro.Urgente = g.Tick end
        elseif r.Voce == 'Energia' and not l.Chiuso and l.Bersaglio then
            Aiuta(brain, g, l, 'crescita')
        end
    end
end

local function Normali(brain, g, economia, militare)
    local C = brain.Cantieri
    local quota = brain.Bilancio.Quota
    local forze = { economia = 0, militare = 0 }
    for i = 1, table.getn(C.Mani) do
        local m = C.Mani[i]
        if m.Lavoro then forze[m.Lavoro.Lato] = forze[m.Lavoro.Lato] + m.Unita:GetBuildRate() end
    end
    local e, m = 1, 1
    while economia[e] or militare[m] do
        local libera = g.Libere[1]
        if not libera then return end
        -- prima il lato più indietro rispetto alla sua parte; una parte a zero viene sempre dopo
        local prima = quota >= 100 or (quota > 0 and forze.economia * (100 - quota) <= forze.militare * quota)
        local r
        if economia[e] and (prima or not militare[m]) then
            r, e = economia[e], e + 1
        else
            r, m = militare[m], m + 1
        end
        local l = r.Lavoro
        if not l or (not l.Chiuso and DaServire(l)) then
            local forza = libera.Unita:GetBuildRate()
            local esito = Prova(brain, g, r, false)
            if esito == 'mano' then
                local mani = r.Lavoro.Mani
                forza = mani[table.getn(mani)].Unita:GetBuildRate()
            end
            -- anche un posto appena chiesto conta, o i quattro in attesa andrebbero tutti allo stesso lato
            if esito then forze[r.Lato] = forze[r.Lato] + forza end
        end
    end
end

local function Aiuti(brain, g)
    local lista = {}
    for i = 1, table.getn(brain.Cantieri.Lavori) do lista[i] = brain.Cantieri.Lavori[i] end
    for i = 1, table.getn(lista) do
        local l = lista[i]
        if l.Bersaglio and not l.Chiuso and l.Urgente ~= g.Tick then
            if not g.Libere[1] then return end
            Aiuta(brain, g, l, false)
        end
    end
end

------------------------------------------------------------------------------------------------
-- Fabbriche e diario

-- Senza, le unità escono dal lato sbagliato
local function Fabbriche(brain)
    local P = brain.Base and brain.Base.Pianta
    if not P then return end
    Pianta.Aggiorna(P)
    local viste = brain.Cantieri.Viste
    for i = 1, table.getn(P.Cose) do
        local cosa = P.Cose[i]
        local u = cosa.Unita
        if cosa.Stato == 'nostra' and cosa.Uscita and u and Viva(u) and not viste[u] and Finita(u)
            and u:GetBlueprint().CategoriesHash.FACTORY then
            viste[u] = true
            local x, z = cosa.Uscita[1], cosa.Uscita[2]
            IssueFactoryRallyPoint({ u }, { x, GetSurfaceHeight(x, z), z })
        end
    end
end

local function Riferisci(brain)
    local C = brain.Cantieri
    local conto = { posto = 0, sospeso = 0, orfano = 0 }
    for i = 1, table.getn(C.Lavori) do
        local stato = C.Lavori[i].Stato
        if conto[stato] then conto[stato] = conto[stato] + 1 end
    end
    local alLavoro, lati = 0, { economia = 0, militare = 0 }
    for i = 1, table.getn(C.Mani) do
        local l = C.Mani[i].Lavoro
        if l then
            alLavoro = alLavoro + 1
            lati[l.Lato] = lati[l.Lato] + 1
        end
    end
    local no = {}
    for motivo in C.No do table.insert(no, motivo) end
    table.sort(no)
    for i = 1, table.getn(no) do no[i] = no[i] .. ':' .. C.No[no[i]] end
    Diario.Scrivi(brain, 'cantieri', string.format(
        'mani=%d/%d lavori=%d posto=%d sospesi=%d orfani=%d economia=%d militare=%d no=%s ms=%.1f',
        alLavoro, table.getn(C.Mani), table.getn(C.Lavori), conto.posto, conto.sospeso, conto.orfano,
        lati.economia, lati.militare, no[1] and table.concat(no, ',') or '-', C.Millisecondi))
    C.No, C.Millisecondi = {}, 0
end

------------------------------------------------------------------------------------------------

local function Giro(brain)
    local C = brain.Cantieri
    local inizio = GetSystemTimeSecondsOnlyForProfileUse()
    local g = { Tick = GetGameTick(), Puo = {}, Capaci = {}, Minimo = {}, No = {}, Richiamabili = {} }
    Mani(brain)
    Lavori(brain)
    local richieste = Abbinamento(brain)
    for i = 1, table.getn(C.Mani) do
        local m = C.Mani[i]
        m.Libera = not m.Lavoro and m.Unita:IsIdleState()
    end
    g.Libere = Libere(brain)
    Promesse(brain)
    Riprendono(brain, g)
    local urgenti, economia, militare = Code(brain, richieste)
    Urgenti(brain, g, urgenti)
    Normali(brain, g, economia, militare)
    Aiuti(brain, g)
    Promesse(brain)
    if g.Tick >= C.ProssimeFabbriche then
        C.ProssimeFabbriche = g.Tick + OGNI_FABBRICHE
        Fabbriche(brain)
    end
    C.Millisecondi = math.max(C.Millisecondi, (GetSystemTimeSecondsOnlyForProfileUse() - inizio) * 1000)
end

local function Ciclo(brain)
    local riga = OGNI_RIGA
    while true do
        Giro(brain)
        if GetGameTick() >= riga then
            Riferisci(brain)
            riga = riga + OGNI_RIGA
        end
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(DURATA_GIRO + 1)
    end
end

-- Le richieste degli altri moduli: sostituisce per intero l'elenco con quel nome
function Elenco(brain, nome, richieste)
    local C = brain.Cantieri
    local chiavi = {}
    for i = 1, table.getn(richieste) do
        local chiave = richieste[i].Chiave
        if chiavi[chiave] then error('cantieri: chiave ripetuta nell\'elenco ' .. nome .. ': ' .. chiave) end
        chiavi[chiave] = true
    end
    local elenco = nil
    for i = 1, table.getn(C.Elenchi) do
        if C.Elenchi[i].Nome == nome then elenco = C.Elenchi[i] end
    end
    if not elenco then
        elenco = { Nome = nome }
        table.insert(C.Elenchi, elenco)
    end
    elenco.Richieste, elenco.Tick = richieste, GetGameTick()
    for chiave, da in C.Soddisfatte do
        if da == nome and not chiavi[chiave] then C.Soddisfatte[chiave] = nil end
    end
end

-- Chi riserva dà subito i suoi ordini: quello che l'unità stava facendo non si annulla da solo, e il lavoro passa ad altri
function Riserva(brain, unita, vero)
    brain.Cantieri.Riservate[unita] = vero or nil
end

function Crea(brain)
    brain.Cantieri = {
        Lavori = {}, -- in ordine di Id
        Mani = {}, -- in ordine di EntityId numerico
        Elenchi = {}, -- { Nome, Richieste, Tick }
        Falliti = {}, -- [chiave] = { Quante, Riprova }
        SenzaPosto = {}, -- [blueprint] = tick dell'ultimo 'senza posto'
        PerUnita = {}, Riservate = {}, Viste = {},
        Fatte = {}, -- [chiave] = tick in cui è stata finita
        Soddisfatte = {}, -- [chiave] = nome dell'elenco che può ancora chiederla
        No = {}, Millisecondi = 0, Prossimo = 0, ProssimeFabbriche = 0,
    }
end

function Avvia(brain)
    brain:ForkThread(Ciclo)
end
