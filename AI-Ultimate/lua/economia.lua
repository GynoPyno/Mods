-- L'economia: potenzia gli estrattori e tiene in ordine l'elenco di ciò che serve costruire.
-- Qui non si danno ordini di costruzione. Dei nemici si legge solo brain.Memoria e brain.Pressione.
-- Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Catalogo = import('/mods/AI-Ultimate/lua/catalogo.lua')
local Pressione = import('/mods/AI-Ultimate/lua/pressione.lua')
local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_GIRO = 10
local OGNI_RIGA = 300
local ATTESA_INGEGNERE = 1200
local ATTESA_MASSIMA = 4800
local ASPETTA_VICINI = 1800  -- poi un giacimento o un magazzino che nessuno fa non ferma più la crescita
local PARTENZA_ENTRO = 50
local RIPROVA_POTENZIA = 600
local SCELTA_FERMA = 300
local NESSUNO_VA = 1200
local ABBANDONATO = 600
local SERVE_ANCORA = 100
local CONTROLLO_MAGAZZINI = 50
local SCORTA_SECONDI = 60 -- di consumo di energia che i magazzini devono tenere
local SCORTA_URGENTE = 15 -- sotto, i magazzini di energia passano davanti ai giacimenti
local SCORTE_INSIEME = 3
local APERTURA_FABBRICA = 300
local APERTURA_ESTRATTORI = 4
local APERTURA_GENERATORI = 2
local APERTURA_VICINI = 60
local APERTURA_ENERGIA = 5 -- secondi di domanda: sotto, l'energia sta finendo

local SUL_POSTO = 2
local SUL_PUNTO = 0.5
local RAGGIO_PERICOLO = 40
local CELLA = 4
local AL_SICURO = 0.5
local FORZA_MINIMA = 5
local VELOCITA_INGEGNERE = 1.9
local MARGINE_ENERGIA = 1.1
local MAI = 1e30 -- math.huge nel Lua del gioco non esiste
local ATTORNO = { { 2, 0 }, { 0, 2 }, { -2, 0 }, { 0, -2 } }

local NOSTRE = categories.STRUCTURE + categories.ENGINEER + categories.COMMAND + categories.SUBCOMMANDER - categories.WALL
local DA_GIACIMENTO = categories.STRUCTURE * categories.MASSEXTRACTION + categories.STRUCTURE * categories.ENERGYPRODUCTION
local TIPO_POSTO = { MASSEXTRACTION = 'massa', ENERGYPRODUCTION = 'idro' }

local function Viva(u) return not (u:BeenDestroyed() or u.Dead) end
local function Finita(u) return u:GetFractionComplete() >= 1 end
local function Intero(x) return math.floor(x + 0.5) end
local function Categorie(u) return u:GetBlueprint().CategoriesHash end

local function Livello(c)
    if c.EXPERIMENTAL then return 4 end
    if c.TECH3 then return 3 end
    if c.TECH2 then return 2 end
    return 1
end

local function Mantenimento(bp) return bp.Economy.MaintenanceConsumptionPerSecondEnergy or 0 end

-- Griglia di ricerca per posizione: senza, ogni edificio andrebbe confrontato con ogni giacimento
local function Metti(griglia, posizione, cosa)
    local x, z = math.floor(posizione[1] / CELLA), math.floor(posizione[3] / CELLA)
    griglia[x] = griglia[x] or {}
    griglia[x][z] = griglia[x][z] or {}
    table.insert(griglia[x][z], { Posizione = posizione, Cosa = cosa })
end

-- La cosa più vicina entro `raggio` (minore di CELLA) che passa il filtro
local function Cerca(griglia, posizione, raggio, filtro)
    local x, z = math.floor(posizione[1] / CELLA), math.floor(posizione[3] / CELLA)
    local trovata, minima = nil, nil
    for i = x - 1, x + 1 do
        for j = z - 1, z + 1 do
            local lista = griglia[i] and griglia[i][j]
            if lista then
                for k = 1, table.getn(lista) do
                    local voce = lista[k]
                    local d = VDist2(posizione[1], posizione[3], voce.Posizione[1], voce.Posizione[3])
                    if d <= raggio and (not minima or d < minima) and (not filtro or filtro(voce.Cosa)) then
                        trovata, minima = voce.Cosa, d
                    end
                end
            end
        end
    end
    return trovata
end

local function Richiedibile(brain, posto, tick)
    return posto.Stato == 'libero' and tick >= posto.Riprova and not Pressione.SottoAttacco(brain, posto.Posizione)
end

------------------------------------------------------------------------------------------------
-- Giacimenti

local function CreaPosti(brain)
    local e = brain.Economia
    local posti = {}
    local function Aggiungi(marker, tipo, zona, voce, centro)
        if voce.DaCasa == 'aria' then
            e.Irraggiungibili = e.Irraggiungibili + 1
            return
        end
        local p = marker.position
        table.insert(posti, {
            Tipo = tipo, Posizione = { p[1], p[2], p[3] }, Zona = zona,
            Distanza = voce.Distanza + VDist2(centro[1], centro[3], p[1], p[3]), Fronte = voce.Posizione,
            Acqua = GetSurfaceHeight(p[1], p[3]) > GetTerrainHeight(p[1], p[3]),
            Stato = 'libero', Unita = nil, Finito = false, Livello = 0, Uccisi = 0, Riprova = 0,
        })
    end
    for id = 1, table.getn(brain.Mappa.Zone) do
        local zona, voce = brain.Mappa.Zone[id], brain.Territorio.Zone[id]
        for i = 1, table.getn(zona.Giacimenti) do Aggiungi(zona.Giacimenti[i], 'massa', id, voce, zona.Centro) end
        for i = 1, table.getn(zona.Idrocarburi) do Aggiungi(zona.Idrocarburi[i], 'idro', id, voce, zona.Centro) end
    end
    table.sort(posti, function(a, b)
        if a.Distanza ~= b.Distanza then return a.Distanza < b.Distanza end
        if a.Posizione[1] ~= b.Posizione[1] then return a.Posizione[1] < b.Posizione[1] end
        return a.Posizione[3] < b.Posizione[3]
    end)
    e.Posti, e.Griglia = posti, {}
    for i = 1, table.getn(posti) do
        posti[i].Id = i
        Metti(e.Griglia, posti[i].Posizione, posti[i])
    end
