-- Quanti ingegneri e quante fabbriche servono, e che cosa mette in coda ogni fabbrica.
-- Lo stato sta in `brain.Produzione`: nella stessa partita possono giocare più AI Ultimate.
-- Si scorrono solo liste: le tabelle con le unità come chiavi servono solo a cercare.

local Catalogo = import('/mods/AI-Ultimate/lua/catalogo.lua')
local Cantieri = import('/mods/AI-Ultimate/lua/cantieri.lua')
local Recupero = import('/mods/AI-Ultimate/lua/recupero.lua')
local Bilancio = import('/mods/AI-Ultimate/lua/bilancio.lua')
local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

-- tempi in tick
local DURATA_GIRO = 5
local APPENA_ORDINATO = 20
local OGNI_CONTO = 50
local OGNI_RIGA = 300
local FINESTRA_FERMI = 300
local FINESTRA_OCCUPATE = 600

-- un punto di forza spende 0,7 al secondo, e due terzi del tempo se ne vanno in cammino
local FORZA_PER_MASSA = 3 / 0.7
local MINIMO = 10
local TETTO_T1 = 30
local PRIMI = 4 -- ingegneri di ogni livello nuovo che escono anche se altri sono fermi: sanno fare cose nuove
local QUOTA_TETTO = 0.05
local FABBRICHE_MASSIME = 6
local OCCUPATE_BASTANO = 0.8
local INGEGNERI_PRIMA = 2 -- dopo questi, il primo esploratore passa davanti agli altri
local OGNI_PRESTO = 300
local MASSA_MINIMA, MASSA_MASSIMA = 40, 2000 -- delle unità delle fabbriche

local ZONE = { 'terra', 'aria' }
local PARTI = { 'terra', 'aria', 'mare', 'difese' }
local VOCE_ZONA = { terra = 'Unita', aria = 'Aerei' }
local SCOUT_ZONA = { terra = 'Terra', aria = 'Aria' }

local MANI = categories.ENGINEER * categories.MOBILE + categories.COMMAND + categories.SUBCOMMANDER - categories.POD
local FABBRICHE = categories.STRUCTURE * categories.FACTORY

local function Viva(u) return not (u:BeenDestroyed() or u.Dead) end
local function Finita(u) return u:GetFractionComplete() >= 1 end
local function PerId(a, b) return tonumber(a.EntityId) < tonumber(b.EntityId) end

function Livello(id)
    local c = __blueprints[id].CategoriesHash
    return c.TECH3 and 3 or c.TECH2 and 2 or 1
end

-- anche i cantieri navali e i portali sono FACTORY: qui non hanno una zona
function ZonaDi(c)
    if not (c.STRUCTURE and c.FACTORY) or c.NAVAL or c.GATE then return nil end
    if c.AIR then return 'aria' end
    if c.LAND then return 'terra' end
    return nil
end

------------------------------------------------------------------------------------------------
-- Dai blueprint, una volta

-- Come CanBuild, ma senza un'unità: ogni voce è un elenco di categorie da rispettare tutte, o un id
local function Sa(costruttore, id)
    local categorie = __blueprints[id].CategoriesHash
    local voci = costruttore.Economy.BuildableCategory or {}
    for i = 1, table.getn(voci) do
        local tutte = true
        for parola in string.gfind(voci[i], '%S+') do
            if parola ~= id and not categorie[parola] then tutte = false end
        end
        if tutte then return true end
    end
    return false
end

local function Massa(id) return __blueprints[id].Economy.BuildCostMass end

-- l'ordine di __blueprints cambia da un PC all'altro: a parità decide l'Id
local function MenoCare(a, b)
    if Massa(a) ~= Massa(b) then return Massa(a) < Massa(b) end
    return a < b
end

local function PiuCare(a, b)
    if Massa(a) ~= Massa(b) then return Massa(a) > Massa(b) end
    return a < b
end

local function PiuForti(a, b)
    local fa, fb = __blueprints[a].Economy.BuildRate, __blueprints[b].Economy.BuildRate
    if fa ~= fb then return fa > fb end
    return a < b
end

