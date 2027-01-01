-- La scena di prova dell'attacco: scudi, riparazioni, fuga e difese chiesti al gioco vero.
-- Ogni pezzo parte al suo secondo dall'inizio, o subito se il precedente ha sforato.

local Diario = import('/mods/AI-Ultimate/lua/diario.lua')
local Emergenza = import('/mods/AI-Ultimate/lua/emergenza.lua')
local Base = import('/mods/AI-Ultimate/lua/base.lua')
local Cantieri = import('/mods/AI-Ultimate/lua/cantieri.lua')
local Tabelle = import('/mods/AI-Ultimate/lua/scena_base.lua')

local ATTESA_POSTO = 300 -- tick
local FUGA_MINIMO, FUGA_MASSIMO = 130, 220 -- distanza dalla partenza del giacimento della fuga
local BORDO = 5
local FORZA_FUGA = 4 -- degli ingegneri della fuga: la fabbrica deve durare più dell'arrivo dei carri

-- Un blueprint per fazione: UEF, Aeon, Cybran, Seraphim
RADAR = { 'ueb3201', 'uab3201', 'urb3201', 'xsb3201' }
INGEGNERI_T1 = { 'uel0105', 'ual0105', 'url0105', 'xsl0105' }
CARRI_T2 = { 'uel0202', 'ual0202', 'url0202', 'xsl0202' }

local function Scrivi(brain, testo)
    Diario.Scrivi(brain, 'prova', 'attacco ' .. testo)
end

local function Saltato(brain, cosa, motivo)
    Scrivi(brain, string.format('saltato cosa=%s motivo=%s', cosa, motivo))
end

local function Viva(u) return u ~= nil and not (u:BeenDestroyed() or u.Dead) end

local function Vive(lista)
    local vive = {}
    for i = 1, table.getn(lista) do
        if Viva(lista[i]) then table.insert(vive, lista[i]) end
    end
    return vive
end

local function Intero(x) return math.floor(x + 0.5) end
local function SiNo(x) return x and 'si' or 'no' end
local function Sul(x, z) return { x, GetSurfaceHeight(x, z), z } end

local function Casa(brain)
    local x, z = brain:GetArmyStartPos()
    return Sul(x, z)
end

local function Crea(brain, id, x, z, armata)
    local p = Sul(x, z)
    return CreateUnitHPR(id, armata or brain.Army, p[1], p[2], p[3], 0, 0, 0)
end

local function Distruggi(lista)
    local vive = Vive(lista)
    for i = 1, table.getn(vive) do vive[i]:Destroy() end
end

local function Carica(carri, meta)
    local vivi = Vive(carri)
    if vivi[1] then IssueAggressiveMove(vivi, meta) end
end

local function Secondo()
    -- WaitTicks(n) aspetta n - 1 tick
    WaitTicks(11)
end

local function Fino(inizio, secondi)
    local mancano = inizio + secondi * 10 - GetGameTick()
    if mancano > 0 then WaitTicks(mancano + 1) end
end

-- Qui non si prova l'economia: niente deve fermarsi perché mancano risorse
local function Rifornisci(brain)
    while true do
        for _, r in ipairs({ { 'ENERGY', 'Economy_MaxStorage_Energy' }, { 'MASS', 'Economy_MaxStorage_Mass' } }) do
            local manca = brain:GetArmyStat(r[2], 0).Value - brain:GetEconomyStored(r[1])
            if manca > 0 then brain:GiveResource(r[1], manca) end
        end
        WaitTicks(11)
    end
end

------------------------------------------------------------------------------------------------
-- La base

local function Chiedi(brain, chiave, id)
    local inizio = GetGameTick()
    while true do
        local punto, motivo = Base.Posto(brain, chiave, id)
        if punto then return punto end
        if motivo ~= 'in calcolo' or GetGameTick() - inizio >= ATTESA_POSTO then
            Saltato(brain, id, motivo)
            return nil
        end
        WaitTicks(3)
    end
end