end

local function PostoDi(brain, posizione, tipo)
    return Cerca(brain.Economia.Griglia, posizione, SUL_POSTO, function(posto) return posto.Tipo == tipo end)
end

local function TipoDi(c)
    if not c.STRUCTURE then return nil end
    if c.MASSEXTRACTION then return TIPO_POSTO.MASSEXTRACTION end
    if c.ENERGYPRODUCTION then return TIPO_POSTO.ENERGYPRODUCTION end
    return nil
end

local function SegnaNostri(brain, unita)
    for i = 1, table.getn(unita) do
        local u = unita[i]
        local c = Categorie(u)
        local tipo = TipoDi(c)
        local posto = tipo and PostoDi(brain, u:GetPosition(), tipo)
        -- durante un potenziamento ci sono il vecchio finito e il nuovo a metà: vale il finito
        if posto and (posto.Stato ~= 'mio' or (not posto.Finito and Finita(u))) then
            posto.Stato, posto.Unita, posto.Finito, posto.Livello = 'mio', u, Finita(u), Livello(c)
        end
    end
end

local function SegnaAltri(brain)
    for i = 1, table.getn(ArmyBrains) do
        if i ~= brain.Army and IsAlly(brain.Army, i) then
            local loro = ArmyBrains[i]:GetListOfUnits(DA_GIACIMENTO, false)
            for j = 1, table.getn(loro) do
                local u = loro[j]
                if Viva(u) then
                    local posto = PostoDi(brain, u:GetPosition(), TipoDi(Categorie(u)))
                    if posto and posto.Stato ~= 'mio' then posto.Stato = 'alleato' end
                end
            end
        end
    end
    local note = brain.Memoria.Note
    for i = 1, table.getn(note) do
        local nota = note[i]
        if nota.Edificio and nota.Classe == 'Economia' and nota.Posizione and IsEnemy(brain.Army, nota.Armata) then
            local posto = Cerca(brain.Economia.Griglia, nota.Posizione, SUL_POSTO)
            if posto and posto.Stato == 'libero' then posto.Stato = 'nemico' end
        end
    end
end

local function Stati(brain, unita)
    local posti = brain.Economia.Posti
    for i = 1, table.getn(posti) do
        local p = posti[i]
        p.Stato, p.Unita, p.Finito, p.Livello = 'libero', nil, false, 0
    end
    SegnaNostri(brain, unita)
    SegnaAltri(brain)
    for i = 1, table.getn(posti) do
        local p = posti[i]
        if p.Stato == 'mio' and p.Finito then p.Uccisi, p.Riprova = 0, 0 end
    end
end

function Morta(brain, unita)
    local c = Categorie(unita)
    -- non le stazioni fisse, né chi è morto ancora in fabbrica
    if not c.ENGINEER or c.COMMAND or c.SUBCOMMANDER or c.STRUCTURE or not Finita(unita) then return end
    local dove = unita:GetPosition()
    local tick = GetGameTick()
    local posti = brain.Economia.Posti
    local fermi = 0
    for i = 1, table.getn(posti) do
        local p = posti[i]
        if VDist2(dove[1], dove[3], p.Posizione[1], p.Posizione[3]) <= RAGGIO_PERICOLO then
            p.Uccisi = p.Uccisi + 1
            p.Riprova = tick + math.min(ATTESA_MASSIMA, ATTESA_INGEGNERE * math.pow(2, p.Uccisi - 1))
            if p.Stato ~= 'mio' then fermi = fermi + 1 end
        end
    end
    if fermi > 0 then Diario.Scrivi(brain, 'economia', 'ingegnere morto: giacimenti in attesa=' .. fermi) end
end

------------------------------------------------------------------------------------------------
-- Le richieste

-- `Dal` resta finché resta la chiave
local function Aggiungi(g, lista, r)
    r.Dal = g.Prima[r.Chiave] or g.Tick
    g.Dopo[r.Chiave] = r.Dal
    table.insert(lista, r)
end

local function Estrattori(brain, g)
    local posti = brain.Economia.Posti
    for i = 1, table.getn(posti) do
        local p = posti[i]
        if p.Tipo == 'massa' then
            local meta = p.Stato == 'mio' and not p.Finito
            if meta or Richiedibile(brain, p, g.Tick) then
                Aggiungi(g, g.Estrattori, {
                    Chiave = 'estrattore:' .. p.Id, Voce = 'Estrattori', Lato = 'economia',
                    Blueprint = meta and p.Unita:GetUnitId() or brain.Economia.Catalogo.Estrattore,
                    Posizione = p.Posizione, Bersaglio = meta and p.Unita or nil, Posto = p,
                })
            end
        end
    end
end

-- Un rappresentante per tipo di ingegnere finito; il comandante ha il suo tipo. Non chi è incastrato: in una partita il
-- comandante era l'unico a saper fare i generatori T3, ed è rimasto quattro minuti senza finirne uno.
local function Costruttori(brain, unita)
    local lista, visti = {}, {}
    local per = brain.Cantieri and brain.Cantieri.PerUnita or {}
    local tick = GetGameTick()
    for i = 1, table.getn(unita) do
        local u = unita[i]
        local c = Categorie(u)
        if (c.ENGINEER or c.COMMAND) and Finita(u) and not visti[u:GetUnitId()]
            and not (per[u] and per[u].FinoA and tick < per[u].FinoA) then
            visti[u:GetUnitId()] = true
            table.insert(lista, u)
        end
    end
    return lista
end

local function PuoFare(g, id)
    local puo = g.Puo[id]
    if puo == nil then
        puo = false
        for i = 1, table.getn(g.Costruttori) do
            if g.Costruttori[i]:CanBuild(id) then
                puo = true
                break
            end
        end
        g.Puo[id] = puo
    end
    return puo
end