local function Elenchi(brain)
    local generatori = Catalogo.Crea(brain).Generatori
    local e = {
        Ingegneri = {}, Unita = { terra = {}, aria = {} }, Esploratori = { terra = {}, aria = {} },
        Fabbriche = { terra = {}, aria = {} },
    }
    for id, bp in __blueprints do
        local c = type(id) == 'string' and bp.CategoriesHash
        if c and not c.EXPERIMENTAL and bp.Economy and bp.Economy.BuildCostMass then
            if c.MOBILE then
                if c.ENGINEER then
                    if not (c.COMMAND or c.SUBCOMMANDER or c.POD) and bp.Economy.BuildRate then
                        local livello = c.TECH3 and 'TECH3' or c.TECH2 and 'TECH2' or 'TECH1'
                        for i = 1, table.getn(generatori) do
                            local g = generatori[i].Id
                            if __blueprints[g].CategoriesHash[livello] and Sa(bp, g) then
                                table.insert(e.Ingegneri, id)
                                break
                            end
                        end
                    end
                elseif c.SCOUT then
                    if c.LAND then table.insert(e.Esploratori.terra, id) end
                    if c.AIR then table.insert(e.Esploratori.aria, id) end
                elseif bp.Economy.BuildCostMass >= MASSA_MINIMA and bp.Economy.BuildCostMass <= MASSA_MASSIMA then
                    if c.LAND and c.DIRECTFIRE and not c.ANTIAIR then table.insert(e.Unita.terra, id) end
                    if c.AIR and c.ANTIAIR and c.HIGHALTAIR then table.insert(e.Unita.aria, id) end
                end
            elseif c.BUILTBYTIER1ENGINEER then
                local zona = ZonaDi(c)
                if zona and Catalogo.Ruolo(bp) == zona then table.insert(e.Fabbriche[zona], id) end
            end
        end
    end
    table.sort(e.Ingegneri, PiuForti)
    for i = 1, table.getn(ZONE) do
        local zona = ZONE[i]
        table.sort(e.Unita[zona], PiuCare)
        table.sort(e.Esploratori[zona], MenoCare)
        table.sort(e.Fabbriche[zona], MenoCare)
    end
    return e
end

-- Il primo dell'elenco che la fabbrica sa fare
local function Primo(P, f, elenco)
    local per = P.Primo[elenco]
    if not per then
        per = {}
        P.Primo[elenco] = per
    end
    local chiave = f:GetUnitId()
    local id = per[chiave]
    if id == nil then
        id = false
        for i = 1, table.getn(elenco) do
            if f:CanBuild(elenco[i]) then
                id = elenco[i]
                break
            end
        end
        per[chiave] = id
    end
    return id or nil
end

------------------------------------------------------------------------------------------------
-- Le parti

-- La fabbrica meno cara della zona che qualcuna delle nostre mani sa fare
local function DaFare(brain, zona)
    local elenco = brain.Produzione.Elenchi.Fabbriche[zona]
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(elenco) do
        for j = 1, table.getn(mani) do
            if Viva(mani[j].Unita) and mani[j].Unita:CanBuild(elenco[i]) then return elenco[i] end
        end
    end
    return nil
end

-- Le parti che valgono adesso, somma 100: chi non si può costruire dà la sua alle altre
function Parti(brain)
    local base = brain.Profilo.Parti
    local vale = { terra = DaFare(brain, 'terra') ~= nil, aria = DaFare(brain, 'aria') ~= nil, mare = false,
        difese = true }
    local parti, quante, resto = {}, 0, 0
    for i = 1, table.getn(PARTI) do
        local nome = PARTI[i]
        if vale[nome] then quante = quante + 1 else resto = resto + base[nome] end
    end
    for i = 1, table.getn(PARTI) do
        local nome = PARTI[i]
        parti[nome] = vale[nome] and base[nome] + resto / quante or 0
    end
    return parti
end

------------------------------------------------------------------------------------------------
-- Che cosa c'è

function Finite(brain)
    local tutte = brain:GetListOfUnits(FABBRICHE, false)
    local finite, costruite = {}, { terra = 0, aria = 0 }
    local perZona = { terra = {}, aria = {} }
    for i = 1, table.getn(tutte) do
        local u = tutte[i]
        local zona = Viva(u) and ZonaDi(u:GetBlueprint().CategoriesHash)
        if zona then
            if Finita(u) then
                table.insert(finite, u)
            else
                -- quella nuova di un potenziamento sta sopra la vecchia: non è una in più
                local origine = u.originalBuilder
                if not (origine and Viva(origine) and origine:IsUnitState('Upgrading')) then
                    costruite[zona] = costruite[zona] + 1
                end
            end
        end
    end
    table.sort(finite, PerId)
    for i = 1, table.getn(finite) do
        table.insert(perZona[ZonaDi(finite[i]:GetBlueprint().CategoriesHash)], finite[i])
    end
    return finite, perZona, costruite
