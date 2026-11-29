-- OWPlusNavalCatalog.lua
--
-- Sess.102 (decisioni utente 2026-10-15/16, approccio A): navale di Overwhelm+.
--  * Basi navali: le fonda il nostro gruppo 'OWPlus Naval Expansion' (copia dei builder nativi
--    "Vacant NavalArea") con il tetto OWPLUS_NAVAL_BASES_MAX; il template della base e'
--    OWPlusExpansionNaval (AIBaseTemplates). Il template nativo di Uveso resta per le altre IA.
--  * Cantieri: per Overwhelm+ il punto di costruzione lo sceglie OWPlusFindShipyardSpot (anelli
--    attorno alla base, almeno OWPLUS_SHIPYARD_MIN_SPACING tra i centri dei cantieri, compresi
--    quelli appena prenotati, e acqua tutto intorno). Chiamata da hook/lua/AI/aibuildstructures.lua.
--  * Produzione: catalogo di 62 navi (vanilla + moddate), un template per unita'
--    (OWPlus PlatoonTemplates Naval Catalog.lua), fasce per tier con probabilita' uguale dentro
--    il tier (decisione utente: niente adattamento per ora), T1 solo finche' non c'e' un
--    cantiere T2/T3. Esclusi: sperimentali (fase dedicata), sottomarini nucleari strategici,
--    Nomadi, portaerei (backlog: dovranno costruire aerei e usarli).
--  * Plotoni: due famiglie per fisica (superficie / sottomarini), a lotti, formati per base.
--
-- Rollback: OWPlusNavalCatalogDisabled = true (OWPlusFactoryTargets.lua).
-- Determinismo (regola 38t): solo array con ipairs, nessun pairs() su chiavi-oggetto.

local categories = categories
local OWPlusFactoryTargetsMod = import('/mods/AI-Uveso-child/lua/AI/OWPlusFactoryTargets.lua')
local OWPlusAirCatalogMod = import('/mods/AI-Uveso-child/lua/AI/OWPlusAirCatalog.lua')

OWPLUS_NAVAL_BASES_MAX = 2
OWPLUS_SHIPYARD_MIN_SPACING = 32
local OWPLUS_SHIPYARD_SEARCH_MAX_RADIUS = 80
local OWPLUS_SHIPYARD_RING_STEP = 8
local OWPLUS_SHIPYARD_WATER_RING = 14
local OWPLUS_SHIPYARD_RESERVATION_SECONDS = 90
local OWPLUS_SHIPYARD_MAP_MARGIN = 12

-- Plotoni: stesse categorie dei template (OWPlus PlatoonTemplates Naval Catalog.lua).
-- Superficie: tutto cio' che non va sott'acqua, navi di supporto comprese (Bulwark, Mermaid).
-- Sottomarini: le unita' SUBMERSIBLE, compresi i cacciatorpedinieri che si immergono (Uashavoh).
OWPlusNavalSurfaceCategory = categories.MOBILE * categories.NAVAL - categories.SUBMERSIBLE
    - categories.EXPERIMENTAL - categories.CARRIER - categories.MOBILESONAR
-- Sess.102 (correzione utente): i sottomarini nucleari STRATEGICI si escludono per ID, non con
-- categories.NUKE, che ha anche il Seawolf di BlackOps (sottomarino d'attacco T3 UEF con missile
-- nucleare TATTICO, NukeWeapon = false).
OWPlusNavalSubCategory = categories.MOBILE * categories.NAVAL * categories.SUBMERSIBLE
    - categories.EXPERIMENTAL - categories.CARRIER
    - categories.uas0304 - categories.ues0304 - categories.urs0304

-- Cantieri veri: l'entita' '<id>ef' delle portaerei e' STRUCTURE FACTORY NAVAL (Conoscenze_acquisite_51 §51.1)
OWPlusShipyardCategory = categories.STRUCTURE * categories.FACTORY * categories.NAVAL - categories.EXTERNALFACTORYUNIT