------------------------------------------------------------------------------------------------
-- Potenziamenti

local function Candidati(brain, g)
    local lista = {}
    local puo = {}
    local posti = brain.Economia.Posti
    for i = 1, table.getn(posti) do
        local p = posti[i]
        if p.Tipo == 'massa' and p.Stato == 'mio' and p.Finito and p.Livello < 3
            and not p.Unita:IsUnitState('Upgrading') then
            local u = p.Unita
            local id = Catalogo.Potenziamento(u:GetBlueprint())
            if id then
                local chiave = u:GetUnitId() .. ' ' .. id
                if puo[chiave] == nil then puo[chiave] = u:CanBuild(id) end
                if puo[chiave] then
                    local sicuro = p.Fronte <= AL_SICURO
                    -- chi non è partito esce dal suo gruppo per un minuto, e non ferma gli altri
                    if g.Tick < (brain.Economia.Esclusi[u] or 0) or Pressione.SottoAttacco(brain, p.Posizione) then
                        g.Rimandato = g.Rimandato or sicuro
                    else
                        local gruppo = (sicuro and 0 or 2) + p.Livello
                        table.insert(lista, { Posto = p, Unita = u, Id = id, Gruppo = gruppo })
                    end
                end
            end
        end
    end
    table.sort(lista, function(a, b)
        if a.Gruppo ~= b.Gruppo then return a.Gruppo < b.Gruppo end
        if a.Posto.Fronte ~= b.Posto.Fronte then return a.Posto.Fronte < b.Posto.Fronte end
        return a.Posto.Id < b.Posto.Id
    end)
    return lista
end

-- I quattro punti attorno a un estrattore: quanti sono fatti, quali mancano, quale è a metà
local function Punti(brain, posto, strutture)
    local centro = posto.Unita:GetPosition()
    local voce = { Unita = posto.Unita, Fatti = {}, Mancano = {}, InCorso = {} }
    local magazzino = brain.Economia.Catalogo.Magazzino
    for i = 1, table.getn(ATTORNO) do
        local x, z = centro[1] + ATTORNO[i][1], centro[3] + ATTORNO[i][2]
        local punto = { x, GetSurfaceHeight(x, z), z }
        local nostro = Cerca(strutture, punto, SUL_PUNTO, function(u) return Categorie(u).MASSSTORAGE end)
        if nostro then
            if Finita(nostro) then
                table.insert(voce.Fatti, punto)
            else
                table.insert(voce.InCorso, { Punto = punto, Unita = nostro })
            end
        elseif not Cerca(strutture, punto, SUL_PUNTO) and brain:CanBuildStructureAt(magazzino, punto) then
            table.insert(voce.Mancano, punto)
        end
    end
    return voce
end

-- Stato dei magazzini per posto. Il controllo si rifà ogni 5 secondi, subito per un estrattore nuovo.
local function Magazzini(brain, g, unita)
    local e = brain.Economia
    local tutto = g.Tick >= e.ControlloMagazzini
    if tutto then e.ControlloMagazzini = g.Tick + CONTROLLO_MAGAZZINI end
    local strutture = nil
    local nuovi = {}
    local lista = {}
    for i = 1, table.getn(e.Posti) do
        local p = e.Posti[i]
        if p.Tipo == 'massa' and p.Stato == 'mio' and p.Finito and p.Livello >= 2 and p.Livello <= 3
            and p.Fronte <= AL_SICURO then
            local voce = e.Magazzini[p.Id]
            if tutto or not voce or voce.Unita ~= p.Unita then
                if not strutture then
                    strutture = {}
                    for j = 1, table.getn(unita) do
                        if Categorie(unita[j]).STRUCTURE then Metti(strutture, unita[j]:GetPosition(), unita[j]) end
                    end
                end
                voce = Punti(brain, p, strutture)
            end
            nuovi[p.Id] = voce
            table.insert(lista, p)
        end
    end
    e.Magazzini = nuovi
    g.ConMagazzini = lista
end

local function RichiesteMagazzini(brain, g)
    local e = brain.Economia
    for i = 1, table.getn(g.ConMagazzini) do
        local p = g.ConMagazzini[i]
        local voce = e.Magazzini[p.Id]
        local bersaglio = nil
        for j = 1, table.getn(voce.InCorso) do
            local u = voce.InCorso[j].Unita
            if Viva(u) and not Finita(u) and not bersaglio then bersaglio = u end
        end
        if voce.Mancano[1] or bersaglio then
            Aggiungi(g, g.Magazzini, {
                Chiave = 'magazzini:' .. p.Id, Voce = 'Crescita', Lato = 'economia',
                Blueprint = e.Catalogo.Magazzino, Posizioni = voce.Mancano, Bersaglio = bersaglio, Posto = p,
            })
        end
    end
end

local function APosto(brain, g, posto)
    local voce = brain.Economia.Magazzini[posto.Id]
    if not voce.Mancano[1] and not voce.InCorso[1] then return true end
    local dal = g.Dopo['magazzini:' .. posto.Id]
    return dal ~= nil and g.Tick - dal > ASPETTA_VICINI
end

local function VicinoLibero(brain, g)
    for i = 1, table.getn(g.Estrattori) do
        local r = g.Estrattori[i]
        if not r.Bersaglio and r.Posto.Fronte <= brain.Profilo.GiacimentiVicini and g.Tick - r.Dal < ASPETTA_VICINI then
            return true
        end
    end
    return false
end

local function Prossimo(brain, g)
    for i = 1, table.getn(g.Candidati) do
        local c = g.Candidati[i]
        -- i gruppi 2 (da T2 a T3 al sicuro) aspettano i loro magazzini
        if c.Gruppo ~= 2 or APosto(brain, g, c.Posto) then return c end
    end
    return nil
end