end

-- 'ingegnere' o 'esploratore' se la fabbrica ne sta facendo uno, o lo ha appena avuto in ordine; poi il blueprint
local function InProduzione(P, f, tick)
    local figlio = f:GetFocusUnit()
    local o = P.Ordini[f]
    if figlio and Viva(figlio) and not Finita(figlio) then
        if o then o.Nato = true end
        local c = figlio:GetBlueprint().CategoriesHash
        if c.ENGINEER and c.MOBILE then return 'ingegnere', figlio:GetUnitId() end
        if c.SCOUT then return 'esploratore', figlio:GetUnitId() end
        return nil
    end
    if not o then return nil end
    if o.Nato then
        if f:IsIdleState() then
            P.Ordini[f] = nil
        elseif o.Tipo == 'esploratore' then
            -- finito ma ancora in uscita: gli esploratori possono non averlo contato
            return o.Tipo, o.Id
        end
        return nil
    end
    if tick - o.Dal < APPENA_ORDINATO or not f:IsIdleState() then return o.Tipo, o.Id end
    P.Ordini[f] = nil
    return nil
end

local function Aggiungi(g, tipo, id, f)
    local bp = __blueprints[id]
    local c = bp.CategoriesHash
    if tipo == 'ingegnere' then
        g.Quanti, g.Facendo = g.Quanti + 1, g.Facendo + 1
        if not (c.TECH2 or c.TECH3) then g.T1 = g.T1 + 1 end
        g.Forza = g.Forza + bp.Economy.BuildRate * f:GetBuildRate() / f:GetBlueprint().Economy.BuildRate
        g.PerLivello[Livello(id)] = g.PerLivello[Livello(id)] + 1
    elseif tipo == 'esploratore' then
        local zona = c.AIR and 'aria' or 'terra'
        g.Scout[zona] = g.Scout[zona] + 1
    end
end

local function MediaFermi(P)
    local senza, tutte, n = 0, 0, table.getn(P.Fermi)
    for i = 1, n do
        senza = senza + P.Fermi[i].Senza
        tutte = tutte + P.Fermi[i].Tutte
    end
    if n == 0 then return 0, false end
    return senza / n, senza / n > 1 and senza > 0.1 * tutte
end

-- Mani, ingegneri e quello che è in produzione
local function Conta(brain, finite, tick)
    local P = brain.Produzione
    local g = {
        Tick = tick, Quanti = 0, T1 = 0, PerLivello = { 0, 0, 0 }, Forza = 0, Facendo = 0, Scout = { terra = 0, aria = 0 },
        Tetto = math.floor(QUOTA_TETTO * brain.TettoUnita), Fabbriche = table.getn(finite),
    }
    local mani = brain:GetListOfUnits(MANI, false)
    for i = 1, table.getn(mani) do
        local u = mani[i]
        if Viva(u) and Finita(u) then
            g.Forza = g.Forza + u:GetBuildRate()
            local c = u:GetBlueprint().CategoriesHash
            if not (c.COMMAND or c.SUBCOMMANDER) then
                g.Quanti = g.Quanti + 1
                g.PerLivello[Livello(u:GetUnitId())] = g.PerLivello[Livello(u:GetUnitId())] + 1
                if not (c.TECH2 or c.TECH3) then g.T1 = g.T1 + 1 end
            end
        end
    end
    for i = 1, table.getn(finite) do
        local tipo, id = InProduzione(P, finite[i], tick)
        if tipo then Aggiungi(g, tipo, id, finite[i]) end
    end
    local _, fermi = MediaFermi(P)
    g.Fermi = fermi
    -- il livello più alto di ingegnere che le nostre fabbriche finite sanno fare
    for i = 1, table.getn(finite) do
        local id = Primo(P, finite[i], P.Elenchi.Ingegneri)
        if id and (not g.Livello or Livello(id) > g.Livello) then g.Livello = Livello(id) end
    end
    return g
end