local function LaBase(brain, scena)
    local fazione = brain:GetFactionIndex()
    local E = Tabelle.EDIFICI
    local lista = {
        { E['1101'], 'vecchio' }, { E['1101'] }, { E['1101'] }, { E['1101'] },
        { E['1301'], 'generatore' }, { E['1301'] },
        { E['4202'], 1 }, { E['4202'], 2 }, { E['4202'], 3 },
        { E['0101'], 'fabbrica' }, { RADAR }, { E['2301'] }, { E['2301'] },
    }
    for i = 1, table.getn(lista) do
        local id, nome = lista[i][1][fazione], lista[i][2]
        local punto = Chiedi(brain, 'attacco' .. i, id)
        if punto then
            local u = Crea(brain, id, punto[1], punto[3])
            if type(nome) == 'number' then
                scena.Scudi[nome] = u
            elseif nome then
                scena[nome] = u
            end
            WaitTicks(3)
        end
    end
    local casa = Casa(brain)
    for i = 1, 8 do
        local angolo = i * math.pi / 4
        local id = i <= 6 and INGEGNERI_T1[fazione] or Tabelle.INGEGNERI[fazione]
        Crea(brain, id, casa[1] + 8 * math.cos(angolo), casa[3] + 8 * math.sin(angolo))
    end
end

------------------------------------------------------------------------------------------------
-- La ricarica degli scudi e la riparazione

local function Scudo(u)
    if Viva(u) then return u.MyShield end
    return nil
end

local function VitaScudo(u)
    local s = Scudo(u)
    if s then return tostring(Intero(s:GetHealth())) end
    return '-'
end

local function PercentoScudo(u)
    local s = Scudo(u)
    if s then return tostring(Intero(100 * s:GetHealth() / s:GetMaxHealth())) end
    return '-'
end

local function Percento(u)
    if Viva(u) then return tostring(Intero(100 * u:GetHealth() / u:GetMaxHealth())) end
    return '-'
end

local function Stato(u)
    if Viva(u) then
        if u:IsUnitState('Repairing') then return 'Repairing' end
        if u:IsUnitState('Reclaiming') then return 'Reclaiming' end
        if u:IsUnitState('Guarding') then return 'Guarding' end
    end
    return '-'
end

local function Consumi(u)
    if Viva(u) then
        return tostring(Intero(u:GetConsumptionPerSecondEnergy())), tostring(Intero(u:GetConsumptionPerSecondMass()))
    end
    return '-', '-'
end

local function Riservati(brain, scena)
    local casa = Casa(brain)
    local id = Tabelle.INGEGNERI[brain:GetFactionIndex()]
    for i = 1, 2 do
        local x, z = casa[1] + 12, casa[3] + 4 * i
        if Viva(scena.Scudi[i]) then
            local p = scena.Scudi[i]:GetPosition()
            x, z = p[1] + 6, p[3]
        end
        local u = Crea(brain, id, x, z)
        -- nello stesso tick: un attimo dopo Cantieri lo avrebbe già preso
        Cantieri.Riserva(brain, u, true)
        scena.Riservati[i] = u
    end
end

local function Ricarica(brain, scena)
    Riservati(brain, scena)
    local ripara, guarda = scena.Riservati[1], scena.Riservati[2]
    -- la guardia prima del colpo: è il colpo che fa partire la riparazione di chi è di guardia
    if Viva(guarda) and Viva(scena.Scudi[2]) then IssueGuard({ guarda }, scena.Scudi[2]) end
    Secondo()
    local quanti = 0
    for i = 1, 3 do
        local s = Scudo(scena.Scudi[i])
        if s then
            -- un colpo vero, non AdjustHealth: la ricarica propria dorme a scudo pieno e la sveglia solo il danno.
            -- Chi colpisce non può essere il suo edificio, o non conta
            s:ApplyDamage(Viva(scena.fabbrica) and scena.fabbrica or ripara, math.floor(s:GetMaxHealth() / 2), Vector(1, 0, 0), 'Normal', false)
            quanti = quanti + 1
        end
    end
    if quanti == 0 then
        Saltato(brain, 'ricarica', 'nessuno scudo')
        return
    end
    if Viva(ripara) and Viva(scena.Scudi[1]) then IssueRepair({ ripara }, scena.Scudi[1]) end
    for secondi = 1, 20 do
        Secondo()
        local energia, massa = Consumi(ripara)
        Scrivi(brain, string.format('ricarica secondi=%d repair=%s guard=%s solo=%s stato_repair=%s stato_guard=%s energia=%s massa=%s',
            secondi, VitaScudo(scena.Scudi[1]), VitaScudo(scena.Scudi[2]), VitaScudo(scena.Scudi[3]),
            Stato(ripara), Stato(guarda), energia, massa))
    end