-- L'ultimo ordinato: finché non consuma (o è in pausa) le misure non lo comprendono
local function Attesa(brain, g)
    local e = brain.Economia
    local a = e.Attesa
    if not a then return end
    local u = a.Unita
    if not Viva(u) then
        e.Attesa = nil
    elseif u:IsUnitState('Upgrading') and (u:IsPaused() or u:GetConsumptionPerSecondMass() > 0) then
        e.Attesa = nil
    elseif g.Tick - a.Tick >= PARTENZA_ENTRO then
        Diario.Scrivi(brain, 'economia', 'potenziamento non partito: ' .. u:GetUnitId())
        e.Esclusi[u] = g.Tick + RIPROVA_POTENZIA
        e.Attesa = nil
    end
end

local function Potenzia(brain, g, unita)
    local e = brain.Economia
    local inCorso = {}
    for i = 1, table.getn(unita) do
        local u = unita[i]
        local c = Categorie(u)
        if c.STRUCTURE and c.MASSEXTRACTION and Finita(u) and u:IsUnitState('Upgrading') then
            table.insert(inCorso, u)
        end
    end
    e.Potenziano = inCorso
    e.Massimo = math.max(1, table.getn(inCorso))

    local c = Prossimo(brain, g)
    if not c then return end
    local u = c.Unita
    local vecchio, nuovo = u:GetBlueprint(), __blueprints[c.Id]
    local tempo, energia, massa = import('/lua/game.lua').GetConstructEconomyModel(u, nuovo.Economy, vecchio.Economy)
    local uno = massa / tempo
    local m = Bilancio.Conto(brain, 'MASS')
    e.Massimo = math.max(1, math.floor(brain.Bilancio.Quota / 100 * m.Nuovo / uno))
    -- la massa che avanza va spesa: qui la quota non limita
    if m.Avanza then
        e.Massimo = math.max(e.Massimo, table.getn(inCorso) + math.max(1, math.floor((m.Nuovo - m.Richiesta) / uno)))
    end
    -- un giacimento vicino costa venti volte meno e viene prima, a meno che la massa basti già per tutti e due
    local abbonda = m.Avanza and m.Scorta >= math.min(massa, 0.9 * m.Capienza)
    if e.Attesa or table.getn(inCorso) >= e.Massimo or (not abbonda and VicinoLibero(brain, g)) then return end
    local permesso = Bilancio.Permesso(brain, {
        Voce = 'PotenziaEconomia', Lato = 'economia', Massa = massa / tempo, Energia = energia / tempo,
        Mantenimento = Mantenimento(nuovo) - Mantenimento(vecchio), Costo = massa,
    })
    if not permesso then return end
    IssueUpgrade({ u }, c.Id)
    e.Attesa = { Unita = u, Tick = g.Tick }
    Diario.Scrivi(brain, 'economia', string.format('potenzia %s in %s fronte=%.2f', u:GetUnitId(), c.Id, c.Posto.Fronte))
end

------------------------------------------------------------------------------------------------
-- Energia e fabbricatori

-- Il mantenimento dei nostri edifici accesi, e di scudi ed estrattori spenti dal bilancio, senza i fabbricatori
local function Fisso(brain, unita)
    local totale, contati = 0, {}
    for i = 1, table.getn(unita) do
        local u = unita[i]
        local c = Categorie(u)
        if c.STRUCTURE and not c.MASSFABRICATION and Finita(u) and u.MaintenanceConsumption ~= false then
            contati[u] = true
            totale = totale + Mantenimento(u:GetBlueprint())
        end
    end
    local fermi = brain.Bilancio.Fermi
    for i = 1, table.getn(fermi) do
        local u = fermi[i].Unita
        if (fermi[i].Stato == 'Scudo' or fermi[i].Stato == 'Estrattore') and Viva(u) and not contati[u] then
            contati[u] = true
            totale = totale + Mantenimento(u:GetBlueprint())
        end
    end
    return totale
end

local function Domanda(brain, unita)
    local totale = brain:GetEconomyRequested('ENERGY') * 10 + Bilancio.EnergiaNegata(brain)
    local fermi = brain.Bilancio.Fermi
    for i = 1, table.getn(fermi) do
        if fermi[i].Per == 'ENERGY' then totale = totale + fermi[i].Energia end
    end
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if u:IsUnitState('Building') or u:IsUnitState('Repairing') or u:IsUnitState('Upgrading') then
            local bersaglio = u:GetFocusUnit()
            local c = bersaglio and Viva(bersaglio) and not Finita(bersaglio) and Categorie(bersaglio)
            if c and c.STRUCTURE and c.ENERGYPRODUCTION and not c.EXPERIMENTAL then
                local consumo = u:GetConsumptionPerSecondEnergy()
                if Finita(u) and u.MaintenanceConsumption ~= false then
                    consumo = consumo - Mantenimento(u:GetBlueprint())
                end
                totale = totale - math.max(0, consumo)
            end
        end
    end
    return totale
end

-- `strada`: quanto è lontano il posto
local function Tempo(brain, g, voce, strada)
    local massa = brain:GetEconomyIncome('MASS') * 10
    -- quello che avanza davvero, dopo tutto il resto, si può usare per intero
    local libera = math.max(brain.Profilo.EnergiaPerGeneratore * (g.Entrata - g.Fisso), g.Entrata - g.Domanda)
    if massa <= 0 or libera <= 0 then return MAI end
    return math.max((voce.Massa - brain:GetEconomyStored('MASS')) / massa, voce.Energia / libera)
        + (strada or 0) / VELOCITA_INGEGNERE
end

local function Forza(brain, g, id)
    local economia = __blueprints[id].Economy
    local libera = brain.Profilo.EnergiaPerGeneratore * (g.Entrata - g.Fisso)
    return math.max(FORZA_MINIMA, libera / (economia.BuildCostEnergy / economia.BuildTime))
end

-- Il più redditizio che ci si può permettere in tempo, a pari resa il meno caro; poi il meno caro in assoluto
local function Scegli(brain, g, candidati)
    local migliore, economico = nil, nil
    for i = 1, table.getn(candidati) do
        local c = candidati[i]
        local v = c.Voce
        if Tempo(brain, g, v, c.Posto and c.Posto.Distanza) <= brain.Profilo.AttesaGeneratore and (not migliore or v.Rende > migliore.Voce.Rende
            or (v.Rende == migliore.Voce.Rende and v.Massa < migliore.Voce.Massa)) then
            migliore = c
        end
        if not economico or v.Massa < economico.Voce.Massa then economico = c end
    end
    return migliore, economico
