-- Il diario dell'IA: righe di log tutte uguali, con canali che si accendono e si spengono.

local PREFISSO = '[AIU]'

Canali = {
    avvio = true,
    stato = true,
    prova = false,
    mappa = true,
    memoria = true,
    esploratori = true,
    pressione = true,
    bilancio = true,
    economia = true,
    base = true,
    cantieri = true,
    produzione = true,
    sviluppo = true,
    difese = true,
    potenziare = true,
    comandante = true,
    stazioni = true,
}

function Scrivi(brain, canale, testo)
    if Canali[canale] == nil then
        error('canale sconosciuto: ' .. tostring(canale))
    end
    if not Canali[canale] then
        return
    end
    LOG(string.format('%s a=%d t=%d %s | %s', PREFISSO, brain.Army, math.floor(GetGameTimeSeconds()), canale, testo))
end

-- GetEconomyIncome e GetEconomyRequested danno valori per tick: 10 tick sono un secondo.
local function Risorsa(brain, nome)
    return string.format('+%.1f/%.1f scorta=%.2f',
        brain:GetEconomyIncome(nome) * 10,
        brain:GetEconomyRequested(nome) * 10,
        brain:GetEconomyStoredRatio(nome))
end

local function Ciclo(brain, secondi)
    while true do
        Scrivi(brain, 'stato', string.format('unita=%d massa=%s energia=%s',
            brain:GetCurrentUnits(categories.ALLUNITS), Risorsa(brain, 'MASS'), Risorsa(brain, 'ENERGY')))
        WaitSeconds(secondi)
    end
end

function Avvia(brain, secondi)
    if brain.DiarioAvviato then
        error("diario gia' avviato")
    end
    brain.DiarioAvviato = true
    if Canali.stato then
        brain:ForkThread(Ciclo, secondi)
    end
end
