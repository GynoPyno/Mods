-- La scena di prova della base: serve a chiedere al motore vero quello che il finto non può dire
-- (se accetta i posti, se mette gli edifici proprio lì, se le unità escono dalle fabbriche).

local Diario = import('/mods/AI-Ultimate/lua/diario.lua')
local Base = import('/mods/AI-Ultimate/lua/base.lua')
local Pianta = import('/mods/AI-Ultimate/lua/pianta.lua')

local ATTESA_POSTO = 300 -- tick
local ATTESA_COSTRUZIONE = 1500 -- tick: l'antiatomica da sola ne chiede circa 900 con la costruzione x2
local VICINO_AL_GIACIMENTO = 45

-- Un blueprint per fazione: UEF, Aeon, Cybran, Seraphim
EDIFICI = {
    ['0101'] = { 'ueb0101', 'uab0101', 'urb0101', 'xsb0101' },
    ['0102'] = { 'ueb0102', 'uab0102', 'urb0102', 'xsb0102' },
    ['1101'] = { 'ueb1101', 'uab1101', 'urb1101', 'xsb1101' },
    ['1102'] = { 'ueb1102', 'uab1102', 'urb1102', 'xsb1102' },
    ['1103'] = { 'ueb1103', 'uab1103', 'urb1103', 'xsb1103' },
    ['1105'] = { 'ueb1105', 'uab1105', 'urb1105', 'xsb1105' },
    ['1201'] = { 'ueb1201', 'uab1201', 'urb1201', 'xsb1201' },
    ['1301'] = { 'ueb1301', 'uab1301', 'urb1301', 'xsb1301' },
    ['2101'] = { 'ueb2101', 'uab2101', 'urb2101', 'xsb2101' },
    ['2104'] = { 'ueb2104', 'uab2104', 'urb2104', 'xsb2104' },
    ['2204'] = { 'ueb2204', 'uab2204', 'urb2204', 'xsb2204' },
    ['2301'] = { 'ueb2301', 'uab2301', 'urb2301', 'xsb2301' },
    ['2302'] = { 'ueb2302', 'uab2302', 'urb2302', 'xsb2302' },
    ['3101'] = { 'ueb3101', 'uab3101', 'urb3101', 'xsb3101' },
    ['4201'] = { 'ueb4201', 'uab4201', 'urb4201', 'xsb4201' },
    ['4202'] = { 'ueb4202', 'uab4202', 'urb4202', 'xsb4202' },
    -- i Cybran non hanno lo scudo T3: è un potenziamento di quello T2
    ['4301'] = { 'ueb4301', 'uab4301', 'urb4202', 'xsb4301' },
    ['4302'] = { 'ueb4302', 'uab4302', 'urb4302', 'xsb4302' },
}
INGEGNERI = { 'uel0309', 'ual0309', 'url0309', 'xsl0309' }
CARRI = { 'uel0201', 'ual0201', 'url0107', 'xsl0201' }

-- L'ordine conta: ogni posto dipende da quello che c'è già
local LISTA = {
    '0101', '1101', '1101', '1102', '1103', '1103', '1103', '1103', '1101', '1101', '1101', '1101', '0101',
    '0102', '3101', '2301', '2301', '2204', '1201', '4202', '0101', '1201', '2301', '2301', '2301', '2204',
    '2204', '0102', '4202', '1105', '1105', '1105', '1105', '1301', '4301', '1301', '0102', '2204', '2204',
    '2204', '2301', '2301', '2301', '0101', '1301', '4301', '4302', '2302', '1301', '1301', '1301', '4301',
    '4201', '4201', '2301', '2301', '2301', '2204', '2204', '2204',
}
local COSTRUITI = { '1101', '2101', '2104', '1201', '2301', '4202', '4302', '0101', '3101' }
local GIACIMENTI = { ['1102'] = 'idro', ['1103'] = 'massa' }

local function Scrivi(brain, testo)
    Diario.Scrivi(brain, 'prova', 'base ' .. testo)
end

local function Viva(u) return not (u:BeenDestroyed() or u.Dead) end