end

local function CandidatiGeneratore(brain, g)
    local catalogo = brain.Economia.Catalogo
    local candidati = {}
    local posti = brain.Economia.Posti
    for i = 1, table.getn(catalogo.Idrocarburi) do
        local voce = catalogo.Idrocarburi[i]
        if PuoFare(g, voce.Id) then
            for j = 1, table.getn(posti) do
                local p = posti[j]
                if p.Tipo == 'idro' and p.Fronte <= AL_SICURO and Richiedibile(brain, p, g.Tick)
                    and (p.Acqua and Catalogo.InAcqua or Catalogo.SuTerra)(voce.Strati) then
                    table.insert(candidati, { Voce = voce, Posto = p })
                    break
                end
            end
        end
    end
    for i = 1, table.getn(catalogo.Generatori) do
        local voce = catalogo.Generatori[i]
        if PuoFare(g, voce.Id) then table.insert(candidati, { Voce = voce }) end
    end
    return candidati
end

-- Un cantiere che non avanza da un minuto è abbandonato: se contasse ancora, nessuno chiederebbe più un generatore
local function Abbandonato(brain, g, u)
    local cantieri = brain.Economia.Cantieri
    local quanto = u:GetFractionComplete()
    if not cantieri[u] or quanto > cantieri[u].Quanto then cantieri[u] = { Quanto = quanto, Tick = g.Tick } end
    return g.Tick - cantieri[u].Tick >= ABBANDONATO
end

-- L'edificio non sperimentale di quella categoria in costruzione: il più avanzato, poi il più vecchio.
-- Con `id` solo quelli di quel blueprint; `escluso` non si guarda.
local function InCostruzione(brain, g, unita, categoria, id, escluso)
    local scelto, avanzato = nil, nil
    for i = 1, table.getn(unita) do
        local u = unita[i]
        local c = Categorie(u)
        if c.STRUCTURE and c[categoria] and not c.EXPERIMENTAL and not Finita(u)
            and u ~= escluso and (not id or u:GetUnitId() == id)
            -- il bilancio può tenere fermo un fabbricatore, un generatore mai
            and not (categoria == 'ENERGYPRODUCTION' and Abbandonato(brain, g, u)) then
            local quanto = u:GetFractionComplete()
            if not scelto or quanto > avanzato
                or (quanto == avanzato and tonumber(u.EntityId) < tonumber(scelto.EntityId)) then
                scelto, avanzato = u, quanto
            end
        end
    end
    return scelto
end

-- Qualcuno sta già andando a costruirlo: cambiare idea adesso butterebbe via la strada fatta
local function InCammino(brain, scelta)
    local lavori = brain.Cantieri.Lavori
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        if l.Chiave == 'generatore' and l.Blueprint == scelta.Id and l.Mani[1] and not l.Bersaglio then return true end
    end
    return false
end

-- `riservato`: il cantiere che è già della richiesta piccola
local function Generatore(brain, g, unita, riservato)
    local e = brain.Economia
    local iniziato = InCostruzione(brain, g, unita, 'ENERGYPRODUCTION', nil, riservato)
    if iniziato then
        e.Scelta, e.Annunciata, e.ServeFino = nil, nil, 0 -- finito questo si guarda da capo se ne serve un altro
        local posto = PostoDi(brain, iniziato:GetPosition(), 'idro')
        return {
            Chiave = 'generatore', Voce = 'Energia', Lato = 'economia', Blueprint = iniziato:GetUnitId(),
            Posizione = posto and posto.Posizione, Posto = posto, Bersaglio = iniziato,
            Forza = Forza(brain, g, iniziato:GetUnitId()),
        }
    end
    -- quando gli ingegneri si liberano nessuno consuma, e la richiesta sparirebbe proprio mentre possono prenderla
    local scelta = e.Scelta
    local inCammino = scelta ~= nil and InCammino(brain, scelta)
    if g.Tick >= e.ServeFino and not inCammino then
        e.Scelta, e.Annunciata = nil, nil
        return nil
    end
    if scelta and scelta.Posto and not inCammino and g.Tick - scelta.Dal >= NESSUNO_VA then
        -- chiesto da tanto e mai cominciato: per qualche motivo lì non si riesce
        Diario.Scrivi(brain, 'economia', 'nessuno costruisce: ' .. scelta.Id)
        scelta.Posto.Riprova = g.Tick + ATTESA_INGEGNERE
    end
    if not scelta or (not inCammino and g.Tick - scelta.Tick >= SCELTA_FERMA)
        or (scelta.Posto and not Richiedibile(brain, scelta.Posto, g.Tick)) then
        local migliore, economico = Scegli(brain, g, CandidatiGeneratore(brain, g))
        local nuova = migliore or economico or { Voce = e.Catalogo.Generatori[1] }
        local stesso = scelta and scelta.Posto == nuova.Posto and scelta.Id == nuova.Voce.Id
        scelta = { Id = nuova.Voce.Id, Posto = nuova.Posto, Tick = g.Tick, Dal = stesso and scelta.Dal or g.Tick }
        e.Scelta = scelta
    end
    local annuncio = scelta.Id .. ' ' .. (scelta.Posto and scelta.Posto.Id or '-')
    if e.Annunciata ~= annuncio then
        e.Annunciata = annuncio
        Diario.Scrivi(brain, 'economia', string.format('serve energia: %s entrata=%d domanda=%d fisso=%d grosso=%d',
            scelta.Id, Intero(g.Entrata), Intero(e.Domanda), Intero(g.Fisso), Intero(e.Grosso)))
    end
    return {
        Chiave = 'generatore', Voce = 'Energia', Lato = 'economia', Blueprint = scelta.Id,
        Posizione = scelta.Posto and scelta.Posto.Posizione, Posto = scelta.Posto,
        Forza = Forza(brain, g, scelta.Id),
    }
end