end

local function Piena(u) return not Viva(u) or u:GetHealth() >= u:GetMaxHealth() end

local function Ripara(brain, scena)
    local bersagli = { scena.fabbrica, scena.generatore }
    if not (Viva(bersagli[1]) or Viva(bersagli[2])) then
        Saltato(brain, 'ripara', 'niente da riparare')
    elseif not Vive(scena.Riservati)[1] then
        Saltato(brain, 'ripara', 'ingegneri distrutti')
    else
        for i = 1, 2 do
            local b, u = bersagli[i], scena.Riservati[i]
            if Viva(b) then
                b:SetHealth(b, b:GetMaxHealth() / 2)
                if Viva(u) then
                    IssueClearCommands({ u })
                    IssueRepair({ u }, b)
                end
            end
        end
        for secondi = 1, 40 do
            Secondo()
            local energia, massa = Consumi(scena.Riservati[1])
            Scrivi(brain, string.format('ripara secondi=%d fabbrica=%s generatore=%s massa=%s energia=%s',
                secondi, Percento(bersagli[1]), Percento(bersagli[2]), massa, energia))
            if Piena(bersagli[1]) and Piena(bersagli[2]) then break end
        end
    end
    for i = 1, 2 do
        if Viva(scena.Riservati[i]) then
            Cantieri.Riserva(brain, scena.Riservati[i], false)
            scena.Riservati[i]:Destroy()
        end
    end
end

-- Un nostro generatore finito, recuperato da un T1: quanta massa rende, e che cosa succede a vita e completamento
local function Recupera(brain, scena)
    local vecchio = scena.vecchio
    if not Viva(vecchio) then
        Saltato(brain, 'recupera', 'niente da recuperare')
        return
    end
    local p = vecchio:GetPosition()
    local u = Crea(brain, INGEGNERI_T1[brain:GetFactionIndex()], p[1] + 4, p[3])
    if not Viva(u) then
        Saltato(brain, 'recupera', 'ingegneri distrutti')
        return
    end
    Cantieri.Riserva(brain, u, true)
    -- in `attacco3` un ingegnere dell'IA lo riparava mentre questo lo recuperava
    local riparare = Emergenza.Richieste
    Emergenza.Richieste = function() return {} end
    Secondo()
    local prima = brain:GetArmyStat('Economy_Reclaimed_Mass', 0).Value
    if Viva(vecchio) and Viva(u) then IssueReclaim({ u }, vecchio) end
    local dopo = 0
    for secondi = 1, 20 do
        Secondo()
        Scrivi(brain, string.format('recupera secondi=%d vita=%s completo=%s stato=%s lui=%s massa=%d', secondi, Percento(vecchio),
            Viva(vecchio) and tostring(Intero(100 * vecchio:GetFractionComplete())) or '-', Stato(u),
            Viva(u) and SiNo(u:GetFocusUnit() == vecchio) or '-',
            Intero(brain:GetArmyStat('Economy_Reclaimed_Mass', 0).Value - prima)))
        -- la massa arriva alla fine: qualche secondo in più per vederla tutta
        if not Viva(vecchio) then dopo = dopo + 1 end
        if dopo == 4 then break end
    end
    Emergenza.Richieste = riparare
    if Viva(u) then
        Cantieri.Riserva(brain, u, false)
        u:Destroy()
    end
end

------------------------------------------------------------------------------------------------
-- La fuga

local function PrimoNemico(brain)
    for i = 1, table.getn(ArmyBrains) do
        if i ~= brain.Army and IsEnemy(brain.Army, i) and not ArmyIsCivilian(i) and not ArmyIsOutOfGame(i) then
            return ArmyBrains[i]
        end
    end
    return nil
end