local function Sul(x, z) return { x, GetSurfaceHeight(x, z), z } end

local function Saltato(brain, conti, id, motivo)
    conti.Saltati = conti.Saltati + 1
    Scrivi(brain, string.format('saltato cosa=%s motivo=%s', id, motivo))
end

local function Chiedi(brain, conti, chiave, id)
    local inizio = GetGameTick()
    while true do
        local punto, motivo = Base.Posto(brain, chiave, id)
        if punto then return punto end
        if GetGameTick() - inizio >= ATTESA_POSTO then
            Saltato(brain, conti, id, motivo)
            return nil
        end
        -- WaitTicks(n) aspetta n - 1 tick
        WaitTicks(3)
    end
end

-- La coda della riga: se l'edificio nato occupa proprio il rettangolo del punto chiesto
local function Confronto(conti, unita, id, punto)
    local vero = { unita:GetSkirtRect() }
    local atteso = { Pianta.Rettangolo(id, punto[1], punto[3]) }
    for i = 1, 4 do
        if math.abs(vero[i] - atteso[i]) > 0.01 then
            conti.Diversi = conti.Diversi + 1
            return string.format('uguale=no vero=%.1f,%.1f,%.1f,%.1f atteso=%.1f,%.1f,%.1f,%.1f',
                vero[1], vero[2], vero[3], vero[4], atteso[1], atteso[2], atteso[3], atteso[4])
        end
    end
    return 'uguale=si'
end

-- I posti dei giacimenti vicini alla partenza, i più vicini per primi
local function Giacimenti(brain, tipo)
    local x, z = brain:GetArmyStartPos()
    local posti = {}
    for i = 1, table.getn(brain.Economia.Posti) do
        local p = brain.Economia.Posti[i]
        local d = VDist2(x, z, p.Posizione[1], p.Posizione[3])
        if p.Tipo == tipo and d <= VICINO_AL_GIACIMENTO then
            table.insert(posti, { Punto = p.Posizione, Distanza = d })
        end
    end
    table.sort(posti, function(a, b)
        if a.Distanza ~= b.Distanza then return a.Distanza < b.Distanza end
        if a.Punto[1] ~= b.Punto[1] then return a.Punto[1] < b.Punto[1] end
        return a.Punto[3] < b.Punto[3]
    end)
    return posti
end

local function Crea(brain, conti)
    local fazione = brain:GetFactionIndex()
    local liberi = { massa = Giacimenti(brain, 'massa'), idro = Giacimenti(brain, 'idro') }
    for i = 1, table.getn(LISTA) do
        local id = EDIFICI[LISTA[i]][fazione]
        local tipo = GIACIMENTI[LISTA[i]]
        local punto
        if tipo then
            local posto = table.remove(liberi[tipo], 1)
            if posto then
                punto = posto.Punto
            else
                Saltato(brain, conti, id, 'nessun giacimento')
            end
        else
            punto = Chiedi(brain, conti, 'scena' .. i, id)
        end
        if punto then
            local u = CreateUnitHPR(id, brain.Army, punto[1], punto[2], punto[3], 0, 0, 0)
            WaitTicks(3)
            conti.Creati = conti.Creati + 1
            local esito = 'uguale=- sparito=si'
            if Viva(u) then esito = Confronto(conti, u, id, punto) end
            Scrivi(brain, string.format('creato cosa=%s x=%.1f z=%.1f %s', id, punto[1], punto[3], esito))
        end
    end
end

local function NonCostruito(brain, id, motivo)
    Scrivi(brain, string.format('non costruito cosa=%s motivo=%s', id, motivo))
end

local function Delle(brain, id) return brain:GetListOfUnits(categories[id], false) end

-- Solo quello che manca: il gioco conta come entrata tutto ciò che si regala
local function Riempi(brain)
    for _, r in ipairs({ { 'ENERGY', 'Economy_MaxStorage_Energy' }, { 'MASS', 'Economy_MaxStorage_Mass' } }) do
        local manca = brain:GetArmyStat(r[2], 0).Value - brain:GetEconomyStored(r[1])
        if manca > 0 then brain:GiveResource(r[1], manca) end
    end
