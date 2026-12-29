-- Le opzioni di AI Ultimate in lobby. 'default' è la posizione nell'elenco, non il valore.
-- Ogni valore è una tabella con 'key': i lanci da riga di comando leggono solo quella.

local function Moltiplicatori(spiegazione)
    local valori = {}
    for i = 1, 59 do
        local testo = string.format('%.1f', i / 10)
        valori[i] = { text = testo, help = string.format(spiegazione, testo), key = testo }
    end
    return valori
end

local function Tetti(...)
    local valori = {}
    for i, numero in ipairs(arg) do
        local testo = tostring(numero)
        valori[i] = { text = testo, help = "Ogni AI Ultimate può avere al massimo " .. testo .. " unità, edifici compresi.", key = testo }
    end
    return valori
end

AIOpts = {
    {
        key = 'AIUltimateRisorse',
        label = "AI Ultimate: risorse",
        help = "Quanta massa ed energia produce AI Ultimate rispetto a un giocatore. Vale solo per lei.",
        default = 10,
        values = Moltiplicatori("Massa ed energia prodotte: x%s"),
    },
    {
        key = 'AIUltimateCostruzione',
        label = "AI Ultimate: velocità di costruzione",
        help = "Quanto costruisce in fretta AI Ultimate rispetto a un giocatore. Vale solo per lei.",
        default = 10,
        values = Moltiplicatori("Velocità di costruzione: x%s"),
    },
    {
        key = 'AIUltimateUnita',
        label = "AI Ultimate: unità massime",
        help = "Quante unità può avere ogni AI Ultimate, edifici compresi. Vale solo per lei.",
        default = 6,
        values = Tetti(500, 750, 1000, 1250, 1500, 1750, 2000, 2500, 3000),
    },
}