-- Il giacimento di massa più lontano fra quelli adatti, e dove nascono i carri: 60 più in là, raggiungibile anche quello
local function Giacimento(brain)
    local NavUtils = import('/lua/sim/navutils.lua')
    local casa = Casa(brain)
    local scelto, carri, verso, lontano = nil, nil, nil, FUGA_MINIMO
    local posti = brain.Economia.Posti
    for i = 1, table.getn(posti) do
        local p = posti[i]
        local d = VDist2(casa[1], casa[3], p.Posizione[1], p.Posizione[3])
        if p.Tipo == 'massa' and p.Stato == 'libero' and not p.Acqua and d > lontano and d < FUGA_MASSIMO
            and NavUtils.CanPathTo('Land', casa, p.Posizione) then
            local dx, dz = (p.Posizione[1] - casa[1]) / d, (p.Posizione[3] - casa[3]) / d
            local x, z = p.Posizione[1] + 60 * dx, p.Posizione[3] + 60 * dz
            if x >= BORDO and x <= ScenarioInfo.size[1] - BORDO and z >= BORDO and z <= ScenarioInfo.size[2] - BORDO
                and GetTerrainHeight(x, z) >= GetSurfaceHeight(x, z) and NavUtils.CanPathTo('Land', casa, Sul(x, z)) then
                scelto, carri, verso, lontano = Sul(p.Posizione[1], p.Posizione[3]), Sul(x, z), { dx, dz }, d
            end
        end
    end
    return scelto, carri, verso
end

-- Dove mettere la fabbrica della fuga: accanto al giacimento, non sopra
local function PostoFuga(brain, id, giacimento)
    for lontano = 8, 24, 4 do
        for i = 0, 7 do
            local angolo = i * math.pi / 4
            local p = Sul(math.floor(giacimento[1] + lontano * math.cos(angolo)), math.floor(giacimento[3] + lontano * math.sin(angolo)))
            if brain:CanBuildStructureAt(id, p) then return p end
        end
    end
    return nil
end

local function CantiereFuga(brain)
    local lavori = brain.Cantieri.Lavori
    for i = 1, table.getn(lavori) do
        if lavori[i].Chiave == 'scena:fuga' then return lavori[i].Bersaglio end
    end
    return nil
end

local function StatoFuga(brain, ingegneri, carri)
    local vivi, inFuga, vicino = 0, 0, nil
    for i = 1, table.getn(ingegneri) do
        local u = ingegneri[i]
        if Viva(u) then
            vivi = vivi + 1
            local m = brain.Cantieri.PerUnita[u]
            if m and m.Fuga then inFuga = inFuga + 1 end
            local p = u:GetPosition()
            local vivi_carri = Vive(carri)
            for j = 1, table.getn(vivi_carri) do
                local q = vivi_carri[j]:GetPosition()
                local d = VDist2(p[1], p[3], q[1], q[3])
                if not vicino or d < vicino then vicino = d end
            end
        end
    end
    return string.format('vivi=%d in_fuga=%d distanza_carro=%s', vivi, inFuga,
        vicino and tostring(Intero(vicino)) or '-')
end

local function Fuga(brain)
    local nemico = PrimoNemico(brain)
    if not nemico then
        Saltato(brain, 'fuga', 'nessun nemico')
        return
    end
    local giacimento, dove, verso = Giacimento(brain)
    if not giacimento then
        Saltato(brain, 'fuga', 'nessun giacimento')
        return
    end

    -- l'economia manderebbe i due altrove: il cantiere lo chiede la scena, con la voce che passa davanti a tutte
    local idFabbrica = Tabelle.EDIFICI['0101'][brain:GetFactionIndex()]
    local posto = PostoFuga(brain, idFabbrica, giacimento)
    if not posto then
        Saltato(brain, 'fuga', 'nessun posto')
        return
    end
    Cantieri.Elenco(brain, 'scena_fuga', { {
        Chiave = 'scena:fuga', Voce = 'Energia', Lato = 'economia', Blueprint = idFabbrica, Posizione = posto,
    } })

    local ingegneri = {}
    local idIngegnere = INGEGNERI_T1[brain:GetFactionIndex()]
    for i = 1, 2 do
        local fianco = 2 * i - 3
        ingegneri[i] = Crea(brain, idIngegnere, giacimento[1] - 10 * verso[1] - fianco * verso[2],
            giacimento[3] - 10 * verso[2] + fianco * verso[1])
        if Viva(ingegneri[i]) then ingegneri[i]:SetBuildRate(FORZA_FUGA) end
    end

    local cantiere, finito = nil, false
    local function Guarda()
        cantiere = CantiereFuga(brain) or cantiere
        if brain.Cantieri.Soddisfatte['scena:fuga'] then finito = true end
    end
    for _ = 1, 20 do
        Secondo()
        Guarda()
        if cantiere then break end
    end

    local carri = {}
    local idCarro = Tabelle.CARRI[nemico:GetFactionIndex()]
    for i = 1, 4 do
        local fianco = 3 * i - 7.5
        carri[i] = Crea(brain, idCarro, dove[1] - fianco * verso[2], dove[3] + fianco * verso[1], nemico.Army)
    end
    Carica(carri, giacimento)

    local ultimo = nil
    for secondi = 1, 60 do
        Secondo()
        Guarda()
        local stato = StatoFuga(brain, ingegneri, carri)
        if stato ~= ultimo then
            Scrivi(brain, string.format('fuga secondi=%d %s', secondi, stato))
            ultimo = stato
        end
    end
    Distruggi(carri)

    -- chi lo finisce può partire dalla base: a volte la strada da sola prende 40 secondi
    for _ = 1, 150 do
        Guarda()
        if finito then break end
        Secondo()
    end
    Guarda()
    Scrivi(brain, string.format('fuga fine vivi=%d finito=%s', table.getn(Vive(ingegneri)),
        cantiere and SiNo(finito) or '-'))