-- { tier, fazione (chiave FactionSquads), id } — generato dal censimento dei blueprint (sess.101)
OWPLUS_NAVAL_CATALOG = {
    { 1, 'Aeon',     'brost1battleship' },      -- Undine Class (TotalMayhem)
    { 1, 'Aeon',     'brost1destr' },           -- Chronos Class (TotalMayhem)
    { 1, 'Aeon',     'uas0102' },               -- Shard (vanilla)
    { 1, 'Aeon',     'uas0103' },               -- Beacon Class (vanilla)
    { 1, 'Aeon',     'uas0203' },               -- Sylph (vanilla)
    { 1, 'Cybran',   'brmst1battlecruiser' },   -- Coelacanth Class (TotalMayhem)
    { 1, 'Cybran',   'brmst1destr' },           -- Charcaradon Class (TotalMayhem)
    { 1, 'Cybran',   'urs0103' },               -- Trident Class (vanilla)
    { 1, 'Cybran',   'urs0203' },               -- Sliver (vanilla)
    { 1, 'Seraphim', 'xss0103' },               -- Hau-esel (vanilla)
    { 1, 'Seraphim', 'xss0203' },               -- Sou-istle (vanilla)
    { 1, 'UEF',      'brnst1artillery' },       -- Polestar Class (TotalMayhem)
    { 1, 'UEF',      'brnst1battleship' },      -- Meridian Class (TotalMayhem)
    { 1, 'UEF',      'ues0103' },               -- Thunderhead Class (vanilla)
    { 1, 'UEF',      'ues0203' },               -- Tigershark (vanilla)
    { 2, 'Aeon',     'uas0201' },               -- Exodus Class (vanilla)
    { 2, 'Aeon',     'uas0202' },               -- Infinity Class (vanilla)
    { 2, 'Aeon',     'xas0204' },               -- Vesper (vanilla)
    { 2, 'Cybran',   'anc_urs202' },            -- Defender Class (Antares Unit Pack)
    { 2, 'Cybran',   'urs0201' },               -- Salem Class (vanilla)
    { 2, 'Cybran',   'urs0202' },               -- Siren Class (vanilla)
    { 2, 'Cybran',   'xrs0204' },               -- Barracuda (vanilla)
    { 2, 'Cybran',   'xrs0205' },               -- CI:18 Mermaid (vanilla)
    { 2, 'Seraphim', 'bss0206' },               -- Zthuzene (BlackOpsFAF-Unleashed)
    { 2, 'Seraphim', 'xss0201' },               -- Uashavoh (vanilla)
    { 2, 'Seraphim', 'xss0202' },               -- Ithalua (vanilla)
    { 2, 'UEF',      'kes0201' },               -- Beirut Class (#Marlos mods compilation)
    { 2, 'UEF',      'ues0201' },               -- Valiant Class (vanilla)
    { 2, 'UEF',      'ues0202' },               -- Governor Class (vanilla)
    { 2, 'UEF',      'xes0102' },               -- Cooper (vanilla)
    { 2, 'UEF',      'xes0205' },               -- Bulwark (vanilla)
    { 3, 'Aeon',     'brost3bship' },           -- Lupen Class (TotalMayhem)
    { 3, 'Aeon',     'eas0302' },               -- Messiah Class (BlackOpsFAF-EXUnits)
    { 3, 'Aeon',     'kas0301' },               -- IOWA Class (#Marlos mods compilation)
    { 3, 'Aeon',     'kas0302' },               -- Infiltrator Class (#Marlos mods compilation)
    { 3, 'Aeon',     'uas0302' },               -- Omen Class (vanilla)
    { 3, 'Aeon',     'was0332' },               -- Shadow of Intent (Antares Unit Pack / BattlePack)
    { 3, 'Aeon',     'xas0306' },               -- Torrent Class (vanilla)
    { 3, 'Cybran',   'brs0304' },               -- Reaper Class (BlackOpsFAF-Unleashed)
    { 3, 'Cybran',   'brs0305' },               -- Leviathan (BlackOpsFAF-Unleashed)
    { 3, 'Cybran',   'ers0302' },               -- Aries Class (BlackOpsFAF-EXUnits)
    { 3, 'Cybran',   'krs0301' },               -- Universe Class (#Marlos mods compilation)
    { 3, 'Cybran',   'krs0302' },               -- Sadam Class (#Marlos mods compilation)
    { 3, 'Cybran',   'krs0401' },               -- Lockdown Class (#Marlos mods compilation)
    { 3, 'Cybran',   'urs0302' },               -- Galaxy Class (vanilla)
    { 3, 'Cybran',   'urs_prg' },               -- Deviater Class (Antares Unit Pack)
    { 3, 'Cybran',   'wrs0303' },               -- Executioner Class (BattlePack)
    { 3, 'Seraphim', 'bss0306' },               -- Ithaluthe-Esel (BlackOpsFAF-Unleashed)
    { 3, 'Seraphim', 'kss0301' },               -- Uan shal voh (#Marlos mods compilation)
    { 3, 'Seraphim', 'kss0401' },               -- Ithalia (#Marlos mods compilation)
    { 3, 'Seraphim', 'wss0301' },               -- Echigo (Antares Unit Pack / BattlePack)
    { 3, 'Seraphim', 'wss0401' },               -- Eechibumas (BattlePack)
    { 3, 'Seraphim', 'xss0302' },               -- Hauthuum (vanilla)
    { 3, 'Seraphim', 'xss0304' },               -- Yathsou (vanilla)
    { 3, 'UEF',      'ees0301' },               -- Seawolf, sottomarino d'attacco (BlackOpsFAF-EXUnits)
    { 3, 'UEF',      'ees0302' },               -- Knox Class (BlackOpsFAF-EXUnits)
    { 3, 'UEF',      'kes0301' },               -- Everest Class (#Marlos mods compilation)
    { 3, 'UEF',      'kes0302' },               -- Iwojima Class (#Marlos mods compilation)
    { 3, 'UEF',      'kes0401' },               -- Guada Class (#Marlos mods compilation)
    { 3, 'UEF',      'ues0302' },               -- Summit Class (vanilla)
    { 3, 'UEF',      'wes0303' },               -- Posideon Class (BattlePack)
    { 3, 'UEF',      'xes0307' },               -- Neptune Class (vanilla)
}

function OWPlusNavalTemplateName(c)
    return 'OWPlus Naval T' .. c[1] .. ' ' .. c[2] .. ' ' .. c[3]
end

function OWPlusNavalCatalogEnabled()
    return not OWPlusFactoryTargetsMod.OWPlusNavalCatalogDisabled
end

function OWPlusIsPlusBrain(aiBrain)
    return OWPlusAirCatalogMod.OWPlusIsPlusBrain(aiBrain)
end

-- ===========================================================================
-- Tetto basi navali (sostituisce IsNavalExpansionsAllowed nei nostri builder di fondazione)
-- ===========================================================================
-- Come il nativo: almeno il 20% d'acqua sulla mappa e meno basi navali del limite di lobby
-- (NavalExpansionsAllowed, default di lobby '4'); in piu' il nostro tetto OWPLUS_NAVAL_BASES_MAX.
-- Opzione assente (lancio da riga di comando) -> vale solo il nostro tetto.
function OWPlusNavalExpansionAllowed(aiBrain)
    if not OWPlusNavalCatalogEnabled() then
        return false
    end
    if aiBrain:GetMapWaterRatio() < 0.2 then
        return false
    end
    local cap = OWPLUS_NAVAL_BASES_MAX
    local lobby = tonumber(ScenarioInfo.Options and ScenarioInfo.Options.NavalExpansionsAllowed)
    if lobby and lobby < cap then
        cap = lobby
    end
    local exist = aiBrain:GetManagerCount('Naval Area')
    if exist ~= aiBrain.OWPlusNavalBasesLogged then
        aiBrain.OWPlusNavalBasesLogged = exist
        LOG('[OWPlus-NAVAL] OWPlusNavalExpansionAllowed: basi navali ' .. exist .. '/' .. cap
            .. ' (lobby=' .. tostring(lobby) .. ') [' .. tostring(aiBrain.Nickname) .. ']')
    end
    return exist < cap
end

-- ===========================================================================
-- Punto di costruzione per un cantiere, distanziato dagli altri
-- ===========================================================================
local function OWPlusIsWater(x, z)
    return GetSurfaceHeight(x, z) > GetTerrainHeight(x, z) + 0.5
end

-- Vero se il punto ha acqua tutto intorno (8 punti a OWPLUS_SHIPYARD_WATER_RING): spazio per le
-- navi che escono, al posto dell'ingombro del Tempest che Uveso usa nella sua ricerca nativa.
local function OWPlusHasWaterAround(x, z)
    local d = OWPLUS_SHIPYARD_WATER_RING
    local diag = d * 0.7071
    local offsets = { {d, 0}, {-d, 0}, {0, d}, {0, -d}, {diag, diag}, {diag, -diag}, {-diag, diag}, {-diag, -diag} }
    for _, o in ipairs(offsets) do
        if not OWPlusIsWater(x + o[1], z + o[2]) then
            return false
        end
    end
    return true
end

-- Cantieri esistenti (anche in costruzione) + prenotazioni recenti, come lista di {x, z}.
-- Le prenotazioni coprono i cantieri messi in coda dallo stesso ingegnere (BuildStructures con
-- due 'T1SeaFactory') prima che il primo esista come unita'.
local function OWPlusShipyardPoints(aiBrain)
    local now = GetGameTimeSeconds()
    local kept = {}
    for _, r in ipairs(aiBrain.OWPlusShipyardReservations or {}) do
        if now - r[3] < OWPLUS_SHIPYARD_RESERVATION_SECONDS then
            table.insert(kept, r)
        end
    end
    aiBrain.OWPlusShipyardReservations = kept
    local points = {}
    for _, r in ipairs(kept) do
        table.insert(points, { r[1], r[2] })
    end
    for _, u in ipairs(aiBrain:GetListOfUnits(OWPlusShipyardCategory, false) or {}) do
        if not u.Dead then
            local p = u:GetPosition()
            table.insert(points, { p[1], p[3] })
        end
    end
    return points
end

-- Sess.105 (E3): i punti di tutti i cantieri navali dell'armata (compresi quelli prenotati) per le difese degli avamposti
-- navali (hook/lua/platoon.lua). Misura sul log 22-29/11: avamposti con 88-104 difese e navi ferme dentro i cantieri.
-- Si prende una volta per task e si controlla ogni candidato con OWPlusNavalPointClearOfYards.
function OWPlusNavalYardPoints(aiBrain)
    return OWPlusShipyardPoints(aiBrain)
end

-- true se (x, z) sta ad almeno minDist da tutti i punti dati
function OWPlusNavalPointClearOfYards(yards, x, z, minDist)
    local min2 = minDist * minDist
    for _, p in ipairs(yards) do
        local dx, dz = p[1] - x, p[2] - z
        if dx * dx + dz * dz < min2 then
            return false
        end
    end
    return true
end

-- Restituisce {x, y, z} oppure nil. center = {x, y, z} (marker della base navale o centro della
-- base). Primo punto valido dal centro verso l'esterno: cantieri compatti ma mai piu' vicini di
-- OWPLUS_SHIPYARD_MIN_SPACING. maxRadius: fino a dove cercare (sess.102: dentro il raggio della
-- base, altrimenti il cantiere resta senza manager e Uveso ci fonda sopra una base nuova).
-- dryRun = true: solo verifica, nessuna prenotazione (usato dalla condizione del builder).
function OWPlusFindShipyardSpot(aiBrain, whatToBuild, center, maxRadius, dryRun)
    local points = OWPlusShipyardPoints(aiBrain)
    local area = import('/mods/AI-Uveso/lua/AI/AITargetManager.lua').GetPlayableArea()
    local m = OWPLUS_SHIPYARD_MAP_MARGIN
    local minSq = OWPLUS_SHIPYARD_MIN_SPACING * OWPLUS_SHIPYARD_MIN_SPACING
    local tooClose, notBuildable = 0, 0
    local limit = maxRadius or OWPLUS_SHIPYARD_SEARCH_MAX_RADIUS
    local r = 0
    while r <= limit do
        local n = 1
        if r > 0 then
            n = math.floor(2 * math.pi * r / OWPLUS_SHIPYARD_RING_STEP)
        end
        for i = 0, n - 1 do
            local a = 2 * math.pi * i / n
            local x = math.floor(center[1] + r * math.cos(a) + 0.5)
            local z = math.floor(center[3] + r * math.sin(a) + 0.5)
            if x > area[1] + m and x < area[3] - m and z > area[2] + m and z < area[4] - m and OWPlusIsWater(x, z) then
                local free = true
                for _, p in ipairs(points) do
                    local dx, dz = p[1] - x, p[2] - z
                    if dx * dx + dz * dz < minSq then
                        free = false
                        break
                    end
                end
                if not free then
                    tooClose = tooClose + 1
                else
                    local pos = { x, GetSurfaceHeight(x, z), z }
                    if aiBrain:CanBuildStructureAt(whatToBuild, pos) and OWPlusHasWaterAround(x, z) then
                        if not dryRun then
                            local reservations = aiBrain.OWPlusShipyardReservations or {}
                            table.insert(reservations, { x, z, GetGameTimeSeconds() })
                            aiBrain.OWPlusShipyardReservations = reservations
                        end
                        return pos, r, table.getn(points)
                    end
                    notBuildable = notBuildable + 1
                end
            end
        end
        r = r + OWPLUS_SHIPYARD_RING_STEP
    end
    return nil, tooClose, notBuildable
end

-- ===========================================================================
-- Sess.102 (test del 2026-10-16: 25 cantieri e 4 basi per IA): tetto di cantieri PER BASE
-- ===========================================================================
-- I builder nativi 'U1 Factory Builders Naval' contano i cantieri a livello globale escludendo
-- le fabbriche di supporto: un cantiere potenziato a T2 diventa SUPPORTFACTORY, smette di
-- essere contato e ne nasce un altro, all'infinito. Per Overwhelm+ sono spenti
-- (OWPlus Naval Production.lua) e li sostituisce 'OWPlus Naval Shipyards' con questa condizione.
OWPLUS_NAVAL_SHIPYARDS_PER_BASE = 3
-- raggio di ricerca per i cantieri della fondazione (base non ancora esistente): sta dentro il
-- raggio minimo a cui Uveso stringe le basi vicine (35), centro + anello a 32 bastano per 3 cantieri
OWPLUS_SHIPYARD_FOUNDING_RADIUS = 34
local OWPLUS_NAVAL_SPOT_CHECK_SECONDS = 60
local OWPLUS_T1_SHIPYARD_BY_FACTION = { 'ueb0103', 'uab0103', 'urb0103', 'xsb0103' }

-- ===========================================================================
-- Sess.102 (decisione utente 2026-10-16): AVAMPOSTI NAVALI dal nostro generatore
-- (OWPlusOutpostGenerator.lua) al posto delle basi fondate sui marker di Uveso. Un punto che
-- non va bene per la terra diventa un avamposto navale se l'acqua e' adatta. Nessun tetto sul
-- numero (decisione utente: "vediamo come si comporta"); solo una distanza minima tra
-- avamposti navali, perche' con cantieri a 32 due avamposti piu' vicini si rubano lo spazio.
-- ===========================================================================
OWPLUS_NAVAL_OUTPOST_MIN_SPACING = 64
-- raggio entro cui un avamposto navale cerca i suoi cantieri (centro + anello a 32)
OWPLUS_NAVAL_OUTPOST_RADIUS = 40
local OWPLUS_NAVAL_OUTPOST_MIN_DEPTH = 1.5
local OWPLUS_ENEMY_WATER_REFRESH_SECONDS = 300

function OWPlusIsNavalOutpost(aiBrain, locationType)
    return aiBrain.OWPlusOutpostKind ~= nil and aiBrain.OWPlusOutpostKind[locationType] == 'naval'
end

-- Insieme delle distese d'acqua (etichette 'Water' della mappa di navigazione FAF, NavUtils) che
-- arrivano vicino alla partenza di un nemico: un cantiere in un'altra distesa (lago chiuso) non
-- raggiungerebbe mai il nemico. Ricalcolato ogni OWPLUS_ENEMY_WATER_REFRESH_SECONDS.
local function OWPlusEnemyWaterLabels(aiBrain, NavUtils)
    local now = GetGameTimeSeconds()
    local cache = aiBrain.OWPlusEnemyWaterLabels
    if cache and now - cache.t < OWPLUS_ENEMY_WATER_REFRESH_SECONDS then
        return cache.labels, cache.count
    end
    local labels, count = {}, 0
    local myIndex = aiBrain:GetArmyIndex()
    for _, brain in ipairs(ArmyBrains) do
        local index = brain:GetArmyIndex()
        if index ~= myIndex and IsEnemy(myIndex, index) and not ArmyIsCivilian(index) then
            local sx, sz = brain:GetArmyStartPos()
            if sx then
                for r = 30, 450, 30 do
                    for i = 0, 23 do
                        local a = 2 * math.pi * i / 24
                        local x, z = sx + r * math.cos(a), sz + r * math.sin(a)
                        if GetSurfaceHeight(x, z) > GetTerrainHeight(x, z) + 0.5 then
                            local label = NavUtils.GetLabel('Water', { x, GetSurfaceHeight(x, z), z })
                            if label and not labels[label] then
                                labels[label] = true
                                count = count + 1
                            end
                        end
                    end
                end
            end
        end
    end
    aiBrain.OWPlusEnemyWaterLabels = { t = now, labels = labels, count = count }
    LOG('[OWPlus-NAVAL] OWPlusEnemyWaterLabels: ' .. count .. ' distese d\'acqua vicino ai nemici [' .. tostring(aiBrain.Nickname) .. ']')
    return labels, count
end

-- Vero se (x, z) va bene per un avamposto navale: acqua profonda, cantiere costruibile, acqua
-- tutto intorno, mare collegato a un nemico, lontano dagli altri avamposti navali.
-- Restituisce (ok, motivo) per il LOG del generatore.
function OWPlusNavalOutpostSpotValid(aiBrain, x, z)
    if not OWPlusNavalCatalogEnabled() then
        return false, 'navale disattivato'
    end
    local depth = GetSurfaceHeight(x, z) - GetTerrainHeight(x, z)
    if depth < OWPLUS_NAVAL_OUTPOST_MIN_DEPTH then
        return false, 'acqua poco profonda'
    end
    local yard = OWPLUS_T1_SHIPYARD_BY_FACTION[aiBrain:GetFactionIndex()] or 'ueb0103'
    if not aiBrain:CanBuildStructureAt(yard, { x, GetSurfaceHeight(x, z), z }) then
        return false, 'cantiere non costruibile'
    end
    if not OWPlusHasWaterAround(x, z) then
        return false, 'poca acqua intorno'
    end
    local minSq = OWPLUS_NAVAL_OUTPOST_MIN_SPACING * OWPLUS_NAVAL_OUTPOST_MIN_SPACING
    for key, kind in aiBrain.OWPlusOutpostKind or {} do
        local p = kind == 'naval' and aiBrain.OWPlusSubBases and aiBrain.OWPlusSubBases[key]
        if p then
            local dx, dz = p[1] - x, p[3] - z
            if dx * dx + dz * dz < minSq then
                return false, 'troppo vicino all\'avamposto navale ' .. tostring(key)
            end
        end
    end
    local NavUtils = import('/lua/sim/NavUtils.lua')
    if NavUtils.IsGenerated() then
        local label = NavUtils.GetLabel('Water', { x, GetSurfaceHeight(x, z), z })
        local labels, count = OWPlusEnemyWaterLabels(aiBrain, NavUtils)
        if count > 0 and not (label and labels[label]) then
            return false, 'mare non collegato al nemico (etichetta ' .. tostring(label) .. ')'
        end
    elseif not aiBrain.OWPlusNavMeshWarned then
        aiBrain.OWPlusNavMeshWarned = true
        LOG('[OWPlus-NAVAL] OWPlusNavalOutpostSpotValid: mappa di navigazione non generata, collegamento al nemico NON verificato')
    end
    return true, 'ok'
end

-- Centro e raggio di ricerca di una base (MAIN o 'Naval Area'): il raggio del FactoryManager
-- viene ristretto da Uveso quando le basi sono vicine; restiamo 2 dentro, tra 32 e 80.
-- Avamposto navale: raggio fisso OWPLUS_NAVAL_OUTPOST_RADIUS (cantieri vicini al punto).
function OWPlusNavalBaseCenterRadius(aiBrain, locationType)
    local mgr = aiBrain.BuilderManagers and aiBrain.BuilderManagers[locationType]
    if not mgr then
        return nil
    end
    local fm = mgr.FactoryManager
    local em = mgr.EngineerManager
    local pos = (fm and fm.Location) or (em and em.Location) or mgr.Position
    if OWPlusIsNavalOutpost(aiBrain, locationType) then
        return pos, OWPLUS_NAVAL_OUTPOST_RADIUS, mgr
    end
    local radius = (fm and fm.Radius) or (em and em.Radius) or 40
    radius = math.max(32, math.min(80, radius - 2))
    return pos, radius, mgr
end

-- Cantieri (veri, anche in costruzione) + prenotazioni recenti entro 'radius' da 'pos'
local function OWPlusCountShipyardsNear(aiBrain, pos, radius)
    local n = 0
    for _, u in ipairs(aiBrain:GetUnitsAroundPoint(OWPlusShipyardCategory, pos, radius, 'Ally') or {}) do
        if not u.Dead and u:GetAIBrain() == aiBrain then
            n = n + 1
        end
    end
    local now = GetGameTimeSeconds()
    for _, r in ipairs(aiBrain.OWPlusShipyardReservations or {}) do
        if now - r[3] < OWPLUS_SHIPYARD_RESERVATION_SECONDS and VDist2(r[1], r[2], pos[1], pos[3]) <= radius then
            -- una prenotazione vecchia di pochi secondi puo' essere gia' un cantiere in costruzione:
            -- contata comunque (meglio un cantiere in meno per 90 s che uno di troppo)
            n = n + 1
        end
    end
    return n
end

-- Condizione del builder 'OWPlus Naval Shipyards': MAIN o base 'Naval Area' con meno di
-- OWPLUS_NAVAL_SHIPYARDS_PER_BASE cantieri e un punto valido dentro il raggio (verifica ogni 60 s:
-- MAIN lontano dal mare, come su Shards, non costruisce cantieri).
function OWPlusNavalShipyardNeeded(aiBrain, locationType)
    if not OWPlusNavalCatalogEnabled() then
        return false
    end
    local pos, radius, mgr = OWPlusNavalBaseCenterRadius(aiBrain, locationType)
    if not pos then
        return false
    end
    if locationType ~= 'MAIN' and mgr.BaseType ~= 'Naval Area' then
        return false
    end
    local count = OWPlusCountShipyardsNear(aiBrain, pos, radius + 16)
    if count >= OWPLUS_NAVAL_SHIPYARDS_PER_BASE then
        return false
    end
    aiBrain.OWPlusNavalSpotCheck = aiBrain.OWPlusNavalSpotCheck or {}
    local check = aiBrain.OWPlusNavalSpotCheck[locationType]
    local now = GetGameTimeSeconds()
    if not check or now - check.t >= OWPLUS_NAVAL_SPOT_CHECK_SECONDS then
        local yard = OWPLUS_T1_SHIPYARD_BY_FACTION[aiBrain:GetFactionIndex()] or 'ueb0103'
        local spot = OWPlusFindShipyardSpot(aiBrain, yard, pos, radius, true)
        check = { t = now, ok = spot ~= nil }
        aiBrain.OWPlusNavalSpotCheck[locationType] = check
        LOG('[OWPlus-NAVAL] OWPlusNavalShipyardNeeded: ' .. tostring(locationType) .. ' cantieri ' .. count .. '/'
            .. OWPLUS_NAVAL_SHIPYARDS_PER_BASE .. ', punto distanziato entro ' .. radius .. ': ' .. tostring(check.ok)
            .. ' [' .. tostring(aiBrain.Nickname) .. ']')
    end
    return check.ok
end

-- ===========================================================================
-- Sess.102 (decisione utente 2026-10-16): difese delle basi navali con la formula degli avamposti
-- ===========================================================================
-- Tetto per tipo = OWPlusGetTierDefenseTargets(tier attivo della base, secondi dall'ultimo salto
-- di tier), OWPlusOutpostDefensePool.lua: terra -> antinave, AA, scudi. Tier attivo = tier del
-- cantiere migliore della base. Si contano solo le difese del tier attivo o superiore (quelle
-- vecchie restano, non vengono riciclate come negli avamposti).
local OWPlusDefensePoolMod = nil
local function DefensePool()
    if not OWPlusDefensePoolMod then
        OWPlusDefensePoolMod = import('/mods/AI-Uveso-child/lua/AI/OWPlusOutpostDefensePool.lua')
    end
    return OWPlusDefensePoolMod
end

-- difese antinave moddate senza la categoria ANTINAVY (#Marlos): riconosciute per ID
local OWPLUS_ANTINAVY_IDS = {
    brnt1advnavygun = true, brot1advnavygun = true, brmt1advnavygun = true, brpt1advnavygun = true,
    keb2301 = true, kab2301 = true, krb2301 = true, ksb2301 = true, web0404 = true, wsb2308 = true,
}

local function UnitTier(u)
    if EntityCategoryContains(categories.TECH3 + categories.EXPERIMENTAL, u) then return 3 end
    if EntityCategoryContains(categories.TECH2, u) then return 2 end
    return 1
end

local function IsDefenseKind(u, kind)
    if kind == 'antinavy' then
        return EntityCategoryContains(categories.ANTINAVY, u) or OWPLUS_ANTINAVY_IDS[u.UnitId] == true
    elseif kind == 'aa' then
        return EntityCategoryContains(categories.ANTIAIR, u)
    elseif kind == 'shield' then
        return EntityCategoryContains(categories.SHIELD, u)
    end
    return false
end

-- Tier attivo della base (cantiere migliore) e secondi da quando ci e' arrivata
function OWPlusNavalBaseTier(aiBrain, locationType, mgr)
    local tier = 0
    for _, f in ipairs((mgr.FactoryManager and mgr.FactoryManager.FactoryList) or {}) do
        if not f.Dead and EntityCategoryContains(OWPlusShipyardCategory, f) then
            local t = UnitTier(f)
            if t > tier then tier = t end
        end
    end
    aiBrain.OWPlusNavalTierTimer = aiBrain.OWPlusNavalTierTimer or {}
    local timer = aiBrain.OWPlusNavalTierTimer[locationType]
    local now = GetGameTimeSeconds()
    if tier > 0 and (not timer or timer.tier ~= tier) then
        timer = { tier = tier, since = now }
        aiBrain.OWPlusNavalTierTimer[locationType] = timer
        LOG('[OWPlus-NAVAL] OWPlusNavalBaseTier: base ' .. tostring(locationType) .. ' ora a tier ' .. tier
            .. ', timer difese azzerato [' .. tostring(aiBrain.Nickname) .. ']')
    end
    return tier, timer and (now - timer.since) or 0
end

-- Condizione dei builder 'OWPlus Naval Base Defenses': base 'Naval Area' al tier 'tier' con meno
-- difese di quel tipo (tier >= attivo) del tetto della formula.
function OWPlusNavalDefenseNeeded(aiBrain, locationType, kind, tier)
    if not OWPlusNavalCatalogEnabled() then
        return false
    end
    local pos, radius, mgr = OWPlusNavalBaseCenterRadius(aiBrain, locationType)
    if not pos or mgr.BaseType ~= 'Naval Area' then
        return false
    end
    local active, elapsed = OWPlusNavalBaseTier(aiBrain, locationType, mgr)
    if active ~= tier then
        return false
    end
    local antinavy, aa, _, shield = DefensePool().OWPlusGetTierDefenseTargets(tier, elapsed)
    local target = antinavy
    if kind == 'aa' then target = aa elseif kind == 'shield' then target = shield end
    local have = 0
    for _, u in ipairs(aiBrain:GetUnitsAroundPoint(categories.STRUCTURE * (categories.DEFENSE + categories.SHIELD), pos, radius + 10, 'Ally') or {}) do
        if not u.Dead and u:GetAIBrain() == aiBrain and UnitTier(u) >= tier and IsDefenseKind(u, kind) then
            have = have + 1
        end
    end
    local now = GetGameTimeSeconds()
    for _, r in ipairs(aiBrain.OWPlusNavalDefenseReservations or {}) do
        if r.kind == kind and r.loc == locationType and now - r.t < 45 then
            have = have + 1
        end
    end
    aiBrain.OWPlusNavalDefenseLog = aiBrain.OWPlusNavalDefenseLog or {}
    local key = tostring(locationType) .. ' ' .. kind
    local text = have .. '/' .. target
    if aiBrain.OWPlusNavalDefenseLog[key] ~= text then
        aiBrain.OWPlusNavalDefenseLog[key] = text
        LOG('[OWPlus-NAVAL] OWPlusNavalDefenseNeeded: base ' .. tostring(locationType) .. ' T' .. tier .. ' ' .. kind .. ' ' .. text
            .. ' (tier da ' .. math.floor(elapsed) .. ' s) [' .. tostring(aiBrain.Nickname) .. ']')
    end
    return have < target
end

-- Posto per una difesa della base: anelli da 12 al raggio della base, inizio a caso (Random(),
-- sincronizzato), almeno 14 dai cantieri (corsie d'uscita libere) e 6 dalle difese prenotate.
function OWPlusFindNavalDefenseSpot(aiBrain, unitId, center, radius)
    local yards = OWPlusShipyardPoints(aiBrain)
    local start = Random(0, 359) * math.pi / 180
    local r = 12
    while r <= radius do
        local n = math.floor(2 * math.pi * r / 6)
        for i = 0, n - 1 do
            local a = start + 2 * math.pi * i / n
            local x = math.floor(center[1] + r * math.cos(a) + 0.5)
            local z = math.floor(center[3] + r * math.sin(a) + 0.5)
            local ok = true
            for _, p in ipairs(yards) do
                local dx, dz = p[1] - x, p[2] - z
                if dx * dx + dz * dz < 196 then ok = false break end
            end
            if ok then
                for _, d in ipairs(aiBrain.OWPlusNavalDefenseReservations or {}) do
                    local dx, dz = d.x - x, d.z - z
                    if dx * dx + dz * dz < 36 then ok = false break end
                end
            end
            if ok then
                local y = GetSurfaceHeight(x, z)
                local pos = { x, y, z }
                if aiBrain:CanBuildStructureAt(unitId, pos) then
                    return pos
                end
            end
        end
        r = r + 6
    end
    return nil
end

function OWPlusReserveNavalDefense(aiBrain, locationType, kind, pos)
    local now = GetGameTimeSeconds()
    local kept = {}
    for _, r in ipairs(aiBrain.OWPlusNavalDefenseReservations or {}) do
        if now - r.t < 45 then
            table.insert(kept, r)
        end
    end
    table.insert(kept, { loc = locationType, kind = kind, x = pos[1], z = pos[3], t = now })
    aiBrain.OWPlusNavalDefenseReservations = kept
end

LOG('[OWPlus-NAVAL] OWPlusNavalCatalog.lua: OK, catalogo navale ' .. table.getn(OWPLUS_NAVAL_CATALOG)
    .. ' unita\' (attese 62), tetto basi navali ' .. OWPLUS_NAVAL_BASES_MAX .. ', cantieri per base ' .. OWPLUS_NAVAL_SHIPYARDS_PER_BASE
    .. ', distanza cantieri ' .. OWPLUS_SHIPYARD_MIN_SPACING .. ', disattivato=' .. tostring(OWPlusFactoryTargetsMod.OWPlusNavalCatalogDisabled))

-- ===========================================================================
-- Sess.103 (feedback utente: navi "un pochino piu' aggressive"): sblocco dei plotoni navali fermi.
-- Nella partita dell'utente (Shards, 31 min) alcuni plotoni d'attacco restavano immobili per 10+
-- minuti senza perdere unita' (es. 6 sottomarini fermi a 766 dal nemico, 13 sottomarini nell'angolo
-- della mappa). HeroFightPlatoon (AI-Uveso) cerca il bersaglio attorno al punto di massima minaccia
-- nemica e, per la Water layer, scarta il bersaglio "senza percorso" senza alternativa: il giro
-- successivo ritrova lo stesso bersaglio e il plotone non si muove piu'. Il watcher non tocca il
-- piano nativo: se il plotone e' fermo da 2 minuti e non ha nemici vicini, gli da' un attacco in
-- movimento verso il nemico piu' vicino che sta nella stessa distesa d'acqua (NavUtils 'Water').
-- Avviato da HeroFightPlatoon (hook/lua/platoon.lua) per i plotoni con PlatoonData.OWPlusNavalAttack.
-- ===========================================================================
local OWPLUS_NAVAL_STALL_CHECK_SECONDS = 30
local OWPLUS_NAVAL_STALL_CHECKS = 4
local OWPLUS_NAVAL_STALL_MOVE = 15
local OWPLUS_NAVAL_STALL_ENEMY_RADIUS = 90
local OWPLUS_NAVAL_STALL_SEARCH_RADIUS = 3000

local function OWPlusInWater(p)
    return GetSurfaceHeight(p[1], p[3]) > GetTerrainHeight(p[1], p[3]) + 0.5
end

-- Bersaglio nemico piu' vicino in acqua, nella stessa distesa d'acqua del plotone.
-- Restituisce (posizione, motivo).
local function OWPlusNavalStallTarget(aiBrain, platoon, pos, NavUtils)
    if not NavUtils.IsGenerated() then
        return nil, 'mappa di navigazione non generata'
    end
    local myLabel = NavUtils.GetLabel('Water', { pos[1], GetSurfaceHeight(pos[1], pos[3]), pos[3] })
    if not myLabel then
        return nil, 'nessuna etichetta Water nella posizione del plotone', 'nolabel'
    end
    local cat = platoon.PlatoonData.TargetSearchCategory or (categories.ALLUNITS - categories.AIR)
    local enemies = aiBrain:GetUnitsAroundPoint(cat, pos, OWPLUS_NAVAL_STALL_SEARCH_RADIUS, 'Enemy') or {}
    local best, bestDist, inWater = nil, nil, 0
    for _, u in ipairs(enemies) do
        if not u.Dead then
            local up = u:GetPosition()
            local d = VDist2Sq(pos[1], pos[3], up[1], up[3])
            if (not bestDist or d < bestDist) and OWPlusInWater(up) then
                inWater = inWater + 1
                if NavUtils.GetLabel('Water', { up[1], GetSurfaceHeight(up[1], up[3]), up[3] }) == myLabel then
                    best, bestDist = { up[1], up[2], up[3] }, d
                end
            end
        end
    end
    if not best then
        return nil, table.getn(enemies) .. ' nemici visti, ' .. inWater .. ' in acqua controllati, nessuno nella stessa distesa d\'acqua'
    end
    return best, 'a ' .. string.format('%.0f', math.sqrt(bestDist)) .. ' su ' .. table.getn(enemies) .. ' nemici visti'
end

-- Cella d'acqua con etichetta 'Water' piu' vicina a pos: anelli da 8 a 120 (passo 8), 16 direzioni per anello.
-- Restituisce {x, y, z} oppure nil. Nessun effetto collaterale (solo letture del terreno e di NavUtils).
local function OWPlusNavalNearestWater(pos, NavUtils)
    local r = 8
    while r <= 120 do
        local start = Random(0, 359) * math.pi / 180
        for i = 0, 15 do
            local a = start + 2 * math.pi * i / 16
            local x = pos[1] + r * math.cos(a)
            local z = pos[3] + r * math.sin(a)
            local p = { x, GetSurfaceHeight(x, z), z }
            if OWPlusInWater(p) and NavUtils.GetLabel('Water', p) then
                return p
            end
        end
        r = r + 8
    end
    return nil
end

function OWPlusNavalStallWatcher(platoon)
    local aiBrain = platoon:GetBrain()
    local NavUtils = import('/lua/sim/NavUtils.lua')
    local label = '[' .. tostring(aiBrain.Nickname) .. '] "' .. tostring(platoon.BuilderName) .. '"'
    local lastPos, still = nil, 0
    while aiBrain:PlatoonExists(platoon) do
        WaitSeconds(OWPLUS_NAVAL_STALL_CHECK_SECONDS)
        if not aiBrain:PlatoonExists(platoon) then
            return
        end
        local pos = platoon:GetPlatoonPosition()
        if not pos or not pos[1] then
            return
        end
        if lastPos and VDist2(pos[1], pos[3], lastPos[1], lastPos[3]) < OWPLUS_NAVAL_STALL_MOVE then
            still = still + 1
        else
            still = 0
        end
        lastPos = { pos[1], pos[2], pos[3] }
        if still >= OWPLUS_NAVAL_STALL_CHECKS then
            still = 0
            local near = aiBrain:GetNumUnitsAroundPoint(categories.ALLUNITS - categories.AIR, pos, OWPLUS_NAVAL_STALL_ENEMY_RADIUS, 'Enemy')
            local where = '(' .. string.format('%.0f', pos[1]) .. ',' .. string.format('%.0f', pos[3]) .. ')'
            if near > 0 then
                LOG('[OWPlus-NAVALSTALL] ' .. label .. ' fermo da 2 min a ' .. where .. ' ma con ' .. near
                    .. ' nemici entro ' .. OWPLUS_NAVAL_STALL_ENEMY_RADIUS .. ': sta combattendo, nessuno sblocco')
            else
                local target, why, code = OWPlusNavalStallTarget(aiBrain, platoon, pos, NavUtils)
                if not target and code == 'nolabel' and not OWPlusFactoryTargetsMod.OWPlusNavalStallRepositionDisabled then
                    -- Sess.105 (E3): misura sul log 22-29/11: 12 volte "nessuna etichetta Water nella posizione del plotone" e 2-3
                    -- plotoni (37-42 unita') fermi da 5-14 minuti. Il plotone sta su una cella che la mappa di navigazione non
                    -- considera acqua (accanto al cantiere, in secca): si cerca la cella d'acqua con etichetta piu' vicina
                    -- (anelli da 8 a 120) e si sposta li'; al controllo successivo (2 min) riparte la ricerca normale del bersaglio.
                    local wp = OWPlusNavalNearestWater(pos, NavUtils)
                    if wp then
                        LOG('[OWPlus-NAVALSTALL] ' .. label .. ' fermo da 2 min a ' .. where .. ' su cella senza etichetta Water: OK, sposto in acqua a ('
                            .. string.format('%.0f', wp[1]) .. ',' .. string.format('%.0f', wp[3]) .. ') a '
                            .. string.format('%.0f', VDist2(pos[1], pos[3], wp[1], wp[3])))
                        platoon:Stop()
                        platoon:MoveToLocation(wp, false)
                    else
                        LOG('[OWPlus-NAVALSTALL] ' .. label .. ' fermo da 2 min a ' .. where .. ' su cella senza etichetta Water: nessuna cella d\'acqua entro 120, nessun intervento')
                    end
                elseif target then
                    LOG('[OWPlus-NAVALSTALL] ' .. label .. ' fermo da 2 min a ' .. where .. ' senza nemici vicini: OK, attacco in movimento verso ('
                        .. string.format('%.0f', target[1]) .. ',' .. string.format('%.0f', target[3]) .. ') ' .. why)
                    platoon:Stop()
                    platoon:AggressiveMoveToLocation(target)
                else
                    LOG('[OWPlus-NAVALSTALL] ' .. label .. ' fermo da 2 min a ' .. where .. ' senza nemici vicini: nessun bersaglio raggiungibile (' .. why .. ')')
                end
            end
        end
    end
end