end

-- Qui si provano i posti, non l'economia: niente deve fermarsi perché mancano risorse
local function Rifornisci(brain)
    while true do
        Riempi(brain)
        WaitTicks(11)
    end
end

local function Costruisci(brain, conti, ingegnere, chiave, id, punto)
    if not Viva(ingegnere) then
        NonCostruito(brain, id, 'mai cominciato')
        return
    end
    local prima = {}
    local presenti = Delle(brain, id)
    for i = 1, table.getn(presenti) do prima[presenti[i]] = true end
    IssueBuildMobile({ ingegnere }, punto, id, {})

    local inizio = GetGameTick()
    local nato = nil
    while GetGameTick() - inizio < ATTESA_COSTRUZIONE do
        WaitTicks(2)
        if not nato then
            local ora = Delle(brain, id)
            for i = 1, table.getn(ora) do
                local p = ora[i]:GetPosition()
                if not prima[ora[i]] and VDist2(p[1], p[3], punto[1], punto[3]) <= 3 then nato = ora[i] end
            end
            -- la prenotazione scade se non la si chiede più, e l'ingegnere può metterci molto ad arrivare.
            -- Nato l'edificio non si chiede: la prenotazione è consumata e ne partirebbe un'altra
            if not nato then Base.Posto(brain, chiave, id) end
        end
        if nato and Viva(nato) and nato:GetFractionComplete() >= 1 then
            local p = nato:GetPosition()
            local scarto = VDist2(p[1], p[3], punto[1], punto[3])
            Scrivi(brain, string.format('costruito cosa=%s secondi=%d scarto=%.1f %s',
                id, math.floor((GetGameTick() - inizio) / 10), scarto, Confronto(conti, nato, id, punto)))
            return
        end
    end
    NonCostruito(brain, id, nato and 'a meta' or 'mai cominciato')
    -- altrimenti il prossimo ordine resta in coda dietro a questo
    if Viva(ingegnere) then IssueClearCommands({ ingegnere }) end
end

local function Mano(brain, conti, ingegnere, lavoro)
    local fazione = brain:GetFactionIndex()
    while Viva(ingegnere) and lavoro.Prossimo <= table.getn(COSTRUITI) do
        local i = lavoro.Prossimo
        lavoro.Prossimo = i + 1
        local id = EDIFICI[COSTRUITI[i]][fazione]
        local punto = Chiedi(brain, conti, 'mano' .. i, id)
        if punto then Costruisci(brain, conti, ingegnere, 'mano' .. i, id, punto) end
    end
    lavoro.Finite = lavoro.Finite + 1
end

local function Ingegneri(brain, conti)
    local fazione = brain:GetFactionIndex()
    local x, z = brain:GetArmyStartPos()
    local lavoro = { Prossimo = 1, Finite = 0 }
    -- nascono nelle corsie delle fabbriche: sulla partenza adesso può esserci un edificio
    local dove = {}
    local cose = brain.Base.Pianta.Cose
    for i = 1, table.getn(cose) do
        if cose[i].Uscita and not dove[2] then table.insert(dove, Sul(cose[i].Uscita[1], cose[i].Uscita[2])) end
    end
    for i = 1, 2 do
        local p = dove[i] or Sul(x + 8 * i - 12, z)
        local ingegnere = CreateUnitHPR(INGEGNERI[fazione], brain.Army, p[1], p[2], p[3], 0, 0, 0)
        brain:ForkThread(Mano, conti, ingegnere, lavoro)
    end
    while lavoro.Finite < 2 do WaitTicks(11) end
    -- morti tutti e due gli ingegneri: quello che resta si dice lo stesso
    for i = lavoro.Prossimo, table.getn(COSTRUITI) do
        NonCostruito(brain, EDIFICI[COSTRUITI[i]][fazione], 'mai cominciato')
    end
end