-- Se serve un ingegnere di quel livello, e perché sì o perché no
local function Serve(brain, g, livello)
    if g.Quanti >= g.Tetto then return false, 'tetto' end
    if livello == 1 and g.T1 >= TETTO_T1 then return false, 'tetto_t1' end
    if g.Quanti < MINIMO then return true, 'minimo' end
    if brain.Pressione.Attacco then return false, 'attacco' end
    if livello > 1 and g.PerLivello[livello] < PRIMI then return true, 'primi' end
    if g.Fermi then return false, 'fermi' end
    if g.Forza < brain.Produzione.ForzaServe then return true, 'forza' end
    return false, 'forza'
end

------------------------------------------------------------------------------------------------
-- Il conto, ogni 50 tick

-- La massa al secondo che resta a chi costruisce, tolte fabbriche, estrattori che si potenziano, stazioni e droni
local function MassaDelleMani(brain)
    local nuovo = Bilancio.Conto(brain, 'MASS').Nuovo
    -- chi spende massa da sé: quella non va a ingegneri nuovi. I droni delle stazioni sono POD
    local unita = brain:GetListOfUnits(FABBRICHE + categories.STRUCTURE * categories.MASSEXTRACTION
        + categories.STRUCTURE * categories.ENGINEERSTATION + categories.POD, false)
    local consumo = 0
    for i = 1, table.getn(unita) do
        local u = unita[i]
        if Viva(u) and Finita(u) then consumo = consumo + u:GetConsumptionPerSecondMass() end
    end
    local fermi = brain.Bilancio.Fermi
    for i = 1, table.getn(fermi) do
        local u = fermi[i].Unita
        if Viva(u) then
            local c = u:GetBlueprint().CategoriesHash
            if c.POD or c.STRUCTURE and (c.FACTORY or c.MASSEXTRACTION or c.ENGINEERSTATION) then
                consumo = consumo + fermi[i].Massa
            end
        end
    end
    return math.max(0, nuovo - consumo)
end

local function Occupate(P, zona)
    local ferme, finite = 0, 0
    local campioni = P.Occupate[zona]
    for i = 1, table.getn(campioni) do
        ferme = ferme + campioni[i].Ferme
        finite = finite + campioni[i].Finite
    end
    if finite == 0 then return nil end
    return 1 - ferme / finite
end

-- Massa al secondo di una fabbrica della zona mentre fa unità; nil se nessuna si può calcolare
local function Spesa(brain, zona, finite, id)
    local P = brain.Produzione
    local somma, quante = 0, 0
    for i = 1, table.getn(finite) do
        local unita = Primo(P, finite[i], P.Elenchi.Unita[zona])
        if unita then
            somma = somma + Cantieri.Consumi(finite[i], unita, VOCE_ZONA[zona], 'militare').Massa
            quante = quante + 1
        end
    end
    if quante > 0 then return somma / quante end
    local mano = brain.Cantieri.Mani[1]
    if finite[1] or not mano then return nil end
    -- non ne abbiamo: quella da costruire, con il bonus di una nostra mano
    local fabbrica = __blueprints[id]
    local forza = fabbrica.Economy.BuildRate * mano.Unita:GetBuildRate() / mano.Unita:GetBlueprint().Economy.BuildRate
    local finta = { GetBuildRate = function() return forza end }
    local elenco = P.Elenchi.Unita[zona]
    for i = 1, table.getn(elenco) do
        if Sa(fabbrica, elenco[i]) then
            return Cantieri.Consumi(finta, elenco[i], VOCE_ZONA[zona], 'militare').Massa
        end
    end
    return nil
end

local function Nata(brain, chiave)
    local lavori = brain.Cantieri.Lavori
    for i = 1, table.getn(lavori) do
        local l = lavori[i]
        if l.Chiave == chiave and l.Bersaglio and Viva(l.Bersaglio) then return true end
    end
    return false
end

local function Numero(x, forma) return x and string.format(forma, x) or '-' end

local function Elenco(brain)
    local richieste = {}
    for i = 1, table.getn(ZONE) do
        local r = brain.Produzione.Chieste[ZONE[i]]
        if r then table.insert(richieste, r) end
    end
    Cantieri.Elenco(brain, 'produzione', richieste)
end

-- Le fabbriche di una zona: finite, iniziate, in rifacimento e chieste ma non ancora nate
local function Quante(brain, zona, perZona, costruite)
    local chiesta = brain.Produzione.Chieste[zona]
    -- quelle che recupero.lua sta rifacendo contano già, o ne nascerebbero due
    local quante = table.getn(perZona[zona]) + costruite[zona] + Recupero.InAttesa(brain, zona)
    if chiesta and not Nata(brain, chiesta.Chiave) then quante = quante + 1 end
    return quante
