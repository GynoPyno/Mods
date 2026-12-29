-- Disegna a inizio partita come l'IA ha diviso la mappa: confini delle zone, giacimenti, passaggi stretti.
-- Solo terreno, uguale per tutti i giocatori.

local Diario = import('/mods/AI-Ultimate/lua/diario.lua')

Durata = 10 -- secondi di gioco

local LUNGHEZZA_MASSIMA = 16 -- un pezzo più lungo non seguirebbe il terreno

local partito = false

local function Punto(x, z)
    return { x, GetSurfaceHeight(x, z) + 0.5, z }
end

function Linee(dati)
    local passo, largo, alto, diCella, zone = dati.Passo, dati.Largo, dati.Alto, dati.ZonaDiCella, dati.Zone
    local linee = {}

    -- nil se fra le due caselle non c'è niente da disegnare
    local function Colore(a, b)
        if a == b or a == 0 or b == 0 then return nil end
        local primo, secondo = zone[a].Strato, zone[b].Strato
        if primo == 'Guado' or secondo == 'Guado' then return 'ff40e0c0' end
        if primo == 'Mare' or secondo == 'Mare' then return 'ff40a0ff' end
        return 'ffffffff'
    end

    -- Una retta di lati: Fianchi(i) dà le due zone ai fianchi del lato i, Estremo(i) il punto in cui comincia
    local function Retta(lati, Fianchi, Estremo)
        local inizio, colore = nil, nil
        for i = 0, lati do
            local nuovo = nil
            if i < lati then nuovo = Colore(Fianchi(i)) end
            if inizio and (nuovo ~= colore or (i - inizio + 1) * passo > LUNGHEZZA_MASSIMA) then
                table.insert(linee, { Estremo(inizio), Estremo(i), colore })
                inizio = nil
            end
            if nuovo and not inizio then inizio, colore = i, nuovo end
        end
    end

    for gx = 1, largo - 1 do
        Retta(alto,
            function(gz) return diCella[gz * largo + gx], diCella[gz * largo + gx + 1] end,
            function(gz) return Punto(gx * passo, gz * passo) end)
    end
    for gz = 1, alto - 1 do
        Retta(largo,
            function(gx) return diCella[(gz - 1) * largo + gx + 1], diCella[gz * largo + gx + 1] end,
            function(gx) return Punto(gx * passo, gz * passo) end)
    end
    return linee
end

function Cerchi(dati)
    local cerchi = {}
    -- FAF dà ai giacimenti l'altezza del terreno: sott'acqua il cerchio finirebbe sul fondale
    local function Aggiungi(posizione, diametro, colore)
        table.insert(cerchi, { Punto(posizione[1], posizione[3]), diametro, colore })
    end

    for _, zona in ipairs(dati.Zone) do
        for _, marker in ipairs(zona.Giacimenti) do Aggiungi(marker.position, 6, 'ff5aff5a') end
        for _, marker in ipairs(zona.Idrocarburi) do Aggiungi(marker.position, 9, 'ffffc828') end
    end
    for _, marker in ipairs(dati.SenzaZona) do Aggiungi(marker.position, 9, 'ffff0000') end
    for _, zona in ipairs(dati.Zone) do
        for _, v in ipairs(zona.Vicine) do
            -- ogni passaggio è scritto in tutte e due le zone
            if v.Zona > zona.Id and v.Larghezza < 40 then
                Aggiungi(v.Punto, v.Larghezza, v.Larghezza < 15 and 'ffff3c3c' or 'ffffaa28')
            end
        end
    end
    return cerchi
end

-- DrawLine e DrawCircle durano un tick: si ripetono a ogni tick, senza calcoli né tabelle nuove
local function Disegna(brain, linee, cerchi)
    local quanteLinee, quantiCerchi = table.getn(linee), table.getn(cerchi)
    local tick = Durata * 10
    local secondi = 0
    for t = 1, tick do
        if t > 1 then WaitTicks(2) end
        local inizio = GetSystemTimeSecondsOnlyForProfileUse() -- diverso su ogni PC: solo per il log
        for i = 1, quanteLinee do
            local linea = linee[i]
            DrawLine(linea[1], linea[2], linea[3])
        end
        for i = 1, quantiCerchi do
            local cerchio = cerchi[i]
            DrawCircle(cerchio[1], cerchio[2], cerchio[3])
        end
        secondi = secondi + GetSystemTimeSecondsOnlyForProfileUse() - inizio
    end
    Diario.Scrivi(brain, 'mappa', string.format('disegno linee=%d cerchi=%d tick=%d ms=%.2f',
        quanteLinee, quantiCerchi, tick, secondi * 1000 / tick))
end

function Avvia(brain, dati)
    if partito then return end
    local linee, cerchi = Linee(dati), Cerchi(dati)
    partito = true
    ForkThread(Disegna, brain, linee, cerchi)
end