end

------------------------------------------------------------------------------------------------
-- L'attacco

-- Il primo punto della strada, guardata ogni 4, a più di `lontano` dalla partenza, o l'ultimo
local function SullaStrada(strada, casa, lontano)
    for i = 2, table.getn(strada) do
        local a, b = strada[i - 1], strada[i]
        local passi = math.max(1, math.ceil(VDist2(a[1], a[3], b[1], b[3]) / 4))
        for k = 1, passi do
            local x, z = a[1] + (b[1] - a[1]) * k / passi, a[3] + (b[3] - a[3]) * k / passi
            if VDist2(x, z, casa[1], casa[3]) > lontano then return { x, z } end
        end
    end
    local ultimo = strada[table.getn(strada)]
    return { ultimo[1], ultimo[3] }
end

local function TorretteFinite(brain)
    local quante = 0
    for i = 1, 3 do
        if brain.Cantieri.Soddisfatte['scena:' .. i] then quante = quante + 1 end
    end
    return quante
end

local function RigaAttacco(brain, scena, secondi, nemici)
    local difendono, fuga = 0, 0
    local mani = brain.Cantieri.Mani
    for i = 1, table.getn(mani) do
        if mani[i].Lavoro and mani[i].Lavoro.Voce == 'Difese' then difendono = difendono + 1 end
        if mani[i].Fuga then fuga = fuga + 1 end
    end
    Scrivi(brain, string.format('base secondi=%d attacco=%s nemici=%d torrette=%d/3 difendono=%d fuga=%d mani=%d scudi=%s,%s,%s',
        secondi, SiNo(brain.Pressione.Attacco), nemici, TorretteFinite(brain), difendono, fuga, table.getn(mani),
        PercentoScudo(scena.Scudi[1]), PercentoScudo(scena.Scudi[2]), PercentoScudo(scena.Scudi[3])))
end

local function Attacco(brain, scena)
    local nemico = PrimoNemico(brain)
    if not nemico then
        Saltato(brain, 'attacco', 'nessun nemico')
        return
    end
    local strada = brain.Base.Strada
    if not strada then
        Saltato(brain, 'attacco', 'nessuna strada')
        return
    end

    local idTorretta = Tabelle.EDIFICI['2301'][brain:GetFactionIndex()]
    local richieste = {}
    for i = 1, 3 do
        richieste[i] = { Chiave = 'scena:' .. i, Voce = 'Difese', Lato = 'militare', Blueprint = idTorretta }
    end
    Cantieri.Elenco(brain, 'scena', richieste)

    local casa = Casa(brain)
    local punto = SullaStrada(strada, casa, 110)
    local carri = {}
    local idCarro = CARRI_T2[nemico:GetFactionIndex()]
    for i = 1, 10 do
        carri[i] = Crea(brain, idCarro, punto[1] + 4 * (math.mod(i - 1, 5) - 2), punto[2] + 4 * math.floor((i - 1) / 5),
            nemico.Army)
    end
    Carica(carri, casa)

    -- in `attacco2` i carri sono morti senza toccare uno scudo: due si scaricano qui, per vedere chi li ricarica
    local colpiti = nil
    for giro = 1, 18 do
        WaitTicks(51)
        local nemici = table.getn(Vive(carri))
        RigaAttacco(brain, scena, 5 * giro, nemici)
        if brain.Pressione.Attacco and not colpiti then
            colpiti = giro
            for i = 1, 2 do
                local s = Scudo(scena.Scudi[i])
                if s and carri[1] then
                    s:ApplyDamage(Vive(carri)[1] or carri[1], math.floor(0.7 * s:GetHealth()), Vector(1, 0, 0), 'Normal', false)
                end
            end
        end
        if nemici == 0 and (not colpiti or giro - colpiti >= 8) then break end
    end
    Distruggi(carri)
