-- Le opzioni di lobby di AI Ultimate. La lobby le passa come testo.

function Numero(nome)
    local numero = tonumber(ScenarioInfo.Options[nome])
    if not numero then
        error('opzione di lobby mancante: ' .. nome)
    end
    return numero
end