end

local function Fabbriche(brain, perZona, costruite)
    local P = brain.Produzione
    local parti = Parti(brain)
    local nuovo = Bilancio.Conto(brain, 'MASS').Nuovo
    local cambiate = false
    for i = 1, table.getn(ZONE) do
        local zona = ZONE[i]
        local chiesta = P.Chieste[zona]
        if chiesta and brain.Cantieri.Soddisfatte[chiesta.Chiave] then
            P.Chieste[zona], chiesta, cambiate = nil, nil, true
        end
        local finite = perZona[zona]
        local inAttesa = Recupero.InAttesa(brain, zona)
        local quante = Quante(brain, zona, perZona, costruite)

        -- il tetto vale per le T1: le altre sono T1 potenziate
        local t1 = costruite[zona] + inAttesa
        local soloSupporto = finite[1] ~= nil and costruite[zona] == 0 and inAttesa == 0
        for j = 1, table.getn(finite) do
            local c = finite[j]:GetBlueprint().CategoriesHash
            if not (c.TECH2 or c.TECH3) then t1 = t1 + 1 end
            if not c.SUPPORTFACTORY then soloSupporto = false end
        end
        if chiesta and not Nata(brain, chiesta.Chiave) then t1 = t1 + 1 end

        local massa = nuovo * (100 - brain.Bilancio.Quota) / 100 * parti[zona] / 100
        local id = parti[zona] > 0 and DaFare(brain, zona)
        local spesa = id and Spesa(brain, zona, finite, id)
        local occupate = Occupate(P, zona)
        P.Stato[zona] = {
            Quante = quante, Regge = spesa and math.min(FABBRICHE_MASSIME + quante - t1, math.floor(massa / spesa)) or 0,
            Occupate = occupate, Massa = massa,
        }

        if id and not chiesta then
            local serve
            if quante == 0 then
                -- la prima: di terra sempre, d'aria dopo due di terra o se a piedi non si arriva
                local piano = brain.Profilo.Piano
                local diTerra = (piano == 'aria' or piano == 'sbarchi') and 1 or 2
                serve = zona == 'terra' or table.getn(perZona.terra) >= diTerra or not brain.Base.Strada
            elseif soloSupporto then
                -- una di supporto non diventa principale: senza una T1 nuova non se ne rifà nessuna
                serve = not brain.Pressione.Attacco
            else
                serve = not brain.Pressione.Attacco and t1 < FABBRICHE_MASSIME and spesa ~= nil
                    and massa / spesa >= quante + 1 and occupate ~= nil and occupate >= OCCUPATE_BASTANO
            end
            -- in apertura una sola in tutto: la massa che resta serve agli estrattori
            local apertura = brain.Economia.Apertura
            if (apertura == 'fabbrica' or apertura == 'estrattori')
                and Quante(brain, 'terra', perZona, costruite) + Quante(brain, 'aria', perZona, costruite) > 0 then
                serve = false
            end
            if serve then
                P.Numero = P.Numero + 1
                P.Chieste[zona] = {
                    Chiave = 'fabbrica:' .. zona .. ':' .. P.Numero, Voce = 'Fabbriche', Lato = 'militare', Blueprint = id,
                }
                cambiate = true
                Diario.Scrivi(brain, 'produzione', string.format(
                    'chiede fabbrica zona=%s quante=%d massa=%d spesa=%s occupate=%s', zona, quante, math.floor(massa),
                    Numero(spesa, '%.1f'), Numero(occupate, '%.2f')))
            end
        end
    end
    if cambiate then Elenco(brain) end
end

local function Valuta(brain, g)
    local P = brain.Produzione
    if not g.Livello then return end
    local serve, perche = Serve(brain, g, g.Livello)
    if serve == P.Risposta then return end
    P.Risposta = serve
    if serve then
        Diario.Scrivi(brain, 'produzione', string.format('serve ingegnere forza=%d/%d quanti=%d tetto=%d perche=%s',
            math.floor(g.Forza), math.floor(P.ForzaServe), g.Quanti, g.Tetto, perche))
    else
        Diario.Scrivi(brain, 'produzione', 'basta ingegneri perche=' .. perche)
    end
end

------------------------------------------------------------------------------------------------
-- Che cosa fa ogni fabbrica