-- Un T1 in più si fa se la massa avanza e non abbiamo ancora un generatore finito di livello 2 o più
local function ServePiccolo(brain, unita)
    if not Bilancio.Conto(brain, 'MASS').Avanza then return false end
    for i = 1, table.getn(unita) do
        local c = Categorie(unita[i])
        if c.STRUCTURE and c.ENERGYPRODUCTION and Livello(c) >= 2 and Finita(unita[i]) then return false end
    end
    return true
end

-- La richiesta del generatore e quella del piccolo, ognuna con il suo cantiere
local function Generatori(brain, g, unita)
    local id = brain.Economia.Catalogo.Generatori[1].Id
    local cantiere = InCostruzione(brain, g, unita, 'ENERGYPRODUCTION', id)
    -- un T1 cominciato non prende il posto di quello scelto: nella partita del 31/12/2026 l'idrocarburo si annullava
    -- ogni volta che il comandante cominciava un T1, con l'ingegnere già in cammino
    local scelta = brain.Economia.Scelta
    if ServePiccolo(brain, unita) or (cantiere and scelta and scelta.Id ~= id) then
        local r = Generatore(brain, g, unita, cantiere)
        if r then
            brain.Economia.CantierePiccolo = cantiere
            return r, {
                Chiave = 'generatore:piccolo', Voce = 'Energia', Lato = 'economia', Blueprint = id,
                Bersaglio = cantiere, Forza = Forza(brain, g, id),
            }
        end
    end
    -- senza il piccolo un T1 rimasto a metà va comunque finito
    brain.Economia.CantierePiccolo = nil
    return Generatore(brain, g, unita)
end

-- I magazzini di energia: conta quanto tengono, non quanti sono, così valgono anche quelli potenziati da una mod
local function Scorte(brain, g, unita, conGeneratore)
    local e = brain.Economia
    local magazzino = e.Catalogo.MagazzinoEnergia
    -- prima del primo giro del bilancio la media non c'è ancora
    local consumo = brain.Bilancio.Consumo or brain:GetEconomyRequested('ENERGY') * 10
    local capienza = Bilancio.Conto(brain, 'ENERGY').Capienza
    e.Tiene, e.Minuto = capienza, SCORTA_SECONDI * consumo

    local cantieri = {}
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if u:GetUnitId() == magazzino.Id and not Finita(u) then table.insert(cantieri, u) end
    end
    table.sort(cantieri, function(a, b) return tonumber(a.EntityId) < tonumber(b.EntityId) end)

    -- Prima l'energia che entra, poi quella da tenere. Ma quando l'economia cresce un generatore serve quasi sempre:
    -- con pochi secondi di scorta se ne fa comunque uno alla volta.
    local urgente = capienza < SCORTA_URGENTE * consumo
    local mancano, insieme = 0, conGeneratore and 1 or SCORTE_INSIEME
    if capienza > 0 and (urgente or not conGeneratore) then
        mancano = e.Minuto - capienza - magazzino.Tiene * table.getn(cantieri)
    end
    local lista = {}
    for i = 1, math.max(insieme, math.min(SCORTE_INSIEME, table.getn(cantieri))) do
        local bersaglio = cantieri[i]
        if bersaglio or mancano > 0 then
            if not bersaglio then mancano = mancano - magazzino.Tiene end
            Aggiungi(g, lista, {
                Chiave = 'energia:' .. i, Voce = 'Crescita', Lato = 'economia', Blueprint = magazzino.Id,
                Bersaglio = bersaglio,
            })
        end
    end
    return lista, urgente
end

local function NienteAltro(brain, g)
    -- rimandato non vuol dire finito
    if g.Rimandato then return false end
    for i = 1, table.getn(g.Estrattori) do
        local r = g.Estrattori[i]
        -- dove uccidono gli ingegneri non si aspetta: vorrebbe dire non cominciare mai
        if not r.Bersaglio and r.Posto.Uccisi == 0 and g.Tick - r.Dal < ASPETTA_VICINI then return false end
    end
    for i = 1, table.getn(g.Candidati) do
        if g.Candidati[i].Posto.Fronte <= AL_SICURO then return false end
    end
    local potenziano = brain.Economia.Potenziano
    for i = 1, table.getn(potenziano) do
        local posto = PostoDi(brain, potenziano[i]:GetPosition(), 'massa')
        if posto and posto.Fronte <= AL_SICURO then return false end
    end
    for i = 1, table.getn(g.Magazzini) do
        if g.Magazzini[i].Posizioni[1] then return false end
    end
    return true
end

-- Restituisce la richiesta, e il mantenimento da aggiungere alla domanda se per ora non lo si può accendere
local function Fabbricatore(brain, g, unita, domanda)
    local iniziato = InCostruzione(brain, g, unita, 'MASSFABRICATION')
    local r = { Chiave = 'fabbricatore', Voce = 'Crescita', Lato = 'economia' }
    if iniziato then
        r.Blueprint, r.Bersaglio = iniziato:GetUnitId(), iniziato
        return r, 0
    end
    if not NienteAltro(brain, g) then return nil, 0 end
    local candidati = {}
    local fabbricatori = brain.Economia.Catalogo.Fabbricatori
    for i = 1, table.getn(fabbricatori) do
        if PuoFare(g, fabbricatori[i].Id) then table.insert(candidati, { Voce = fabbricatori[i] }) end
    end
    local migliore = Scegli(brain, g, candidati)
    if not migliore then return nil, 0 end
    if g.Entrata - domanda < migliore.Voce.Mantenimento then return nil, migliore.Voce.Mantenimento end
    r.Blueprint = migliore.Voce.Id
    return r, 0
end

local function Grosso(unita)
    local massimo = 0
    for i = 1, table.getn(unita) do
        local u = unita[i]
        local c = Categorie(u)
        if c.STRUCTURE and c.ENERGYPRODUCTION and Finita(u) then
            massimo = math.max(massimo, u:GetProductionPerSecondEnergy())
        end
    end
    return massimo
end

------------------------------------------------------------------------------------------------

