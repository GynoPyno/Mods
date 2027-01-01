-- Chi costruisce: dà gli ordini a ingegneri e comandante. L'economia dice che cosa serve, la base dove.
-- Un lavoro è un edificio solo, dal posto alla fine: le mani si attaccano e si staccano, il lavoro resta.
-- Con un `Tipo` ('ripara', 'ricarica' o 'recupera') l'edificio è già finito; senza, è un cantiere.
-- Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Base = import('/mods/AI-Ultimate/lua/base.lua')
local Pianta = import('/mods/AI-Ultimate/lua/pianta.lua')
local Pressione = import('/mods/AI-Ultimate/lua/pressione.lua')
local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')
local Emergenza = import('/mods/AI-Ultimate/lua/emergenza.lua')
local Recupero = import('/mods/AI-Ultimate/lua/recupero.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_GIRO = 10
local APPENA_ORDINATO = 20
local INCASTRATA = 600 -- chi non riesce a muoversi riceve solo lavori a portata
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
local FINISCE_E_SCAPPA = 5 -- secondi
local CALMA = 50
local OGNI_RIFUGIO = 30
local ORDINE_NUOVO = 10 -- distanza
local SENZA_PRODURRE = 50
local PER_POSTO = 0.2 -- secondi: quanto vale essere un posto più avanti nella coda
local RESTANO = 3 -- mani che restano in base, quando ce ne sono abbastanza
local LIBERE_DALLA_REGOLA = 4 -- fino a tante vanno dove serve
local AIUTANTI = { TECH2 = 2, TECH3 = 4 }
local COSTO_RIPARAZIONE = 0.75 -- repairRatio di Unit.lua, anche per la ricarica di uno scudo

local MANI = categories.ENGINEER * categories.MOBILE + categories.COMMAND + categories.SUBCOMMANDER - categories.POD

local function Viva(u) return not (u:BeenDestroyed() or u.Dead) end
local function Finita(u) return u:GetFractionComplete() >= 1 end
local function Intero(x) return math.floor(x + 0.5) end
local function Distanza(a, b) return VDist2(a[1], a[3], b[1], b[3]) end
local function Copia(p) return { p[1], p[2], p[3] } end
local function Nome(m) return m.UnitId .. '/' .. m.Unita.EntityId end

function Consumi(costruttore, id, voce, lato, quota, tipo)
    local economia = __blueprints[id].Economy
    local tempo, energia, massa = import('/lua/game.lua').GetConstructEconomyModel(costruttore, economia)
    local parte = tipo and COSTO_RIPARAZIONE or 1
    return {
        Voce = voce, Lato = lato, Massa = parte * massa / tempo, Energia = parte * energia / tempo,
        -- un edificio finito il suo mantenimento lo consuma già
        Mantenimento = not tipo and economia.MaintenanceConsumptionPerSecondEnergy or 0,
        Costo = parte * massa * (quota or 1),
    }
end

-- quanto manca, da 1 a 0
local function Quota(l)
    local b = l.Bersaglio
    if not b or l.Tipo == 'recupera' then return 1 end
    if l.Tipo == 'ripara' then return 1 - b:GetHealth() / b:GetMaxHealth() end
    if l.Tipo == 'ricarica' then return 1 - Emergenza.QuotaScudo(b) end
    return 1 - b:GetFractionComplete()
end

local function Finito(l)
    local b = l.Bersaglio
    if l.Tipo == 'ripara' then return b:GetHealth() >= b:GetMaxHealth() end
    if l.Tipo == 'ricarica' then return Emergenza.QuotaScudo(b) >= Emergenza.SCUDO_PIENO end
    return Finita(b)
end

------------------------------------------------------------------------------------------------
-- Lavori

local function Apri(C, r, stato)
    C.Prossimo = C.Prossimo + 1
    local l = {
        Id = C.Prossimo, Chiave = r.Chiave, Blueprint = r.Blueprint, Voce = r.Voce, Lato = r.Lato,
        Forza = r.Forza, Da = r.Da, Tipo = r.Tipo, Mani = {}, Stato = stato, Massimo = 0, Visto = GetGameTick(),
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
    -- 'perso': un posto colpito da qualcosa che non si vede verrebbe rifatto all'infinito. Non l'energia: la chiave
    -- del generatore è una sola, e fermarla ferma tutto. Nemmeno la ricarica: lo scudo che cade è quello più colpito.
    if motivo == 'fallito' or motivo == 'bloccato' or motivo == 'senza posto'
        or (motivo == 'perso' and l.Voce ~= 'Energia' and not l.Tipo) then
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
    Recupero.Chiuso(brain, l, motivo)
    if motivo ~= 'annullato' or l.Partito then
        Diario.Scrivi(brain, 'cantieri', string.format('chiuso cosa=%s chiave=%s motivo=%s secondi=%d mani=%d lavoro=%d',
            l.Blueprint, l.Chiave, motivo, l.Partito and math.floor((tick - l.Partito) / 10) or 0, l.Massimo, l.Id))
    end
end

-- La mano lascia il suo lavoro, che diventa il suo sospeso. Se ne ha già uno il primo resta il suo, e quello di
-- adesso, rimasto senza mani, non è di nessuno: se è nato resta orfano, se no si chiude.
local function Lascia(brain, m, senzaSospeso)
    local l = m.Lavoro
    Stacca(l, m)
    -- una riparazione lasciata non è di nessuno: se serve ancora la richiesta c'è
    local altro = senzaSospeso or l.Tipo or (m.Sospeso and m.Sospeso ~= l and m.Sospeso.Stato == 'sospeso')
    if not altro then m.Sospeso = l end
    if not l.Mani[1] then
        if not altro then
            l.Stato, l.SospesoDal = 'sospeso', GetGameTick()
        elseif l.Bersaglio then
            l.Stato = 'orfano'
        else
            Chiudi(brain, l, 'annullato')
        end
    end
    if Viva(m.Unita) then IssueClearCommands({ m.Unita }) end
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
        m.InCasa = Pressione.InBase(brain, m.Posizione)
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

-- niente mani sotto i colpi, se non per difendersi. In base conta solo chi è vicino davvero.
local function Sicuro(brain, voce, punto, tipo)
    if voce == 'Difese' then return true end
    local raggi = Emergenza.Raggi(brain, punto)
    -- una ricarica serve sotto attacco: col raggio largo non si farebbe mai
    local raggio = tipo == 'ricarica' and raggi.Lascia or raggi.Torna
    if Emergenza.Minaccia(brain, punto, raggio, false, true) then return false end
    return Pressione.InBase(brain, punto) or not Pressione.SottoAttacco(brain, punto)
end

local function DoveSta(l) return l.Bersaglio and l.Bersaglio:GetPosition() or l.Punto end

-- un punto che ancora non c'è lo darà la base
local function InCasa(brain, punto) return not punto or Pressione.InBase(brain, punto) end

local function RichiestaInCasa(brain, r)
    if r.Lavoro then return InCasa(brain, DoveSta(r.Lavoro)) end
    if r.Posizioni then
        for i = 1, table.getn(r.Posizioni) do
            if Pressione.InBase(brain, r.Posizioni[i]) then return true end
        end
        return false
    end
    return InCasa(brain, r.Posizione)
end

-- sotto attacco le difese della base le distribuisce solo `Difendono`
local function Gestita(brain, voce, punto)
    return (brain.Pressione.Attacco and voce == 'Difese' and InCasa(brain, punto)) or false
end

local function Vicino(brain, m, punto)
    if not m.Comandante then return true end
    local x, z = brain:GetArmyStartPos()
    return VDist2(punto[1], punto[3], x, z) <= brain.Base.Raggio + RAGGIO_COMANDANTE
end

-- Chi resta in base: non il comandante, e chi è partito per un lavoro fuori non conta più anche se è ancora dentro
local function DiPresidio(brain, m)
    return not m.Comandante and m.InCasa and not (m.Lavoro and not InCasa(brain, DoveSta(m.Lavoro)))
end

local function Presidio(brain, g)
    if g.DiCasa then return end
    local mani = brain.Cantieri.Mani
    local quante, casa = 0, 0
    for i = 1, table.getn(mani) do
        local m = mani[i]
        if Viva(m.Unita) and not m.Comandante then
            quante = quante + 1
            if DiPresidio(brain, m) then casa = casa + 1 end
        end
    end
    g.DiCasa = casa
    g.Presidio = quante > LIBERE_DALLA_REGOLA and math.min(RESTANO, quante - LIBERE_DALLA_REGOLA) or 0
end

-- vero se chi è di presidio non può più uscire
local function Stretta(brain, g)
    Presidio(brain, g)
    return g.Presidio > 0 and g.DiCasa <= g.Presidio
end

-- Secondi di cammino: ci si ferma appena il punto è a tiro
local function Strada(m, distanza) return math.max(0, distanza - m.Portata) / m.Velocita end

local function Consuma(m, l)
    local u = m.Unita
    return l.Bersaglio ~= nil
        and (u:IsUnitState('Building') or u:IsUnitState('Repairing') or u:IsUnitState('Reclaiming'))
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
    local bp = __blueprints[l.Blueprint]
    if l.Tipo == 'recupera' then
        return attesa + 0.1 * math.max(bp.Economy.BuildCostEnergy, bp.Economy.BuildCostMass) / forza
    end
    if l.Tipo == 'ricarica' then
        -- chi ricarica si aggiunge a quello che lo scudo recupera da solo
        local s = bp.Defense.Shield
        return attesa + Quota(l) * s.ShieldMaxHealth / (s.ShieldRegenRate * (1 + forza / s.RegenAssistMult))
    end
    return attesa + Quota(l) * bp.Economy.BuildTime / forza
end

local function Promesse(brain)
    local p = brain.Bilancio.Promesse
    p.Massa, p.Energia, p.Economia, p.Crescita, p.Militare = 0, 0, 0, 0, 0
    local tick = GetGameTick()
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        local m = mani[i]
        local l = m.Lavoro
        if l and l.Tipo ~= 'recupera' and Viva(m.Unita) and m.Arrivo - tick <= ENTRO_PROMESSA and not m.Unita:IsPaused()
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
    if l.Tipo == 'recupera' then
        IssueReclaim({ m.Unita }, l.Bersaglio)
    elseif l.Bersaglio then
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
    if vecchio or m.Fuga then
        Diario.Scrivi(brain, 'cantieri', string.format('richiamata chi=%s da=%s per=%s', Nome(m),
            vecchio and vecchio.Chiave or '-', l.Chiave))
        if vecchio then Lascia(brain, m) else IssueClearCommands({ u }) end
        m.Fuga = nil
    elseif m.Assiste then
        IssueClearCommands({ u })
    end
    m.Assiste = nil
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
    g.Richiamabili, g.Capaci, g.DiCasa = {}, {}, nil
    table.insert(l.Mani, m)
    m.Lavoro, m.Dal, m.Arrivo, m.Consumi = l, tick, tick + math.floor(strada * 10), consumi
    m.Ripetuto = nil
    m.Ferma, m.FermaDal = Copia(u:GetPosition()), tick
    l.Stato = 'mani'
    if l.Tipo == 'recupera' and not l.Partito then Recupero.Partito(brain, l) end
    l.Partito = l.Partito or tick
    l.Massimo = math.max(l.Massimo, table.getn(l.Mani))
    Diario.Scrivi(brain, 'cantieri', string.format('%s chi=%s cosa=%s chiave=%s x=%d z=%d strada=%d lavoro=%d', verbo,
        Nome(m), l.Blueprint, l.Chiave, Intero(dove[1]), Intero(dove[3]), Intero(strada), l.Id))
    Promesse(brain)
end

------------------------------------------------------------------------------------------------
-- Come procede un lavoro

local function Nascita(brain, l)
    -- prima chi ci lavora: attorno al punto un cantiere appena nato può non esserci ancora, e l'ordine ridato in quel
    -- momento lo farebbe sparire (partita del 31/12/2026, un generatore T2 durato un secondo)
    for i = 1, table.getn(l.Mani) do
        local u = l.Mani[i].Unita:GetFocusUnit()
        if u and Viva(u) and u:GetUnitId() == l.Blueprint and Distanza(u:GetPosition(), l.Punto) < 1 then
            l.Bersaglio, l.Nato = u, GetGameTick()
            return
        end
    end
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

-- Chiuso fra gli edifici il motore gli toglie ogni ordine di cammino: in una partita uno solo ha fatto fallire dieci
-- lavori in mezzo minuto. Il primo può essere colpa del posto, dal secondo di fila è colpa sua, e il posto non aspetta.
-- `certo`: ha avuto un ordine per mezzo minuto e non si è mosso.
local function Incastrata(brain, m, l, certo)
    local u = m.Unita
    if not l.Punto or Distanza(u:GetPosition(), l.Punto) <= m.Portata + 1 then return false end
    m.Persi = (m.Persi or 0) + 1
    if m.Persi < 2 and not certo then return false end
    local p = u:GetPosition()
    m.FinoA = GetGameTick() + INCASTRATA
    Diario.Scrivi(brain, 'cantieri', string.format('incastrata chi=%s x=%d z=%d', Nome(m), Intero(p[1]), Intero(p[3])))
    return true
end

-- Si guarda se si muove, non se si avvicina: per aggirare un ostacolo ci si allontana anche a lungo
local function Bloccate(brain, l)
    local tick = GetGameTick()
    for i = table.getn(l.Mani), 1, -1 do
        local m = l.Mani[i]
        local u = m.Unita
        local mossa = Distanza(u:GetPosition(), m.Ferma) >= SPOSTATO
        -- chi costruisce qualcosa a portata può essere incastrato lo stesso
        if mossa then m.Persi, m.FinoA = 0, nil end
        if mossa or u:IsUnitState('Building') or u:IsUnitState('Repairing') or u:IsUnitState('Reclaiming') or u:IsPaused() then
            m.Ferma, m.FermaDal = Copia(u:GetPosition()), tick
        elseif l.Bersaglio and not m.Ripetuto and tick - m.Dal > APPENA_ORDINATO and u:IsIdleState() then
            -- ha perso l'ordine a cantiere aperto: lo riceve una volta ancora, poi vale la regola dei bloccati
            m.Ripetuto, m.Dal = true, tick
            Ordina(m, l)
        elseif tick - m.FermaDal >= BLOCCATO then
            -- può essere colpa sua o del posto, per esempio oltre l'acqua: aspettano tutti e due
            Incastrata(brain, m, l, true)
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
        -- quello che si recupera è fatto quando non c'è più; se però l'hanno ucciso è perso
        if l.Tipo == 'recupera' and not Viva(l.Bersaglio) then
            return Chiudi(brain, l, Recupero.Ucciso(brain, l.Bersaglio) and 'perso' or 'fatto')
        end
        if not Viva(l.Bersaglio) or (l.Tipo == 'ricarica' and not l.Bersaglio:ShieldIsOn()) then
            return Chiudi(brain, l, 'perso')
        end
        if l.Tipo ~= 'recupera' and Finito(l) then return Chiudi(brain, l, 'fatto') end
        if l.Tipo and tick - l.Visto > SENZA_RICHIESTA then return Chiudi(brain, l, 'annullato') end
    else
        if l.DaBase then
            ChiediPosto(brain, l)
            if l.Chiuso then return end
        end
        if tick - l.Visto > SENZA_RICHIESTA then return Chiudi(brain, l, 'annullato') end
        for i = 1, table.getn(l.Mani) do
            local m = l.Mani[i]
            if tick - m.Dal > APPENA_ORDINATO and m.Unita:IsIdleState() then
                return Chiudi(brain, l, Incastrata(brain, m, l) and 'incastrata' or 'fallito')
            end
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
    if r.Tipo then
        if not Viva(bersaglio) then return end
    elseif bersaglio then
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
        Da = nome, Scritto = scritto, Tipo = r.Tipo, Subito = r.Subito, Spazio = r.Spazio,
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
    local riparare = Emergenza.Richieste(brain)
    for i = 1, table.getn(riparare) do Aggiungi(C, lista, riparare[i], nil, GetGameTick()) end
    local recupero = Recupero.Richieste(brain)
    local bersaglio = nil
    for i = 1, table.getn(recupero) do
        local r = recupero[i]
        if r.Tipo then
            bersaglio = r.Bersaglio
            Aggiungi(C, lista, r, nil, GetGameTick())
        else
            -- con un nome: a cantiere nato si riabbina per chiave
            Aggiungi(C, lista, r, 'recupero', GetGameTick())
        end
    end
    -- una sola cosa per edificio, e vince il recupero
    if bersaglio then
        for i = table.getn(lista), 1, -1 do
            if lista[i].Bersaglio == bersaglio and lista[i].Tipo ~= 'recupera' then table.remove(lista, i) end
        end
    end
    return lista
end

-- Subito, non dopo SENZA_RICHIESTA: il recupero che non vale più, e la riparazione di ciò che si recupera
local function ChiudiRecuperi(brain, richieste)
    local bersaglio = nil
    for i = 1, table.getn(richieste) do
        if richieste[i].Tipo == 'recupera' then bersaglio = richieste[i].Bersaglio end
    end
    local lavori = {}
    for i = 1, table.getn(brain.Cantieri.Lavori) do lavori[i] = brain.Cantieri.Lavori[i] end
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        if (l.Tipo == 'recupera' and l.Bersaglio ~= bersaglio)
            or (l.Tipo and l.Tipo ~= 'recupera' and l.Bersaglio == bersaglio) then
            Chiudi(brain, l, 'annullato')
        end
    end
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
                if l.Bersaglio == r.Bersaglio and l.Tipo == r.Tipo then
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
                if Libero(l) and l.Chiave == r.Chiave and l.Tipo == r.Tipo
                    and (l.Tipo or not l.Bersaglio or r.Da or r.Posizioni or l.Nato > r.Scritto) then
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
    ChiudiRecuperi(brain, richieste)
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
                if C.Lavori[j].Bersaglio == r.Bersaglio and C.Lavori[j].Tipo == r.Tipo then r.Servita = true end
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
    -- quali punti sono fuori, solo se la regola di chi resta in base sta stringendo
    local fuori = nil
    if Stretta(brain, g) then
        for j = 1, quanti do
            if not Pressione.InBase(brain, punti[j]) then
                fuori = fuori or {}
                fuori[j] = true
            end
        end
    end
    for i = 1, table.getn(capaci) do
        local m = capaci[i]
        local tenuta = fuori and DiPresidio(brain, m)
        local posizione = m.Posizione
        local x, z = posizione[1], posizione[3]
        local punto, distanza = nil, nil
        local arriva = m.FinoA and g.Tick < m.FinoA and m.Portata
        local quanti = (not spazio or m.Unita:GetBuildRate() <= spazio) and quanti or 0
        for j = 1, quanti do
            local p = punti[j]
            local dx, dz = p[1] - x, p[3] - z
            local d = sqrt(dx * dx + dz * dz)
            if (not distanza or d < distanza) and (not raggio or d <= raggio) and (not arriva or d <= arriva)
                and (not m.Comandante or Vicino(brain, m, p)) then
                if tenuta and fuori[j] then
                    if not m.Lavoro then m.Trattenuta = g.Tick end
                else
                    punto, distanza = p, d
                end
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

-- `anche`: pure chi sta ancora andando a un estrattore. Solo per i generatori che sanno fare in pochi: un idrocarburo,
-- che il comandante a livello 1 non può fare, e quelli T2 e T3. Senza, chi li sa fare è sempre in viaggio.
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

-- Per le difese: chi in base fa qualunque altra cosa, o ci sta scappando
local function DaRichiamare(brain)
    local lista = {}
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        local m = mani[i]
        local l = m.Lavoro
        if (m.Fuga or (l and l.Voce ~= 'Difese')) and Pressione.InBase(brain, m.Posizione) then
            local resta = l and Resta(l)
            if not (resta and resta <= QUASI_FINITO) then table.insert(lista, m) end
        end
    end
    return lista
end

-- Con `richiama` ('crescita' o 'pochi') si guarda anche chi lavora già: vince solo se arriva molto prima di chi è libero.
-- Con 'difese' vince chi arriva prima, libero o no.
local function Migliore(brain, g, voce, punti, richiama, id, raggio, spazio, tipo)
    local sicuri = {}
    for i = 1, table.getn(punti) do
        if Sicuro(brain, voce, punti[i], tipo) then table.insert(sicuri, punti[i]) end
    end
    if not sicuri[1] then return nil end
    local m, punto, tempo = Scegli(brain, g, sicuri, g.Libere, id, raggio, spazio)
    if richiama == 'difese' then
        g.Richiamabili.difese = g.Richiamabili.difese or DaRichiamare(brain)
        local r, puntoR, tempoR = Scegli(brain, g, sicuri, g.Richiamabili.difese, id, RAGGIO_AIUTI)
        if r and (not m or tempoR < tempo) then return r, puntoR end
    elseif richiama then
        g.Richiamabili[richiama] = g.Richiamabili[richiama] or Richiamabili(brain, richiama == 'pochi')
        local r, puntoR, tempoR = Scegli(brain, g, sicuri, g.Richiamabili[richiama], id, raggio, spazio)
        if r and (not m or tempoR <= tempo - VANTAGGIO_RICHIAMO) then return r, puntoR end
    end
    return m, punto
end

-- Per ultimo: chiedere il permesso lascia traccia nel bilancio
-- un no per costruire un edificio non è un no per ripararlo
local function ChiaveNo(id, tipo) return tipo and id .. '/' .. tipo or id end

local function Negato(g, chiave, m) return g.No[chiave] ~= nil and g.No[chiave][m.UnitId] == true end

local function Permesso(brain, g, m, voce, lato, id, quota, tipo)
    local chiave = ChiaveNo(id, tipo)
    if Negato(g, chiave, m) then return nil end
    local consumi = Consumi(m.Unita, id, voce, lato, quota, tipo)
    local si, motivo = Bilancio.Permesso(brain, consumi)
    if si then return consumi end
    g.No[chiave] = g.No[chiave] or {}
    g.No[chiave][m.UnitId] = true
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

-- Quante mani ricaricano, e quante al massimo: metà di quelle in base, almeno una
local function Ricaricano(brain)
    local mani = brain.Cantieri.Mani
    local casa, sopra = 0, 0
    for i = 1, table.getn(mani) do
        local m = mani[i]
        if Viva(m.Unita) then
            if m.InCasa then casa = casa + 1 end
            if m.Lavoro and m.Lavoro.Tipo == 'ricarica' then sopra = sopra + 1 end
        end
    end
    return sopra, math.max(1, math.floor(casa / 2))
end

local function CiSta(brain)
    local sopra, tetto = Ricaricano(brain)
    return sopra < tetto
end

-- le mani in base calano anche a ricarica avviata: chi è di troppo lascia
local function Sfoltisci(brain, g)
    local sopra, tetto = Ricaricano(brain)
    local mani = brain.Cantieri.Mani
    for i = table.getn(mani), 1, -1 do
        local m = mani[i]
        if sopra <= tetto then return end
        if m.Lavoro and m.Lavoro.Tipo == 'ricarica' and Viva(m.Unita) then
            Diario.Scrivi(brain, 'cantieri', string.format('lascia chi=%s chiave=%s perche=troppi', Nome(m), m.Lavoro.Chiave))
            Lascia(brain, m)
            m.Lasciato = g.Tick
            sopra = sopra - 1
        end
    end
end

-- Manda una mano a una richiesta che ne ha bisogno. 'posto' se intanto si è solo chiesto il punto.
local function Prova(brain, g, r, richiama)
    local C = brain.Cantieri
    if Aspetta(C, r.Chiave) then return nil end
    local l = r.Lavoro
    local id = l and l.Blueprint or r.Blueprint
    local tipo = l and l.Tipo
    if tipo == 'ricarica' and not CiSta(brain) then return nil end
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

    local capace = id
    if tipo or (richiama == 'difese' and l and l.Bersaglio) then capace = nil end -- riparare può chiunque
    local m, punto = Migliore(brain, g, r.Voce, punti, richiama, capace, nil, nil, tipo)
    if not m or Negato(g, ChiaveNo(id, tipo), m) then return nil end
    -- niente aiuti che arrivano a lavoro finito
    local resta = l and Resta(l)
    if resta and Strada(m, Distanza(m.Posizione, punto)) + MARGINE_AIUTO >= resta then return nil end
    -- i punti di `Posizioni` di un lavoro nuovo sono già stati provati
    if not (l and l.Bersaglio) and (l or not r.Posizioni) and not brain:CanBuildStructureAt(id, punto) then
        -- senza Base il punto non cambia: si chiude, e la richiesta riapre su un altro
        if l then Chiudi(brain, l, l.DaBase and 'fallito' or 'annullato') end
        return nil
    end
    -- recuperare non consuma niente: nessun permesso da chiedere
    local consumi = nil
    if tipo ~= 'recupera' then
        consumi = Permesso(brain, g, m, r.Voce, r.Lato, id, l and Quota(l), tipo)
        if not consumi then return nil end
    end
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
    if Aspetta(brain.Cantieri, l.Chiave) or (l.Tipo == 'ricarica' and not CiSta(brain)) then return end
    local forza = 0
    for i = 1, table.getn(l.Mani) do forza = forza + l.Mani[i].Unita:GetBuildRate() end
    local punti = { l.Bersaglio:GetPosition() }
    local m = Migliore(brain, g, l.Voce, punti, richiama, nil, RAGGIO_AIUTI, l.Mani[1] and l.Forza - forza, l.Tipo)
    if not m then return end
    -- chi arriverebbe a lavoro quasi finito non parte; un cantiere senza nessuno sopra si riprende sempre
    local resta = Resta(l)
    if resta and Strada(m, Distanza(m.Posizione, punti[1])) + MARGINE_AIUTO >= resta then return end
    local consumi = Permesso(brain, g, m, l.Voce, l.Lato, l.Blueprint, Quota(l), l.Tipo)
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
            elseif not Gestita(brain, l.Voce, punto) and not Aspetta(brain.Cantieri, l.Chiave)
                and Sicuro(brain, l.Voce, punto) and Vicino(brain, m, punto) then
                if Stretta(brain, g) and DiPresidio(brain, m) and not InCasa(brain, punto) then
                    m.Trattenuta = g.Tick
                elseif l.Bersaglio or brain:CanBuildStructureAt(l.Blueprint, punto) then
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
        if Libero(l) and l.Bersaglio and not l.Tipo and DaServire(l) then
            table.insert(tutte, {
                Chiave = l.Chiave, Voce = l.Voce, Lato = l.Lato, Blueprint = l.Blueprint, Forza = l.Forza, Lavoro = l,
            })
        end
    end
    for i = 1, table.getn(richieste) do
        if not richieste[i].Servita then table.insert(tutte, richieste[i]) end
    end
    local urgenti, economia, militare, ultime = {}, {}, {}, {}
    for i = 1, table.getn(tutte) do
        local r = tutte[i]
        -- se non manca lo spazio, si recupera solo con chi non ha altro da fare
        if r.Tipo == 'recupera' and not r.Spazio then
            table.insert(ultime, r)
        elseif not (brain.Pressione.Attacco and r.Voce == 'Difese' and RichiestaInCasa(brain, r)) then
            local lista = (r.Subito or Urgente(brain, r.Voce)) and urgenti or r.Lato == 'economia' and economia or militare
            table.insert(lista, r)
        end
    end
    return urgenti, economia, militare, ultime
end

local function Urgenti(brain, g, urgenti)
    for i = 1, table.getn(urgenti) do
        local r = urgenti[i]
        local l = r.Lavoro
        local subito = r.Voce == 'Energia' or r.Subito
        -- gli aiuti a generatori, scudi e riparazioni urgenti si scelgono qui, richiamabili comprese
        if l and subito then l.Urgente = g.Tick end
        if not l or (not l.Chiuso and DaServire(l)) then
            local pochi = r.Voce == 'Energia'
                and (r.Posizione or LivelloMinimo(brain, g, l and l.Blueprint or r.Blueprint) > 1)
            Prova(brain, g, r, pochi and 'pochi' or 'crescita')
            if r.Lavoro and subito then r.Lavoro.Urgente = g.Tick end
        elseif subito and not l.Chiuso and l.Bersaglio then
            Aiuta(brain, g, l, 'crescita')
        end
    end
end

-- La richiesta più comoda per chi è libero: i secondi di strada, più qualcosa per ogni posto in coda. Prendendo
-- sempre la prima della coda, nella partita del 31/12/2026 si camminava per il 64% del tempo.
-- È il conto che si ripete di più: un punto solo per richiesta (quelli di `Posizioni` stanno tutti attorno a un
-- estrattore) e niente chiamate dove basta l'aritmetica.
local function Meta(brain, r)
    local p = r.Lavoro and DoveSta(r.Lavoro) or r.Posizione or (r.Posizioni and r.Posizioni[1])
    if p then
        r.X, r.Z = p[1], p[3]
    else
        r.X, r.Z = brain:GetArmyStartPos() -- il punto lo darà la base
    end
end

local function Comoda(brain, g, lista, m)
    local scelta, indice, minimo = nil, nil, nil
    local x, z, portata, velocita, tipo = m.Posizione[1], m.Posizione[3], m.Portata, m.Velocita, m.UnitId
    local sqrt = math.sqrt
    for i = 1, table.getn(lista) do
        local costo = PER_POSTO * i
        if minimo and costo >= minimo then break end
        local r = lista[i]
        if not r.X then Meta(brain, r) end
        local dx, dz = r.X - x, r.Z - z
        local strada = sqrt(dx * dx + dz * dz) - portata
        if strada > 0 then costo = costo + strada / velocita end
        if not minimo or costo < minimo then
            local l = r.Lavoro
            local id = l and l.Blueprint or r.Blueprint
            local no = g.No[ChiaveNo(id, l and l.Tipo)]
            if not (no and no[tipo]) and (not l or (not l.Chiuso and DaServire(l)))
                -- il posto in base si chiede anche se chi è libero non la sa fare: intanto lo si trova
                and (not (l or r.Posizione or r.Posizioni) or (l and l.Tipo) or Puo(g, m, id)) then
                scelta, indice, minimo = r, i, costo
            end
        end
    end
    return scelta, indice
end

-- `n` ha appena ricevuto `suo`. Se con un altro che sta ancora camminando si incrociano, si scambiano i lavori: solo
-- quando insieme risparmiano strada. Ogni scambio accorcia il totale, quindi non si va avanti e indietro (nella
-- partita del 31/12/2026 bastava che ci guadagnasse uno: 392 cambi e un terzo del cammino buttato).
local function Uscirebbe(brain, m, da, a)
    return m.InCasa and InCasa(brain, DoveSta(da)) and not InCasa(brain, DoveSta(a))
end

local function Scambia(brain, g, n, suo)
    if suo.Tipo then return end
    local dove = DoveSta(suo)
    local sua = Strada(n, Distanza(n.Posizione, dove))
    if n.Comandante or 2 * sua <= VANTAGGIO_RICHIAMO then return end
    local lavori = brain.Cantieri.Lavori
    local stretta = Stretta(brain, g)
    local migliore, scelto = VANTAGGIO_RICHIAMO, nil
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        local m = l.Mani[1]
        if l ~= suo and m and not l.Bersaglio and l.Punto and l.Voce ~= 'Energia' and l.Voce ~= 'Difese'
            and not m.Comandante and not (m.FinoA and g.Tick < m.FinoA) and not (stretta and (Uscirebbe(brain, n, suo, l) or Uscirebbe(brain, m, l, suo))) then
            local guadagno = sua + Strada(m, Distanza(m.Posizione, l.Punto)) - Strada(n, Distanza(n.Posizione, l.Punto))
                - Strada(m, Distanza(m.Posizione, dove))
            if guadagno > migliore and Puo(g, n, l.Blueprint) and Puo(g, m, suo.Blueprint)
                and Sicuro(brain, l.Voce, l.Punto) then
                migliore, scelto = guadagno, l
            end
        end
    end
    if not scelto then return end
    local m = scelto.Mani[1]
    Diario.Scrivi(brain, 'cantieri', string.format('cambio chi=%s per=%s chiave=%s manca=%d', Nome(m), Nome(n),
        scelto.Chiave, Intero(Strada(m, Distanza(m.Posizione, scelto.Punto)))))
    Stacca(suo, n)
    Stacca(scelto, m)
    IssueClearCommands({ n.Unita, m.Unita })
    Manda(brain, g, n, scelto, scelto.Punto, Consumi(n.Unita, scelto.Blueprint, scelto.Voce, scelto.Lato), 'ordine')
    Manda(brain, g, m, suo, dove, Consumi(m.Unita, suo.Blueprint, suo.Voce, suo.Lato, Quota(suo)), 'ordine')
end

local function Normali(brain, g, economia, militare)
    local C = brain.Cantieri
    local quota = brain.Bilancio.Quota
    local forze = { economia = 0, militare = 0 }
    for i = 1, table.getn(C.Mani) do
        local m = C.Mani[i]
        if m.Lavoro then forze[m.Lavoro.Lato] = forze[m.Lavoro.Lato] + m.Unita:GetBuildRate() end
    end
    while economia[1] or militare[1] do
        local libera = g.Libere[1]
        if not libera then return end
        -- prima il lato più indietro rispetto alla sua parte; una parte a zero viene sempre dopo
        local prima = quota >= 100 or (quota > 0 and forze.economia * (100 - quota) <= forze.militare * quota)
        local lista = economia[1] and (prima or not militare[1]) and economia or militare
        local r, indice = nil, nil
        for i = 1, table.getn(g.Libere) do
            r, indice = Comoda(brain, g, lista, g.Libere[i])
            if r then break end
        end
        if not r then
            -- nessuna libera può fare niente di questo lato
            if lista == economia then economia = {} else militare = {} end
        else
            table.remove(lista, indice)
            local forza = libera.Unita:GetBuildRate()
            local esito = Prova(brain, g, r, false)
            if esito == 'mano' then
                local mani = r.Lavoro.Mani
                forza = mani[table.getn(mani)].Unita:GetBuildRate()
                Scambia(brain, g, mani[table.getn(mani)], r.Lavoro)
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
        -- una riparazione che nessuno chiede più sta per chiudersi
        if l.Bersaglio and not l.Chiuso and l.Tipo ~= 'recupera' and l.Urgente ~= g.Tick and not (l.Tipo and Libero(l)) then
            if not g.Libere[1] then return end
            if not Gestita(brain, l.Voce, DoveSta(l)) then Aiuta(brain, g, l, false) end
        end
    end
end

local function Ultime(brain, g, ultime)
    for i = 1, table.getn(ultime) do
        local r = ultime[i]
        if g.Libere[1] and not r.Lavoro.Chiuso and DaServire(r.Lavoro) then Prova(brain, g, r, false) end
    end
end

------------------------------------------------------------------------------------------------
-- Sotto i colpi

local function Scappa(brain, g, m, minaccia)
    local l = m.Lavoro
    local posizione = m.Posizione
    local dove, verso = Emergenza.Rifugio(brain, posizione)
    Diario.Scrivi(brain, 'cantieri', string.format('scappa chi=%s x=%d z=%d minaccia=%d verso=%s chiave=%s', Nome(m),
        Intero(posizione[1]), Intero(posizione[3]), Intero(minaccia), verso, l and l.Chiave or '-'))
    if l then
        -- dalla seconda volta si aspetta: con un nemico fermo sulla strada andrebbe avanti e indietro
        l.Fughe = (l.Fughe or 0) + 1
        if l.Fughe > 1 and l.Voce ~= 'Energia' then Attendi(brain.Cantieri, l.Chiave) end
        Lascia(brain, m)
    else
        IssueClearCommands({ m.Unita })
    end
    m.Assiste = nil
    IssueMove({ m.Unita }, dove)
    m.Fuga = { Dal = g.Tick, Calmo = false, Dove = dove, Ordinata = g.Tick, DaFuori = not Pressione.InBase(brain, posizione) }
    m.Libera = false
end

-- Chi scappa smette quando è tranquillo o è arrivato a casa; se il nemico lo segue cambia rifugio
local function Fughe(brain, g)
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        local m = mani[i]
        local f = m.Fuga
        if f then
            local posizione = m.Posizione
            local raggi = Emergenza.Raggi(brain, posizione)
            if Emergenza.Minaccia(brain, posizione, raggi.Torna, raggi.Aria, true) then
                f.Calmo = false
            else
                f.Calmo = f.Calmo or g.Tick
            end
            local aCasa = f.DaFuori and Pressione.InBase(brain, posizione)
                and not Emergenza.Minaccia(brain, posizione, raggi.Lascia, raggi.Aria, true)
            if aCasa or (f.Calmo and g.Tick - f.Calmo >= CALMA) then
                IssueClearCommands({ m.Unita })
                m.Fuga, m.Lasciato = nil, g.Tick
                Diario.Scrivi(brain, 'cantieri', string.format('smette chi=%s secondi=%d', Nome(m),
                    math.floor((g.Tick - f.Dal) / 10)))
            elseif (g.Tick - f.Ordinata >= OGNI_RIFUGIO or m.Unita:IsIdleState())
                and Emergenza.Minaccia(brain, posizione, raggi.Lascia, raggi.Aria, true) then
                local dove = Emergenza.Rifugio(brain, posizione)
                f.Ordinata = g.Tick
                if Distanza(dove, f.Dove) > ORDINE_NUOVO then
                    f.Dove = dove
                    IssueClearCommands({ m.Unita })
                    IssueMove({ m.Unita }, dove)
                end
            end
        end
    end
end

-- Chi è dalla parte chiesta (in base o fuori) e ha un pericolo addosso
local function Scappano(brain, g, inBase)
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        local m = mani[i]
        if not m.PerSe and not m.Fuga and Pressione.InBase(brain, m.Posizione) == inBase then
            local raggi = Emergenza.Raggi(brain, m.Posizione)
            local l = m.Lavoro
            -- chi cammina le bombe le schiva già: dagli aerei scappa solo chi è fermo a costruire
            local minaccia = Emergenza.Minaccia(brain, m.Posizione, raggi.Lascia, raggi.Aria and l and Consuma(m, l))
            if minaccia then
                local resta = l and Resta(l)
                if not (resta and resta <= FINISCE_E_SCAPPA) and not (inBase and l and g.Tenute[l]) then
                    Scappa(brain, g, m, minaccia)
                end
            end
        end
    end
end

-- Chi sta ancora camminando verso un posto diventato pericoloso non ci arriva
local function Rinunciano(brain, g)
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        local m = mani[i]
        local l = m.Lavoro
        if l and l.Voce ~= 'Difese' and not Consuma(m, l) then
            local punto = DoveSta(l)
            -- un aereo quando ci si arriva è già altrove
            if Emergenza.Minaccia(brain, punto, Emergenza.Raggi(brain, punto).Lascia, false, true) then
                Diario.Scrivi(brain, 'cantieri', string.format('lascia chi=%s chiave=%s perche=pericolo', Nome(m), l.Chiave))
                Lascia(brain, m)
                m.Lasciato = g.Tick
            end
        end
    end
end

local function DiQuali(brain, l)
    if Gestita(brain, l.Voce, l.Punto) then return 'difese' end
    return l.Voce == 'Energia' and 'energia' or 'resto'
end

-- Chi si è liberato arriva molto prima di chi sta ancora camminando: prende il suo posto. Nella partita del 31/12/2026
-- una torretta è andata a chi era a 102 secondi, e quello accanto si è liberato poco dopo.
-- Difese ed energia subito; per il resto solo chi è rimasto senza niente da fare, o si toglierebbero il lavoro a vicenda.
local function Cambi(brain, g, quali)
    if not g.Libere[1] then return end
    local lista = {}
    for i = 1, table.getn(brain.Cantieri.Lavori) do lista[i] = brain.Cantieri.Lavori[i] end
    for i = 1, table.getn(lista) do
        local l = lista[i]
        local m = l.Mani[1]
        if m and not l.Bersaglio and l.Punto and DiQuali(brain, l) == quali then
            local manca = Strada(m, Distanza(m.Posizione, l.Punto))
            if manca > VANTAGGIO_RICHIAMO and Sicuro(brain, l.Voce, l.Punto) then
                -- chi cede il posto ed è ancora in base torna di presidio: al suo posto può partirne un altro
                Presidio(brain, g)
                if m.InCasa and not m.Comandante and not InCasa(brain, l.Punto) then g.DiCasa = g.DiCasa + 1 end
                local n, _, tempo = Scegli(brain, g, { l.Punto }, g.Libere, l.Blueprint)
                g.DiCasa = nil
                if n and tempo <= manca - VANTAGGIO_RICHIAMO then
                    Diario.Scrivi(brain, 'cantieri', string.format('cambio chi=%s per=%s chiave=%s manca=%d', Nome(m), Nome(n),
                        l.Chiave, Intero(manca)))
                    Stacca(l, m)
                    IssueClearCommands({ m.Unita })
                    m.Libera, m.Lasciato = true, g.Tick
                    table.insert(g.Libere, m)
                    Manda(brain, g, n, l, l.Punto, Consumi(n.Unita, l.Blueprint, l.Voce, l.Lato), 'ordine')
                end
            end
        end
    end
end

local function Rifai(brain, g)
    g.Libere = Libere(brain)
    g.Capaci, g.Richiamabili, g.DiCasa = {}, {}, nil
    Promesse(brain)
end

-- Le difese della base: prima i lavori, poi le richieste che non ne hanno ancora uno
local function ElencoDifese(brain, richieste)
    local C = brain.Cantieri
    local difese = {}
    for i = 1, table.getn(C.Lavori) do
        local l = C.Lavori[i]
        if l.Voce == 'Difese' and InCasa(brain, DoveSta(l)) and (l.Mani[1] or not Aspetta(C, l.Chiave)) then
            table.insert(difese, {
                Lavoro = l, Blueprint = l.Blueprint, Quota = Quota(l), Occupata = l.Mani[1] ~= nil,
                Richiesta = { Chiave = l.Chiave, Voce = l.Voce, Lato = l.Lato, Blueprint = l.Blueprint, Lavoro = l },
            })
        end
    end
    for i = 1, table.getn(richieste) do
        local r = richieste[i]
        if r.Voce == 'Difese' and not r.Lavoro and not r.Servita and not Aspetta(C, r.Chiave)
            and RichiestaInCasa(brain, r) then
            table.insert(difese, { Richiesta = r, Blueprint = r.Blueprint, Quota = 1 })
        end
    end
    return difese
end

-- Sotto attacco: si lascia ciò che non si può pagare, e a ciò che si può finire va una mano per volta a turno
local function Difendono(brain, g, richieste)
    local difese = ElencoDifese(brain, richieste)
    Emergenza.Finibili(brain, difese)
    local turni = {}
    for i = 1, table.getn(difese) do
        local d = difese[i]
        local l = d.Lavoro
        if d.Tiene and l then g.Tenute[l] = true end
        if d.Nuove then table.insert(turni, d) end
    end
    if not brain.Pressione.Attacco then return end

    for i = 1, table.getn(difese) do
        local d = difese[i]
        local l = d.Lavoro
        if l and not d.Tiene then
            while l.Mani[1] do
                local m = l.Mani[1]
                Diario.Scrivi(brain, 'cantieri', string.format('lascia chi=%s chiave=%s perche=risorse', Nome(m), l.Chiave))
                Lascia(brain, m, true)
                m.Libera = true
            end
        end
    end
    Rifai(brain, g)
    Cambi(brain, g, 'difese')

    local turno = 0
    while turni[1] do
        turno = turno + 1
        local restano = {}
        for i = 1, table.getn(turni) do
            local d = turni[i]
            local l = d.Richiesta.Lavoro
            -- gli aiuti solo a cantiere nato: prima non si sa quanto resta, e andrebbero tutti
            local attende = l and (l.Chiuso or (l.Mani[1] and not l.Bersaglio))
            if not attende and l and table.getn(l.Mani) >= turno then
                table.insert(restano, d)
            elseif not attende and Prova(brain, g, d.Richiesta, 'difese') == 'mano' then
                -- chi non trova nessuno esce dal giro: i candidati possono solo calare
                g.Tenute[d.Richiesta.Lavoro] = true
                table.insert(restano, d)
            end
        end
        turni = restano
    end
end

------------------------------------------------------------------------------------------------
-- Aiutanti delle fabbriche: chi non ha altro da fare. Restano libere per tutto il resto.

local function Produce(f) return Viva(f) and f:IsUnitState('Building') and not f:IsPaused() end

local function Smettono(brain, g)
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        local m = mani[i]
        local f = m.Assiste
        if f then
            if Produce(f) then m.Produceva = g.Tick end
            if not Viva(f) or f:IsPaused() or f:IsUnitState('Upgrading') or g.Tick - m.Produceva >= SENZA_PRODURRE then
                IssueClearCommands({ m.Unita })
                m.Assiste, m.Lasciato = nil, g.Tick
            elseif g.Tick - m.Assegnata > APPENA_ORDINATO and m.Unita:IsIdleState() then
                m.Assiste = nil -- ha perso l'ordine
            end
        end
    end
end

local function Aiutanti(brain, g)
    local candidate = {}
    for i = 1, table.getn(g.Libere) do
        local m = g.Libere[i]
        if not m.Assiste and m.InCasa then table.insert(candidate, m) end
    end
    if not candidate[1] then return end
    -- nessuno a una T1: aiutarla non accorcia l'uscita delle unità
    local tutte = brain:GetListOfUnits(categories.STRUCTURE * categories.FACTORY * (categories.TECH2 + categories.TECH3), false)
    local fabbriche = {}
    for i = 1, table.getn(tutte) do
        local f = tutte[i]
        if Produce(f) and Finita(f) then table.insert(fabbriche, f) end
    end
    if not fabbriche[1] then return end
    table.sort(fabbriche, function(a, b) return tonumber(a.EntityId) < tonumber(b.EntityId) end)
    local conto = {}
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        local f = mani[i].Assiste
        if f then conto[f] = (conto[f] or 0) + 1 end
    end
    for i = 1, table.getn(candidate) do
        local m = candidate[i]
        -- la più vicina che ha ancora posto
        local scelta, minima = nil, nil
        for j = 1, table.getn(fabbriche) do
            local f = fabbriche[j]
            local posti = f:GetBlueprint().CategoriesHash.TECH3 and AIUTANTI.TECH3 or AIUTANTI.TECH2
            local d = Distanza(m.Posizione, f:GetPosition())
            if (conto[f] or 0) < posti and (not minima or d < minima) then scelta, minima = f, d end
        end
        if scelta then
            conto[scelta] = (conto[scelta] or 0) + 1
            IssueGuard({ m.Unita }, scelta)
            m.Assiste, m.Assegnata, m.Produceva = scelta, g.Tick, g.Tick
            Diario.Scrivi(brain, 'cantieri', string.format('assiste chi=%s fabbrica=%s/%s', Nome(m), scelta:GetUnitId(),
                scelta.EntityId))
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
    local ripara, rifa, recupera = 0, 0, 0
    for i = 1, table.getn(C.Lavori) do
        local l = C.Lavori[i]
        if l.Tipo == 'ripara' then ripara = ripara + 1 end
        if l.Tipo == 'recupera' then recupera = recupera + 1 end
        if Prefisso(l.Chiave) == 'rifa' then rifa = rifa + 1 end
    end
    local alLavoro, lati = 0, { economia = 0, militare = 0 }
    local fuga = 0
    for i = 1, table.getn(C.Mani) do
        if C.Mani[i].Fuga then fuga = fuga + 1 end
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
        'mani=%d/%d lavori=%d posto=%d sospesi=%d orfani=%d ripara=%d rifa=%d recupera=%d economia=%d militare=%d fuga=%d no=%s ms=%.1f',
        alLavoro, table.getn(C.Mani), table.getn(C.Lavori), conto.posto, conto.sospeso, conto.orfano, ripara,
        rifa, recupera, lati.economia, lati.militare, fuga, no[1] and table.concat(no, ',') or '-', C.Millisecondi))
    C.No, C.Millisecondi = {}, 0
