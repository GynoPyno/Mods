-- I bonus di AI Ultimate. FAF tiene i suoi in due buff comuni a tutte le IA della partita:
-- qui ogni nostro giocatore ha i propri, con il numero dell'esercito nel nome.

local Buff = import('/lua/sim/buff.lua')

local function Definisci(nome, tipo, affetti)
    -- REPLACE: riapplicato con un valore nuovo lo sostituisce invece di moltiplicarlo un'altra volta
    BuffBlueprint {
        Name = nome,
        DisplayName = nome,
        BuffType = tipo,
        Stacks = 'REPLACE',
        Duration = -1,
        Affects = affetti,
    }
end

function Imposta(brain, risorse, costruzione)
    Definisci('AIUltimateRisorse' .. brain.Army, 'AIULTIMATERISORSE', {
        EnergyProduction = { Add = 0, Mult = risorse },
        MassProduction = { Add = 0, Mult = risorse },
    })
    Definisci('AIUltimateCostruzione' .. brain.Army, 'AIULTIMATECOSTRUZIONE', {
        BuildRate = { Add = 0, Mult = costruzione },
    })
end

function Applica(unita)
    local army = unita.Brain.Army
    Buff.ApplyBuff(unita, 'AIUltimateRisorse' .. army)
    Buff.ApplyBuff(unita, 'AIUltimateCostruzione' .. army)
end