local function Uscite(brain)
    local P = brain.Base.Pianta
    local idCarro = CARRI[brain:GetFactionIndex()]
    Pianta.Aggiorna(P)
    local quante, fabbriche = 0, {}
    for i = 1, table.getn(P.Cose) do
        local c = P.Cose[i]
        if c.Stato == 'nostra' and c.Ruolo == 'terra' and Viva(c.Unita) and c.Unita:GetFractionComplete() >= 1 then
            quante = quante + 1
            fabbriche[c.Unita] = { X = c.X, Z = c.Z }
            if c.Uscita then
                IssueFactoryRallyPoint({ c.Unita }, Sul(c.Uscita[1], c.Uscita[2]))
            else
                Scrivi(brain, string.format('fabbrica senza uscita x=%.1f z=%.1f', c.X, c.Z))
            end
            IssueBuildFactory({ c.Unita }, idCarro, 2)
        end
    end
    WaitSeconds(40)

    local carri, daMandare, usciti = {}, {}, 0
    local tutti = Delle(brain, idCarro)
    for i = 1, table.getn(tutti) do
        local u = tutti[i]
        local fabbrica = u.originalBuilder and fabbriche[u.originalBuilder]
        if fabbrica and Viva(u) and u:GetFractionComplete() >= 1 then
            local p = u:GetPosition()
            local uscito = VDist2(p[1], p[3], fabbrica.X, fabbrica.Z) > 6
            if uscito then usciti = usciti + 1 end
            table.insert(carri, { Unita = u, Fabbrica = fabbrica, X = p[1], Z = p[3], Uscito = uscito })
            table.insert(daMandare, u)
        end
    end
    local fuori = brain.Base.Uscite and brain.Base.Uscita
    if fuori and daMandare[1] then IssueMove(daMandare, Sul(fuori[1], fuori[2])) end
    WaitSeconds(60)

    local arrivati = 0
    for i = 1, table.getn(carri) do
        local c = carri[i]
        local morto = not Viva(c.Unita)
        -- di un carro morto resta il posto del primo controllo
        if not morto then
            local p = c.Unita:GetPosition()
            c.X, c.Z = p[1], p[3]
        end
        local arrivato = '-'
        if fuori then
            arrivato = 'no'
            if not morto and VDist2(c.X, c.Z, fuori[1], fuori[2]) <= 25 then
                arrivato = 'si'
                arrivati = arrivati + 1
            end
        end
        if not c.Uscito or arrivato == 'no' then
            Scrivi(brain, string.format('carro x=%.1f z=%.1f fabbrica=%.1f,%.1f uscito=%s arrivato=%s morto=%s',
                c.X, c.Z, c.Fabbrica.X, c.Fabbrica.Z, c.Uscito and 'si' or 'no', arrivato, morto and 'si' or 'no'))
        end
    end
    Scrivi(brain, string.format('uscite fabbriche=%d carri=%d usciti=%d arrivati=%s',
        quante, table.getn(carri), usciti, fuori and tostring(arrivati) or '-'))
end

local function Fotografia(brain)
    local P = brain.Base.Pianta
    Pianta.Aggiorna(P)
    for i = 1, table.getn(P.Cose) do
        local c = P.Cose[i]
        Scrivi(brain, string.format('cosa %s %s %d %.1f %.1f %.1f %.1f', c.Id, c.Ruolo, c.Livello, c.X0, c.Z0, c.X1, c.Z1))
    end
    for i = 1, table.getn(P.Cose) do
        local c = P.Cose[i].Corsia
        if c then Scrivi(brain, string.format('corsia %.1f %.1f %.1f %.1f %s', c.X0, c.Z0, c.X1, c.Z1, c.Lato)) end
    end
end

local function Scena(brain)
    WaitSeconds(5)
    local conti = { Creati = 0, Saltati = 0, Diversi = 0 }
    Crea(brain, conti)
    local filo = brain:ForkThread(Rifornisci)
    Ingegneri(brain, conti)
    Uscite(brain)
    KillThread(filo)
    Fotografia(brain)
    Scrivi(brain, string.format('fine creati=%d saltati=%d diversi=%d rifiuti=%d', conti.Creati, conti.Saltati, conti.Diversi,
        brain.Base.Rifiuti))
end

function Avvia(brain)
    Diario.Canali.prova = true
    brain:ForkThread(Scena)
end
