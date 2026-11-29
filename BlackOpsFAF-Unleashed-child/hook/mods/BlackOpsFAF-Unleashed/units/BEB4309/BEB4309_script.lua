-- Fix B26 (sess.106): BEB4309 (BlackOps, Anti-Teleport Field Tower T3 UEF) legge self.AIBrain nei suoi thread di risorsa
-- (ResourceThread/ResourceThread2: aibrain:GetEconomyStored('Energy')), ma FAF 3841 non assegna piu' self.AIBrain alle unita'
-- (Unit.lua: solo self.Brain = self:GetAIBrain()): il thread muore con "attempt to call method `GetEconomyStored' (a nil value)"
-- (10 volte nei log del 28/11) e la torre non si spegne piu' a corto di energia. Si assegna il campo prima del codice
-- originale di OnStopBeingBuilt, che e' quello che fa partire ResourceThread. Niente altro cambia.
-- Rollback: OWPlusBEB4309AIBrainFixDisabled = true (torna lo script originale, con l'errore).
local OWPlusBEB4309AIBrainFixDisabled = false

if OWPlusBEB4309AIBrainFixDisabled then
    LOG('[BlackOpsFAF-Unleashed-child] BEB4309_script: OWPlusBEB4309AIBrainFixDisabled=true, script originale (self.AIBrain assente)')
else
    LOG('[BlackOpsFAF-Unleashed-child] BEB4309_script: OK, aggancio OnStopBeingBuilt che assegna self.AIBrain (B26)')
    local OWPlusBEB4309OnStopBeingBuilt = BEB4309.OnStopBeingBuilt
    BEB4309.OnStopBeingBuilt = function(self, builder, layer)
        if not self.AIBrain then
            self.AIBrain = self:GetAIBrain()
        end
        OWPlusBEB4309OnStopBeingBuilt(self, builder, layer)
    end
end