local function Permesso(brain, f, id, voce, conta)
    local si, motivo = Bilancio.Permesso(brain, Cantieri.Consumi(f, id, voce, 'militare'))
    if not si and conta then
        local no = brain.Produzione.No
        no[motivo] = (no[motivo] or 0) + 1
    end
    return si
end

local function Ordina(P, g, f, tipo, id, conto)
    IssueBuildFactory({ f }, id, 1)
    P.Dal[f] = g.Tick
    P.Ordini[f] = { Tipo = tipo, Id = id, Dal = g.Tick }
    P.Ordinati[conto] = P.Ordinati[conto] + 1
    Aggiungi(g, tipo, id, f)
    return true
end

local function Lavora(brain, g, f, zona)
    local P = brain.Produzione
    local mezzo = SCOUT_ZONA[zona]
    local presto = P.Presto[zona]
    if brain.Esploratori.Servono[mezzo] > 0 and brain.Esploratori.Presenti[mezzo] == 0 and g.Scout[zona] == 0
        and g.Quanti >= INGEGNERI_PRIMA and (not presto or g.Tick - presto >= OGNI_PRESTO) then
        local scout = Primo(P, f, P.Elenchi.Esploratori[zona])
        if scout then
            -- costa 12 di massa: il bilancio si avvisa, ma un no non lo ferma
            Permesso(brain, f, scout, VOCE_ZONA[zona], false)
            P.Presto[zona] = g.Tick
            return Ordina(P, g, f, 'esploratore', scout, 'esploratore')
        end
    end

    local id = Primo(P, f, P.Elenchi.Ingegneri)
    -- con una T2 o una T3 gli ingegneri li fanno loro, se no i posti T1 restano pieni e la forza non cresce
    if id and (Livello(id) > 1 or g.Livello == 1 or g.Quanti < MINIMO) and Serve(brain, g, Livello(id))
        -- metà delle fabbriche, ma sotto il minimo tutte
        and (g.Quanti < MINIMO or g.Facendo < math.ceil(g.Fabbriche / 2)) then
        local sotto = g.Quanti < MINIMO
        if Permesso(brain, f, id, 'Ingegneri', not sotto) or sotto then
            return Ordina(P, g, f, 'ingegnere', id, 'ingegnere')
        end
    end

    local servono = brain.Esploratori.Servono[mezzo] - brain.Esploratori.Presenti[mezzo]
    if servono > g.Scout[zona] then
        id = Primo(P, f, P.Elenchi.Esploratori[zona])
        if id and Permesso(brain, f, id, VOCE_ZONA[zona], true) then
            return Ordina(P, g, f, 'esploratore', id, 'esploratore')
        end
    end

    id = Primo(P, f, P.Elenchi.Unita[zona])
    if id and Permesso(brain, f, id, VOCE_ZONA[zona], true) then return Ordina(P, g, f, 'unita', id, zona) end
    return false
end

-- Ferma e senza un ordine appena dato
function Libera(brain, f)
    local dal = brain.Produzione.Dal[f]
    return not (dal and GetGameTick() - dal < APPENA_ORDINATO) and f:IsIdleState() and not f:IsUnitState('Upgrading')
        and not f:IsPaused()
end

-- Una fabbrica riservata non riceve ordini: un potenziamento ha effetto dopo qualche tick, e intanto risulta ferma
function Riserva(brain, fabbrica, vero)
    brain.Produzione.Riservate[fabbrica] = vero or nil
end

local function Ordini(brain, g, finite)
    local P = brain.Produzione
    local ferme, quante = { terra = 0, aria = 0 }, { terra = 0, aria = 0 }
    for i = 1, table.getn(finite) do
        local f = finite[i]
        local zona = ZonaDi(f:GetBlueprint().CategoriesHash)
        quante[zona] = quante[zona] + 1
        -- riservata conta come al lavoro
        if not P.Riservate[f] then
            if f:IsPaused() then
                ferme[zona] = ferme[zona] + 1
            elseif Libera(brain, f) then
                if not Lavora(brain, g, f, zona) then ferme[zona] = ferme[zona] + 1 end
            end
        end
    end
    for i = 1, table.getn(ZONE) do
        local zona = ZONE[i]
        local campioni = P.Occupate[zona]
        if quante[zona] > 0 then
            table.insert(campioni, { Tick = g.Tick, Ferme = ferme[zona], Finite = quante[zona] })
        end
        while campioni[1] and g.Tick - campioni[1].Tick >= FINESTRA_OCCUPATE do table.remove(campioni, 1) end
    end
