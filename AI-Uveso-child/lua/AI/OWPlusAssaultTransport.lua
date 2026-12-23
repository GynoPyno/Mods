-- OWPlusAssaultTransport.lua
-- Sess.111 (E2-3, piano approvato il 21/12): navetta d'assalto. Un plotone d'attacco di avamposto sale sui trasporti,
-- atterra in un punto con poca contraerea vicino al bersaglio, i trasporti tornano, il plotone prosegue a piedi (HeroFightPlatoon).
-- E' il meccanismo M1 (IssueTransportLoad / IssueMove / IssueTransportUnload con polling, OWPlusTransportUtils.lua) esteso a un
-- gruppo di unita' e a piu' trasporti: non usa M2 (RequireTransport, platoon.lua:742 di Uveso) ne' M3 (Transportutilities di FAF).
--
-- Quando vola (OWPlusAssaultTryLaunch, chiamata dal watcher d'attacco in hook/lua/platoon.lua):
--   a) l'avamposto non ha un percorso via terra verso il nemico (verdetto E1 'None'/'Amphibious') o OWPlusAssaultForceNoPath (prova);
--   b) quota tattica: percorso via terra c'e', nessun'altra navetta dell'armata in volo, capacita' di trasporto pronta, e un
--      Random(1,100) entro OWPlusAssaultTacticalPercent (sync-safe, mai math.random).
-- Qualunque altro caso, e qualunque fallimento, ritorna false (o lancia a piedi dal thread): il plotone non resta mai fermo.
-- I trasporti: prima quelli marcati con la chiave dell'avamposto (li costruisce la sua fabbrica aerea, vedi OWPlus Outpost Assault
-- Transport.lua e l'hook FactoryFinishBuilding), poi trasporti liberi non marcati vicini, lasciandone CLAIM_RESERVE ai claim finche'
-- ci sono avamposti da rivendicare. Prenotazione nei due sensi con OWPlusAssaultOwner / OWPlusAssaultTrip (OWPlusFindIdleTransport li salta).
--
-- Regole di sviluppo qui dentro: Lua 5.0 di FAF (niente '#' ne' '%'), niente pcall attorno a codice che cede, un thread proprio per la
-- navetta (il watcher non si blocca mai), una guardia (watchdog) che libera tutto se il thread muore, LOG su ogni ramo.
-- ROLLBACK: OWPlusAssaultTransportDisabled = true (OWPlusFactoryTargets.lua).

local categories = categories

local TAG = '[OWPlus-ASSALTO] '
local TRANSPORT_CAT = categories.MOBILE * categories.AIR * categories.TRANSPORTFOCUS

-- Costanti (valori proposti nel piano; da rivedere con i risultati dei test).
local POLL = 2                      -- s: passo di controllo (come M1)
local LOAD_TIMEOUT = 60             -- s: attesa massima del carico
local RELOAD_WAIT = 6               -- s: tempo minimo fra due ordini di carico allo stesso trasporto (ripresa di un carico interrotto)
local RELOAD_MAX = 15               -- riprese del carico per trasporto
local UNLOAD_TIMEOUT = 40           -- s: attesa massima dello sbarco
local UNLOAD_RETRY_TIMEOUT = 20     -- s: secondo comando di sbarco prima di dare le unita' per bloccate
local RETURN_TIMEOUT = 120          -- s: dopo questo tempo il marchio di viaggio dei trasporti si toglie comunque
local SHUTTLE_MAX = 480             -- s: scadenza iniziale della guardia (carico + volo + sbarco + margine); RunShuttle la allunga se il volo e' piu' lungo
local DEADLINE_MARGIN = 60          -- s di margine aggiunti alla scadenza della guardia dopo il calcolo del volo
local HEARTBEAT_TIMEOUT = 30        -- s senza segnale di vita dal thread della navetta (ogni giro di attesa lo rinnova): la guardia lo da' per morto
local ARRIVAL_DIST = 25             -- un trasporto e' arrivato entro questa distanza dal punto di sbarco
local HOME_DIST = 30                -- un trasporto e' rientrato entro questa distanza dalla base
local LAND_RADIUS = 40              -- unita' "atterrate" = a terra entro questa distanza dal punto di sbarco
local MIN_LOAD_FRACTION = 0.5       -- si parte solo se almeno meta' delle unita' pianificate e' a bordo
local MIN_CAPACITY_TACTICAL = 0.8   -- quota tattica: capacita' pronta per almeno l'80% delle unita'
local MIN_CAPACITY_NOPATH = 0.5     -- senza percorso: almeno il 50% (le altre restano all'avamposto per il prossimo giro)
local OK_LANDED_FRACTION = 0.7      -- esito 'ok': almeno il 70% delle unita' caricate e' atterrata
local SUSPECT_FLIGHT_FRACTION = 0.8 -- volo piu' corto dell'80% del tempo teorico = esito sospetto
local CLAIM_RESERVE = 2             -- trasporti liberi lasciati ai claim finche' ci sono avamposti da rivendicare
local SEARCH_RADIUS = 200           -- raggio dall'avamposto per prendere in prestito trasporti non marcati
local FLEET_MAX = 6                 -- tetto di trasporti d'assalto marcati per armata (la scorta dei claim usa lo stesso tetto totale di 12)
local RING_RADII = { 50, 75, 100 }  -- anelli attorno al bersaglio (massimo 100: decisione dell'utente)
local RING_DIRECTIONS = 12
local THREAT_PER_TRANSPORT = 10     -- soglia aerea iniziale = n x 10 x (1 + log10 n): il doppio di M3 (5), "molto permissiva" (B24)
local THREAT_STEP = 1.15            -- +15% a ogni tentativo
local THREAT_TRIES = 3
local THREAT_RADIUS = 80            -- raggio dei dati di minaccia delle unita' nemiche note (come M3)
local MAP_MARGIN = 10               -- i punti di sbarco stanno almeno 10 dentro l'area giocabile
local FLIGHT_SPEED_FACTOR = 0.5     -- il timeout del volo assume meta' della velocita' massima del trasporto piu' lento
local FLIGHT_MARGIN = 30            -- s di margine sul timeout del volo
local DEFAULT_SPEED = 10            -- se il blueprint non da' la velocita'
local SUMMARY_EVERY = 5             -- una riga riassuntiva ogni 5 navette per armata
local ROUTE_THREAT_DEFAULT = 4      -- soglia di minaccia 'Air' (mappa di calore di Uveso) per trasporto; il flag OWPlusAssaultRouteThreatPerTransport la sostituisce
local ROUTE_WEIGHTS = { 1000, 10000 } -- pesi di minaccia delle due strade alternative (Uveso usa 1000 per i suoi attacchi); con peso 1 la minaccia non pesa
local ROUTE_MAX_LENGTH_FACTOR = 1.6 -- una strada deviata non puo' superare 1,6 volte la retta
local ROUTE_SAMPLE_STEP = 14        -- campionamento della minaccia lungo un segmento (mezza cella da 28)
local ROUTE_MAX_MARKER_DIST = 250   -- distanza massima dal nodo Air Path Node piu' vicino alla partenza e all'arrivo

local function Flags()
    return import('/mods/AI-Uveso-child/lua/AI/OWPlusFactoryTargets.lua')
end

local function TU()
    return import('/mods/AI-Uveso-child/lua/AI/OWPlusTransportUtils.lua')
end

local function Diag(msg)
    if Flags().OWPLUS_ASSAULT_DIAG_ENABLED then
        LOG(TAG .. msg)
    end
end

local function Alive(u)
    return u ~= nil and not u.Dead
end

local function Dist(a, b)
    return VDist2(a[1], a[3], b[1], b[3])
end

local function AliveList(list)
    local out = {}
    for _, u in list do
        if Alive(u) then
            table.insert(out, u)
        end
    end
    return out
end

local function IsAttached(u)
    return Alive(u) and u:IsUnitState('Attached')
end

-- Velocita' di volo di un trasporto: Air.MaxAirspeed (T1 10,75, T2 14,5, T3 17,5); Physics.MaxSpeed vale 0,5 su tutti (segnaposto). nil se manca.
local function SpeedOf(t)
    local sp = t.Blueprint and t.Blueprint.Air and t.Blueprint.Air.MaxAirspeed
    if sp and sp > 0 then
        return sp
    end
    return nil
end

-- Segnale di vita del thread della navetta: la guardia lo legge (HEARTBEAT_TIMEOUT).
local function Beat(ctx)
    ctx.beat = GetGameTimeSeconds()
end

-- ============================================================================
-- Capacita' dei trasporti e ripartizione delle unita' (ricalcata da SortUnitsOnTransports di M3, Transportutilities.lua:1315-1378,
-- che si chiama solo dal suo interno e non si puo' invocare): le classi si assegnano 3, 2, 1; ogni unita' va sul trasporto con piu' posti
-- della sua classe e consuma anche una frazione dei posti delle altre (cosi' non si riempie due volte la stessa fune).
-- ============================================================================
local function SlotsOf(t)
    local tr = t.Blueprint and t.Blueprint.Transport
    if not tr then
        return 0, 0, 0
    end
    return tr.SlotsLarge or 0, tr.SlotsMedium or 0, tr.SlotsSmall or 0
end

-- Classe del carico (1 piccola, 2 media, 3 grande). Senza il campo vale 1 (default di FAF). Oltre la 3 non si trasporta.
local function ClassOf(u)
    local tr = u.Blueprint and u.Blueprint.Transport
    return (tr and tr.TransportClass) or 1
end

-- Ritorna (plan, left): plan = lista di { t = trasporto, units = {...}, L, M, S = posti residui }, left = unita' che non entrano.
function OWPlusAssaultDistribute(units, transports)
    local plan = {}
    for _, t in transports do
        local l, m, s = SlotsOf(t)
        table.insert(plan, { t = t, L = l, M = m, S = s, units = {} })
    end
    local left = {}
    local buckets = { {}, {}, {} }
    for _, u in units do
        if Alive(u) then
            local c = ClassOf(u)
            if c >= 1 and c <= 3 then
                table.insert(buckets[c], u)
            else
                table.insert(left, u)
            end
        end
    end
    for class = 3, 1, -1 do
        for _, u in buckets[class] do
            local best, bestN = nil, 0
            for _, p in plan do
                local n = p.S
                if class == 3 then
                    n = p.L
                elseif class == 2 then
                    n = p.M
                end
                if n >= 1 and n > bestN then
                    best = p
                    bestN = n
                end
            end
            if best then
                table.insert(best.units, u)
                if class == 3 then
                    best.L = best.L - 1
                    best.M = best.M - 0.25
                    best.S = best.S - 0.5
                elseif class == 2 then
                    best.L = best.L - 0.1
                    best.M = best.M - 1
                    best.S = best.S - 0.34
                else
                    best.M = best.M - 0.1
                    best.S = best.S - 1
                end
            else
                table.insert(left, u)
            end
        end
    end
    return plan, left
end

local function PlacedOf(plan)
    local n = 0
    for _, e in plan do
        n = n + table.getn(e.units)
    end
    return n
end

-- ============================================================================
-- Scelta dei trasporti: prima i marcati con la chiave dell'avamposto, poi (E2-3c) i marcati di ALTRI avamposti liberi entro
-- OWPlusAssaultFleetBorrowRadius, infine trasporti liberi non marcati vicini (lasciandone CLAIM_RESERVE ai claim); se ne aggiunge uno alla
-- volta solo se fa entrare almeno un'altra unita'. Prima di E2-3c un marcato serviva solo al suo avamposto: il 21/12 i 6 di un avamposto
-- occupavano il tetto dell'armata e gli altri rinunciavano al volo con 'propri=0 presi=0'.
-- Ritorna plan (solo trasporti con almeno un'unita'), placed, total, ownCount, borrowedCount, left, sharedCount.
-- ============================================================================
local function GatherTransports(aiBrain, outpostKey, outpostPos, units)
    local TUm = TU()
    local own, shared, pool = {}, {}, {}
    local borrowRadius = Flags().OWPlusAssaultFleetBorrowRadius or 0
    for _, t in aiBrain:GetListOfUnits(TRANSPORT_CAT, false, true) or {} do
        if not t.Dead and t.OWPlusAssaultTrip and not TUm.OWPlusAssaultTripActive(t) then
            -- marchio di viaggio scaduto (il thread di rientro e' morto): si toglie, il trasporto torna disponibile
            LOG(TAG .. tostring(aiBrain.Nickname) .. ' ' .. tostring(outpostKey) .. ': marchio di viaggio scaduto sul trasporto ' .. tostring(t.UnitId) .. ', tolto')
            t.OWPlusAssaultTrip = nil
            t.InUse = nil
        end
        if not t.Dead and not TUm.OWPlusAssaultTripActive(t) and TUm.OWPlusTransportStateFree(t) then
            if t.OWPlusAssaultOwner == outpostKey then
                table.insert(own, t)
            elseif t.OWPlusAssaultOwner then
                if borrowRadius > 0 and not t.InUse and not t.Assigning then
                    local pos = t:GetPosition()
                    local d = pos and Dist(pos, outpostPos)
                    if d and d <= borrowRadius then
                        table.insert(shared, { t = t, d = d })
                    end
                end
            elseif not t.OWPlusAssaultOwner and not t.InUse and not t.Assigning and not t.OWPlusM1Trip
                and not EntityCategoryContains(categories.uea0203, t) then
                local pos = t:GetPosition()
                if pos then
                    local d = Dist(pos, outpostPos)
                    if d <= SEARCH_RADIUS then
                        table.insert(pool, { t = t, d = d })
                    end
                end
            end
        end
    end
    table.sort(pool, function(a, b) return a.d < b.d end)
    table.sort(shared, function(e, f) return e.d < f.d end)

    local reserve = 0
    local LC = import('/mods/AI-Uveso-child/lua/AI/OWPlusLogConditions.lua')
    if LC.OWPlusHasUnclaimedOutpost(aiBrain) then
        reserve = CLAIM_RESERVE
    end
    local allowed = math.max(0, table.getn(pool) - reserve)

    local total = 0
    local transportable = 0
    for _, u in units do
        if Alive(u) then
            total = total + 1
            local c = ClassOf(u)
            if c >= 1 and c <= 3 then
                transportable = transportable + 1
            end
        end
    end

    local chosen = {}
    local plan, left = OWPlusAssaultDistribute(units, chosen)
    local placed = 0
    local ownCount, borrowedCount, sharedCount = 0, 0, 0

    for _, t in own do
        if placed >= transportable then
            break
        end
        local try = {}
        for _, c in chosen do
            table.insert(try, c)
        end
        table.insert(try, t)
        local np, nl = OWPlusAssaultDistribute(units, try)
        local nplaced = PlacedOf(np)
        if nplaced > placed then
            chosen = try
            plan, left, placed = np, nl, nplaced
            ownCount = ownCount + 1
        end
    end
    for _, c in shared do
        if placed >= transportable then
            break
        end
        local try = {}
        for _, e in chosen do
            table.insert(try, e)
        end
        table.insert(try, c.t)
        local np, nl = OWPlusAssaultDistribute(units, try)
        local nplaced = PlacedOf(np)
        if nplaced > placed then
            chosen = try
            plan, left, placed = np, nl, nplaced
            sharedCount = sharedCount + 1
            Diag(tostring(aiBrain.Nickname) .. ' ' .. tostring(outpostKey) .. ': considera il trasporto ' .. tostring(c.t.UnitId) .. ' di ' .. tostring(c.t.OWPlusAssaultOwner)
                .. ' (libero, a ' .. math.floor(c.d) .. ')')
        end
    end
    local taken = 0
    for _, c in pool do
        if placed >= transportable or taken >= allowed then
            break
        end
        taken = taken + 1
        local try = {}
        for _, e in chosen do
            table.insert(try, e)
        end
        table.insert(try, c.t)
        local np, nl = OWPlusAssaultDistribute(units, try)
        local nplaced = PlacedOf(np)
        if nplaced > placed then
            chosen = try
            plan, left, placed = np, nl, nplaced
            borrowedCount = borrowedCount + 1
        end
    end

    local pruned = {}
    for _, e in plan do
        if table.getn(e.units) > 0 then
            e.owner = (e.t.OWPlusAssaultOwner == outpostKey)
            e.shared = (e.t.OWPlusAssaultOwner ~= nil and not e.owner)
            table.insert(pruned, e)
        end
    end
    return pruned, placed, total, ownCount, borrowedCount, left, sharedCount
end

-- ============================================================================
-- Obiettivo e punto di sbarco
-- ============================================================================
-- Fase 1: sempre la partenza del nemico corrente (tipo 'base'). La fase successiva (fianco, retrovie, profondita') aggiungera' altri
-- tipi qui: il punto di sbarco, la ricerca ad anelli e la navetta lavorano su una posizione qualunque.
function OWPlusAssaultChooseObjective(aiBrain, outpostKey)
    local enemy = aiBrain:GetCurrentEnemy()
    if not enemy then
        return nil
    end
    local ex, ez = enemy:GetArmyStartPos()
    if not ex or not ez then
        return nil
    end
    return { pos = { ex, GetSurfaceHeight(ex, ez), ez }, tipo = 'base' }
end

local function PlayableRect()
    local si = ScenarioInfo
    if si and si.MapData and si.MapData.PlayableRect then
        return si.MapData.PlayableRect
    end
    if si and si.size then
        return { 0, 0, si.size[1], si.size[2] }
    end
    return nil
end

local function InsideRect(x, z, rect)
    if not rect then
        return true
    end
    return x >= rect[1] + MAP_MARGIN and x <= rect[3] - MAP_MARGIN and z >= rect[2] + MAP_MARGIN and z <= rect[4] - MAP_MARGIN
end

-- Minaccia in un punto: IMAP (GetThreatAtPosition) e unita' nemiche note (Blueprint.Defense.AirThreatLevel/SurfaceThreatLevel), come M3
-- (GetRealThreatAtPosition, Transportutilities.lua:1013-1041): se la mappa IMAP e' piu' alta, si fa la media (errore dalla parte prudente).
local function ReadThreat(aiBrain, pos)
    local rings = (aiBrain.IMAPConfig and aiBrain.IMAPConfig.Rings) or 1
    local imapAir = aiBrain:GetThreatAtPosition(pos, rings, true, 'AntiAir') or 0
    local imapSurf = aiBrain:GetThreatAtPosition(pos, rings, true, 'AntiSurface') or 0
    local air, surf = 0, 0
    local enemies = aiBrain:GetUnitsAroundPoint(categories.ALLUNITS - categories.WALL, pos, THREAT_RADIUS, 'Enemy') or {}
    for _, u in enemies do
        if not u.Dead then
            local d = u.Blueprint and u.Blueprint.Defense
            if d then
                air = air + (d.AirThreatLevel or 0)
                surf = surf + (d.SurfaceThreatLevel or 0)
            end
        end
    end
    if imapAir > 0 and imapAir > air then
        air = (air + imapAir) * 0.5
    end
    if imapSurf > 0 and imapSurf > surf then
        surf = (surf + imapSurf) * 0.5
    end
    return air, surf
end

-- Punto di sbarco attorno al bersaglio: anelli a RING_RADII, RING_DIRECTIONS direzioni per anello; valido = a terra, dentro la mappa, con
-- percorso a terra fino al bersaglio (NavUtils). Si sceglie il primo anello con un punto sotto la soglia aerea (il piu' basso, a parita'
-- il piu' vicino alla partenza); nessuno -> soglia +15% (fino a THREAT_TRIES); poi il punto con meno minaccia in assoluto ('forzato').
-- Ritorna (pos, info) oppure (nil, info) se non c'e' nessun candidato valido.
function OWPlusAssaultFindLanding(aiBrain, target, transportCount, fromPos)
    local NavUtils = import('/lua/sim/NavUtils.lua')
    local pathCheck = NavUtils.IsGenerated()
    local rect = PlayableRect()
    local TUm = TU()
    local cands = {}
    local rejected = { mappa = 0, acqua = 0, percorso = 0 }
    for _, r in RING_RADII do
        for i = 0, RING_DIRECTIONS - 1 do
            local ang = (2 * math.pi * i) / RING_DIRECTIONS
            local x = target[1] + r * math.cos(ang)
            local z = target[3] + r * math.sin(ang)
            if not InsideRect(x, z, rect) then
                rejected.mappa = rejected.mappa + 1
            else
                local pos = { x, GetSurfaceHeight(x, z), z }
                if TUm.OWPlusIsWater(pos) then
                    rejected.acqua = rejected.acqua + 1
                elseif pathCheck and not NavUtils.CanPathTo('Land', pos, target) then
                    rejected.percorso = rejected.percorso + 1
                else
                    local air, surf = ReadThreat(aiBrain, pos)
                    local d = 0
                    if fromPos then
                        d = Dist(pos, fromPos)
                    end
                    table.insert(cands, { pos = pos, ring = r, air = air, surf = surf, d = d })
                end
            end
        end
    end
    local info = { candidati = table.getn(cands), scartati = rejected, pathCheck = pathCheck }
    if table.getn(cands) == 0 then
        return nil, info
    end

    local n = math.max(1, transportCount)
    local base = n * THREAT_PER_TRANSPORT * (1 + math.log10(n))
    local thr = base
    for try = 1, THREAT_TRIES do
        if try > 1 then
            thr = thr * THREAT_STEP
        end
        for _, r in RING_RADII do
            local best = nil
            for _, c in cands do
                if c.ring == r and c.air <= thr then
                    if not best or c.air < best.air or (c.air == best.air and c.d < best.d) then
                        best = c
                    end
                end
            end
            if best then
                info.ring, info.air, info.surf, info.thr, info.try, info.forced = r, best.air, best.surf, thr, try, false
                return best.pos, info
            end
        end
    end
    -- nessun punto sotto la soglia (B24 punto 6): si sbarca comunque nel punto con meno minaccia aerea
    local worst = nil
    for _, c in cands do
        if not worst or c.air < worst.air or (c.air == worst.air and c.ring < worst.ring) then
            worst = c
        end
    end
    info.ring, info.air, info.surf, info.thr, info.try, info.forced = worst.ring, worst.air, worst.surf, thr, THREAT_TRIES, true
    return worst.pos, info
end

-- ============================================================================
-- Rotta sicura (E2-3b). Il 21/12 i voli diretti senza controllo sono morti (3 navette riuscite su 15, 0 su 6): la minaccia si leggeva solo allo
-- sbarco (2-40) mentre a meta' strada era 150-980. Qui la minaccia si legge LUNGO la rotta con la mappa di calore di Uveso (celle da 28, la stessa
-- griglia dei suoi 'Air Path Node'): minaccia 'Air' = somma delle unita' nemiche ANTIAIR (T1 1, T2 3, T3 13, sperimentale 80) piu' la meta' dei vicini.
-- Prima la retta; se e' calda, fino a due strade sui punti di Uveso (PlatoonGenerateSafePathTo, pesi ROUTE_WEIGHTS); se nessuna e' sotto soglia
-- si vola lo stesso sulla meno esposta (E2-3c, OWPlusAssaultRouteTryAnyway: "ci tenta comunque", decisione dell'utente del 22/12). Se i dati
-- mancano NON si vola: il plotone parte a piedi come prima. Mai un volo alla cieca.
-- ============================================================================
-- Lettore della minaccia 'Air' della mappa di calore di Uveso: modulo e indice dell'armata si ricavano UNA volta (un import per campione costerebbe
-- molto: ThinWaypoints ne fa qualche migliaio). GetThreatFromHeatMapPosition legge Position.x e .z: serve un Vector, non una tabella {x, y, z}.
--
-- E2-3c, lettura ALLARGATA: Uveso conta ogni antiaerea nella SUA cella (meta' nelle 8 vicine), ma un SAM arriva a 60: il 21/12 17 trasporti su 21 sono
-- morti dove la mappa leggeva 0. Qui ogni cella vale il massimo delle celle a portata: k = ceil(portata / lato cella) - 1, perche' una cella di alone la
-- mette gia' Uveso (due punti a distanza <= portata stanno in celle distanti al massimo ceil(portata / lato)). Il lato NON e' sempre 28: e' lato mappa / 36,
-- quindi la portata e' in unita' di distanza e non in celle. Il massimo si calcola solo per le celle toccate (memo del lettore, che vive una decisione).
-- Ritorna (lettura allargata, lettura della sola cella, k). Con OWPlusAssaultRouteReach = 0 le due letture coincidono (rollback).
local function MakeHeatReader(aiBrain, tm)
    local armyIndex = aiBrain:GetArmyIndex()
    local cellHeat = function(x, z)
        return tm.GetThreatFromHeatMapPosition(armyIndex, Vector(x, 0, z), 'Air') or 0
    end
    local reach = Flags().OWPlusAssaultRouteReach or 0
    if reach <= 0 then
        return cellHeat, cellHeat, 0
    end
    local map = tm.GetHeatMapForArmy(armyIndex)
    local sizeX, sizeZ = tm.GetHeatMapGridSizeXZ()
    local kx = math.max(0, math.ceil(reach / sizeX) - 1)
    local kz = math.max(0, math.ceil(reach / sizeZ) - 1)
    local memo = {}
    local wideHeat = function(x, z)
        local gx, gz = tm.GetHeatMapGridIndexFromPosition(Vector(x, 0, z))
        local column = memo[gx]
        if not column then
            column = {}
            memo[gx] = column
        end
        local best = column[gz]
        if not best then
            best = 0
            for ix = gx - kx, gx + kx do
                local row = map[ix]
                if row then
                    for iz = gz - kz, gz + kz do
                        local cell = row[iz]
                        local h = cell and cell.threatRing['Air'] or 0
                        if h > best then
                            best = h
                        end
                    end
                end
            end
            column[gz] = best
        end
        return best
    end
    return wideHeat, cellHeat, math.max(kx, kz)
end

-- Minaccia massima sul segmento a-b (campioni ogni ROUTE_SAMPLE_STEP, estremi compresi): ritorna (max, x, z del massimo).
local function SegmentMax(heat, a, b)
    local len = Dist(a, b)
    local steps = math.max(1, math.ceil(len / ROUTE_SAMPLE_STEP))
    local best, bx, bz = -1, a[1], a[3]
    for i = 0, steps do
        local f = i / steps
        local x = a[1] + (b[1] - a[1]) * f
        local z = a[3] + (b[3] - a[3]) * f
        local h = heat(x, z)
        if h > best then
            best = h
            bx = x
            bz = z
        end
    end
    return best, bx, bz
end

-- Minaccia massima e lunghezza della spezzata from -> wps[1] -> ... -> wps[n]. Ritorna (max, x, z, lunghezza).
local function PolylineMax(heat, from, wps)
    local prev = from
    local best, bx, bz, total = -1, from[1], from[3], 0
    for _, wp in wps do
        local m, x, z = SegmentMax(heat, prev, wp)
        if m > best then
            best = m
            bx = x
            bz = z
        end
        total = total + Dist(prev, wp)
        prev = wp
    end
    return best, bx, bz, total
end

-- Esposizione di un segmento: minaccia x distanza (campioni a meta' di ogni passo, cosi' due segmenti consecutivi non contano due volte il punto comune).
local function SegmentExposure(heat, a, b)
    local len = Dist(a, b)
    local steps = math.max(1, math.ceil(len / ROUTE_SAMPLE_STEP))
    local sum = 0
    for i = 1, steps do
        local f = (i - 0.5) / steps
        sum = sum + heat(a[1] + (b[1] - a[1]) * f, a[3] + (b[3] - a[3]) * f)
    end
    return sum * len / steps
end

-- Esposizione della spezzata from -> wps[1] -> ... -> wps[n].
local function PolylineExposure(heat, from, wps)
    local prev = from
    local total = 0
    for _, wp in wps do
        total = total + SegmentExposure(heat, prev, wp)
        prev = wp
    end
    return total
end

-- Lunghezza della spezzata wps[1] -> ... -> wps[n] (senza il tratto dalla partenza).
local function PolyLen(wps)
    local total = 0
    for i = 2, table.getn(wps) do
        total = total + Dist(wps[i - 1], wps[i])
    end
    return total
end

-- Sfoltisce i nodi: da ogni punto si salta al nodo piu' lontano raggiungibile in linea retta con TUTTI i campioni di minaccia sotto soglia (i nodi di Uveso
-- stanno a 28 l'uno dall'altro: senza questo una strada di 22 nodi sarebbe 22 comandi di movimento per trasporto). Ogni salto e' controllato, quindi la
-- strada sfoltita non e' mai piu' calda di quella intera (togliere i nodi a caso taglierebbe gli angoli dentro le celle calde). L'ultimo punto resta lo sbarco.
local function ThinWaypoints(heat, from, wps, thr)
    local out = {}
    local prev = from
    local i = 1
    local n = table.getn(wps)
    while i <= n do
        local j = i
        while j < n do
            local m = SegmentMax(heat, prev, wps[j + 1])
            if m > thr then
                break
            end
            j = j + 1
        end
        table.insert(out, wps[j])
        prev = wps[j]
        i = j + 1
    end
    return out
end

-- Sfoltimento di una strada NON sicura (E2-3c): qui la soglia non serve (l'arrivo e' quasi sempre caldo e il massimo della strada autorizzerebbe a tagliare
-- dritto attraverso un SAM). Un salto e' permesso solo se la linea retta non espone piu' del tratto che sostituisce: la strada sfoltita non e' mai
-- piu' esposta di quella intera.
local function ThinByExposure(heat, from, wps)
    local out = {}
    local prev = from
    local i = 1
    local n = table.getn(wps)
    while i <= n do
        local j = i
        local along = SegmentExposure(heat, prev, wps[i])
        while j < n do
            along = along + SegmentExposure(heat, wps[j], wps[j + 1])
            if SegmentExposure(heat, prev, wps[j + 1]) > along then
                break
            end
            j = j + 1
        end
        table.insert(out, wps[j])
        prev = wps[j]
        i = j + 1
    end
    return out
end

-- Punti di passaggio di una strada di Uveso: copie come tabelle {x, y, z}, l'ultimo e' sempre il punto di sbarco.
local function PathToWaypoints(path, landing)
    local wps = {}
    for _, p in path do
        table.insert(wps, { p[1], GetSurfaceHeight(p[1], p[3]), p[3] })
    end
    local n = table.getn(wps)
    if n == 0 or Dist(wps[n], landing) > 5 then
        table.insert(wps, landing)
    else
        wps[n] = landing
    end
    return wps
end

-- Ritorna (route, info). route = { kind = 'diretta'|'deviata'|'diretta-forzata'|'deviata-forzata', tipo, waypoints, lunghezza, max, cella, esposizione, soglia,
-- directMax, peso, forzata }: max = lettura allargata, cella = lettura della sola cella (la scala dei log fino al 21/12). Se nessuna strada e' sotto soglia:
-- la meno ESPOSTA (minaccia x distanza), a parita' la retta. Non si confronta il massimo: lo sbarco e' a 50-100 dalla base nemica, quindi il massimo e'
-- quasi sempre quello dell'arrivo, uguale per tutte. nil se mancano i dati (o con OWPlusAssaultRouteTryAnyway = false: regola di E2-3b).
function OWPlusAssaultFindRoute(aiBrain, fromPos, landing, transportCount)
    local F = Flags()
    local n = math.max(1, transportCount)
    local thr = (F.OWPlusAssaultRouteThreatPerTransport or ROUTE_THREAT_DEFAULT) * n
    local directLen = Dist(fromPos, landing)
    local info = { soglia = thr, diretta_lunghezza = directLen, alt = {} }
    if not aiBrain.Uveso then
        info.motivo = 'aiBrain.Uveso falso: il grafo Air Path Node di Uveso non e\' attivo per questa armata'
        return nil, info
    end
    local tm = import('/mods/AI-Uveso/lua/AI/AITargetManager.lua')
    if not tm.GetHeatMapForArmy(aiBrain:GetArmyIndex()) then
        info.motivo = 'mappa di calore di Uveso assente per questa armata'
        return nil, info
    end

    local heat, cellHeat, reachCells = MakeHeatReader(aiBrain, tm)
    info.celle = reachCells
    -- valori comuni a ogni strada scelta, sicura o forzata
    local function MakeRoute(kind, tipo, wps, len, max, peso)
        return { kind = kind, tipo = tipo, waypoints = wps, lunghezza = len, max = max, soglia = thr, directMax = info.diretta_max, peso = peso,
            cella = PolylineMax(cellHeat, fromPos, wps), esposizione = PolylineExposure(heat, fromPos, wps) }
    end
    local dmax, dx, dz = SegmentMax(heat, fromPos, landing)
    info.diretta_max = dmax
    info.diretta_caldo = math.floor(dx) .. ',' .. math.floor(dz)
    if dmax <= thr then
        return MakeRoute('diretta', 'diretta', { landing }, directLen, dmax), info
    end
    local tryAnyway = F.OWPlusAssaultRouteTryAnyway == true
    local best = nil
    if tryAnyway then
        best = MakeRoute('diretta-forzata', 'diretta forzata', { landing }, directLen, dmax)
        table.insert(info.alt, 'retta: esposizione=' .. math.floor(best.esposizione))
    end

    local AIAU = import('/lua/ai/aiattackutilities.lua')
    for _, w in ROUTE_WEIGHTS do
        local path, why = AIAU.PlatoonGenerateSafePathTo(aiBrain, 'Air', fromPos, landing, w, ROUTE_MAX_MARKER_DIST)
        if not path then
            table.insert(info.alt, 'peso ' .. w .. ': nessuna strada (' .. tostring(why) .. ')')
        else
            local allNodes = PathToWaypoints(path, landing)
            local wps = ThinWaypoints(heat, fromPos, allNodes, thr)
            local pmax, px, pz, plen = PolylineMax(heat, fromPos, wps)
            local desc = 'peso ' .. w .. ': minaccia max=' .. math.floor(pmax * 10) / 10 .. ' in (' .. math.floor(px) .. ',' .. math.floor(pz) .. ') lunghezza='
                .. math.floor(plen) .. ' (' .. math.floor(100 * plen / math.max(1, directLen)) .. '% della retta) punti=' .. table.getn(wps) .. '/' .. table.getn(allNodes) .. ' nodi'
            table.insert(info.alt, desc)
            if pmax <= thr and plen <= ROUTE_MAX_LENGTH_FACTOR * directLen then
                return MakeRoute('deviata', 'deviata (peso ' .. w .. ')', wps, plen, pmax, w), info
            end
            if tryAnyway then
                local fwps = ThinByExposure(heat, fromPos, allNodes)
                local fmax, _, _, flen = PolylineMax(heat, fromPos, fwps)
                local cand = MakeRoute('deviata-forzata', 'deviata (peso ' .. w .. ') forzata', fwps, flen, fmax, w)
                table.insert(info.alt, 'peso ' .. w .. ' forzata: esposizione=' .. math.floor(cand.esposizione) .. ' minaccia max=' .. math.floor(fmax * 10) / 10 .. ' lunghezza='
                    .. math.floor(flen) .. ' punti=' .. table.getn(fwps))
                -- a parita' di esposizione resta la prima (la retta, la piu' corta)
                if flen <= ROUTE_MAX_LENGTH_FACTOR * directLen and cand.esposizione < best.esposizione then
                    best = cand
                end
            end
        end
    end
    info.motivo = 'nessuna rotta sotto soglia'
    if best then
        best.forzata = true
        return best, info
    end
    return nil, info
end

-- ============================================================================
-- Marchi e statistiche
-- ============================================================================
local function ReleaseTransport(t)
    if t then
        t.OWPlusAssaultTrip = nil
        t.InUse = nil
    end
end

local function ReleaseAll(plan)
    for _, p in plan do
        ReleaseTransport(p.t)
    end
end

local function Record(aiBrain, result, loaded, landed, routeKind)
    local st = aiBrain.OWPlusAssaultStats
    if not st then
        st = { n = 0, caricate = 0, atterrate = 0, esiti = {}, rotte = {} }
        aiBrain.OWPlusAssaultStats = st
    end
    st.n = st.n + 1
    local rk = routeKind or 'sconosciuta'
    st.rotte[rk] = st.rotte[rk] or { n = 0, ok = 0 }
    st.rotte[rk].n = st.rotte[rk].n + 1
    if result == 'ok' then
        st.rotte[rk].ok = st.rotte[rk].ok + 1
    end
    st.caricate = st.caricate + loaded
    st.atterrate = st.atterrate + landed
    st.esiti[result] = (st.esiti[result] or 0) + 1
    if math.floor(st.n / SUMMARY_EVERY) * SUMMARY_EVERY == st.n then
        local txt = ''
        for k, v in st.esiti do
            txt = txt .. ' ' .. k .. '=' .. v
        end
        local rtxt = ''
        for k, v in st.rotte do
            rtxt = rtxt .. ' ' .. k .. '=' .. v.ok .. '/' .. v.n
        end
        LOG(TAG .. tostring(aiBrain.Nickname) .. ' riepilogo dopo ' .. st.n .. ' navette: esiti[' .. txt .. ' ] unita caricate=' .. st.caricate .. ' atterrate=' .. st.atterrate
            .. ' rotte ok/navette[' .. rtxt .. ' ]')
    end
end

-- Chiude la navetta: libera l'avamposto e segna ctx come finito (la guardia non interviene piu').
local function Finish(ctx)
    ctx.finished = true
    if ctx.aiBrain.OWPlusAssaultBusy then
        ctx.aiBrain.OWPlusAssaultBusy[ctx.key] = nil
    end
end

-- Plotone di attesa ("pool protetto") di un avamposto, UNICO punto da cui si legge o si crea (sorvegliante d'attacco in hook/lua/platoon.lua, RepoolLeftovers).
-- Sess.115: il motore distrugge un plotone rimasto senza unita', ma il riferimento restava nella tabella: il primo AssignUnitsToPlatoon successivo dava "Game
-- object has been destroyed" e uccideva il sorvegliante, quindi l'avamposto non attaccava piu' (OWTEST 23/12: 3 volte; 22/12: 4). create = true: se manca lo crea.
function OWPlusOutpostHoldPool(aiBrain, outpostKey, create)
    aiBrain.OWPlusOutpostAttackPool = aiBrain.OWPlusOutpostAttackPool or {}
    local pool = aiBrain.OWPlusOutpostAttackPool[outpostKey]
    if pool and not aiBrain:PlatoonExists(pool) then
        LOG('[OWPlus] Outpost (' .. tostring(outpostKey) .. '): OK, plotone di attesa distrutto dal motore (senza piu\' unita\'), tolto (' .. tostring(aiBrain.Nickname) .. ')')
        pool = nil
        aiBrain.OWPlusOutpostAttackPool[outpostKey] = nil
    end
    if not pool and create then
        pool = aiBrain:MakePlatoon('', '')
        aiBrain.OWPlusOutpostAttackPool[outpostKey] = pool
    end
    return pool
end

-- Unita' non a bordo e non atterrate (non caricate o scese davvero prima): tornano al pool protetto dell'avamposto, cosi' contano per il prossimo lancio.
local function RepoolLeftovers(ctx, leftovers, why)
    local alive = AliveList(leftovers)
    if table.getn(alive) == 0 then
        return
    end
    local aiBrain = ctx.aiBrain
    IssueClearCommands(alive)
    aiBrain:AssignUnitsToPlatoon(OWPlusOutpostHoldPool(aiBrain, ctx.key, true), alive, 'Unassigned', 'None')
    LOG(TAG .. tostring(aiBrain.Nickname) .. ' ' .. ctx.key .. ': ' .. table.getn(alive) .. ' unita ' .. (why or 'non salite sui trasporti') .. ', tornate al pool protetto')
end

-- ============================================================================
-- La navetta (thread proprio)
-- ============================================================================
local function CountAttached(units)
    local n = 0
    for _, u in units do
        if IsAttached(u) then
            n = n + 1
        end
    end
    return n
end

local function PlanUnits(plan)
    local out = {}
    for _, p in plan do
        for _, u in p.units do
            table.insert(out, u)
        end
    end
    return out
end

local function AliveTransports(plan)
    local out = {}
    for _, p in plan do
        if Alive(p.t) then
            table.insert(out, p.t)
        end
    end
    return out
end

-- Rientro dei trasporti (thread separato: la consegna del plotone non aspetta). Il marchio di viaggio si toglie all'arrivo o dopo RETURN_TIMEOUT.
local function ReturnTransports(ctx, flying)
    -- con una rotta deviata il rientro rifa' la stessa strada al contrario (i punti dal penultimo al primo), poi va alla base
    local wps = ctx.route and ctx.route.waypoints
    for _, p in flying do
        if Alive(p.t) then
            IssueClearCommands({ p.t })
            if wps and table.getn(wps) > 1 then
                for k = table.getn(wps) - 1, 1, -1 do
                    IssueMove({ p.t }, wps[k])
                end
            end
            IssueMove({ p.t }, p.home)
        end
    end
    local waited = 0
    while waited < RETURN_TIMEOUT do
        local allHome = true
        for _, p in flying do
            if Alive(p.t) then
                local pos = p.t:GetPosition()
                if not pos or Dist(pos, p.home) > HOME_DIST then
                    allHome = false
                end
            end
        end
        if allHome then
            break
        end
        WaitSeconds(POLL)
        waited = waited + POLL
    end
    local home, lost, cargo = 0, 0, 0
    for _, p in flying do
        if Alive(p.t) then
            home = home + 1
            if table.getn(p.t:GetCargo() or {}) > 0 then
                cargo = cargo + 1
            end
        else
            lost = lost + 1
        end
        ReleaseTransport(p.t)
    end
    LOG(TAG .. tostring(ctx.aiBrain.Nickname) .. ' ' .. ctx.key .. ': trasporti rientrati=' .. home .. ' persi=' .. lost .. ' con carico residuo=' .. cargo
        .. ' (rientro ' .. waited .. 's)')
end

-- Un trasporto morto in volo: dove, quanta minaccia c'era e quanti nemici aerei/antiaerei attorno all'ultima posizione nota (il 21/12 la prima
-- navetta e' morta con 10 unita' a 32 s dal via senza che nessun log dicesse perche').
local function LogTransportLoss(ctx, p, secs)
    local aiBrain = ctx.aiBrain
    local pos = p.lastPos
    local air, mobAir, aaStruct, dl, heatHere, wideHere = -1, -1, -1, -1, -1, -1
    local where = 'sconosciuta'
    if pos then
        -- minaccia 'Air' della mappa di calore di Uveso nell'ultima posizione nota: e' la scala della soglia della rotta (la riga di prima usa IMAP piu' unita' note)
        local okH, hv, wv = pcall(function()
            local tm = import('/mods/AI-Uveso/lua/AI/AITargetManager.lua')
            if aiBrain.Uveso and tm.GetHeatMapForArmy(aiBrain:GetArmyIndex()) then
                local wide, cell = MakeHeatReader(aiBrain, tm)
                return cell(pos[1], pos[3]), wide(pos[1], pos[3])
            end
            return -1, -1
        end)
        if okH then
            heatHere = hv
            wideHere = wv
        end
        air = ReadThreat(aiBrain, pos)
        mobAir = table.getn(aiBrain:GetUnitsAroundPoint(categories.MOBILE * categories.AIR, pos, 100, 'Enemy') or {})
        aaStruct = table.getn(aiBrain:GetUnitsAroundPoint(categories.STRUCTURE * categories.ANTIAIR, pos, 100, 'Enemy') or {})
        dl = math.floor(Dist(pos, ctx.landing))
        where = math.floor(pos[1]) .. ',' .. math.floor(pos[3])
    end
    LOG(TAG .. tostring(aiBrain.Nickname) .. ' ' .. ctx.key .. ': trasporto PERSO (' .. tostring(p.t.UnitId) .. ') dopo ' .. secs .. 's di volo, ultima posizione nota ('
        .. where .. '), distanza dal punto di sbarco=' .. dl .. ', minaccia aerea letta li=' .. tostring(air) .. ', minaccia mappa di calore li=' .. tostring(heatHere) .. ' (allargata=' .. tostring(wideHere) .. '), aerei nemici entro 100=' .. mobAir
        .. ', strutture antiaeree nemiche entro 100=' .. aaStruct .. ', unita a bordo perse=' .. table.getn(p.units) .. ' t=' .. math.floor(GetGameTimeSeconds()) .. 's')
end

local function CheckLosses(ctx, flying, secs)
    for _, p in flying do
        if Alive(p.t) then
            p.lastPos = p.t:GetPosition()
        elseif not p.lossLogged then
            p.lossLogged = true
            LogTransportLoss(ctx, p, secs)
        end
    end
end

-- Abbandono prima del volo: carico insufficiente. Scarica sul posto, libera i trasporti e lancia a piedi con tutte le unita' vive.
local function AbortOnFoot(ctx, why)
    local aiBrain = ctx.aiBrain
    local transports = AliveTransports(ctx.plan)
    for _, t in transports do
        if table.getn(t:GetCargo() or {}) > 0 then
            IssueClearCommands({ t })
            IssueTransportUnload({ t }, t:GetPosition())
        end
    end
    local waited = 0
    while waited < UNLOAD_TIMEOUT and CountAttached(ctx.units) > 0 do
        WaitSeconds(POLL)
        waited = waited + POLL
        Beat(ctx)
        if ctx.rescued then
            return
        end
    end
    ReleaseAll(ctx.plan)
    local alive = AliveList(ctx.units)
    IssueClearCommands(alive)
    LOG(TAG .. tostring(aiBrain.Nickname) .. ' ' .. ctx.key .. ': navetta ABORTITA (' .. why .. '), lancio a piedi con ' .. table.getn(alive) .. ' unita')
    Record(aiBrain, 'abortita', ctx.loaded or 0, 0, ctx.route and ctx.route.kind)
    Finish(ctx)
    if table.getn(alive) > 0 then
        ctx.launchFn(alive, 'a piedi dopo navetta abortita (' .. why .. ')')
    end
end

-- Un ordine di carico: di gruppo, e se il motore lo rifiuta un'unita' alla volta. Ritorna le unita' accettate.
-- Il motore RIFIUTA l'intero ordine (e uccide il thread) se una sola unita' e' gia' agganciata a qualcosa ("One or more units are already attached to
-- something", partita A del 21/12). IssueTransportLoad non cede: il pcall e' sicuro anche nel Lua 5.0 di FAF. Rifiutato il gruppo, resta a terra solo
-- l'unita' agganciata e non tutto il carico del trasporto (E2-3c).
local function OrderTransportLoad(ctx, p, us)
    local who = TAG .. tostring(ctx.aiBrain.Nickname) .. ' ' .. ctx.key
    p.lastOrder = GetGameTimeSeconds()
    local okLoad, errLoad = pcall(IssueTransportLoad, us, p.t)
    if okLoad then
        return us
    end
    LOG(who .. ': IssueTransportLoad RIFIUTATO dal motore (' .. tostring(errLoad) .. ') per il trasporto ' .. tostring(p.t.UnitId)
        .. ' con ' .. table.getn(us) .. ' unita: riprovo una alla volta')
    local accepted = {}
    for _, u in us do
        local okOne, errOne = pcall(IssueTransportLoad, { u }, p.t)
        if okOne then
            table.insert(accepted, u)
        else
            LOG(who .. ': unita ' .. tostring(u.UnitId) .. ' rifiutata anche da sola, resta a terra (' .. tostring(errOne) .. ')')
        end
    end
    LOG(who .. ': carico per unita sul trasporto ' .. tostring(p.t.UnitId) .. ': accettate ' .. table.getn(accepted) .. '/' .. table.getn(us))
    return accepted
end

-- Ripresa del carico (OWTEST 1 del 22/12: 7 carichi su 9 alla scadenza, 3 navette abortite). Il motore interrompe il carico senza avvisare: FAF lo sa e ripete
-- l'ordine alle unita' rimaste (WatchUnitLoading, Transportutilities.lua:1767), noi lo davamo una volta sola. Un trasporto che non si muove e non e' in
-- 'TransportLoading' con unita' ancora a terra e' fermo: si ripete l'ordine. Niente Warp (FAF teletrasporta l'unita' al secondo tentativo): si vedrebbe.
local function ResumeLoad(ctx)
    for _, p in ctx.plan do
        if Alive(p.t) and not p.t:IsUnitState('Moving') and not p.t:IsUnitState('TransportLoading')
            and (p.reloads or 0) < RELOAD_MAX and GetGameTimeSeconds() - (p.lastOrder or 0) >= RELOAD_WAIT then
            -- TransportHasSpaceFor a volte risponde no anche a trasporto vuoto (nota di FAF): gli si crede solo se ha gia' un carico
            local empty = table.getn(p.t:GetCargo() or {}) == 0
            local missing = {}
            for _, u in p.units do
                if Alive(u) and not IsAttached(u) and (empty or p.t:TransportHasSpaceFor(u)) then
                    table.insert(missing, u)
                end
            end
            if table.getn(missing) > 0 then
                p.reloads = (p.reloads or 0) + 1
                IssueClearCommands(missing)
                IssueClearCommands({ p.t })
                OrderTransportLoad(ctx, p, missing)
                Diag(tostring(ctx.aiBrain.Nickname) .. ' ' .. ctx.key .. ': carico ripreso (' .. p.reloads .. ') sul trasporto ' .. tostring(p.t.UnitId) .. ', mancano '
                    .. table.getn(missing) .. ' unita su ' .. table.getn(p.units))
            end
        end
    end
end

-- Perche' il carico non e' completo alla fine dell'attesa: per ogni trasporto lo stato, le riprese e le unita' rimaste a terra.
local function LogUnboarded(ctx)
    for _, p in ctx.plan do
        local dead, waiting, stray, far = 0, 0, 0, 0
        for _, u in p.units do
            if not Alive(u) then
                dead = dead + 1
            elseif not IsAttached(u) then
                if u:IsUnitState('WaitingForTransport') then
                    waiting = waiting + 1
                else
                    stray = stray + 1
                end
                if Alive(p.t) then
                    far = math.max(far, Dist(u:GetPosition(), p.t:GetPosition()))
                end
            end
        end
        if dead + waiting + stray > 0 then
            local state = 'morto'
            if Alive(p.t) then
                state = (p.t:IsUnitState('TransportLoading') and 'in carico') or (p.t:IsUnitState('Moving') and 'in movimento') or 'fermo'
            end
            Diag(tostring(ctx.aiBrain.Nickname) .. ' ' .. ctx.key .. ': carico incompleto sul trasporto ' .. tostring(p.t.UnitId) .. ' (' .. state .. ', riprese=' .. (p.reloads or 0)
                .. '): unita morte=' .. dead .. ' in attesa=' .. waiting .. ' senza ordine=' .. stray .. ' distanza massima=' .. math.floor(far) .. ' su ' .. table.getn(p.units))
        end
    end
end

-- Ordini di carico (E2-3c: funzione a parte, RunShuttle era a 32 upvalue, il massimo del Lua 5.0 di FA). Lascia in p.units solo le unita' accettate dal motore.
-- Ritorna (attesa massima del carico in s, distanza del trasporto piu' lontano).
local function OrderLoad(ctx)
    local plan = ctx.plan
    -- E2-3c: un trasporto preso da un altro avamposto puo' stare a 500 (un T1 ci mette ~47 s): l'attesa parte dal suo tempo di arrivo, altrimenti i 60 s
    -- fissi farebbero fallire il carico di quasi ogni prestito lontano.
    local farthest, approach = 0, 0
    for _, p in plan do
        local pos = Alive(p.t) and p.t:GetPosition()
        if pos then
            local d = Dist(pos, ctx.outpostPos)
            farthest = math.max(farthest, d)
            approach = math.max(approach, d / (SpeedOf(p.t) or DEFAULT_SPEED))
        end
    end
    local loadTimeout = LOAD_TIMEOUT + math.ceil(approach)
    for _, p in plan do
        local us = AliveList(p.units)
        IssueClearCommands(us)
        IssueClearCommands({ p.t })
        p.units = OrderTransportLoad(ctx, p, us)
    end
    return loadTimeout, farthest
end

-- Attesa del carico con le riprese. Ritorna i secondi attesi.
local function WaitLoad(ctx, loadTimeout)
    local plan = ctx.plan
    Beat(ctx)
    local waited = 0
    while waited < loadTimeout do
        local units = PlanUnits(plan)
        local alivePlanned = table.getn(AliveList(units))
        if alivePlanned == 0 or CountAttached(units) >= alivePlanned or table.getn(AliveTransports(plan)) == 0 then
            break
        end
        WaitSeconds(POLL)
        waited = waited + POLL
        Beat(ctx)
        if ctx.rescued then
            return waited
        end
        ResumeLoad(ctx)
    end
    LogUnboarded(ctx)
    return waited
end

-- Distanza della rotta (dal trasporto piu' lontano) e velocita' del trasporto piu' lento.
local function MeasureFlight(flyers, wps)
    local restLen = PolyLen(wps)
    local dist, speed = 0, nil
    for _, t in flyers do
        local pos = t:GetPosition()
        if pos then
            -- lunghezza della rotta dalla posizione di ciascun trasporto: fino al primo punto, poi la spezzata fino allo sbarco
            dist = math.max(dist, Dist(pos, wps[1]) + restLen)
        end
        local sp = SpeedOf(t)
        if sp and (not speed or sp < speed) then
            speed = sp
        end
    end
    speed = speed or DEFAULT_SPEED
    return dist, speed
end

local function RunShuttle(ctx)
    local aiBrain = ctx.aiBrain
    local nick = tostring(aiBrain.Nickname)
    local plan = ctx.plan
    local t0 = GetGameTimeSeconds()
    local planned = table.getn(AliveList(PlanUnits(plan)))
    LOG(TAG .. nick .. ' ' .. ctx.key .. ': navetta avviata, ' .. planned .. ' unita pianificate su ' .. table.getn(plan) .. ' trasporti')

    -- 1. carico
    local loadTimeout, farthest = OrderLoad(ctx)
    planned = table.getn(AliveList(PlanUnits(plan)))
    local waited = WaitLoad(ctx, loadTimeout)
    if ctx.rescued then
        return
    end
    local loaded = CountAttached(PlanUnits(plan))
    ctx.loaded = loaded
    local notBoarded = {}
    for _, u in ctx.units do
        if Alive(u) and not IsAttached(u) then
            table.insert(notBoarded, u)
        end
    end
    LOG(TAG .. nick .. ' ' .. ctx.key .. ': carico ' .. loaded .. '/' .. planned .. ' in ' .. waited .. 's (non salite=' .. table.getn(notBoarded) .. ') attesa massima=' .. loadTimeout
        .. 's trasporto piu lontano=' .. math.floor(farthest))
    if loaded == 0 or loaded < math.ceil(planned * MIN_LOAD_FRACTION) then
        AbortOnFoot(ctx, 'carico-insufficiente ' .. loaded .. '/' .. planned)
        return
    end
    -- chi non e' salito resta all'avamposto per il prossimo lancio
    local boardedUnits = {}
    for _, u in PlanUnits(plan) do
        if IsAttached(u) then
            table.insert(boardedUnits, u)
        end
    end
    ctx.boarded = boardedUnits
    RepoolLeftovers(ctx, notBoarded)

    -- 2. volo
    local flying = {}
    for _, p in plan do
        if Alive(p.t) and CountAttached(p.units) > 0 then
            table.insert(flying, p)
        else
            ReleaseTransport(p.t)
        end
    end
    local flyers = AliveTransports(flying)
    for _, p in flying do
        if Alive(p.t) then
            p.lastPos = p.t:GetPosition()
        end
    end
    -- distanza e velocita' si misurano PRIMA del comando: dopo, un trasporto che parte (o salta) subito falserebbe il tempo teorico
    local wps = ctx.route.waypoints
    local dist, speed = MeasureFlight(flyers, wps)
    local theory = dist / speed
    local flyTimeout = dist / (speed * FLIGHT_SPEED_FACTOR) + FLIGHT_MARGIN
    ctx.flightTheory = theory
    -- la guardia aspetta fino alla scadenza: se il volo previsto e' piu' lungo (mappe grandi) la scadenza si allunga, mai una guardia
    -- che scarica le unita' a mezz'aria durante un volo regolare
    local needed = GetGameTimeSeconds() + flyTimeout + UNLOAD_TIMEOUT + UNLOAD_RETRY_TIMEOUT + DEADLINE_MARGIN
    if needed > ctx.deadline then
        ctx.deadline = needed
        aiBrain.OWPlusAssaultBusy[ctx.key] = needed
        LOG(TAG .. nick .. ' ' .. ctx.key .. ': scadenza della guardia estesa a ' .. math.floor(needed - t0) .. 's dalla partenza (volo lungo)')
    end
    IssueClearCommands(flyers)
    for _, wp in wps do
        IssueMove(flyers, wp)
    end
    LOG(TAG .. nick .. ' ' .. ctx.key .. ': volo verso (' .. math.floor(ctx.landing[1]) .. ',' .. math.floor(ctx.landing[3]) .. ') rotta=' .. ctx.route.tipo .. ' punti=' .. table.getn(wps)
        .. ' distanza=' .. math.floor(dist)
        .. ' velocita=' .. speed .. ' tempo teorico=' .. math.floor(theory) .. 's timeout=' .. math.floor(flyTimeout) .. 's trasporti=' .. table.getn(flyers))
    local flyWaited = 0
    local arrived = false
    while flyWaited < flyTimeout do
        CheckLosses(ctx, flying, flyWaited)
        local alive = AliveTransports(flying)
        if table.getn(alive) == 0 then
            break
        end
        local all = true
        for _, t in alive do
            local pos = t:GetPosition()
            if not pos or Dist(pos, ctx.landing) > ARRIVAL_DIST then
                all = false
            end
        end
        if all then
            arrived = true
            break
        end
        WaitSeconds(POLL)
        flyWaited = flyWaited + POLL
        Beat(ctx)
        if ctx.rescued then
            return
        end
    end
    CheckLosses(ctx, flying, flyWaited)
    local survivors = AliveTransports(flying)
    Diag(nick .. ' ' .. ctx.key .. ': volo finito dopo ' .. flyWaited .. 's arrivati=' .. tostring(arrived) .. ' trasporti vivi=' .. table.getn(survivors) .. '/' .. table.getn(flying))

    -- 3. sbarco
    if table.getn(survivors) > 0 then
        IssueTransportUnload(survivors, ctx.landing)
        local uw = 0
        while uw < UNLOAD_TIMEOUT and CountAttached(boardedUnits) > 0 do
            WaitSeconds(POLL)
            uw = uw + POLL
            Beat(ctx)
            if ctx.rescued then
                return
            end
        end
        if CountAttached(boardedUnits) > 0 then
            Diag(nick .. ' ' .. ctx.key .. ': sbarco incompleto dopo ' .. uw .. 's (' .. CountAttached(boardedUnits) .. ' ancora a bordo), secondo comando')
            IssueTransportUnload(AliveTransports(flying), ctx.landing)
            local rw = 0
            while rw < UNLOAD_RETRY_TIMEOUT and CountAttached(boardedUnits) > 0 do
                WaitSeconds(POLL)
                rw = rw + POLL
                Beat(ctx)
                if ctx.rescued then
                    return
                end
            end
        end
    end

    -- 4. misura: unita' a terra (atterrate) e unita' ancora a bordo o morte
    local landedNear, landedAny, stuck, dead = 0, 0, 0, 0
    local handoff = {}
    for _, u in boardedUnits do
        if not Alive(u) then
            dead = dead + 1
        elseif IsAttached(u) then
            stuck = stuck + 1
        else
            landedAny = landedAny + 1
            table.insert(handoff, u)
            local pos = u:GetPosition()
            if pos and Dist(pos, ctx.landing) <= LAND_RADIUS then
                landedNear = landedNear + 1
            end
        end
    end
    local suspect = (flyWaited < theory * SUSPECT_FLIGHT_FRACTION - POLL)
    local result
    if landedAny == 0 then
        result = 'fallito'
    elseif suspect then
        result = 'sospetto'
    elseif landedNear >= math.ceil(loaded * OK_LANDED_FRACTION) then
        result = 'ok'
    else
        result = 'parziale'
    end
    local info = ctx.info or {}
    LOG(TAG .. nick .. ' ' .. ctx.key .. ': navetta ' .. (result == 'ok' and 'OK' or 'ESITO') .. ' ' .. result .. ' motivo=' .. tostring(ctx.reason)
        .. ' carico=' .. loaded .. '/' .. planned .. ' atterrate vicino=' .. landedNear .. ' ovunque=' .. landedAny .. ' a bordo=' .. stuck .. ' morte=' .. dead
        .. ' volo=' .. flyWaited .. 's teorico=' .. math.floor(theory) .. 's durata=' .. math.floor(GetGameTimeSeconds() - t0) .. 's trasporti=' .. table.getn(plan)
        .. ' (propri=' .. ctx.ownCount .. ' presi=' .. ctx.borrowedCount .. ' altri avamposti=' .. ctx.sharedCount .. ') sbarco: anello=' .. tostring(info.ring) .. ' minaccia aerea=' .. tostring(info.air)
        .. ' superficie=' .. tostring(info.surf) .. ' soglia=' .. tostring(info.thr and math.floor(info.thr)) .. ' tentativo=' .. tostring(info.try)
        .. (info.forced and ' FORZATO' or '') .. ' obiettivo=' .. tostring(ctx.objective.tipo) .. ' t=' .. math.floor(GetGameTimeSeconds()) .. 's')
    Record(aiBrain, result, loaded, landedNear, ctx.route and ctx.route.kind)

    -- 5. rientro dei trasporti e consegna del plotone (il rientro gira da solo)
    ForkThread(ReturnTransports, ctx, flying)
    Finish(ctx)
    if table.getn(handoff) > 0 then
        ctx.launchFn(handoff, 'dopo sbarco (' .. result .. ', ' .. landedNear .. '/' .. loaded .. ' vicino al punto)')
    else
        LOG(TAG .. nick .. ' ' .. ctx.key .. ': nessuna unita a terra dopo lo sbarco, niente da lanciare')
    end
end

-- Guardia: se il thread della navetta e' morto per un errore (o appeso), libera trasporti e avamposto e lancia a piedi quel che e' a terra.
local function Watchdog(ctx)
    -- Scatta in due casi: nessun segnale di vita dal thread da HEARTBEAT_TIMEOUT s (thread morto per un errore: il 21/12 sette navette su otto
    -- morirono al primo comando e la sola scadenza le avrebbe liberate dopo 480 s), oppure scadenza superata.
    while not ctx.finished and GetGameTimeSeconds() < ctx.deadline and GetGameTimeSeconds() - ctx.beat < HEARTBEAT_TIMEOUT do
        WaitSeconds(POLL * 5)
    end
    if ctx.finished then
        return
    end
    ctx.rescued = true
    local aiBrain = ctx.aiBrain
    local silent = GetGameTimeSeconds() - ctx.beat
    LOG(TAG .. tostring(aiBrain.Nickname) .. ' ' .. ctx.key .. ': GUARDIA: la navetta non ha finito (' .. math.floor(GetGameTimeSeconds() - ctx.startedAt) .. 's dal via, nessun segnale dal thread da '
        .. math.floor(silent) .. 's, scadenza=' .. math.floor(ctx.deadline - ctx.startedAt) .. 's: thread morto o appeso), libero trasporti e lancio a piedi')
    for _, t in AliveTransports(ctx.plan) do
        if table.getn(t:GetCargo() or {}) > 0 then
            IssueClearCommands({ t })
            IssueTransportUnload({ t }, t:GetPosition())
        end
    end
    WaitSeconds(15)
    ReleaseAll(ctx.plan)
    local onGround = {}
    for _, u in ctx.units do
        if Alive(u) and not IsAttached(u) then
            table.insert(onGround, u)
        end
    end
    IssueClearCommands(onGround)
    Record(aiBrain, 'guardia', ctx.loaded or 0, 0, ctx.route and ctx.route.kind)
    Finish(ctx)
    if table.getn(onGround) > 0 then
        ctx.launchFn(onGround, 'a piedi dopo guardia')
    end
end

-- ============================================================================
-- Ingresso: chiamata dal watcher d'attacco (hook/lua/platoon.lua) quando il pool protetto raggiunge la soglia.
-- Ritorna true se la navetta e' partita (le unita' sono ora sue e launchFn(unita', come) le lancera' dopo lo sbarco), false = lancio a piedi.
-- ============================================================================
function OWPlusAssaultTryLaunch(aiBrain, outpostKey, outpostPos, units, launchFn)
    local F = Flags()
    if F.OWPlusAssaultTransportDisabled or not outpostPos or not units or not launchFn then
        return false
    end
    local nick = tostring(aiBrain.Nickname)
    local now = GetGameTimeSeconds()
    -- Misurato il 21/12 (partita A): IssueTransportLoad rifiuta l'intero ordine ("One or more units are already attached to something") se una
    -- sola unita' e' ancora agganciata. Il lancio parte nello stesso giro della reclamazione dell'ultima unita', che puo' essere ancora
    -- sull'uscita della fabbrica: quelle unita' non entrano nella navetta e tornano al pool protetto (RepoolLeftovers, dopo l'impegno).
    local alive, attachedNow = {}, {}
    for _, u in AliveList(units) do
        if IsAttached(u) then
            table.insert(attachedNow, u)
        else
            table.insert(alive, u)
        end
    end
    local n = table.getn(alive)
    if n == 0 then
        return false
    end
    aiBrain.OWPlusAssaultBusy = aiBrain.OWPlusAssaultBusy or {}

    -- una navetta per avamposto alla volta
    -- OWPlusAssaultBusy[chiave] = istante di scadenza della navetta in corso (la guardia e il calcolo del volo lo spostano); passato = libero
    local busyUntil = aiBrain.OWPlusAssaultBusy[outpostKey]
    if busyUntil and now < busyUntil then
        Diag(nick .. ' ' .. outpostKey .. ': a piedi (navetta di questo avamposto ancora in corso)')
        return false
    end

    -- perche' volare: senza percorso via terra (E1) o quota tattica
    local LR = import('/mods/AI-Uveso-child/lua/AI/OWPlusLandReach.lua')
    local verdict = LR.OWPlusLandReachVerdict(aiBrain, outpostKey)
    local forced = F.OWPlusAssaultForceNoPath == true
    local noPath = forced or verdict == 'None' or verdict == 'Amphibious'
    local reason
    local minCapacity
    if noPath then
        reason = 'senza-percorso (verdetto=' .. tostring(verdict) .. (forced and ', forzato per prova' or '') .. ')'
        minCapacity = MIN_CAPACITY_NOPATH
    else
        -- Sess.115 (decisione dell'utente, 23/12): fino a OWPlusAssaultMaxShuttles navette insieme per armata (prima una sola: 127 lanci a piedi su 173 per
        -- questo motivo). Contano solo quelle con la scadenza non passata. Si conta e basta: l'ordine della tabella non influisce sulla decisione.
        local maxShuttles = F.OWPlusAssaultMaxShuttles or 1
        local flying = 0
        for _, t in aiBrain.OWPlusAssaultBusy do
            if t and now < t then
                flying = flying + 1
            end
        end
        if flying >= maxShuttles then
            Diag(nick .. ' ' .. outpostKey .. ': a piedi (quota tattica: navette in volo ' .. flying .. ' su ' .. maxShuttles .. ' per armata)')
            return false
        end
        local percent = F.OWPlusAssaultTacticalPercent or 0
        local roll = Random(1, 100)
        if roll > percent then
            Diag(nick .. ' ' .. outpostKey .. ': a piedi (quota tattica non estratta: ' .. roll .. ' > ' .. percent .. ', verdetto=' .. tostring(verdict) .. ')')
            return false
        end
        reason = 'quota-tattica (' .. roll .. '<=' .. percent .. ', verdetto=' .. tostring(verdict) .. ')'
        minCapacity = MIN_CAPACITY_TACTICAL
    end

    -- trasporti e capacita'
    local plan, placed, total, ownCount, borrowedCount, left, sharedCount = GatherTransports(aiBrain, outpostKey, outpostPos, alive)
    if placed == 0 or placed < math.ceil(total * minCapacity) then
        Diag(nick .. ' ' .. outpostKey .. ': a piedi (capacita insufficiente: ' .. placed .. '/' .. total .. ' unita entrano, minimo ' .. math.ceil(total * minCapacity)
            .. ', trasporti propri=' .. ownCount .. ' presi=' .. borrowedCount .. ' altri avamposti=' .. sharedCount .. ', motivo del volo=' .. reason .. ')')
        return false
    end

    -- obiettivo e punto di sbarco
    local objective = OWPlusAssaultChooseObjective(aiBrain, outpostKey)
    if not objective then
        Diag(nick .. ' ' .. outpostKey .. ': a piedi (nemico corrente non disponibile)')
        return false
    end
    local landing, info = OWPlusAssaultFindLanding(aiBrain, objective.pos, table.getn(plan), outpostPos)
    if not landing then
        LOG(TAG .. nick .. ' ' .. outpostKey .. ': a piedi (nessun punto di sbarco valido attorno al bersaglio: scartati mappa=' .. info.scartati.mappa
            .. ' acqua=' .. info.scartati.acqua .. ' percorso=' .. info.scartati.percorso .. ')')
        return false
    end

    -- rotta (E2-3b, E2-3c): sotto soglia se c'e', altrimenti la meno esposta (forzata); a piedi solo senza dati o per un errore (nessun marchio, nessun effetto)
    local route, rinfo
    local routeMs = 0
    if F.OWPlusAssaultRouteCheckDisabled then
        route = { kind = 'non-controllata', tipo = 'diretta non controllata (flag)', waypoints = { landing }, lunghezza = Dist(outpostPos, landing), max = -1, soglia = -1, directMax = -1, cella = -1, esposizione = -1 }
        rinfo = { alt = {} }
    else
        -- il tempo si legge SOLO per il log (la simulazione e' deterministica: una decisione che dipendesse da un orologio causerebbe desync)
        local tRoute0 = GetSystemTimeSecondsOnlyForProfileUse()
        local okRoute, r1, r2 = pcall(OWPlusAssaultFindRoute, aiBrain, outpostPos, landing, table.getn(plan))
        routeMs = math.floor((GetSystemTimeSecondsOnlyForProfileUse() - tRoute0) * 1000)
        if not okRoute then
            LOG(TAG .. nick .. ' ' .. outpostKey .. ': a piedi (ERRORE nel calcolo della rotta: ' .. tostring(r1) .. ')')
            return false
        end
        route, rinfo = r1, r2
        if not route then
            LOG(TAG .. nick .. ' ' .. outpostKey .. ': a piedi (nessuna rotta sicura: ' .. tostring(rinfo.motivo) .. ', soglia=' .. tostring(rinfo.soglia)
                .. ', retta max=' .. tostring(rinfo.diretta_max and math.floor(rinfo.diretta_max * 10) / 10) .. ' in (' .. tostring(rinfo.diretta_caldo) .. ') lunghezza=' .. tostring(rinfo.diretta_lunghezza and math.floor(rinfo.diretta_lunghezza))
                .. (table.getn(rinfo.alt) > 0 and (' | ' .. table.concat(rinfo.alt, ' | ')) or '') .. ' | motivo del volo=' .. reason .. ' | calcolo rotta=' .. routeMs .. 'ms)')
            return false
        end
        if route.forzata then
            LOG(TAG .. nick .. ' ' .. outpostKey .. ': nessuna rotta sotto soglia, si vola lo stesso (FORZATA): scelta ' .. route.tipo .. ' esposizione=' .. math.floor(route.esposizione)
                .. ' minaccia max=' .. math.floor(route.max * 10) / 10 .. ' soglia=' .. route.soglia .. ' oltre la soglia di=' .. math.floor((route.max - route.soglia) * 10) / 10)
        end
    end

    -- impegno: da qui le unita' e i trasporti sono della navetta (nessuna cessione fra qui e il fork)
    local classes = { 0, 0, 0 }
    for _, u in alive do
        local c = ClassOf(u)
        if c >= 1 and c <= 3 then
            classes[c] = classes[c] + 1
        end
    end
    -- il log si scrive PRIMA dell'impegno: dopo restano solo istruzioni minime (un errore a meta' impegno lascerebbe le unita' sia alla navetta
    -- sia al lancio a piedi del watcher, che chiama questa funzione dentro un pcall)
    local together = 1      -- questa piu' quelle gia' in corso (solo per il log)
    for _, t in aiBrain.OWPlusAssaultBusy do
        if t and now < t then
            together = together + 1
        end
    end
    LOG(TAG .. nick .. ' ' .. outpostKey .. ': VOLO motivo=' .. reason .. ' navette insieme=' .. together .. ' unita=' .. n .. ' (classi 1/2/3=' .. classes[1] .. '/' .. classes[2] .. '/' .. classes[3]
        .. ', non entrano=' .. table.getn(left) .. ', ancora agganciate=' .. table.getn(attachedNow) .. ') trasporti=' .. table.getn(plan) .. ' (propri=' .. ownCount .. ' presi=' .. borrowedCount .. ' altri avamposti=' .. sharedCount .. ') capacita=' .. placed .. '/' .. total
        .. ' obiettivo=' .. objective.tipo .. ' bersaglio=(' .. math.floor(objective.pos[1]) .. ',' .. math.floor(objective.pos[3]) .. ')'
        .. ' sbarco=(' .. math.floor(landing[1]) .. ',' .. math.floor(landing[3]) .. ') anello=' .. tostring(info.ring) .. ' minaccia aerea=' .. tostring(info.air)
        .. ' superficie=' .. tostring(info.surf) .. ' soglia=' .. tostring(math.floor(info.thr or 0)) .. ' tentativo=' .. tostring(info.try)
        .. (info.forced and ' FORZATO (nessun punto sotto soglia)' or '') .. ' candidati=' .. info.candidati
        .. ' scartati(mappa/acqua/percorso)=' .. info.scartati.mappa .. '/' .. info.scartati.acqua .. '/' .. info.scartati.percorso
        .. ' rotta=' .. route.tipo .. ' minaccia max=' .. tostring(math.floor(route.max * 10) / 10) .. ' soglia=' .. tostring(route.soglia) .. ' lunghezza=' .. math.floor(route.lunghezza)
        .. ' retta max=' .. tostring(math.floor(route.directMax * 10) / 10) .. ' punti=' .. table.getn(route.waypoints) .. ' calcolo rotta=' .. routeMs .. 'ms'
        .. ' lettura a cella max=' .. tostring(math.floor(route.cella * 10) / 10) .. ' esposizione=' .. math.floor(route.esposizione) .. ' celle di portata=' .. tostring(rinfo.celle)
        .. (table.getn(rinfo.alt) > 0 and (' [' .. table.concat(rinfo.alt, ' | ') .. ']') or ''))
    local deadline = now + SHUTTLE_MAX
    aiBrain.OWPlusAssaultBusy[outpostKey] = deadline
    local shuttlePlat = aiBrain:MakePlatoon('', '')
    aiBrain:AssignUnitsToPlatoon(shuttlePlat, alive, 'Unassigned', 'None')
    local mainPos = nil
    local mx, mz = aiBrain:GetArmyStartPos()
    if mx and mz then
        mainPos = { mx, GetSurfaceHeight(mx, mz), mz }
    end
    for _, p in plan do
        p.t.OWPlusAssaultTrip = now
        p.t.InUse = true
        -- un trasporto di un altro avamposto torna dove e' stato preso (E2-3c): a MAIN potrebbe finire fuori portata per tutti gli avamposti
        local from = p.shared and p.t:GetPosition()
        p.home = (p.owner and outpostPos) or (from and { from[1], from[2], from[3] }) or mainPos or outpostPos
    end
    local ctx = {
        aiBrain = aiBrain, key = outpostKey, outpostPos = outpostPos, plan = plan, units = alive, launchFn = launchFn,
        landing = landing, info = info, route = route, reason = reason, objective = objective, ownCount = ownCount, borrowedCount = borrowedCount, sharedCount = sharedCount,
        finished = false, rescued = false, shuttlePlat = shuttlePlat, deadline = deadline, startedAt = now, beat = now,
    }
    RepoolLeftovers(ctx, attachedNow, 'ancora agganciate alla fabbrica o a un trasporto')
    ForkThread(RunShuttle, ctx)
    ForkThread(Watchdog, ctx)
    return true
end

-- ============================================================================
-- Flotta d'assalto per avamposto
-- ============================================================================
-- Condizione dei builder 'OWPlus Outpost Assault Transport': serve un altro trasporto per questo avamposto se ci sono gia' unita' in attesa
-- (almeno meta' della soglia di lancio), i posti medi dei suoi trasporti non bastano per la soglia e il tetto per armata non e' raggiunto.
-- I dati (unita' in attesa e soglia corrente) li pubblica il watcher d'attacco in aiBrain.OWPlusOutpostHeld[chiave].
function OWPlusAssaultFleetNeeded(aiBrain, locationType)
    if Flags().OWPlusAssaultTransportDisabled then
        return false
    end
    local info = aiBrain.OWPlusOutpostHeld and aiBrain.OWPlusOutpostHeld[locationType]
    if not info then
        return false
    end
    local mediumSlots, marked = 0, 0
    for _, t in aiBrain:GetListOfUnits(TRANSPORT_CAT, false, true) or {} do
        if not t.Dead and t.OWPlusAssaultOwner then
            marked = marked + 1
            if t.OWPlusAssaultOwner == locationType then
                local _, m = SlotsOf(t)
                mediumSlots = mediumSlots + m
            end
        end
    end
    local needed = info.held >= math.ceil(info.threshold / 2) and mediumSlots < info.threshold and marked < FLEET_MAX
    aiBrain.OWPlusAssaultNeedLog = aiBrain.OWPlusAssaultNeedLog or {}
    local last = aiBrain.OWPlusAssaultNeedLog[locationType]
    local now = GetGameTimeSeconds()
    if needed and (not last or now - last >= 30) then
        aiBrain.OWPlusAssaultNeedLog[locationType] = now
        Diag(tostring(aiBrain.Nickname) .. ' ' .. tostring(locationType) .. ': serve un trasporto d\'assalto (in attesa=' .. info.held .. ' soglia=' .. info.threshold
            .. ' posti medi=' .. mediumSlots .. ' marcati in armata=' .. marked .. '/' .. FLEET_MAX .. ')')
    end
    return needed
end

-- Un trasporto prodotto dalla fabbrica di un avamposto resta marcato col suo avamposto (hook FactoryFinishBuilding); qui, ogni 2 s dal
-- watcher d'attacco, esce da ArmyPool e va in un plotone senza AI (stesso pattern di D3): nessun Former o strada nativa lo puo' prendere.
function OWPlusAssaultPoolNewTransports(aiBrain, outpostKey)
    for _, t in aiBrain:GetListOfUnits(TRANSPORT_CAT, false, true) or {} do
        if not t.Dead and t.OWPlusAssaultOwner == outpostKey and not t.OWPlusAssaultPooled then
            if not aiBrain.OWPlusAssaultTransportPlat or not aiBrain:PlatoonExists(aiBrain.OWPlusAssaultTransportPlat) then
                aiBrain.OWPlusAssaultTransportPlat = aiBrain:MakePlatoon('', '')
            end
            aiBrain:AssignUnitsToPlatoon(aiBrain.OWPlusAssaultTransportPlat, { t }, 'Unassigned', 'None')
            t.OWPlusAssaultPooled = true
            LOG(TAG .. tostring(aiBrain.Nickname) .. ' ' .. tostring(outpostKey) .. ': trasporto d\'assalto (' .. tostring(t.UnitId) .. ') nel plotone protetto')
        end
    end
end

LOG(TAG .. 'OWPlusAssaultTransport.lua: OK, modulo caricato (anelli ' .. RING_RADII[1] .. '/' .. RING_RADII[2] .. '/' .. RING_RADII[3] .. ', tetto flotta ' .. FLEET_MAX
    .. ', riserva claim ' .. CLAIM_RESERVE .. ')')
