-- Gli esploratori: dove guardare, chi mandare, quanti ne servono.
-- Si scorre solo per indice o su liste: l'ordine di una tabella con le unità come chiavi cambia da un PC all'altro.

local Mappa = import('/mods/AI-Ultimate/lua/mappa.lua')
local Vista = import('/mods/AI-Ultimate/lua/vista.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_CICLO = 10
local OGNI_SERVONO = 50
local OGNI_RIGA = 300
local ORDINE_PARTITO = 20   -- appena dato un ordine non è ancora partito, e l'unità risulta ferma
local MARGINE_SCADENZA = 300
local QUASI_TUTTA = 0.9     -- a missione scaduta basta: una virata larga può saltare una casella
local RINVIO = 1200
local ATTESA_GRUPPO = 1200
local ATTESA_MASSIMA = 1800 -- oltre si parte con quelli che ci sono: gli aerei finiscono il carburante e muoiono altrove

-- quanti aerei per prendere visione: si raddoppia fino a qui, poi si sale a passi
local RADDOPPIA_FINO = 8
local RIPROVA_MINIMA, RIPROVA_MASSIMA = 1200, 1800
local SCARICA = 0.35        -- quanto va un aereo senza carburante (AirUnit.lua)
local FUORI_ZONA = 70       -- il raduno sta tanto oltre il raggio della zona
local BORDO = 8
local COPERTURA_AEREO = 190000 -- area che un aereo T1 guarda in due minuti

local STRATI = {
    RULEUMT_Land = 'Land', RULEUMT_Hover = 'Hover',
    RULEUMT_AmphibiousFloating = 'Hover', RULEUMT_Amphibious = 'Amphibious',
}

local segnalati = {} -- tipi inutilizzabili già segnalati

local function NuovaVoce(unita)
    local bp = unita.Blueprint
    local vola = bp.CategoriesHash.AIR
    local vista = bp.Intel and bp.Intel.VisionRadius
    local velocita, strato
    if vola then
        velocita = bp.Air and bp.Air.MaxAirspeed
    else
        velocita = bp.Physics and bp.Physics.MaxSpeed
        strato = bp.Physics and STRATI[bp.Physics.MotionType]
    end
    if not vista or vista <= 0 or not velocita or velocita <= 0 or (not vola and not strato) then
        -- un errore fermerebbe il thread per tutta la partita
        if not segnalati[bp.BlueprintId] then
            segnalati[bp.BlueprintId] = true
            WARN('[AIU] esploratore inutilizzabile, senza vista, velocità o tipo di moto: ' .. bp.BlueprintId)
        end
        return nil
    end
    return {
        Unita = unita, Mezzo = vola and 'aria' or 'terra', Vista = vista,
        Velocita = velocita, Piena = velocita, Scarica = false, Strato = strato,
        Missione = nil, Ordine = 0, Raduno = nil, Arrivata = false, Verso = nil,
    }
end

local function Togli(lista, cosa)
    for i = 1, table.getn(lista) do
        if lista[i] == cosa then
            table.remove(lista, i)
            return
        end
    end
end

local function Lascia(voce)
    Togli(voce.Missione.Voci, voce)
    voce.Missione = nil
end

-- età e vista di una zona, calcolate al massimo una volta per ciclo
local function Guardata(brain, id)
    local cache = brain.Esploratori.Guardate
    if not cache[id] then cache[id] = Vista.Zona(brain, id) end
    return cache[id]
end

local function Partenza(brain, id)
    local p = brain.Territorio.Zone[id].Partenza
    return p == 'nemica' or p == 'possibile'
end

local EDIFICI = { 'Fabbriche', 'Economia', 'Contraerea', 'Difese', 'Radar', 'Altro' }

function Importanza(brain, id)
    local importanza = 0.25
    if brain.Mappa.Zone[id].Giacimenti[1] then importanza = importanza + 0.5 + brain.Territorio.Zone[id].Posizione end
    if Partenza(brain, id) then importanza = importanza + 3 end
    local ricordo = brain.Memoria.Quadro.Zone[id]
    if ricordo then
        for i = 1, table.getn(EDIFICI) do
            if ricordo[EDIFICI[i]].Quante > 0 then return importanza + 2 end
        end
    end
    return importanza
end

-- Quanti aerei mandare in una zona. Un nostro radar non cambia niente: mostra puntini, non che cosa sono
function Quanti(brain, id)
    return brain.Esploratori.Zone[id].Livello
end

local function CambiaLivello(brain, id, nuovo, motivo)
    local zona = brain.Esploratori.Zone[id]
    Diario.Scrivi(brain, 'esploratori', string.format('livello zona=%d da=%d a=%d motivo=%s', id, zona.Livello, nuovo, motivo))
    zona.Livello = nuovo
end

local function Sali(brain, id)
    local zona = brain.Esploratori.Zone[id]
    zona.Fallite = zona.Fallite + 1
    zona.Riprova = 0
    local nuovo
    if not zona.Trovato and zona.Livello < RADDOPPIA_FINO then
        nuovo = zona.Livello * 2
    else
        zona.Salite = zona.Salite + 1
        nuovo = zona.Livello + (zona.Salite <= 2 and 2 or 4)
    end
    CambiaLivello(brain, id, nuovo, 'persa')
end

local function Conferma(zona)
    zona.Fallite, zona.Salite = 0, 0
    if zona.Livello > 1 then
        zona.Trovato = true
        -- imprevedibile per il nemico, ma uguale su ogni PC: Random è quello del gioco
        if zona.Riprova == 0 then zona.Riprova = GetGameTick() + Random(RIPROVA_MINIMA, RIPROVA_MASSIMA) end
    end
end

local function DistanzaDalTratto(p, a, b)
    local dx, dz = b[1] - a[1], b[3] - a[3]
    local quadrato = dx * dx + dz * dz
    local t = 0
    if quadrato > 0 then t = math.max(0, math.min(1, ((p[1] - a[1]) * dx + (p[3] - a[3]) * dz) / quadrato)) end
    return VDist2(p[1], p[3], a[1] + t * dx, a[3] + t * dz)
end

local function Punto(x, z) return { x, GetSurfaceHeight(x, z), z } end

-- Le tappe che fanno vedere tutta la zona partendo da `da`, e la casella della prima.
-- Con `dal` bastano le caselle non ancora guardate da quel tick in poi
function Giro(brain, id, da, vista, dal)
    local v = brain.Vista
    local caselle = v.Zone[id]
    local centri = {}
    if table.getn(caselle) == 1 then
        -- il centro della zona è di sicuro percorribile, quello della casella no
        local c = brain.Mappa.Zone[id].Centro
        centri[1] = Punto(c[1], c[3])
    else
        for i = 1, table.getn(caselle) do
            local c = caselle[i]
            centri[i] = Punto((math.mod(c - 1, v.Largo) + 0.5) * v.Lato, (math.floor((c - 1) / v.Largo) + 0.5) * v.Lato)
        end
    end
    local tappe, visti = {}, {}
    local posizione = da
    local restano = table.getn(centri)
    local prima = nil
    if dal then
        for i = 1, table.getn(caselle) do
            local guardata = v.Tick[caselle[i]]
            if guardata and guardata >= dal then
                visti[i] = true
                restano = restano - 1
            end
        end
    end
    while restano > 0 do
        local scelto, minima = nil, nil
        for i = 1, table.getn(centri) do
            if not visti[i] then
                local d = VDist2(posizione[1], posizione[3], centri[i][1], centri[i][3])
                if not minima or d < minima then scelto, minima = i, d end
            end
        end
        local tappa = centri[scelto]
        prima = prima or caselle[scelto]
        table.insert(tappe, tappa)
        for i = 1, table.getn(centri) do
            if not visti[i] and (i == scelto or DistanzaDalTratto(centri[i], posizione, tappa) <= 0.9 * vista) then
                visti[i] = true
                restano = restano - 1
            end
        end
        posizione = tappa
    end
    return tappe, prima
end

local function Ordina(voce, tappe)
    local lista = { voce.Unita }
    IssueClearCommands(lista)
    for i = 1, table.getn(tappe) do IssueMove(lista, tappe[i]) end
    voce.Ordine = GetGameTick()
end

-- Tick previsti per il percorso. strada sostituisce il primo tratto: a terra non si va in linea retta.
local function Durata(voce, tappe, strada)
    local p = voce.Unita:GetPosition()
    local lunghezza = strada or VDist2(p[1], p[3], tappe[1][1], tappe[1][3])
    for i = 2, table.getn(tappe) do
        lunghezza = lunghezza + VDist2(tappe[i - 1][1], tappe[i - 1][3], tappe[i][1], tappe[i][3])
    end
    return lunghezza / voce.Velocita * 10
end

local function Scadenza(durata)
    return GetGameTick() + math.floor(2 * durata) + MARGINE_SCADENZA
end

local function VaiAlGiro(brain, missione, strada)
    missione.Fase = 'giro'
    local lunga = 0
    for i = 1, table.getn(missione.Voci) do
        local voce = missione.Voci[i]
        local tappe, prima = Giro(brain, missione.Zona, voce.Unita:GetPosition(), voce.Vista)
        voce.Verso = prima
        lunga = math.max(lunga, Durata(voce, tappe, strada))
        Ordina(voce, tappe)
    end
    missione.Scade = Scadenza(lunga)
end

-- Un aereo vira largo: per centrare tappe vicine fa dei cerchi. Vista la casella verso cui andava,
-- il giro si rifà da dove si trova con quelle che mancano, e quasi mai arriva fino al punto
local function Prosegui(brain, missione)
    local tick = brain.Vista.Tick
    for i = 1, table.getn(missione.Voci) do
        local voce = missione.Voci[i]
        local guardata = tick[voce.Verso]
        if guardata and guardata >= missione.Inizio then
            local tappe, prima = Giro(brain, missione.Zona, voce.Unita:GetPosition(), voce.Vista, missione.Inizio)
            voce.Verso = prima
            Ordina(voce, tappe)
        end
    end
end

-- Quanto dista dal centro il cerchio dei punti di raduno
local function Cerchio(zona) return math.sqrt(zona.Area / math.pi) + FUORI_ZONA end

-- Chi cade prima di arrivare dentro il cerchio non dice niente della contraerea di quella zona
local function SegnaArrivi(brain, missione)
    local zona = brain.Mappa.Zone[missione.Zona]
    for i = 1, table.getn(missione.Voci) do
        local voce = missione.Voci[i]
        if not voce.Arrivata then
            local p = voce.Unita:GetPosition()
            voce.Arrivata = VDist2(p[1], p[3], zona.Centro[1], zona.Centro[3]) <= Cerchio(zona)
        end
    end
end

-- Punti su mezzo cerchio rivolto verso casa: arrivano insieme e da lati diversi
local function VaiAlRaduno(brain, missione)
    local zona = brain.Mappa.Zone[missione.Zona]
    local stato = brain.Esploratori.Zone[missione.Zona]
    local cx, cz = zona.Centro[1], zona.Centro[3]
    local hx, hz = brain:GetArmyStartPos()
    local casa = math.atan2(hz - cz, hx - cx)
    local raggio = Cerchio(zona)
    local quanti = table.getn(missione.Voci)
    local lunga = 0
    for i = 1, quanti do
        local scarto
        if quanti > 1 then
            scarto = -math.pi / 2 + math.pi * (i - 1) / (quanti - 1)
        elseif math.mod(stato.Tentativi, 2) == 0 then
            scarto = math.pi / 2
        else
            scarto = -math.pi / 2
        end
        local x = math.max(BORDO, math.min(ScenarioInfo.size[1] - BORDO, cx + raggio * math.cos(casa + scarto)))
        local z = math.max(BORDO, math.min(ScenarioInfo.size[2] - BORDO, cz + raggio * math.sin(casa + scarto)))
        local tappe = { Punto(x, z) }
        local voce = missione.Voci[i]
        voce.Raduno = tappe[1]
        lunga = math.max(lunga, Durata(voce, tappe))
        Ordina(voce, tappe)
    end
    stato.Tentativi = stato.Tentativi + 1
    missione.Fase = 'raduno'
    missione.Scade = Scadenza(lunga)
end

local function Chiudi(brain, missione)
    local stato = brain.Esploratori
    local zona = stato.Zone[missione.Zona]
    local tick = GetGameTick()
    local aria = missione.Mezzo == 'aria'
    local esito = 'interrotta'
    if missione.Guardata or missione.Finiti > 0 then
        esito = 'vista'
        stato.Richieste[missione.Zona] = nil
    elseif missione.Morti > 0 then
        esito = 'persa'
        -- caduti per strada: ci si riprova più tardi, da un'altra posizione
        if aria and missione.Vicini == 0 then zona.Rinvio.aria = tick + RINVIO end
    elseif missione.Scaduta then
        esito = 'scaduta'
        zona.Rinvio[missione.Mezzo] = tick + RINVIO
    end
    if aria and missione.Morti > 0 then zona.Persa = tick end
    Togli(stato.Missioni, missione)
    if esito == 'interrotta' then return end
    Diario.Scrivi(brain, 'esploratori', string.format(
        'missione zona=%d mezzo=%s esito=%s mandati=%d morti=%d vicini=%d finiti=%d durata=%d eta=%d/%d',
        missione.Zona, missione.Mezzo, esito, missione.Mandati, missione.Morti, missione.Vicini, missione.Finiti,
        math.floor((tick - missione.Inizio) / 10), math.floor(missione.Eta), math.floor(Guardata(brain, missione.Zona).Eta)))
    if not aria then return end
    if esito == 'vista' then
        Conferma(zona)
    elseif esito == 'persa' and missione.Vicini > 0 and missione.Mandati >= zona.Livello then
        -- con meno aerei del necessario la perdita non prova niente
        Sali(brain, missione.Zona)
    end
end

local function AggiornaVoci(brain)
    local stato = brain.Esploratori
    local restano = {}
    for i = 1, table.getn(stato.Voci) do
        local voce = stato.Voci[i]
        local unita = voce.Unita
        local morta = unita:BeenDestroyed() or unita.Dead
        if morta or unita.Incarico ~= nil then
            if voce.Missione then
                if morta then
                    voce.Missione.Morti = voce.Missione.Morti + 1
                    if voce.Arrivata then voce.Missione.Vicini = voce.Missione.Vicini + 1 end
                end
                Lascia(voce)
            end
            stato.PerUnita[unita] = nil
        else
            table.insert(restano, voce)
        end
    end
    stato.Voci = restano

    local unita = brain:GetListOfUnits(categories.SCOUT * categories.MOBILE, false)
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if not stato.PerUnita[u] and not u:BeenDestroyed() and not u.Dead
            and u.Incarico == nil and u:GetFractionComplete() >= 1 then
            local voce = NuovaVoce(u)
            if voce then
                stato.PerUnita[u] = voce
                table.insert(stato.Voci, voce)
                if voce.Mezzo == 'aria' then stato.Arrivo = GetGameTick() end
            end
        end
    end

    for i = 1, table.getn(stato.Voci) do
        local voce = stato.Voci[i]
        if voce.Mezzo == 'aria' then
            local scarica = voce.Unita.HasFuel == false
            if scarica ~= voce.Scarica then
                voce.Scarica = scarica
                voce.Velocita = scarica and voce.Piena * SCARICA or voce.Piena
                local m = voce.Missione
                -- arriverà tardi, non è bloccato
                if scarica and m then m.Scade = m.Scade + 2 * (m.Scade - m.Inizio) end
            end
        end
    end
end

-- Per il gioco un aereo arrivato non è mai a riposo, gira in tondo. Quindi al raduno basta esserci passato vicino,
-- e il giro è finito quando la zona è stata guardata: IsIdleState vale solo a terra.
local function AlRaduno(voce)
    if voce.Raduno then
        local p = voce.Unita:GetPosition()
        if VDist2(p[1], p[3], voce.Raduno[1], voce.Raduno[3]) <= voce.Vista then voce.Raduno, voce.Arrivata = nil, true end
    end
    return not voce.Raduno
end

local function FermoATerra(voce)
    return voce.Mezzo == 'terra' and GetGameTick() - voce.Ordine >= ORDINE_PARTITO and voce.Unita:IsIdleState()
end

local function MandaAvanti(brain)
    local missioni = brain.Esploratori.Missioni
    local copia = {}
    for i = 1, table.getn(missioni) do copia[i] = missioni[i] end
    for i = 1, table.getn(copia) do
        local m = copia[i]
        local scaduta = GetGameTick() >= m.Scade
        SegnaArrivi(brain, m)
        if m.Fase == 'raduno' then
            local tutti = true
            for j = 1, table.getn(m.Voci) do
                if not AlRaduno(m.Voci[j]) then tutti = false end
            end
            if m.Voci[1] and (tutti or scaduta) then
                Diario.Scrivi(brain, 'esploratori', string.format('raduno zona=%d aerei=%d attesa=%d motivo=%s',
                    m.Zona, table.getn(m.Voci), math.floor((GetGameTick() - m.Inizio) / 10), tutti and 'arrivati' or 'scaduto'))
                VaiAlGiro(brain, m)
            end
        else
            if m.Mezzo == 'aria' then
                -- vale anche se li hanno abbattuti dopo: quello che c'era da vedere si è visto
                local quota = Vista.Dopo(brain, m.Zona, m.Inizio)
                m.Guardata = quota == 1 or (scaduta and quota >= QUASI_TUTTA)
                if not m.Guardata and not scaduta then Prosegui(brain, m) end
            end
            for j = table.getn(m.Voci), 1, -1 do
                local voce = m.Voci[j]
                if m.Guardata or FermoATerra(voce) then
                    m.Finiti = m.Finiti + 1
                    Lascia(voce)
                elseif scaduta then
                    m.Scaduta = true
                    Lascia(voce)
                end
            end
        end
        if not m.Voci[1] then Chiudi(brain, m) end
    end
end

-- Gli altri aerei che si possono aggiungere a un gruppo
local function Disponibili(brain, prima)
    local stato = brain.Esploratori
    local trovati = {}
    for i = 1, table.getn(stato.Voci) do
        local v = stato.Voci[i]
        if v ~= prima and v.Mezzo == 'aria' and not v.Scarica
            and (not v.Missione or (v.Missione.Mandati == 1 and not stato.Richieste[v.Missione.Zona])) then
            table.insert(trovati, { Voce = v, Indice = i })
        end
    end
    return trovati
end

local function Occupata(stato, id, mezzo)
    for i = 1, table.getn(stato.Missioni) do
        local m = stato.Missioni[i]
        if m.Zona == id and m.Mezzo == mezzo then return true end
    end
    return false
end

-- L'etichetta dei centri non cambia: una volta per strato. false se lì non si passa.
local function EtichettaCentro(brain, strato, id)
    local etichette = brain.Esploratori.Etichette
    etichette[strato] = etichette[strato] or {}
    if etichette[strato][id] == nil then
        local etichetta = import('/lua/sim/navutils.lua').GetLabel(strato, brain.Mappa.Zone[id].Centro)
        etichette[strato][id] = etichetta or false
    end
    return etichette[strato][id]
end

-- Scaduto il tempo si riprova con tre quarti degli aerei
local function AbbassaLivelli(brain)
    local stato = brain.Esploratori
    local tick = GetGameTick()
    for id = 1, table.getn(brain.Mappa.Zone) do
        local zona = stato.Zone[id]
        if zona.Riprova > 0 and zona.Riprova <= tick and not Occupata(stato, id, 'aria') then
            zona.Riprova = 0
            CambiaLivello(brain, id, math.max(1, math.floor(zona.Livello * 3 / 4)), 'riprova')
            if zona.Livello == 1 then zona.Trovato, zona.Fallite, zona.Salite = false, 0, 0 end
        end
    end
end

-- La zona col voto più alto, e la strada per arrivarci
local function Scegli(brain, voce)
    local stato = brain.Esploratori
    local tick = GetGameTick()
    local posizione = voce.Unita:GetPosition()
    local mia, distanze
    if voce.Mezzo == 'terra' then
        mia = import('/lua/sim/navutils.lua').GetLabel(voce.Strato, posizione)
        if not mia then return nil end
        if voce.Strato == 'Land' then
            local zona = Mappa.ZonaDi(posizione)
            if zona then distanze = Mappa.Distanze(zona.Id) end
        end
    end
    local liberi = nil -- quanti aerei potrebbero aggiungersi a questo
    local scelta, strada, gruppo, voto = nil, nil, nil, nil
    for id = 1, table.getn(brain.Mappa.Zone) do
        local zona = stato.Zone[id]
        local centro = brain.Mappa.Zone[id].Centro
        local va = zona.Rinvio[voce.Mezzo] <= tick and not Occupata(stato, id, voce.Mezzo)
        local lunga = nil
        if va then
            if voce.Mezzo == 'aria' then
                lunga = VDist2(posizione[1], posizione[3], centro[1], centro[3])
                local quanti = Quanti(brain, id)
                if quanti > 1 then
                    if voce.Scarica then
                        va = false
                    elseif not stato.Richieste[id] and tick - zona.Persa < ATTESA_MASSIMA
                        and tick - math.max(zona.Persa, stato.Arrivo) < ATTESA_GRUPPO then
                        -- le fabbriche li rifanno uno alla volta: finché ne arrivano si aspetta il gruppo intero
                        liberi = liberi or table.getn(Disponibili(brain, voce))
                        va = 1 + liberi >= quanti
                    end
                end
            elseif EtichettaCentro(brain, voce.Strato, id) == mia then
                lunga = distanze and distanze[id] or VDist2(posizione[1], posizione[3], centro[1], centro[3])
            else
                va = false
            end
        end
        if va then
            local guardata = Guardata(brain, id)
            local suo = 3
            if stato.Richieste[id] then
                suo = 1
            elseif Partenza(brain, id) and guardata.Vista == 0 then
                suo = 2
            end
            local vale = Importanza(brain, id) * guardata.Eta / (lunga + 100)
            if not scelta or suo < gruppo or (suo == gruppo and vale > voto) then
                scelta, strada, gruppo, voto = id, lunga, suo, vale
            end
        end
    end
    return scelta, strada
end

local function Parti(brain, voce, id, strada)
    local squadra = { voce }
    local quanti = 1
    if voce.Mezzo == 'aria' then
        quanti = Quanti(brain, id)
        if quanti > 1 then
            local centro = brain.Mappa.Zone[id].Centro
            local altri = Disponibili(brain, voce)
            for i = 1, table.getn(altri) do
                local p = altri[i].Voce.Unita:GetPosition()
                altri[i].Distanza = VDist2(p[1], p[3], centro[1], centro[3])
            end
            table.sort(altri, function(a, b)
                if a.Distanza ~= b.Distanza then return a.Distanza < b.Distanza end
                return a.Indice < b.Indice
            end)
            for i = 1, math.min(quanti - 1, table.getn(altri)) do
                local altro = altri[i].Voce
                local prima = altro.Missione
                if prima then
                    Lascia(altro)
                    if not prima.Voci[1] then Chiudi(brain, prima) end
                end
                table.insert(squadra, altro)
            end
        end
    end
    local n = table.getn(squadra)
    local missione = {
        Zona = id, Mezzo = voce.Mezzo, Voci = squadra, Fase = 'giro',
        Mandati = n, Morti = 0, Vicini = 0, Finiti = 0,
        Inizio = GetGameTick(), Scade = 0, Eta = Guardata(brain, id).Eta,
    }
    for i = 1, n do
        squadra[i].Missione = missione
        squadra[i].Arrivata = false
    end
    SegnaArrivi(brain, missione)
    table.insert(brain.Esploratori.Missioni, missione)
    if voce.Mezzo == 'terra' then
        VaiAlGiro(brain, missione, strada)
    elseif quanti == 1 then
        VaiAlGiro(brain, missione)
    else
        VaiAlRaduno(brain, missione)
    end
end

local function Nemici(brain)
    local quanti = 0
    for i = 1, table.getn(ArmyBrains) do
        if IsEnemy(brain.Army, i) and not ArmyIsCivilian(i) and not ArmyBrains[i]:IsDefeated() then
            quanti = quanti + 1
        end
    end
    return quanti
end

local function CalcolaServono(brain)
    local nemici = Nemici(brain)
    if nemici == 0 then return { Terra = 0, Aria = 0 } end
    local aeon = brain:GetFactionIndex() == 2 -- il loro esploratore galleggia
    local partenze, area, gruppo = 0, 0, 1
    for id = 1, table.getn(brain.Mappa.Zone) do
        local daCasa = brain.Territorio.Zone[id].DaCasa
        if Partenza(brain, id) and (daCasa == 'terra' or (daCasa == 'anfibio' and aeon)) then partenze = partenze + 1 end
        if Importanza(brain, id) >= 0.5 then area = area + brain.Mappa.Zone[id].Area end
        gruppo = math.max(gruppo, Quanti(brain, id))
    end
    local copertura = math.ceil(area / COPERTURA_AEREO)
    return { Terra = math.min(nemici, partenze), Aria = math.max(nemici, copertura) + gruppo - 1 }
end

local function Riferisci(brain)
    local stato = brain.Esploratori
    local ferme = 0
    for i = 1, table.getn(stato.Voci) do
        if not stato.Voci[i].Missione then ferme = ferme + 1 end
    end
    local viste, cieche, richieste = 0, 0, 0
    local n = table.getn(brain.Mappa.Zone)
    for id = 1, n do
        viste = viste + Guardata(brain, id).Vista
        if stato.Zone[id].Fallite > 0 then cieche = cieche + 1 end
        if stato.Richieste[id] then richieste = richieste + 1 end
    end
    Diario.Scrivi(brain, 'esploratori', string.format(
        'terra=%d/%d aria=%d/%d missioni=%d ferme=%d viste=%.2f cieche=%d richieste=%d',
        stato.Presenti.Terra, stato.Servono.Terra, stato.Presenti.Aria, stato.Servono.Aria,
        table.getn(stato.Missioni), ferme, viste / n, cieche, richieste))
end

local function Conta(brain)
    local presenti = { Terra = 0, Aria = 0 }
    local voci = brain.Esploratori.Voci
    for i = 1, table.getn(voci) do
        if voci[i].Mezzo == 'terra' then
            presenti.Terra = presenti.Terra + 1
        elseif not voci[i].Scarica then
            presenti.Aria = presenti.Aria + 1
        end
    end
    brain.Esploratori.Presenti = presenti
end

local function Ciclo(brain)
    local servono, riga = 0, OGNI_RIGA
    while true do
        local stato = brain.Esploratori
        AggiornaVoci(brain)
        for i = 1, table.getn(stato.Voci) do Vista.Segna(brain, stato.Voci[i].Unita) end
        stato.Guardate = {}
        MandaAvanti(brain)
        AbbassaLivelli(brain)
        for i = 1, table.getn(stato.Voci) do
            local voce = stato.Voci[i]
            if not voce.Missione then
                local id, strada = Scegli(brain, voce)
                if id then Parti(brain, voce, id, strada) end
            end
        end
        Conta(brain)
        local tick = GetGameTick()
        if tick >= servono then
            stato.Servono = CalcolaServono(brain)
            servono = tick + OGNI_SERVONO
        end
        if tick >= riga then
            Riferisci(brain)
            riga = riga + OGNI_RIGA
        end
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(DURATA_CICLO + 1)
    end
end

-- Chi prepara un attacco chiede di riguardare una zona
function Chiedi(brain, id)
    if not brain.Esploratori.Zone[id] then error('esploratori: zona sconosciuta ' .. tostring(id)) end
    brain.Esploratori.Richieste[id] = GetGameTick()
end

function Avvia(brain)
    local zone = {}
    for id = 1, table.getn(brain.Mappa.Zone) do
        zone[id] = {
            Livello = 1, Fallite = 0, Salite = 0, Trovato = false, Riprova = 0,
            Persa = 0, Tentativi = 0, Rinvio = { terra = 0, aria = 0 },
        }
    end
    brain.Esploratori = {
        Voci = {}, PerUnita = {}, Missioni = {}, Zone = zone, Richieste = {},
        Servono = { Terra = 0, Aria = 0 }, Presenti = { Terra = 0, Aria = 0 },
        Guardate = {}, Etichette = {}, Arrivo = 0,
    }
    brain:ForkThread(Ciclo)
end