end

local function CampionaFermi(brain, tick)
    local campioni = brain.Produzione.Fermi
    local senza, tutte = Cantieri.Fermi(brain)
    table.insert(campioni, { Tick = tick, Senza = senza, Tutte = tutte })
    while tick - campioni[1].Tick >= FINESTRA_FERMI do table.remove(campioni, 1) end
end

------------------------------------------------------------------------------------------------

local function Riferisci(brain, g)
    local P = brain.Produzione
    local parti = Parti(brain)
    local no = {}
    for motivo in P.No do table.insert(no, motivo) end
    table.sort(no)
    for i = 1, table.getn(no) do no[i] = no[i] .. ':' .. P.No[no[i]] end
    local zone = {}
    for i = 1, table.getn(ZONE) do
        local zona = ZONE[i]
        local s = P.Stato[zona]
        zone[i] = string.format('%s=%d/%d occupate=%s', zona, s.Quante, s.Regge, Numero(s.Occupate, '%.2f'))
    end
    local o = P.Ordinati
    Diario.Scrivi(brain, 'produzione', string.format(
        'parti=%d/%d/%d/%d ingegneri=%d/%d forza=%d/%d fermi=%.1f %s '
        .. 'ordini=ingegnere:%d,esploratore:%d,terra:%d,aria:%d no=%s',
        math.floor(parti.terra), math.floor(parti.aria), math.floor(parti.mare), math.floor(parti.difese), g.Quanti,
        g.Tetto, math.floor(g.Forza), math.floor(P.ForzaServe), MediaFermi(P), table.concat(zone, ' '),
        o.ingegnere, o.esploratore, o.terra, o.aria, no[1] and table.concat(no, ',') or '-'))
    P.No = {}
    P.Ordinati = { ingegnere = 0, esploratore = 0, terra = 0, aria = 0 }
end

local function Giro(brain)
    local P = brain.Produzione
    local tick = GetGameTick()
    local inizio = GetSystemTimeSecondsOnlyForProfileUse()
    -- prima di decidere: al primo giro le mani ferme devono già contare
    CampionaFermi(brain, tick)
    local finite, perZona, costruite = Finite(brain)
    -- una fabbrica di supporto sa fare le unità del suo livello solo se c'è la principale: il ricordo non dura
    if tick >= P.ProssimoConto then P.Primo = {} end
    local g = Conta(brain, finite, tick)
    if tick >= P.ProssimoConto then
        P.ProssimoConto = tick + OGNI_CONTO
        P.ForzaServe = FORZA_PER_MASSA * MassaDelleMani(brain)
        Fabbriche(brain, perZona, costruite)
        Valuta(brain, g)
    end
    Ordini(brain, g, finite)
    if tick >= P.ProssimaRiga then
        P.ProssimaRiga = tick + OGNI_RIGA
        Riferisci(brain, g)
    end
    P.Millisecondi = math.max(P.Millisecondi, (GetSystemTimeSecondsOnlyForProfileUse() - inizio) * 1000)
end

local function Ciclo(brain)
    while true do
        Giro(brain)
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(DURATA_GIRO + 1)
    end
end

function Crea(brain)
    brain.Produzione = {
        Elenchi = Elenchi(brain),
        Primo = {}, -- [elenco][UnitId della fabbrica] = blueprint, o false
        Dal = {}, -- [fabbrica] = tick dell'ultimo ordine
        Riservate = {}, -- [fabbrica] = true: la prende un potenziamento
        Ordini = {}, -- [fabbrica] = { Tipo, Id, Dal, Nato }
        Chieste = {}, -- [zona] = la richiesta aperta
        Presto = {}, -- [zona] = tick dell'ultimo esploratore passato davanti agli ingegneri
        Numero = 0,
        Occupate = { terra = {}, aria = {} }, -- { Tick, Ferme, Finite }
        Fermi = {}, -- { Tick, Senza, Tutte }
        Stato = {}, -- [zona] = { Quante, Regge, Occupate, Massa }, dall'ultimo conto
        ForzaServe = 0,
        Risposta = false,
        No = {},
        Ordinati = { ingegnere = 0, esploratore = 0, terra = 0, aria = 0 },
        ProssimoConto = 0,
        ProssimaRiga = OGNI_RIGA,
        Millisecondi = 0, -- del giro più lento
    }
end

function Avvia(brain)
    brain:ForkThread(Ciclo)
end