end

------------------------------------------------------------------------------------------------

local function Giro(brain)
    local C = brain.Cantieri
    local inizio = GetSystemTimeSecondsOnlyForProfileUse()
    -- No[blueprint][UnitId]: il bilancio ha già detto no in questo giro
    local g = { Tick = GetGameTick(), Puo = {}, Capaci = {}, Minimo = {}, No = {}, Richiamabili = {}, Tenute = {} }
    C.Tick = g.Tick
    Mani(brain)
    Smettono(brain, g)
    Lavori(brain)
    Emergenza.Aggiorna(brain)
    Fughe(brain, g)
    Scappano(brain, g, false)
    Rinunciano(brain, g)
    local richieste = Abbinamento(brain)
    Sfoltisci(brain, g)
    for i = 1, table.getn(C.Mani) do
        local m = C.Mani[i]
        -- chi ha appena lasciato qualcosa nel gioco non risulta ancora fermo
        m.Libera = not m.Lavoro and not m.Fuga
            and (m.Assiste ~= nil or m.Lasciato == g.Tick or m.Unita:IsIdleState())
    end
    g.Libere = Libere(brain)
    Promesse(brain)
    Difendono(brain, g, richieste)
    Scappano(brain, g, true)
    Rifai(brain, g)
    Riprendono(brain, g)
    local urgenti, economia, militare, ultime = Code(brain, richieste)
    Urgenti(brain, g, urgenti)
    Cambi(brain, g, 'energia')
    Normali(brain, g, economia, militare)
    Aiuti(brain, g)
    Cambi(brain, g, 'resto')
    Ultime(brain, g, ultime)
    Aiutanti(brain, g)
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

-- Quante mani sono senza lavoro, e quante sono in tutto. Non contano senza lavoro chi è in fuga e chi all'ultimo
-- giro è stata trattenuta in base: quelle non fermano la crescita. Gli aiutanti di una fabbrica sì.
function Fermi(brain)
    local C = brain.Cantieri
    local senza, tutte = 0, 0
    for i = 1, table.getn(C.Mani) do
        local m = C.Mani[i]
        if Viva(m.Unita) then
            tutte = tutte + 1
            if not m.Lavoro and not m.Fuga and m.Trattenuta ~= C.Tick then senza = senza + 1 end
        end
    end
    return senza, tutte
end

-- Chi riserva dà subito i suoi ordini: quello che l'unità stava facendo non si annulla da solo, e il lavoro passa ad altri
function Riserva(brain, unita, vero)
    brain.Cantieri.Riservate[unita] = vero or nil
end

function Crea(brain)
    Emergenza.Crea(brain)
    Recupero.Crea(brain)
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
        Tick = 0, -- dell'ultimo giro
    }
end

function Avvia(brain)
    brain:ForkThread(Ciclo)
end