-- Durante l'apertura l'elenco si riduce a ciò che porta ai primi estrattori. `inizio`: il tick dell'avvio
local function Apertura(brain, g, unita, richieste, inizio)
    local e = brain.Economia
    if e.Apertura == 'fabbrica' then
        local fabbrica = false
        for i = 1, table.getn(unita) do
            local c = Categorie(unita[i])
            if c.STRUCTURE and c.FACTORY then fabbrica = true end
        end
        if not fabbrica and g.Tick - inizio < APERTURA_FABBRICA then
            g.Dopo = {}
            return {}
        end
        e.Apertura = 'estrattori'
        Diario.Scrivi(brain, 'economia', 'apertura: estrattori')
    end
    if e.Apertura ~= 'estrattori' then return richieste end

    local generatori = 0
    for i = 1, table.getn(unita) do
        local c = Categorie(unita[i])
        if c.STRUCTURE and c.ENERGYPRODUCTION then generatori = generatori + 1 end
    end
    local estrattori, daFare = 0, false
    for i = 1, table.getn(e.Posti) do
        local p = e.Posti[i]
        if p.Tipo == 'massa' then
            local mio = p.Stato == 'mio'
            if mio and p.Finito then estrattori = estrattori + 1 end
            if p.Distanza <= APERTURA_VICINI and ((mio and not p.Finito) or Richiedibile(brain, p, g.Tick)) then
                daFare = true
            end
        end
    end
    if estrattori >= APERTURA_ESTRATTORI or not daFare then
        e.Apertura = nil
        Diario.Scrivi(brain, 'economia', string.format('apertura: finita estrattori=%d generatori=%d',
            estrattori, generatori))
        return richieste
    end

    local tenute = {}
    for i = 1, table.getn(richieste) do
        local r = richieste[i]
        if r.Voce == 'Energia' and r.Bersaglio then table.insert(tenute, r) end
    end
    local scarsa = g.Tick > 10 and brain:GetEconomyStored('ENERGY') < APERTURA_ENERGIA * g.Domanda
    -- uno per volta, e anche se sopra non ne è stato scelto nessuno: con l'entrata che basta, dopo il primo non
    -- ci sarebbe richiesta
    if (generatori < APERTURA_GENERATORI or scarsa) and not tenute[1] then
        local id = e.Catalogo.Generatori[1].Id
        Aggiungi(g, tenute, {
            Chiave = 'generatore', Voce = 'Energia', Lato = 'economia', Blueprint = id, Forza = Forza(brain, g, id),
        })
    end
    -- l'idrocarburo scelto e qui nascosto non deve risultare «nessuno costruisce»
    if e.Scelta then e.Scelta.Dal = g.Tick end
    for i = 1, table.getn(richieste) do
        if richieste[i].Voce == 'Estrattori' then table.insert(tenute, richieste[i]) end
    end
    g.Dopo = {}
    for i = 1, table.getn(tenute) do g.Dopo[tenute[i].Chiave] = tenute[i].Dal end
    return tenute
end

local function NostreVive(brain)
    local tutte = brain:GetListOfUnits(NOSTRE, false)
    local vive = {}
    for i = 1, table.getn(tutte) do
        if Viva(tutte[i]) then table.insert(vive, tutte[i]) end
    end
    return vive
end

local function Giro(brain, inizio)
    local e = brain.Economia
    local g = { Tick = GetGameTick(), Prima = e.Dal, Dopo = {}, Estrattori = {}, Magazzini = {}, Puo = {} }
    local unita = NostreVive(brain)
    g.Costruttori = Costruttori(brain, unita)

    Stati(brain, unita)
    Estrattori(brain, g)
    Attesa(brain, g) -- prima dei candidati: chi non è partito esce subito
    g.Candidati = Candidati(brain, g)
    Magazzini(brain, g, unita)
    RichiesteMagazzini(brain, g)
    Potenzia(brain, g, unita)

    g.Entrata = brain:GetEconomyIncome('ENERGY') * 10
    g.Fisso = Fisso(brain, unita)
    local domanda = Domanda(brain, unita)
    g.Domanda = domanda
    local fabbricatore, inPiu = Fabbricatore(brain, g, unita, domanda)
    g.Domanda = domanda + inPiu
    e.Entrata, e.Fisso, e.Domanda, e.Grosso = g.Entrata, g.Fisso, g.Domanda, Grosso(unita)
    -- finito il T1 in più si guarda da capo, come per l'altro: il bisogno di prima non tiene aperta la richiesta
    local t1 = e.CantierePiccolo
    if t1 and (not Viva(t1) or Finita(t1)) then e.ServeFino, e.CantierePiccolo = 0, nil end
    if e.Entrata < e.Domanda * MARGINE_ENERGIA or e.Entrata - e.Grosso < e.Fisso then
        e.ServeFino = g.Tick + SERVE_ANCORA
    end

    local richieste = {}
    local generatore, piccolo = Generatori(brain, g, unita)
    if generatore then Aggiungi(g, richieste, generatore) end
    if piccolo then Aggiungi(g, richieste, piccolo) end
    local scorte, urgenti = Scorte(brain, g, unita, generatore ~= nil)
    local suiPosti = {}
    for i = 1, table.getn(g.Estrattori) do table.insert(suiPosti, g.Estrattori[i]) end
    for i = 1, table.getn(g.Magazzini) do table.insert(suiPosti, g.Magazzini[i]) end
    -- i magazzini vicini a casa vengono prima dei giacimenti lontani
    table.sort(suiPosti, function(a, b)
        if a.Posto.Distanza ~= b.Posto.Distanza then return a.Posto.Distanza < b.Posto.Distanza end
        if a.Voce ~= b.Voce then return a.Voce == 'Estrattori' end
        return a.Posto.Id < b.Posto.Id
    end)
    -- i magazzini di energia: quasi senza scorta subito dopo i generatori, altrimenti dopo ciò che sta vicino a casa
    local prima = 1
    if not urgenti then
        while suiPosti[prima] and suiPosti[prima].Posto.Fronte <= brain.Profilo.GiacimentiVicini do prima = prima + 1 end
    end
    for i = 1, table.getn(scorte) do table.insert(suiPosti, prima + i - 1, scorte[i]) end
    for i = 1, table.getn(suiPosti) do table.insert(richieste, suiPosti[i]) end
    if fabbricatore then Aggiungi(g, richieste, fabbricatore) end
    richieste = Apertura(brain, g, unita, richieste, inizio)
    e.Richieste, e.Dal = richieste, g.Dopo
    e.Tick = g.Tick