end

local function Dopo(brain)
    WaitSeconds(40)
    local C = brain.Cantieri
    local sospesi, alLavoro = 0, 0
    for i = 1, table.getn(C.Lavori) do
        if C.Lavori[i].Stato == 'sospeso' then sospesi = sospesi + 1 end
    end
    for i = 1, table.getn(C.Mani) do
        if C.Mani[i].Lavoro then alLavoro = alLavoro + 1 end
    end
    Scrivi(brain, string.format('dopo torrette=%d/3 sospesi=%d mani_al_lavoro=%d/%d', TorretteFinite(brain), sospesi,
        alLavoro, table.getn(C.Mani)))
end

-- Il comandante ferito: tre carri accanto a lui e la vita al 45%. Nelle prove di prima non lo colpiva mai nessuno.
local function Comandante(brain)
    local C = brain.Comandante
    if not (C and C.Unita) then return end -- il modulo non gira, o non l'ha mai visto
    local u = C.Unita
    if not Viva(u) then return Saltato(brain, 'comandante', 'morto') end
    local nemico, strada = PrimoNemico(brain), brain.Base.Strada
    if not (nemico and strada) then return Saltato(brain, 'comandante', 'nessun nemico o nessuna strada') end
    local qui, casa = u:GetPosition(), Casa(brain)
    local da = { qui[1], qui[2], qui[3] } -- una copia: nel gioco quella tabella segue l'unità
    local punto = SullaStrada(strada, casa, 110)
    local dx, dz = punto[1] - da[1], punto[2] - da[3]
    local d = math.max(1, math.sqrt(dx * dx + dz * dz))
    local carri = {}
    for i = 1, 3 do
        carri[i] = Crea(brain, CARRI_T2[nemico:GetFactionIndex()], da[1] + 45 * dx / d + 4 * (i - 2), da[3] + 45 * dz / d,
            nemico.Army)
    end
    Carica(carri, da)
    WaitTicks(21)
    if Viva(u) then u:SetHealth(u, math.min(u:GetHealth(), 0.45 * u:GetMaxHealth())) end
    for giro = 1, 14 do
        WaitTicks(51)
        if not Viva(u) then
            Scrivi(brain, 'comandante morto')
            break
        end
        -- mezzo minuto di pericolo, poi deve tornare al lavoro
        if giro == 6 then Distruggi(carri) end
        local p, vivi, vicino = u:GetPosition(), Vive(carri), nil
        for i = 1, table.getn(vivi) do
            local q = vivi[i]:GetPosition()
            local lontano = VDist2(p[1], p[3], q[1], q[3])
            if not vicino or lontano < vicino then vicino = lontano end
        end
        Scrivi(brain, string.format('comandante secondi=%d stato=%s vita=%s x=%d z=%d spostato=%d carri=%d vicino=%s',
            5 * giro, C.Stato, Percento(u), Intero(p[1]), Intero(p[3]), Intero(VDist2(p[1], p[3], da[1], da[3])),
            table.getn(vivi), vicino and tostring(Intero(vicino)) or '-'))
    end
    Distruggi(carri)
end

local function Scena(brain)
    local inizio = GetGameTick()
    local scena = { Scudi = {}, Riservati = {} }
    local filo = brain:ForkThread(Rifornisci)
    Fino(inizio, 5)
    LaBase(brain, scena)
    Fino(inizio, 40)
    Ricarica(brain, scena)
    Fino(inizio, 65)
    Ripara(brain, scena)
    Recupera(brain, scena)
    Fino(inizio, 130)
    Fuga(brain)
    Fino(inizio, 270)
    Attacco(brain, scena)
    Dopo(brain)
    Comandante(brain)
    KillThread(filo)
    Scrivi(brain, 'fine')
end

function Avvia(brain)
    Diario.Canali.prova = true
    brain:ForkThread(Scena)
end
