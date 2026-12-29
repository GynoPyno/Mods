-- Le unità di AI Ultimate ricevono solo i nostri bonus: niente buff comuni né visione di tutta la mappa.
local AIUltimateApplyCheatBuffsPrima = ApplyCheatBuffs

function ApplyCheatBuffs(unit)
    if unit.Brain.AIUltimate then
        import('/mods/AI-Ultimate/lua/bonus.lua').Applica(unit)
    else
        AIUltimateApplyCheatBuffsPrima(unit)
    end
end
