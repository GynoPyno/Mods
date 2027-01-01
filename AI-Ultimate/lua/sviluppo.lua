-- Salire di livello: quando le fabbriche di una zona salgono, quale si potenzia e in che cosa.
-- Lo stato sta in `brain.Sviluppo`: nella stessa partita possono giocare più AI Ultimate.
-- Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')
local Produzione = import('/mods/AI-Ultimate/lua/produzione.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_GIRO = 5
local OGNI_SCELTA = 50
local OGNI_RIGA = 300
local AVANZA_DA = 300
local PARTENZA_ENTRO = 50
local RIPROVA = 600
local ASPETTA_POSTO = 600 -- quanto si tiene prenotata l'energia per la prima principale

local ATTESA, ATTESA_FRETTA = 60, 120 -- secondi di massa della zona che pagano la principale
-- Massa spesa in tutta la partita prima di salire a quel livello: cresce con l'economia, non con l'orologio.
-- Provvisorio: la regola dell'utente è salire quando i nemici resistono, e serve il risultato degli attacchi
local SPESA = { [2] = 20000, [3] = 100000 }
local QUOTA = 0.2 -- della massa della zona, ai potenziamenti
local RISERVE_PER_FABBRICA, RISERVE_MINIME, RISERVE_DA = 0.1, 2, 5

local ZONE = { 'terra', 'aria' }

local function Viva(u) return not (u:BeenDestroyed() or u.Dead) end
local function Mantenimento(bp) return bp.Economy.MaintenanceConsumptionPerSecondEnergy or 0 end

------------------------------------------------------------------------------------------------
-- Che cosa può diventare, dai blueprint

local function Principale(id)
    return Produzione.Livello(id) > 1 and not __blueprints[id].CategoriesHash.SUPPORTFACTORY
end

local function PrincipaleDi(id)
    local sopra = __blueprints[id].General.UpgradesTo
    if not sopra or sopra == '' then return nil end
    sopra = string.lower(sopra)
    local bp = __blueprints[sopra]
    if not bp or bp.CategoriesHash.SUPPORTFACTORY or Produzione.Livello(sopra) ~= Produzione.Livello(id) + 1
        or Produzione.ZonaDi(bp.CategoriesHash) ~= Produzione.ZonaDi(__blueprints[id].CategoriesHash) then
        return nil
    end
    return sopra
end

-- Quelle di supporto in cui può diventare: nate da lei o dalla sua gemella dello stesso livello
local function SupportiDi(S, id)
    local lista = {}
    local mio = __blueprints[id].General
    if not mio.UpgradesFromBase then return lista end
    for i = 1, table.getn(S.Supporti) do
        local sopra = S.Supporti[i]
        local suo = __blueprints[sopra].General
        local da = suo.UpgradesFrom and string.lower(suo.UpgradesFrom)
        if da and __blueprints[da] and suo.UpgradesFromBase == mio.UpgradesFromBase and suo.FactionName == mio.FactionName
            and Produzione.Livello(sopra) == Produzione.Livello(id) + 1
            and Produzione.Livello(da) == Produzione.Livello(id) then
            table.insert(lista, sopra)
        end
    end
    return lista
end

-- La massa della principale di quel livello, partendo dalla fabbrica base di quella che abbiamo; nil se non esiste
local function Costo(u, livello)
    local base = u:GetBlueprint().General.UpgradesFromBase
    if not base or not __blueprints[string.lower(base)] then return nil end
    local sotto, id = nil, string.lower(base)
    for _ = 2, livello do
        sotto, id = id, PrincipaleDi(id)
        if not id then return nil end
    end
    local _, _, massa = import('/lua/game.lua').GetConstructEconomyModel(u, __blueprints[id].Economy,
        __blueprints[sotto].Economy)
    return massa
end

------------------------------------------------------------------------------------------------
-- Quando si sale

function Meta(brain, zona)
    return brain.Sviluppo.Meta[zona]
end

local function AvanzaMassa(brain)
    local a = brain.Bilancio.Avanza
    return a == 'massa' or a == 'tutto'
end

local function Nemico(brain)
    local massimo = 0
    for _, livello in brain.Pressione.LivelliGuerra do massimo = math.max(massimo, livello) end
    return massimo
end

local function Sale(brain, zona, finite, tick)
    local S = brain.Sviluppo
    local livello = S.Meta[zona] + 1
    local p = brain.Pressione
    if livello > 3 or p.Scoperta or p.Attacco or not finite[1] then return end
    local stato = brain.Produzione.Stato[zona]
    if not stato then return end
    local nemico = Nemico(brain)
    local serve = nemico >= livello and SPESA[livello] / 2 or SPESA[livello]
    -- l'unica fabbrica della zona, mentre si potenzia, non produce: può aspettare di più, ma non per sempre
    if not finite[2] then
        if not AvanzaMassa(brain) then return end
        serve = 2 * serve
    end
    local spesa = brain:GetArmyStat('Economy_TotalConsumed_Mass', 0).Value
    if spesa < serve then return end
    -- il T3 non serve a niente contro chi è al T1: ci si va se avanza massa da un po'
    if livello == 3 and nemico < 2 and not (S.AvanzaDal and tick - S.AvanzaDal >= AVANZA_DA) then return end
    local costo = nil
    for i = 1, table.getn(finite) do
        costo = costo or Costo(finite[i], livello)
    end
    if not costo or costo > stato.Massa * (nemico >= livello and ATTESA_FRETTA or ATTESA) then return end
    S.Meta[zona] = livello
    Diario.Scrivi(brain, 'sviluppo', string.format('sale zona=%s a=%d massa=%d nemico=%d attesa=%d spesa=%d', zona, livello,
        math.floor(stato.Massa), nemico, math.floor(costo / stato.Massa), math.floor(spesa)))
end

------------------------------------------------------------------------------------------------
-- Quale fabbrica

-- Il livello della principale finita più alta di quella razza
local function Guida(finite, razza)
    local massimo = 1
    for i = 1, table.getn(finite) do
        local id = finite[i]:GetUnitId()
        if Principale(id) and __blueprints[id].General.FactionName == razza then
            massimo = math.max(massimo, Produzione.Livello(id))
        end
    end
    return massimo
end

-- In supporto se si può, altrimenti in principale; nil se per ora bisogna aspettare
local function Altra(brain, u, finite)
    local id = u:GetUnitId()
    local supporti = SupportiDi(brain.Sviluppo, id)
    if supporti[1] then
        -- senza la principale finita non si potenzia, e non è un motivo per farne un'altra
        if Guida(finite, __blueprints[id].General.FactionName) < Produzione.Livello(id) + 1 then return nil end
        for i = 1, table.getn(supporti) do
            if u:CanBuild(supporti[i]) then return supporti[i] end
        end
    end
    local sopra = PrincipaleDi(id)
    if sopra and u:CanBuild(sopra) then return sopra end
    return nil
end

local function Distanza(a, b)
    local p, q = a:GetPosition(), b:GetPosition()
    return VDist2(p[1], p[3], q[1], q[3])
end

-- Quanto sta verso il fronte: meno è, più la fabbrica è protetta
local function VersoIlFronte(brain, u)
    local x, z = brain:GetArmyStartPos()
    local p = u:GetPosition()
    return (p[1] - x) * math.cos(brain.Base.Fronte) + (p[3] - z) * math.sin(brain.Base.Fronte)
end

-- Il primo nell'ordine dato da `chiavi`: ognuna dà un numero, vince il più piccolo; a parità la più vecchia
local function Primo(lista, chiavi)
    local scelto, sue = nil, nil
    for i = 1, table.getn(lista) do
        local c = lista[i]
        local mie = {}
        for k = 1, table.getn(chiavi) do mie[k] = chiavi[k](c.Unita) end
        table.insert(mie, tonumber(c.Unita.EntityId))
        local meglio = not scelto
        for k = 1, table.getn(mie) do
            if not scelto or mie[k] ~= sue[k] then
                meglio = not scelto or mie[k] < sue[k]
                break
            end
        end
        if meglio then scelto, sue = c, mie end
    end
    return scelto
end

-- `finite`: le fabbriche della zona. `arrivo`: le principali che stanno per nascere, { Id, Unita }
local function Scegli(brain, zona, finite, libere, arrivo)
    local meta = brain.Sviluppo.Meta[zona]
    local principali, altissima, inArrivo = {}, 0, 0
    local t3 = 0
    local function Conta(id, u)
        local livello = Produzione.Livello(id)
        altissima = math.max(altissima, livello)
        if livello == 3 then t3 = t3 + 1 end
        table.insert(principali, u)
    end
    for i = 1, table.getn(finite) do
        if Principale(finite[i]:GetUnitId()) then Conta(finite[i]:GetUnitId(), finite[i]) end
    end
    for i = 1, table.getn(arrivo) do
        inArrivo = math.max(inArrivo, Produzione.Livello(arrivo[i].Id))
        Conta(arrivo[i].Id, arrivo[i].Unita)
    end

    -- chi può diventare principale: una di livello più basso di quella che sta arrivando aspetta
    local candidate = {}
    for i = 1, table.getn(libere) do
        local u = libere[i]
        local livello = Produzione.Livello(u:GetUnitId())
        local sopra = livello < meta and livello >= inArrivo and PrincipaleDi(u:GetUnitId())
        if sopra and u:CanBuild(sopra) then table.insert(candidate, { Unita = u, Id = sopra }) end
    end

    local function Alta(u) return -Produzione.Livello(u:GetUnitId()) end
    local function Occupata(u) return Produzione.Libera(brain, u) and 0 or 1 end

    if altissima < meta then
        local c = Primo(candidate, { Alta, Occupata, function(u) return VersoIlFronte(brain, u) end })
        if c then return c, 'principale' end
    end

    local quante = table.getn(finite)
    if meta == 3 and quante >= RISERVE_DA
        and t3 < math.max(RISERVE_MINIME, math.ceil(RISERVE_PER_FABBRICA * quante)) then
        local function Vicina(u)
            local minima = nil
            for i = 1, table.getn(principali) do
                if principali[i] ~= u then
                    local d = Distanza(u, principali[i])
                    minima = minima and math.min(minima, d) or d
                end
            end
            return -(minima or 0)
        end
        local c = Primo(candidate, { Alta, Occupata, Vicina })
        if c then return c, 'riserva' end
    end

    local altre = {}
    for i = 1, table.getn(libere) do
        local u = libere[i]
        local id = Produzione.Livello(u:GetUnitId()) < meta and Altra(brain, u, finite)
        if id then table.insert(altre, { Unita = u, Id = id }) end
    end
    local c = Primo(altre, { function(u) return Produzione.Livello(u:GetUnitId()) end, Occupata })
    return c, 'supporto'
end

local function Modello(u, id)
    local nuovo, vecchio = __blueprints[id], u:GetBlueprint()
    local tempo, energia, massa = import('/lua/game.lua').GetConstructEconomyModel(u, nuovo.Economy, vecchio.Economy)
    return {
        Voce = 'PotenziaMilitare', Lato = 'militare', Massa = massa / tempo, Energia = energia / tempo,
        Mantenimento = Mantenimento(nuovo) - Mantenimento(vecchio), Costo = massa,
    }
end

local function Scelta(brain, zona, finite, tick)
    local S = brain.Sviluppo
    local presa = {}
    for i = 1, table.getn(S.Lavori) do presa[S.Lavori[i].Unita] = S.Lavori[i] end
    local libere, arrivo, insieme = {}, {}, 0
    for i = 1, table.getn(finite) do
        local u = finite[i]
        local lavoro = presa[u]
        if lavoro or u:IsUnitState('Upgrading') then
            insieme = insieme + 1
            local id = lavoro and lavoro.Id
            if not id then
                local nuova = u:GetFocusUnit()
                id = nuova and Viva(nuova) and nuova:GetUnitId()
            end
            if id and Principale(id) then table.insert(arrivo, { Id = id, Unita = u }) end
        elseif tick >= (S.Esclusi[u] or 0) then
            table.insert(libere, u)
        end
    end

    local c, perche = Scegli(brain, zona, finite, libere, arrivo)
    local stato = brain.Produzione.Stato[zona]
    if not c or not stato then return end
    local massime = math.max(1, math.floor(QUOTA * stato.Massa / Modello(c.Unita, c.Id).Massa))
    massime = math.min(massime, math.max(1, math.floor(table.getn(finite) / 2)))
    if insieme >= massime then return end
    Produzione.Riserva(brain, c.Unita, true)
    table.insert(S.Lavori, {
        Unita = c.Unita, Id = c.Id, Zona = zona, Perche = perche, Insieme = insieme + 1, Massime = massime,
    })
end

------------------------------------------------------------------------------------------------
-- Gli ordini

-- Vero se nessuna zona ha già una principale di quel livello, finita o in arrivo, e non si è appena rinunciato
local function Prima(brain, l, tick)
    local S = brain.Sviluppo
    if S.SenzaPosto and tick - S.SenzaPosto < RIPROVA then return false end
    local livello = Produzione.Livello(l.Id)
    local finite = Produzione.Finite(brain)
    for i = 1, table.getn(finite) do
        local id = finite[i]:GetUnitId()
        local nuova = finite[i]:IsUnitState('Upgrading') and finite[i]:GetFocusUnit()
        if (Principale(id) and Produzione.Livello(id) >= livello)
            or (nuova and Viva(nuova) and Principale(nuova:GetUnitId()) and Produzione.Livello(nuova:GetUnitId()) >= livello) then
            return false
        end
    end
    return true
end

-- Vero se il lavoro va tenuto
local function Segui(brain, l, finite, tick)
    local S = brain.Sviluppo
    local u = l.Unita
    if not Viva(u) then return false end
    if l.Ordinato then
        if u:IsUnitState('Upgrading') then
            table.insert(S.Avviati, u)
            return false
        end
        if tick - l.Ordinato < PARTENZA_ENTRO then return true end
        Diario.Scrivi(brain, 'sviluppo', 'potenziamento non partito: ' .. u:GetUnitId())
        S.Esclusi[u] = tick + RIPROVA
    else
        if not Produzione.Libera(brain, u) then return true end
        -- aspettando può essere andata persa la principale
        local ancora = u:CanBuild(l.Id) and (Principale(l.Id)
            or Guida(finite, __blueprints[l.Id].General.FactionName) >= Produzione.Livello(l.Id))
        local modello = Modello(u, l.Id)
        local prima = ancora and Prima(brain, l, tick)
        modello.Prenota = prima
        local si, motivo = false, nil
        if ancora then si, motivo = Bilancio.Permesso(brain, modello) end
        if si then
            IssueClearCommands({ u })
            IssueUpgrade({ u }, l.Id)
            l.Ordinato = tick
            Diario.Scrivi(brain, 'sviluppo', string.format('potenzia cosa=%s in=%s perche=%s zona=%s insieme=%d/%d',
                u:GetUnitId(), l.Id, l.Perche, l.Zona, l.Insieme, l.Massime))
            return true
        end
        if motivo then S.No[motivo] = (S.No[motivo] or 0) + 1 end
        -- la prima di un livello apre generatori e ingegneri migliori: non deve aspettare che avanzi qualcosa
        if prima and modello.Energia <= brain:GetEconomyIncome('ENERGY') * 10 / 2 then
            if not l.Aspetta then
                l.Aspetta = tick
                Diario.Scrivi(brain, 'sviluppo', string.format('prenota cosa=%s in=%s energia=%d massa=%d', u:GetUnitId(),
                    l.Id, math.floor(modello.Energia), math.floor(modello.Massa)))
            end
            if tick - l.Aspetta < ASPETTA_POSTO then
                Bilancio.Prenota(brain, modello)
                return true
            end
            S.SenzaPosto = tick
        end
    end
    Produzione.Riserva(brain, u, false)
    return false
end

local function Ordini(brain, perZona, tick)
    local S = brain.Sviluppo
    -- la nuova uccisa a metà lascia viva la vecchia, che torna a produrre
    local avviati = {}
    for i = 1, table.getn(S.Avviati) do
        local u = S.Avviati[i]
        if Viva(u) then
            if u:IsUnitState('Upgrading') then
                table.insert(avviati, u)
            else
                Produzione.Riserva(brain, u, false)
            end
        end
    end
    S.Avviati = avviati
    local restano = {}
    for i = 1, table.getn(S.Lavori) do
        local l = S.Lavori[i]
        if Segui(brain, l, perZona[l.Zona], tick) then table.insert(restano, l) end
    end
    S.Lavori = restano
end

local function Riferisci(brain, perZona)
    local parti, potenziano = {}, 0
    for i = 1, table.getn(ZONE) do
        local zona = ZONE[i]
        local tutte, principali = { 0, 0, 0 }, { 0, 0, 0 }
        for j = 1, table.getn(perZona[zona]) do
            local u = perZona[zona][j]
            local livello = Produzione.Livello(u:GetUnitId())
            tutte[livello] = tutte[livello] + 1
            if Principale(u:GetUnitId()) then principali[livello] = principali[livello] + 1 end
            if u:IsUnitState('Upgrading') then potenziano = potenziano + 1 end
        end
        parti[i] = string.format('%s=%d/%d/%d principali=%d/%d/%d meta=%d', zona, tutte[1], tutte[2], tutte[3],
            principali[1], principali[2], principali[3], brain.Sviluppo.Meta[zona])
    end
    local no, conta = {}, brain.Sviluppo.No
    for motivo in conta do table.insert(no, motivo) end
    table.sort(no)
    for i = 1, table.getn(no) do no[i] = no[i] .. ':' .. conta[no[i]] end
    brain.Sviluppo.No = {}
    Diario.Scrivi(brain, 'sviluppo', table.concat(parti, ' ') .. ' potenziano=' .. potenziano .. ' no='
        .. (no[1] and table.concat(no, ',') or '-'))
end

local function Giro(brain)
    local S = brain.Sviluppo
    local tick = GetGameTick()
    local inizio = GetSystemTimeSecondsOnlyForProfileUse()
    local _, perZona = Produzione.Finite(brain)
    if AvanzaMassa(brain) then
        S.AvanzaDal = S.AvanzaDal or tick
    else
        S.AvanzaDal = nil
    end
    Ordini(brain, perZona, tick)
    if tick >= S.ProssimaScelta then
        S.ProssimaScelta = tick + OGNI_SCELTA
        for i = 1, table.getn(ZONE) do
            Sale(brain, ZONE[i], perZona[ZONE[i]], tick)
            Scelta(brain, ZONE[i], perZona[ZONE[i]], tick)
        end
        -- chi è già ferma parte subito
        Ordini(brain, perZona, tick)
    end
    if tick >= S.ProssimaRiga then
        S.ProssimaRiga = tick + OGNI_RIGA
        Riferisci(brain, perZona)
    end
    S.Millisecondi = math.max(S.Millisecondi, (GetSystemTimeSecondsOnlyForProfileUse() - inizio) * 1000)
end

local function Ciclo(brain)
    while true do
        Giro(brain)
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(DURATA_GIRO + 1)
    end
end

function Crea(brain)
    -- l'ordine di __blueprints cambia da un PC all'altro
    local supporti = {}
    for id, bp in __blueprints do
        local c = type(id) == 'string' and bp.CategoriesHash
        if c and c.SUPPORTFACTORY and not c.EXPERIMENTAL and Produzione.ZonaDi(c) then table.insert(supporti, id) end
    end
    table.sort(supporti)
    brain.Sviluppo = {
        Supporti = supporti,
        Meta = { terra = 1, aria = 1 },
        Lavori = {}, -- { Unita, Id, Zona, Perche, Insieme, Massime, Ordinato }: riservate e ordinate, non ancora partite
        Avviati = {}, -- le fabbriche che si stanno potenziando per ordine nostro
        Esclusi = {}, -- [unità] = tick da cui si riprova
        No = {}, -- [motivo] = permessi negati dall'ultima riga
        SenzaPosto = nil, -- tick in cui si è rinunciato a tenere prenotata l'energia
        AvanzaDal = nil, -- tick da cui la massa avanza senza interruzioni
        ProssimaScelta = 0,
        ProssimaRiga = OGNI_RIGA,
        Millisecondi = 0, -- del giro più lento
    }
end

function Avvia(brain)
    brain:ForkThread(Ciclo)
end