end

local function Estratti(brain)
    local livelli = { 0, 0, 0 }
    local unita = brain:GetListOfUnits(categories.STRUCTURE * categories.MASSEXTRACTION, false)
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if Viva(u) and Finita(u) then
            local livello = Livello(Categorie(u))
            if livelli[livello] then livelli[livello] = livelli[livello] + 1 end
        end
    end
    return livelli
end

-- Un magazzino in comune fra due estrattori conta una volta
local function ContaPunti(brain)
    local fatti, fattibili, visti = 0, 0, {}
    local e = brain.Economia
    local function Conta(punto, fatto)
        local chiave = punto[1] .. ':' .. punto[3]
        if visti[chiave] then return end
        visti[chiave] = true
        fattibili = fattibili + 1
        if fatto then fatti = fatti + 1 end
    end
    for i = 1, table.getn(e.Posti) do
        local voce = e.Magazzini[i]
        if voce then
            for j = 1, table.getn(voce.Fatti) do Conta(voce.Fatti[j], true) end
            for j = 1, table.getn(voce.Mancano) do Conta(voce.Mancano[j], false) end
            for j = 1, table.getn(voce.InCorso) do Conta(voce.InCorso[j].Punto, false) end
        end
    end
    return fatti, fattibili
end

local function Riferisci(brain)
    local e = brain.Economia
    local tick = GetGameTick()
    local liberi, pericolosi = 0, 0
    for i = 1, table.getn(e.Posti) do
        local p = e.Posti[i]
        if p.Tipo == 'massa' and p.Stato == 'libero' then
            if Richiedibile(brain, p, tick) then liberi = liberi + 1 else pericolosi = pericolosi + 1 end
        end
    end
    local livelli = Estratti(brain)
    local fatti, fattibili = ContaPunti(brain)
    Diario.Scrivi(brain, 'economia', string.format(
        'estrattori=%d/%d/%d liberi=%d pericolosi=%d potenzia=%d/%d magazzini=%d/%d energia=%d serve=%d fisso=%d grosso=%d richieste=%d prima=%s tiene=%d minuto=%d',
        livelli[1], livelli[2], livelli[3], liberi, pericolosi, table.getn(e.Potenziano), e.Massimo, fatti, fattibili,
        Intero(e.Entrata), Intero(e.Domanda), Intero(e.Fisso), Intero(e.Grosso), table.getn(e.Richieste),
        e.Richieste[1] and e.Richieste[1].Blueprint or '-', Intero(e.Tiene), Intero(e.Minuto)))
end

local function Ciclo(brain)
    local riga = OGNI_RIGA
    local inizio = GetGameTick()
    while true do
        Giro(brain, inizio)
        if GetGameTick() >= riga then
            Riferisci(brain)
            riga = riga + OGNI_RIGA
        end
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(DURATA_GIRO + 1)
    end
end

function Crea(brain)
    brain.Economia = {
        Catalogo = nil,
        Posti = {}, Griglia = {}, Irraggiungibili = 0,
        Richieste = {},
        Tick = 0, -- di quando sono
        Dal = {}, -- [chiave] = tick in cui la richiesta è comparsa
        Potenziano = {}, Massimo = 1,
        Attesa = nil, -- { Unita, Tick }: l'ultimo potenziamento ordinato, finché non consuma
        Esclusi = {}, -- [unità] = tick da cui si riprova
        Magazzini = {}, ControlloMagazzini = 0,
        Scelta = nil, -- { Id, Posto, Tick, Dal }: il generatore chiesto
        Annunciata = nil,
        ServeFino = 0, -- fino a questo tick la richiesta di un generatore resta aperta
        CantierePiccolo = nil, -- il T1 a metà della richiesta del piccolo
        Cantieri = {}, -- [generatore a metà] = { Quanto, Tick }: quando è avanzato l'ultima volta
        Entrata = 0, Fisso = 0, Domanda = 0, Grosso = 0,
        Tiene = 0, Minuto = 0, -- capienza di energia e quella che servirebbe
        Apertura = nil, -- 'fabbrica', poi 'estrattori', poi nil: lo mette Avvia e va solo avanti
    }
end

function Avvia(brain)
    local e = brain.Economia
    e.Catalogo = Catalogo.Crea(brain)
    CreaPosti(brain)
    local giacimenti, vicini, idrocarburi = 0, 0, 0
    for i = 1, table.getn(e.Posti) do
        local p = e.Posti[i]
        if p.Tipo == 'idro' then
            idrocarburi = idrocarburi + 1
        else
            giacimenti = giacimenti + 1
            if p.Fronte <= brain.Profilo.GiacimentiVicini then vicini = vicini + 1 end
        end
    end
    Diario.Scrivi(brain, 'economia', string.format('giacimenti=%d vicini=%d idrocarburi=%d irraggiungibili=%d',
        giacimenti, vicini, idrocarburi, e.Irraggiungibili))
    local function Ids(lista)
        local ids = {}
        for i = 1, table.getn(lista) do ids[i] = lista[i].Id end
        return ids[1] and table.concat(ids, ',') or '-'
    end
    local k = e.Catalogo
    Diario.Scrivi(brain, 'economia', string.format(
        'catalogo estrattore=%s magazzino=%s generatori=%s idrocarburi=%s fabbricatori=%s magazzino_energia=%s',
        k.Estrattore, k.Magazzino, Ids(k.Generatori), Ids(k.Idrocarburi), Ids(k.Fabbricatori), k.MagazzinoEnergia.Id))
    e.Apertura = 'fabbrica'
    brain:ForkThread(Ciclo)
end
