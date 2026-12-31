-- Il carattere di una IA: i numeri che cambiano da una all'altra. Ogni chiamata dà tabelle nuove.

local ECONOMIE = { 40, 45, 50, 55, 60 }

-- scelta: l'opzione di lobby, 0 per il sorteggio
function Crea(brain, scelta)
    local economia = nil
    if scelta == 0 then
        economia = ECONOMIE[Random(1, table.getn(ECONOMIE))] -- il Random del gioco: uguale su ogni PC
    else
        for i = 1, table.getn(ECONOMIE) do
            if ECONOMIE[i] == scelta then economia = scelta end
        end
    end
    if not economia then error('bilancio sconosciuto: ' .. scelta) end
    brain.Profilo = {
        Nome = 'normale',
        Economia = economia, -- quota in percentuale; il resto è militare
        Sorteggiata = scelta == 0,
        Spostamento = 25, -- quanto si può allontanare dalla quota uscita
        Emergenza = 10, -- quota dell'economia con la base sotto attacco
        Copertura = 0.5, -- difese che servono per ogni punto di massa che un nemico può mandare
        GiacimentiVicini = 0.35, -- fronte (0 casa, 1 nemico) entro cui un giacimento libero ferma i potenziamenti
        AttesaGeneratore = 120, -- secondi entro cui ci si può permettere un generatore o un fabbricatore
        EnergiaPerGeneratore = 0.5, -- quota dell'energia oltre il fisso che può andare a costruire un generatore
        -- come si divide la quota militare
        Parti = { terra = 25, aria = 25, mare = 25, difese = 25 },
        -- dal primo che si ferma all'ultimo
        FermaEnergia = { 'Estrazione', 'PotenziaEconomia', 'PotenziaMilitare', 'Crescita', 'Riparazioni', 'Aerei', 'Speciali',
            'Fabbriche', 'Unita', 'Ingegneri', 'Estrattori', 'AereiDifesa', 'Difese', 'Scudi' },
        FermaMassaScoperta = { 'PotenziaEconomia', 'PotenziaMilitare', 'Crescita', 'Speciali', 'Riparazioni',
            'Fabbriche', 'Aerei', 'Unita', 'Ingegneri', 'AereiDifesa', 'Difese' },
        FermaMassaCoperta = { 'Speciali', 'Difese', 'Fabbriche', 'PotenziaMilitare', 'Riparazioni', 'Aerei', 'Unita',
            'Ingegneri', 'AereiDifesa', 'Crescita', 'PotenziaEconomia' },
    }
end
